import Foundation

/// Something a rule wasn't sure about. It's asked once, and the file waits where it is.
public struct RuleQuestion: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID, rule: UUID, url: URL
    /// Likeliest first.
    public let guesses: [URL]
    public let reason: String, date: Date
    let mark: String
    /// The provider that wasn't sure, saved when it was asked. Nil when this Mac worked it out.
    public var by: String?
    public var name: String { url.lastPathComponent }
}

/// What has to outlast a restart: the rules, what was already there, what each rule has already seen, and open questions. One small file on this Mac.
struct RuleBook: Codable, Equatable, Sendable {
    struct Touch: Codable, Equatable, Sendable { var rules: Set<UUID> = [], isLeft = false, date = Date.now }
    var rules: [Rule] = []
    /// For each watched folder, the names in it at the last look, each with its mark. Anything else is new.
    var seen: [String: [String: String]] = [:]
    /// By mark. A rule never acts on the same thing twice, and nothing acts on what the person put back.
    var touched: [String: Touch] = [:]
    var questions: [RuleQuestion] = []
    /// What a rule couldn't do before it paused itself. It tries these again when it's turned back on.
    var stuck: [UUID: [String]] = [:]

    static func read(_ file: URL) throws -> RuleBook {
        guard MoveLog.exists(file) else { return RuleBook() }
        return try JSONDecoder().decode(RuleBook.self, from: Data(contentsOf: file))
    }
    func write(_ file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
        chmod(file.path, 0o600)
    }
    mutating func tidy(now: Date) {
        touched = touched.filter { now.timeIntervalSince($0.value.date) < 120 * 86_400 }
        if touched.count > 5_000 { touched = Dictionary(uniqueKeysWithValues: touched.sorted { $0.value.date > $1.value.date }.prefix(5_000).map { ($0.key, $0.value) }) }
    }
}
