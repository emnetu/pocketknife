import Foundation

/// Files another AI app thinks could go. It's only ever a list: nothing in it says yes, and nothing that reads it takes one from it.
public struct Plan: Codable, Identifiable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Hashable, Sendable {
        public let path: String
        /// An identical file that would stay.
        public var copyOf: String?
        public init(_ path: String, copyOf: String? = nil) { self.path = path; self.copyOf = copyOf }
    }
    public let id: UUID, date: Date
    /// What the AI app calls itself, and why it thinks so. Both are its own words, so they're shown as that.
    public let from: String, reason: String
    public let items: [Item]
    public init(id: UUID = UUID(), date: Date = .now, from: String, reason: String, items: [Item]) { self.id = id; self.date = date; self.from = Self.plain(from, most: 40); self.reason = Self.plain(reason, most: 200); self.items = items }

    static let known = ["claude-code": "Claude Code", "claude-ai": "Claude", "codex-mcp-client": "Codex", "cursor-vscode": "Cursor", "cursor": "Cursor"]
    /// Who it says it's from. A name nobody here knows is shown as a claim, so nothing can pass for this app or macOS.
    public var sender: String { Self.known.values.contains(from) ? from : from.isEmpty || from == "An AI app" ? "An AI app" : "An app called “\(from)”" }

    /// One line, with nothing in it that could turn text around or hide some of it.
    static func plain(_ text: String, most: Int) -> String {
        let shown = text.unicodeScalars.map { c -> Character in
            switch c.properties.generalCategory { case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: " "; default: Character(c) }
        }
        let line = String(shown).split(separator: " ").joined(separator: " ")
        return line.count > most ? line.prefix(most - 1) + "…" : line
    }
}

/// What came of a plan. The app writes it for the AI app to read, and never reads it back.
public struct PlanAnswer: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case moved, declined, restored }
    public let kind: Kind, moved: Int, left: Int, date: Date
    public init(_ kind: Kind, moved: Int = 0, left: Int = 0, date: Date = .now) { self.kind = kind; self.moved = moved; self.left = left; self.date = date }
}

/// Where plans wait: a folder the server puts them in and the app reads. The way back holds answers only.
///
/// There is no "approved" anywhere on disk. A yes is a press in the app's own window, it exists only in the app's memory,
/// and it covers the files that window showed, each looked at afresh. So nothing written here can stand in for one.
public struct Plans: Sendable {
    public static let mostFiles = 500, mostWaiting = 10, days = 7.0
    public let folder: URL
    public init(folder: URL = Plans.place) { self.folder = folder }
    /// Checks get one in their own made-up folder.
    public static var place: URL { (Finders.fixture?.appending(path: "Library") ?? URL.applicationSupportDirectory.appending(path: "Pocketknife")).appending(path: "Plans", directoryHint: .isDirectory) }
    private var answers: URL { folder.appending(path: "Answers", directoryHint: .isDirectory) }
    private func file(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".json") }
    private func answer(_ id: UUID) -> URL { answers.appending(path: id.uuidString + ".json") }

    public func add(_ plan: Plan) throws {
        guard waiting().count < Self.mostWaiting else { throw Problem("\(Self.mostWaiting) suggestions are already waiting in Pocketknife. The person has to look at those first.") }
        try write(plan, to: file(plan.id))
    }
    private func write(_ value: some Encodable, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
        chmod(file.path, 0o600)
    }

    /// Everything still waiting, oldest first. What can't be read, is too big or is too old isn't a plan.
    public func waiting(now: Date = .now) -> [Plan] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { name in name.hasSuffix(".json") ? UUID(uuidString: String(name.dropLast(5))) : nil }.compactMap(read)
            .filter { now.timeIntervalSince($0.date) < Self.days * 86_400 && $0.date <= now + 60 }.sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
    }
    private func read(_ id: UUID) -> Plan? {
        guard let data = Self.small(file(id)), let raw = try? JSONDecoder().decode(Plan.self, from: data), raw.id == id, !raw.items.isEmpty, raw.items.count <= Self.mostFiles else { return nil }
        // Cleaned again here, because this file could have been written by anything.
        return Plan(id: raw.id, date: raw.date, from: raw.from, reason: raw.reason, items: raw.items)
    }
    private static func small(_ file: URL) -> Data? {
        let handle = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC); guard handle >= 0 else { return nil }
        defer { close(handle) }
        var info = stat()
        guard fstat(handle, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size < 2_000_000 else { return nil }
        return try? FileHandle(fileDescriptor: handle, closeOnDealloc: false).readToEnd()
    }

    /// The app is done with it. Takes the plan away and leaves the answer.
    public func finish(_ id: UUID, _ outcome: PlanAnswer) { try? write(outcome, to: answer(id)); unlink(file(id).path) }
    public func answer(to id: UUID) -> PlanAnswer? { Self.small(answer(id)).flatMap { try? JSONDecoder().decode(PlanAnswer.self, from: $0) } }
    public func isWaiting(_ id: UUID) -> Bool { waiting().contains { $0.id == id } }
    /// Old plans and answers go.
    public func tidy(now: Date = .now) {
        for place in [folder, answers] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? [] where name.hasSuffix(".json") && UUID(uuidString: String(name.dropLast(5))) != nil {
                let path = place.appending(path: name).path; var info = stat()
                if lstat(path, &info) == 0, now.timeIntervalSince1970 - Double(info.st_mtimespec.tv_sec) > Self.days * 86_400 { unlink(path) }
            }
        }
    }
}

/// Hears when a plan arrives. The folder is made first, because one that isn't there can't be watched.
public final class PlanWatch: Sendable {
    private let watch: FolderWatch
    public init(_ plans: Plans, _ changed: @escaping @Sendable () -> Void) {
        try? FileManager.default.createDirectory(at: plans.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        watch = FolderWatch(changed); watch.watch([plans.folder])
    }
    deinit { watch.stop() }
}

/// A plan as the app shows it: each file looked at by the app itself. What the AI app claimed about one counts for nothing until it's checked.
public struct PlanReview: Sendable, Equatable {
    public let plan: Plan
    public let files: [FoundFile]
    /// For files with an identical one that stays, compared byte for byte just now.
    public let keeping: [String: String]
    public let refused: [Refusal]
    public struct Refusal: Sendable, Equatable { public let path: String, why: String }

    public init(_ plan: Plan, limits: Limits = .standard) {
        var files: [FoundFile] = [], refused: [Refusal] = [], real: [String: String] = [:], claims: [String: String] = [:]
        for item in plan.items {
            guard let path = Self.real(item.path) else { refused.append(.init(path: item.path, why: "It can’t be found.")); continue }
            guard real[path] == nil else { continue }
            if let why = limits.refusal(path) { refused.append(.init(path: path, why: why)); continue }
            guard let file = Self.look(path) else { refused.append(.init(path: path, why: "It’s in iCloud and not on this Mac.")); continue }
            real[path] = item.path; files.append(file)
            if let copy = item.copyOf.flatMap(Self.real) { claims[path] = copy }
        }
        let going = Set(files.map(\.path))
        // Two files that each call the other the copy would both go, so a copy counts only if it isn't on the list too.
        keeping = claims.filter { path, kept in
            var one = stat(), other = stat()
            return !going.contains(kept) && lstat(path, &one) == 0 && lstat(kept, &other) == 0 && other.st_mode & S_IFMT == S_IFREG && !(one.st_ino == other.st_ino && one.st_dev == other.st_dev) && one.st_size == other.st_size && Bytes.same(path, kept)
        }
        self.plan = plan; self.files = files; self.refused = refused
    }
    public var onlyCopies: Set<String> { Set(files.map(\.path)).subtracting(keeping.keys) }

    /// Where it really is, so a link in the middle can't show one place and mean another.
    private static func real(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.contains("\0") else { return nil }
        let url = URL(fileURLWithPath: path)
        guard let folder = realpath(url.deletingLastPathComponent().path, nil) else { return nil }
        defer { free(folder) }
        return (String(cString: folder) as NSString).appendingPathComponent(url.lastPathComponent)
    }
    private static func look(_ path: String) -> FoundFile? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_flags & 0x4000_0000 == 0 else { return nil }
        return FoundFile(path: path, size: info.st_size, disk: Int64(info.st_blocks) * 512, modified: Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)),
                         opened: Date(timeIntervalSince1970: Double(info.st_atimespec.tv_sec)), hardLinks: Int(info.st_nlink), inCloud: false, frees: Disk.storage(path)?.frees)
    }
}
