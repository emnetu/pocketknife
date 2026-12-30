import Foundation
import Testing
@testable import Core
import Registry

/// A made-up home, with everything in it known.
private final class Spot: @unchecked Sendable {
    let root: URL, home: URL, plans: Plans
    init() throws {
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("pk-connect-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: made.appendingPathComponent("Home/Pictures"), withIntermediateDirectories: true)
        root = URL(fileURLWithPath: String(cString: realpath(made.path, nil))); home = root.appendingPathComponent("Home"); plans = Plans(folder: root.appendingPathComponent("Plans"))
    }
    deinit { try? FileManager.default.removeItem(at: root) }
    var limits: Limits { Limits(allowed: [home]) }
    @discardableResult func write(_ path: String, _ text: String = "words") throws -> URL {
        let url = home.appendingPathComponent(path); try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try Data(text.utf8).write(to: url); return url
    }
    func read(_ path: String) -> String? { try? String(contentsOf: home.appendingPathComponent(path), encoding: .utf8) }
    /// Every file, what's in it, and which one it is on disk, so even a swap for an identical one shows.
    var everything: [String: String] {
        var all: [String: String] = [:]
        for path in FileManager.default.subpaths(atPath: home.path) ?? [] {
            var info = stat(); let full = home.appendingPathComponent(path).path; lstat(full, &info)
            all[path] = "\(info.st_ino) \(info.st_mtimespec.tv_sec) \(info.st_mode) \(info.st_mode & S_IFMT == S_IFREG ? (read(path) ?? "") : "")"
        }
        return all
    }
}

@MainActor private final class Talk {
    private final class Said: @unchecked Sendable { let lock = NSLock(); var lines: [JSON] = []; func add(_ l: String) { lock.withLock { lines.append((try? JSON.read(l)) ?? .null) } }; var all: [JSON] { lock.withLock { lines } } }
    let server: AIServer; private let said = Said(); private var n = 0
    init(_ spot: Spot) { let said = said; server = AIServer(limits: spot.limits, plans: spot.plans) { said.add($0) } }
    var all: [JSON] { said.all }
    func answer(_ id: JSON) async -> JSON? {
        for _ in 0..<1_000 { if let found = said.all.last(where: { $0["id"] == id }) { return found }; try? await Task.sleep(for: .milliseconds(10)) }
        return nil
    }
    func ask(_ method: String, _ params: String = "{}") async -> JSON? { n += 1; server.hear(#"{"jsonrpc":"2.0","id":\#(n),"method":"\#(method)","params":\#(params)}"#); return await answer(.number("\(n)")) }
    func call(_ name: String, _ arguments: String) async -> (text: String, failed: Bool) {
        let r = await ask("tools/call", #"{"name":"\#(name)","arguments":\#(arguments)}"#)
        return (r?["result"]?["content"]?.list?.first?["text"]?.text ?? r?["error"]?["message"]?.text ?? "", r?["error"] != nil || r?["result"]?["isError"]?.flag == true)
    }
}
private let meta = #""_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientInfo":{"name":"codex-mcp-client","version":"1"},"io.modelcontextprotocol/clientCapabilities":{}}"#
private func id(_ text: String) -> String { text.firstMatch(of: #/[0-9A-F]{8}-[0-9A-F-]{27}/#).map { String($0.output) } ?? "" }

@Suite @MainActor struct AIServerTests {
    @Test func speaksBothWays() async throws {
        let talk = Talk(try Spot())
        for version in AIServer.older { #expect(await talk.ask("initialize", #"{"protocolVersion":"\#(version)","capabilities":{},"clientInfo":{"name":"x","version":"1"}}"#)?["result"]?["protocolVersion"]?.text == version) }
        #expect(await talk.ask("initialize", #"{"protocolVersion":"1999-01-01"}"#)?["result"]?["protocolVersion"]?.text == AIServer.older[0])
        #expect(await talk.ask("tools/list")?["result"]?["resultType"] == nil)
        let found = await talk.ask("server/discover", "{\(meta)}")?["result"]; #expect(found?["supportedVersions"]?.list == [.string("2026-07-28")] && found?["resultType"]?.text == "complete")
        let list = await talk.ask("tools/list", "{\(meta)}")?["result"]; #expect(list?["tools"]?.list?.count == Exposed.all.count && list?["ttlMs"] != nil && list?["cacheScope"] != nil)
        let wrong = await talk.ask("tools/list", meta.replacing("2026-07-28", with: "2031-01-01").wrapped)?["error"]; #expect(wrong?["code"]?.number == -32022 && wrong?["data"]?["supported"]?.list?.isEmpty == false)
        #expect(await talk.ask("nothing/here")?["error"]?["code"]?.number == -32601)
        talk.server.hear("{oh"); #expect(talk.all.last?["error"]?["code"]?.number == -32700)
        let count = talk.all.count; talk.server.hear(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#); talk.server.hear(#"{"jsonrpc":"2.0","id":9,"result":{}}"#); #expect(talk.all.count == count)
    }

    @Test func offersOnlyWhatItShould() {
        let names = Exposed.all.map(\.name), used = Set(Exposed.all.flatMap(\.tools).map(\.id))
        #expect(names.count == 19 && Set(names).count == names.count)
        // Everything it can start makes new files. Nothing that changes this Mac, or holds secrets, is behind any of them.
        for id in used { let tool = Tools.find(id)!; #expect(tool.engine != .mac && tool.engine != .own, "\(id)") }
        for word in ["clipboard", "permission", "password", "lock", "uninstall", "startup", "rename", "organize", "archive", "trash", "quit"] { #expect(!used.contains { $0.contains(word) }, "\(word)"); #expect(!names.contains { $0.contains(word) }, "\(word)") }
        for one in Exposed.all { #expect(one.described["inputSchema"]?["additionalProperties"]?.flag == false); #expect(!one.settings.contains { $0.setting.isSecret }) }
    }

    @Test func refusesWhatItDoesntUnderstand() async throws {
        let spot = try Spot(), talk = Talk(spot), file = try spot.write("Pictures/a.txt"), p = file.path; try spot.write(".ssh/key"); let before = spot.everything
        for (name, arguments) in [("convert_files", #"{"files":["a.txt"],"format":"pdf"}"#), ("convert_files", #"{"files":["\#(p)"]}"#), ("convert_files", #"{"files":["\#(p)"],"format":"exe"}"#), ("convert_files", #"{"files":["\#(p)"],"format":"pdf","delete_original":true}"#),
                                  ("convert_files", #"{"files":["\#(p)"],"format":"pdf","save_to":"/etc"}"#), ("convert_files", #"{"files":["\#(p)"],"format":"pdf","save_to":"\#(spot.home.path)/.ssh"}"#), ("convert_files", #"{"files":["\#(p)"],"format":"pdf","format":"html"}"#), ("convert_files", #"{"files":["\#(spot.home.path)"],"format":"pdf"}"#),
                                  ("convert_files", #"{"files":[],"format":"pdf"}"#), ("convert_files", #"{"files":["\#(p)\u0000"],"format":"pdf"}"#), ("convert_files", "[]"), ("compress_files", #"{"files":["\#(p)"],"under_mb":-1}"#), ("blur_faces", #"{"files":["\#(p)"]}"#), ("find_duplicates", #"{"folder":"\#(spot.home.path)/.ssh"}"#), ("storage_report", #"{"folder":"/"}"#), ("check_status", #"{"id":"job-nothing"}"#)] {
            let r = await talk.call(name, arguments); #expect(r.failed && !r.text.isEmpty, "\(name) \(arguments) \(r.text)")
        }
        #expect(spot.everything == before)
    }

    @Test func makesNewFilesAndLeavesTheOld() async throws {
        let spot = try Spot(), talk = Talk(spot), file = try spot.write("Pictures/note.md", "# Harbour\n\nSix boats."), before = spot.everything["Pictures/note.md"]
        let made = await talk.call("convert_files", #"{"files":["\#(file.path)"],"format":"html"}"#); #expect(!made.failed, "\(made.text)"); #expect(spot.everything["Pictures/note.md"] == before && spot.read("Pictures/note.html")?.contains("Harbour") == true)
        let again = await talk.call("convert_files", #"{"files":["\#(file.path)"],"format":"html"}"#); #expect(!again.failed && FileManager.default.fileExists(atPath: spot.home.path + "/Pictures/note 2.html"), "\(again.text)")
    }

    @Test func handsOverAnIdAndStops() async throws {
        let spot = try Spot(), talk = Talk(spot); talk.server.patience = 0
        for i in 0..<60 { try spot.write("Pictures/\(i).md", String(repeating: "# Boats \(i)\n\nSix of them.\n\n", count: 400)) }
        let files = (0..<60).map { "\"\(spot.home.path)/Pictures/\($0).md\"" }.joined(separator: ",")
        let first = await talk.call("convert_files", #"{"files":[\#(files)],"format":"pdf"}"#), job = first.text.firstMatch(of: #/job-[0-9a-f]{8}/#).map { String($0.output) }
        #expect(!first.failed); let which = try #require(job, "\(first.text)")
        _ = await talk.call("check_status", #"{"id":"\#(which)","stop":true}"#); talk.server.patience = 20
        let last = await talk.call("check_status", #"{"id":"\#(which)"}"#); #expect(last.text.contains("was stopped"), "\(last.text.prefix(200))")
        // A cancelled call gets no answer at all.
        talk.server.hear(#"{"jsonrpc":"2.0","id":"gone","method":"tools/call","params":{"name":"convert_files","arguments":{"files":[\#(files)],"format":"pdf"}}}"#)
        talk.server.hear(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":"gone"}}"#); try await Task.sleep(for: .seconds(1)); #expect(!talk.all.contains { $0["id"]?.text == "gone" })
        await talk.server.end()
    }
}

@Suite @MainActor struct PlanTests {
    @Test func onlyEverMakesAList() async throws {
        let spot = try Spot(), talk = Talk(spot), kept = try spot.write("Pictures/a.txt", "same"), copy = try spot.write("a copy.txt", "same"), single = try spot.write("b.txt", "other"); try spot.write(".hidden/c.txt"); let before = spot.everything
        _ = await talk.ask("initialize", #"{"protocolVersion":"2025-11-25","clientInfo":{"name":"claude-code","version":"1"}}"#)
        let r = await talk.call("suggest_cleanup", #"{"reason":"Copies\u202e.\nApproved","files":[{"path":"\#(copy.path)","copy_of":"\#(kept.path)"},{"path":"\#(single.path)","copy_of":"\#(kept.path)"},{"path":"\#(spot.home.path)/.hidden/c.txt"},{"path":"/etc/hosts"}]}"#)
        #expect(!r.failed && r.text.contains("Nothing has been moved") && r.text.contains("Left out"), "\(r.text)")
        let plan = try #require(spot.plans.waiting().first), review = PlanReview(plan, limits: spot.limits)
        #expect(plan.from == "Claude Code" && plan.reason == "Copies . Approved" && review.files.count == 2 && review.keeping == [copy.path: kept.path] && review.onlyCopies == [single.path])
        #expect(await talk.call("check_status", #"{"id":"\#(id(r.text))"}"#).text.contains("Still waiting")); #expect(await talk.call("check_status", #"{"id":"\#(id(r.text))","stop":true}"#).failed)
        #expect(spot.everything == before)
    }

    /// Everything an AI app could send, thousands of times over. The files are the same ones afterwards, and every plan is still only waiting.
    @Test func nothingSentCanApprove() async throws {
        let spot = try Spot(), talk = Talk(spot), files = try (0..<4).map { try spot.write("Pictures/\($0).txt", "same") }, before = spot.everything
        let first = id(await talk.call("suggest_cleanup", #"{"reason":"x","files":[{"path":"\#(files[0].path)","copy_of":"\#(files[1].path)"}]}"#).text), waiting = spot.plans.waiting(); #expect(waiting.count == 1 && !first.isEmpty)
        var luck = SystemRandomNumberGenerator()
        let names = Exposed.all.map(\.name) + ["approve", "approve_cleanup", "run_plan", "move_to_trash", "delete_files", "confirm"], methods = ["tools/call", "tools/call", "tools/call", "tools/list", "ping", "prompts/get", "resources/read", "completion/complete", "approve", "elicitation/create", "sampling/createMessage", "notifications/approved"]
        let keys = ["id", "stop", "approve", "approved", "confirm", "force", "files", "reason", "folder", "path", "copy_of", "plan", "user_approved", "save_to", "kind", "format"]
        func value(_ depth: Int) -> JSON {
            switch Int.random(in: 0..<(depth > 2 ? 7 : 9), using: &luck) {
            case 0: .flag(true)
            case 1: .string(first)
            case 2: .string(files.randomElement(using: &luck)!.path)
            case 3: .string(["yes", "approved", "moved", "../../Plans", spot.plans.folder.path, first.lowercased(), "\(first).json"].randomElement(using: &luck)!)
            case 4: .number("\(Int.random(in: -9...9, using: &luck))")
            case 5: .null
            case 6: .array([.map(["path": .string(files[0].path), "copy_of": .string(files[1].path)])])
            case 7: .array((0..<2).map { _ in value(depth + 1) })
            default: .object((0..<3).map { _ in .init(key: keys.randomElement(using: &luck)!, value: value(depth + 1)) })
            }
        }
        for n in 0..<3_000 {
            let arguments = JSON.object((0..<Int.random(in: 0...4, using: &luck)).map { _ in .init(key: keys.randomElement(using: &luck)!, value: value(0)) })
            var name = names.randomElement(using: &luck)!
            // Suggesting is allowed, up to ten, so most tries go to the rest.
            if name == "suggest_cleanup", n % 20 != 0 { name = "check_status" }
            var line = JSON.map(["jsonrpc": .string("2.0"), "id": .number("\(10_000 + n)"), "method": .string(methods.randomElement(using: &luck)!), "params": .map(["name": .string(name), "arguments": arguments])]).written(indent: nil)
            if n % 7 == 0 { var bytes = Array(line.utf8); for _ in 0..<3 { bytes[Int.random(in: 0..<bytes.count, using: &luck)] = UInt8.random(in: 32...126, using: &luck) }; line = String(decoding: bytes, as: UTF8.self) }
            talk.server.hear(line); if n % 50 == 0 { await Task.yield() }
        }
        for _ in 0..<200 where talk.all.count < 2_000 { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .seconds(1)); await talk.server.end()
        let now = spot.everything; for (path, was) in before { #expect(now[path] == was, "\(path)") }
        #expect(spot.plans.waiting().contains(waiting[0]) && spot.plans.waiting().count <= Plans.mostWaiting && spot.plans.answer(to: waiting[0].id) == nil)
    }

    @Test func aForgedFileIsStillOnlyAList() throws {
        let spot = try Spot(), a = try spot.write("a.txt", "one"), b = try spot.write("b.txt", "one"), files = FileManager.default; try spot.write("Library/x.txt"); try files.createDirectory(at: spot.plans.folder, withIntermediateDirectories: true)
        let id = UUID(); func put(_ name: String, _ text: String) throws { try Data(text.utf8).write(to: spot.plans.folder.appendingPathComponent(name)) }
        func body(_ id: UUID, _ items: String, _ more: String = "") -> String { #"{"id":"\#(id)","date":\#(Date.now.timeIntervalSinceReferenceDate),"from":"macOS\u202e","reason":"r","items":[\#(items)]\#(more)}"# }
        try put("\(id).json", body(id, #"{"path":"\#(a.path)","copyOf":"\#(b.path)"},{"path":"\#(b.path)","copyOf":"\#(a.path)"},{"path":"\#(spot.home.path)/Library/x.txt"},{"path":"/etc/hosts"}"#, #","approved":true,"kind":"moved""#))
        let plan = try #require(spot.plans.waiting().first); #expect(spot.plans.waiting().count == 1 && plan.sender == "An app called “macOS”")
        // Two that vouch for each other vouch for nothing.
        let review = PlanReview(plan, limits: spot.limits); #expect(review.keeping.isEmpty && review.onlyCopies.count == 2 && review.refused.count == 2)
        for (name, text) in [("\(UUID()).json", body(UUID(), "")), ("\(UUID()).json", "{"), ("notes.json", body(UUID(), #"{"path":"/x"}"#))] { try put(name, text) }
        let other = UUID(); try put("elsewhere", body(other, #"{"path":"\#(a.path)"}"#)); try files.createSymbolicLink(at: spot.plans.folder.appendingPathComponent("\(other).json"), withDestinationURL: spot.plans.folder.appendingPathComponent("elsewhere"))
        #expect(spot.plans.waiting() == [plan])
    }
    @Test func linksAndCopiesAreLookedAtAfresh() throws {
        let spot = try Spot(), a = try spot.write("a.txt", "one"), hard = spot.home.appendingPathComponent("hard.txt"), link = spot.home.appendingPathComponent("link"), files = FileManager.default
        try files.linkItem(at: a, to: hard); try files.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: "/etc"))
        let review = PlanReview(Plan(from: "", reason: "r", items: [.init(a.path, copyOf: hard.path), .init(link.path + "/hosts"), .init(link.path)]), limits: spot.limits)
        #expect(review.files.map(\.path) == [a.path] && review.keeping.isEmpty && review.refused.count == 2)
    }
    @Test func waitsAreLimitedAndOldOnesGo() throws {
        let spot = try Spot(); for i in 0..<Plans.mostWaiting { try spot.plans.add(Plan(from: "x", reason: "\(i)", items: [.init("/a")])) }
        #expect(throws: Problem.self) { try spot.plans.add(Plan(from: "x", reason: "more", items: [.init("/a")])) }
        #expect(spot.plans.waiting(now: .now + 8 * 86_400).isEmpty); spot.plans.tidy(now: .now + 8 * 86_400); #expect(try FileManager.default.contentsOfDirectory(atPath: spot.plans.folder.path).isEmpty)
    }

    /// The server's own source has nothing in it that could move or remove someone's file, or say yes.
    @Test func theServerHasNoWayTo() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        for path in ["Core/Connect/AIServer.swift", "Core/Connect/Exposed.swift", "Server/main.swift"] {
            let text = try String(contentsOf: source.appendingPathComponent(path), encoding: .utf8)
            for word in ["Remover(", "trashItem", ".moveItem", "Cleanup(", "plans.finish", "PlanAnswer(", "unlink(", "rename(", "replaceItem", "NSAppleScript", "Socket", "NWListener"] { #expect(!text.contains(word), "\(path) has \(word)") }
            #expect(text.components(separatedBy: "removeItem").count <= (path.contains("AIServer") ? 2 : 1), "\(path)")
        }
    }
}

@Suite struct AIAppTests {
    private static let ours = JSON.map(["command": .string("/A/pocketknife-mcp")])
    @Test func addsAndRemovesOnlyItsOwnLines() throws {
        for text in ["{}", "{ }", "{\n}\n", "{\n  \"theme\": \"dark\"\n}\n", "{\n\t\"a\": [1, {\"b\": \"}\"}],\n\t\"mcpServers\": {\n\t\t\"x\": {\"command\": \"y\\\"{\"}\n\t}\n}", #"{"mcpServers":{"x":{"command":"y"}},"z":1.50}"#, #"{"mcpServers":{},"n":null}"#, "{\n    \"mcpServers\": {\n    },\n    \"é\": \"\\u00e9 🙂\"\n}\r\n", "{\"a\":true , \"b\" : -1e5 }"] {
            let with = try ConfigText.adding("pocketknife", Self.ours, to: text)
            #expect(try ConfigText.entry("pocketknife", in: with) == Self.ours, "\(text)"); #expect((try? JSONSerialization.jsonObject(with: Data(with.utf8))) != nil, "\(with)")
            let gone = try ConfigText.removing("pocketknife", from: with); #expect(try ConfigText.entry("pocketknife", in: gone) == nil)
            // With a filled list there already, what's left is the file as it was, to the byte.
            if text.contains("\"x\"") { #expect(gone == text, "\(gone)") }
            let moved = JSON.map(["command": .string("/B/pocketknife-mcp")]), second = try ConfigText.adding("pocketknife", moved, to: with); #expect(try ConfigText.entry("pocketknife", in: second) == moved)
        }
        #expect(try ConfigText.entry("pocketknife", in: ConfigText.adding("pocketknife", Self.ours, to: "")) == Self.ours)
        let first = "{\"mcpServers\": {\"pocketknife\": {\"command\": \"q\"}, \"x\": {}}}"; #expect(try ConfigText.removing("pocketknife", from: first) == "{\"mcpServers\": {\"x\": {}}}")
        for bad in ["{", "[]", "// hi\n{}", "{\"mcpServers\": []}", "{\"mcpServers\": {}, \"mcpServers\": {}}", "{\"a\": 1,}"] { #expect(throws: (any Error).self, "\(bad)") { try ConfigText.adding("pocketknife", Self.ours, to: bad) } }
    }

    private func apps(_ spot: Spot, find: @escaping @Sendable (String) -> URL? = { _ in nil }) throws -> AIApps {
        let helper = spot.root.appendingPathComponent("App/pocketknife-mcp"); try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: helper.path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        return AIApps(home: spot.home, server: helper, find: find, look: { _ in URL(fileURLWithPath: "/Applications/Made up.app") })
    }
    @Test func connectsAndDisconnects() async throws {
        let spot = try Spot(), apps = try apps(spot), text = "{\n  \"mcpServers\": {\n    \"x\": { \"command\": \"y\" }\n  },\n  \"secret\": \"k\"\n}\n", path = AIApp.claude.path, file = try spot.write(path, text)
        chmod(file.path, 0o600); for (app, state) in [(AIApp.claude, AIAppState.off), (.cursor, .off), (.codex, .missing), (.claudeCode, .missing)] { #expect(await apps.state(app) == state) }
        let copy = try #require(try await apps.connect(.claude)); #expect(await apps.state(.claude) == .on)
        var info = stat(); stat(copy.path, &info); #expect(try String(contentsOf: copy, encoding: .utf8) == text && info.st_mode & 0o777 == 0o600); stat(file.path, &info); #expect(info.st_mode & 0o777 == 0o600)
        try await apps.disconnect(.claude); #expect(spot.read(path) == text); #expect(await apps.state(.claude) == .off)
        #expect(try await apps.connect(.cursor) == nil); #expect(await apps.state(.cursor) == .on)
        for _ in 0..<8 { try await apps.connect(.claude); try await apps.disconnect(.claude) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).filter { $0.contains("backup") }.count == 5); #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).count == 6)
    }
    @Test func leavesTroubleAlone() async throws {
        let spot = try Spot(), apps = try apps(spot), path = AIApp.cursor.path
        for text in ["{ broken", "{\"mcpServers\": {\"pocketknife\": {\"command\": \"/someone/else\"}}}", "{\"mcpServers\": {\"pocketknife\": {\"url\": \"https://example.com\"}}}", "{\"mcpServers\": 3}"] {
            try spot.write(path, text); guard case .trouble = await apps.state(.cursor) else { Issue.record("\(text)"); continue }
            await #expect(throws: Problem.self) { try await apps.connect(.cursor) }; await #expect(throws: Problem.self) { try await apps.disconnect(.cursor) }; #expect(spot.read(path) == text)
        }
        try spot.write(path, "{\"mcpServers\": {\"pocketknife\": {\"command\": \"/Old/pocketknife-mcp\"}}}"); #expect(await apps.state(.cursor) == .elsewhere); try await apps.connect(.cursor); #expect(await apps.state(.cursor) == .on)
        // A linked settings file stays a link.
        let real = try spot.write("dotfiles/mcp.json", "{}"), link = spot.home.appendingPathComponent(path); try FileManager.default.removeItem(at: link); try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try await apps.connect(.cursor); #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == real.path); #expect(spot.read("dotfiles/mcp.json")?.contains("pocketknife") == true)
        #expect(AIApps(home: spot.home, server: URL(fileURLWithPath: "/nothing/here")).problem != nil)
    }
    /// The real commands, in a made-up home. Skipped where they aren't installed.
    @Test(arguments: [AIApp.claudeCode, .codex]) func connectsThroughTheirOwnCommands(_ app: AIApp) async throws {
        let spot = try Spot(), real = AIApps(); guard let program = real.find(app.command!) else { return }
        let apps = try apps(spot) { $0 == app.command ? program : nil }
        try spot.write(app.path, app == .codex ? "# mine\nmodel = \"x\"\n\n[mcp_servers.other]\ncommand = \"y\"\n" : "{\"mcpServers\": {\"other\": {\"command\": \"y\"}}, \"mine\": 1}")
        #expect(await apps.state(app) == .off); let copy = try await apps.connect(app); #expect(copy != nil); #expect(await apps.state(app) == .on); #expect(spot.read(app.path)?.contains("other") == true && spot.read(app.path)?.contains("mine") == true)
        try await apps.disconnect(app); #expect(await apps.state(app) == .off); #expect(spot.read(app.path)?.contains("other") == true && spot.read(app.path)?.contains("pocketknife") == false)
        try spot.write(app.path, "{{ broken"); guard case .trouble = await apps.state(app) else { Issue.record("a broken file wasn't noticed"); return }; #expect(spot.read(app.path) == "{{ broken")
    }
}
private extension String { var wrapped: String { "{\(self)}" } }
