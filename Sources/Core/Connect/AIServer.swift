import Foundation
import Registry

/// Lets another AI app on this Mac use some of these tools. That app starts it and talks to it over a pipe: one JSON message a line, in and out.
/// It opens no port, and it ends when the app that started it closes the pipe.
///
/// It makes new files and nothing else. Nothing in this folder of the source can remove, replace, move or rename someone's file.
@MainActor public final class AIServer {
    /// The first is for apps that open with a handshake, newest first. The other is for those that name a version in every message.
    static let older = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"], newer = "2026-07-28"
    private static let key = "io.modelcontextprotocol/"

    private let send: @Sendable (String) -> Void, limits: Limits, plans: Plans, queue = JobQueue()
    private var asked: [String: Task<Void, Never>] = [:], works: [String: Working] = [:], from = "An AI app"
    /// How long an answer may take before the AI app gets an id to ask about instead. Some give up on a tool after a minute.
    var patience = 40.0

    public init(limits: Limits = .standard, plans: Plans = .init(), send: @escaping @Sendable (String) -> Void) { self.limits = limits; self.plans = plans; self.send = send }

    // MARK: Messages

    public func hear(_ line: String) {
        guard !line.allSatisfy(\.isWhitespace) else { return }
        guard let message = try? JSON.read(line) else { return fail(.null, -32700, "This isn't JSON.") }
        guard message.pairs != nil, message["jsonrpc"]?.text == "2.0", let method = message["method"]?.text else {
            // An answer to something this never asked needs no reply.
            if message["method"] == nil, message["result"] != nil || message["error"] != nil { return }
            return fail(message["id"] ?? .null, -32600, "This isn't a request.")
        }
        let params = message["params"] ?? .object([])
        guard let id = message["id"], id.text != nil || id.number != nil else {
            if method == "notifications/cancelled", let which = params["requestId"] { asked.removeValue(forKey: which.written(indent: nil))?.cancel() }
            return
        }
        let meta = params["_meta"], version = meta?[Self.key + "protocolVersion"]?.text, isNew = version != nil
        if let name = (meta?[Self.key + "clientInfo"] ?? params["clientInfo"])?["name"]?.text { from = Self.known(name) }
        if let version, version != Self.newer {
            return fail(id, -32022, "Unsupported protocol version", .map(["supported": .strings([Self.newer] + Self.older), "requested": .string(version)]))
        }
        switch method {
        case "initialize":
            let wanted = params["protocolVersion"]?.text ?? ""
            answer(id, .map(["protocolVersion": .string(Self.older.contains(wanted) ? wanted : Self.older[0]), "capabilities": .map(["tools": .object([])]), "serverInfo": Self.who, "instructions": .string(Self.guidance)]), isNew)
        case "server/discover":
            answer(id, .map(["supportedVersions": .strings([Self.newer]), "capabilities": .map(["tools": .object([])]), "instructions": .string(Self.guidance), "ttlMs": .whole(3_600_000), "cacheScope": .string("public")]), true)
        case "ping": answer(id, .object([]), isNew)
        case "tools/list":
            var result: [JSON.Pair] = [.init(key: "tools", value: .array(Exposed.all.map(\.described)))]
            if isNew { result += [.init(key: "ttlMs", value: .whole(3_600_000)), .init(key: "cacheScope", value: .string("public"))] }
            answer(id, .object(result), isNew)
        case "tools/call":
            guard let name = params["name"]?.text, let exposed = Exposed.find(name) else { return fail(id, -32602, "There's no tool called “\(params["name"]?.text?.prefix(60) ?? "")”.") }
            let key = id.written(indent: nil), token = meta?["progressToken"]
            guard asked[key] == nil else { return fail(id, -32600, "That id is already in use.") }
            asked[key] = Task {
                let (words, isError) = await reply(exposed, params["arguments"] ?? .object([]), token)
                // Cancelled means nobody is waiting, and an answer would be out of place.
                guard asked.removeValue(forKey: key) != nil else { return }
                answer(id, .map(["content": .array([.map(["type": .string("text"), "text": .string(words)])]), "isError": .flag(isError)]), isNew)
            }
        default: fail(id, -32601, "There's no “\(method.prefix(60))” here.")
        }
    }

    private static let who = JSON.map(["name": .string("pocketknife"), "title": .string(AppInfo.name), "version": .string(AppInfo.version)])
    private static let guidance = "Tools from \(AppInfo.name), an app on this Mac. Files are worked on here, and every tool makes new files and leaves the originals as they are. Give full paths. Nothing here deletes or moves files: suggest_cleanup only makes a list, and the person decides about it in \(AppInfo.name). If an answer says a job is still running, ask check_status with its id."
    /// The names apps give themselves, as people know them. An app can claim any name, so nothing depends on it.
    private static func known(_ name: String) -> String {
        let name = Plan.plain(name, most: 40)
        return Plan.known[name.lowercased()] ?? (name.isEmpty ? "An AI app" : name)
    }

    private func answer(_ id: JSON, _ result: JSON, _ isNew: Bool) {
        var pairs = result.pairs ?? []
        if isNew { pairs = [.init(key: "resultType", value: .string("complete"))] + pairs + [.init(key: "_meta", value: .map(["io.modelcontextprotocol/serverInfo": Self.who]))] }
        say(.map(["jsonrpc": .string("2.0"), "id": id, "result": .object(pairs)]))
    }
    private func fail(_ id: JSON, _ code: Int, _ why: String, _ data: JSON? = nil) {
        var error: [JSON.Pair] = [.init(key: "code", value: .whole(code)), .init(key: "message", value: .string(why))]
        if let data { error.append(.init(key: "data", value: data)) }
        say(.map(["jsonrpc": .string("2.0"), "id": id, "error": .object(error)]))
    }
    private func say(_ message: JSON) { send(message.written(indent: nil)) }

    /// The pipe closed, so nobody is left to answer. Stops what's running and waits for it to clear up after itself.
    public func end() async {
        for task in asked.values { task.cancel() }; asked = [:]
        for work in works.values { work.stop() }
        let until = Date.now + 3
        while Date.now < until, works.values.contains(where: \.isRunning) { try? await Task.sleep(for: .milliseconds(30)) }
    }

    // MARK: Tools

    /// Something under way. It goes on after the AI app has been given its id.
    @MainActor private final class Working {
        var progress = 0.0, result: (String, Bool)?, stopIt: () -> Void = {}, date = Date.now
        var isRunning: Bool { result == nil }
        func stop() { if isRunning { stopIt() } }
    }

    private func reply(_ exposed: Exposed, _ arguments: JSON, _ token: JSON?) async -> (String, Bool) {
        do {
            switch exposed.job {
            case .tools:
                // Before macOS 26 the listening needs a permission that macOS asks on behalf of the AI app, which has no words ready for it.
                if exposed.name == "transcribe" { guard #available(macOS 26, *) else { throw Problem("Transcribing from here needs macOS 26. The person can use Transcribe in \(AppInfo.name) itself.") } }
                let request = try Request(exposed, arguments, limits: limits)
                return await wait(for: try start(request), token)
            case .duplicates, .storage:
                let folder = try folder(arguments), isCopies = if case .duplicates = exposed.job { true } else { false }, limits = limits
                let work = Working(), task = Task.detached { () -> (String, Bool) in
                    do { return (isCopies ? try await Looking.duplicates(in: folder, limits) : try await Looking.storage(in: folder, limits), false) }
                    catch { return (error is CancellationError ? "Stopped." : error.localizedDescription, true) }
                }
                work.stopIt = { task.cancel() }
                Task { work.result = await task.value }
                return await wait(for: keep(work), token)
            case .cleanup: return (try await suggest(arguments), false)
            case .status: return try await status(arguments, token)
            }
        } catch { return ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription, true) }
    }

    private func only(_ names: Set<String>, _ arguments: JSON) throws {
        guard let pairs = arguments.pairs else { throw Problem("The arguments have to be an object.") }
        if let odd = pairs.first(where: { !names.contains($0.key) }) { throw Problem("There's no “\(odd.key.prefix(40))” here.") }
        guard Set(pairs.map(\.key)).count == pairs.count else { throw Problem("An argument was given twice.") }
    }
    private func folder(_ arguments: JSON) throws -> URL {
        try only(["folder"], arguments)
        guard let path = arguments["folder"]?.text else { throw Problem("folder has to be the full path of a folder.") }
        let url = try Request.address(path)
        if limits.refusal(into: url) != nil { throw Problem("“\(url.lastPathComponent)” can't be looked through. Choose a folder of the person's own, not a hidden one or one that apps keep.") }
        return url
    }

    private func keep(_ work: Working) -> String {
        // Finished ones are kept for a while, in case someone asks late.
        if works.count > 200 { for (id, _) in works.filter({ !$0.value.isRunning }).sorted(by: { $0.value.date < $1.value.date }).prefix(100) { works[id] = nil } }
        let id = "job-" + UUID().uuidString.prefix(8).lowercased(); works[id] = work; return id
    }

    private func start(_ request: Request) throws -> String {
        let work = Working()
        // Words that go back aren't left lying about, so they're made in a folder of their own that goes afterwards.
        let away = request.returnsWords ? FileManager.default.temporaryDirectory.appending(path: "pocketknife-words-\(UUID().uuidString)", directoryHint: .isDirectory) : nil
        var jobs: [Job] = []
        do { for piece in request.pieces { jobs.append(try queue.add(piece.tool, inputs: piece.files, settings: piece.settings, destination: away.map(Destination.folder) ?? request.destination)) } } catch { jobs.forEach(queue.cancel); throw error }
        let made = jobs
        work.stopIt = { [queue] in made.forEach(queue.cancel) }
        Task {
            while made.contains(where: \.isActive) {
                work.progress = made.reduce(0) { $0 + ($1.isActive ? $1.progress : 1) } / Double(max(1, made.count))
                try? await Task.sleep(for: .milliseconds(40))
            }
            work.result = Self.report(made, small: request.small, words: away != nil)
            if let away { Self.clear(away) }
        }
        return keep(work)
    }
    /// Only ever a folder this server made a moment ago.
    private static func clear(_ folder: URL) { if folder.lastPathComponent.hasPrefix("pocketknife-words-") { try? FileManager.default.removeItem(at: folder) } }

    private static let mostWords = 60_000
    private static func report(_ jobs: [Job], small: [URL], words: Bool) -> (String, Bool) {
        var lines: [String] = [], failed = 0, saved = 0, room = mostWords
        for job in jobs {
            let name = job.inputs.count == 1 ? job.inputs[0].lastPathComponent : "\(job.inputs.count) files"
            switch job.state {
            case .done where words:
                for output in job.outputs {
                    let text = (try? String(contentsOf: output.url, encoding: .utf8)) ?? "", part = text.prefix(room)
                    if jobs.count > 1 { lines.append("# \(name)") }
                    lines.append(String(part)); room -= part.count
                    if part.count < text.count { lines.append("[Cut here: \(text.count - part.count) more characters. Use save_file to get all of it as a file.]") }
                }
            case .done:
                for output in job.outputs { lines.append(size(output.url).map { "\(output.url.path) (\($0))" } ?? "\(output.url.path)/"); saved += 1 }
                lines += job.notes
            case .failed(let why): lines.append("\(name) didn't work. \(why)"); failed += 1
            default: lines.append("\(name) was stopped."); failed += 1
            }
        }
        for url in small { lines.append("\(url.path) is already under that size, so it was left as it is.") }
        if saved > 0 { lines.insert("Saved \(saved == 1 ? "1 new file" : "\(saved) new files"). The originals weren't changed.", at: 0) }
        return (lines.joined(separator: "\n"), !jobs.isEmpty && failed == jobs.count)
    }
    private static func size(_ url: URL) -> String? { url.hasDirectoryPath ? nil : TargetSize.words(Double(url.weight) / 1_000_000) }

    /// Answers when it's done, or hands over an id once waiting longer could make the AI app give up.
    private func wait(for id: String, _ token: JSON?) async -> (String, Bool) {
        guard let work = works[id] else { return ("There's nothing with that id.", true) }
        let until = Date.now + patience; var told = -1.0, last = Date.distantPast
        while work.isRunning, Date.now < until {
            // Cancelled by the AI app, so the work stops too.
            if Task.isCancelled { work.stop(); return ("Stopped.", true) }
            if let token, work.progress > told, Date.now.timeIntervalSince(last) > 0.8 {
                told = work.progress; last = .now
                say(.map(["jsonrpc": .string("2.0"), "method": .string("notifications/progress"), "params": .map(["progressToken": token, "progress": .real((told * 1000).rounded() / 10), "total": .whole(100)])]))
            }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return work.result ?? ("Still running, \(Int(work.progress * 100))% done. Its id is \(id). Ask check_status with it. The job goes on meanwhile.", false)
    }

    private func status(_ arguments: JSON, _ token: JSON?) async throws -> (String, Bool) {
        try only(["id", "stop"], arguments)
        guard let id = arguments["id"]?.text else { throw Problem("id is missing.") }
        let stop = arguments["stop"]?.flag ?? false
        if let work = works[id] {
            if stop { work.stop() }
            return await wait(for: id, token)
        }
        guard let plan = UUID(uuidString: id) else { throw Problem("There's nothing with that id.") }
        if stop { throw Problem("Only the person can decide about a suggested cleanup, in \(AppInfo.name).") }
        if let answer = plans.answer(to: plan) {
            switch answer.kind {
            case .declined: return ("The person said no. Nothing was moved. Don't suggest the same files again unless they ask.", false)
            case .restored: return ("The person moved them to the Trash and then put them back.", false)
            case .moved: return ("The person approved it. \(answer.moved) moved to the Trash" + (answer.left > 0 ? ", and \(answer.left) left where they were." : "."), false)
            }
        }
        if plans.isWaiting(plan) { return ("Still waiting for the person. Nothing has been moved. They decide in \(AppInfo.name), and asking again doesn't change that.", false) }
        throw Problem("There's nothing with that id. A suggestion nobody looks at goes after \(Int(Plans.days)) days.")
    }

    private func suggest(_ arguments: JSON) async throws -> String {
        try only(["files", "reason"], arguments)
        guard let list = arguments["files"]?.list, !list.isEmpty else { throw Problem("files is missing.") }
        guard list.count <= Plans.mostFiles else { throw Problem("That's \(list.count) files. Suggest at most \(Plans.mostFiles) at a time.") }
        guard let reason = arguments["reason"]?.text, !Plan.plain(reason, most: 200).isEmpty else { throw Problem("reason is missing.") }
        let items = try list.map { one -> Plan.Item in
            try only(["path", "copy_of"], one)
            guard let path = one["path"]?.text else { throw Problem("Each file needs a path.") }
            if let copy = one["copy_of"] { guard let text = copy.text else { throw Problem("copy_of has to be a full path.") }; return .init(try Request.address(path).path, copyOf: try Request.address(text).path) }
            return .init(try Request.address(path).path)
        }
        let first = Plan(from: from, reason: reason, items: items), limits = limits
        let review = await Task.detached { PlanReview(first, limits: limits) }.value
        let left = review.refused.map { "\($0.path): \($0.why)" }
        guard !review.files.isEmpty else { throw Problem((["None of these can be suggested."] + left).joined(separator: "\n")) }
        let plan = Plan(from: from, reason: reason, items: review.files.map { .init($0.path, copyOf: review.keeping[$0.path]) })
        try plans.add(plan)
        let count = plan.items.count == 1 ? "1 file is" : "\(plan.items.count) files are"
        return (["Nothing has been moved. \(count) waiting for the person to look at in \(AppInfo.name). Ask them to open it and decide. You can't do that for them.", "The id is \(plan.id.uuidString), for check_status."]
            + (left.isEmpty ? [] : ["Left out:"] + left)).joined(separator: "\n")
    }
}

/// The two that only read the disk.
enum Looking {
    static func duplicates(in folder: URL, _ limits: Limits) async throws -> String {
        var options = ScanOptions(); options.smallestFile = 4096; options.skipHidden = true
        options.exclude = ["Library", "Applications"].map { URL.homeDirectory.path + "/" + $0 }
        var groups: [DuplicateGroup] = [], looked = 0
        for try await event in Disk.scanner.copies(in: [folder], options) {
            switch event {
            case .copies(let files): let mine = files.filter { limits.refusal($0.path) == nil }; if mine.count > 1 { groups.append(DuplicateGroup(mine)) }
            case .progress(let t), .done(let t): looked = t.files
            default: break
            }
        }
        try Task.checkCancellation()
        guard !groups.isEmpty else { return "No exact copies in \(folder.path). Looked at \(looked) files." }
        groups.sort { ($0.frees, $0.id) > ($1.frees, $1.id) }
        let extras = groups.reduce(0) { $0 + $1.extras.count }, most = 60
        var lines = ["\(extras) extra \(extras == 1 ? "copy" : "copies") of \(groups.count) \(groups.count == 1 ? "file" : "files"), identical byte for byte. Removing them would free at least \(say(groups.reduce(0) { $0 + $1.frees })). Nothing was changed."]
        for group in groups.prefix(most) {
            lines.append("\n\(say(group.files[0].size)) each. Likeliest original: \(group.keep) (\(group.reason))")
            lines += group.extras.prefix(20).map { "  copy: \($0.path)" }
            if group.extras.count > 20 { lines.append("  and \(group.extras.count - 20) more copies") }
        }
        if groups.count > most { lines.append("\nAnd \(groups.count - most) more files with copies. Look in a smaller folder to see them.") }
        return lines.joined(separator: "\n")
    }
    static func storage(in folder: URL, _ limits: Limits) async throws -> String {
        var folders: [(String, Int64)] = [], files: [FoundFile] = [], totals = ScanTotals(), closed = 0
        let root = folder.path, base = root.hasSuffix("/") ? root.count : root.count + 1
        for try await event in Disk.scanner.scan([folder], ScanOptions()) {
            switch event {
            case .folder(let f): if f.path.count > base, f.path.dropFirst(base).split(separator: "/").count <= 2 { folders.append((f.path, f.disk)) }
            case .file(let f): files.append(f); if files.count > 4_000 { files = Array(files.sorted { $0.disk > $1.disk }.prefix(1_000)) }
            case .skipped(_, let why): if why == "permission" { closed += 1 }
            case .progress(let t), .done(let t): totals = t
            default: break
            }
        }
        try Task.checkCancellation()
        // Files of an app's own are counted in their folder and not named.
        let largest = files.sorted { $0.disk > $1.disk }.filter { limits.refusal($0.path) == nil }.prefix(25)
        return (["\(root) holds \(say(totals.disk)) in \(totals.files) files. Nothing was changed.", "\nLargest folders, two levels down. Each includes what's inside it:"] + folders.sorted { $0.1 > $1.1 }.prefix(25).map { "\(say($0.1))  \($0.0)" }
            + (largest.isEmpty ? [] : ["\nLargest files:"] + largest.map { "\(say($0.disk))  \($0.path)  (changed \($0.modified.formatted(.iso8601.year().month().day())))" })
            + (closed > 0 ? ["\nmacOS didn't let this app open \(closed) \(closed == 1 ? "item" : "items"), so the real total is higher."] : [])).joined(separator: "\n")
    }
    private static func say(_ bytes: Int64) -> String { bytes < 1000 ? "\(bytes) bytes" : TargetSize.words(Double(bytes) / 1_000_000) }
}
