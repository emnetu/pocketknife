import Foundation

/// One thing this Mac's own checks found, as a provider would see it.
public struct MacThing: Equatable, Sendable {
    public enum Kind: String, Sendable, CaseIterable, Encodable {
        case file, project, program, startup
        /// Where someone goes to do something about it.
        public var tool: String { switch self { case .file: "free-up-space"; case .project: "archive-projects"; case .program: "slow-mac"; case .startup: "startup-items" } }
        /// How many of them are sent at most, the first ones given.
        var most: Int { switch self { case .file: 80; case .project, .program, .startup: 30 } }
    }
    public let kind: Kind, name: String, folder: String?, bytes: Int64, days: Int?, note: String?
    public init(kind: Kind, name: String, folder: String? = nil, bytes: Int64 = 0, days: Int? = nil, note: String? = nil) { self.kind = kind; self.name = name; self.folder = folder; self.bytes = bytes; self.days = days; self.note = note }

    public init(_ file: FoundFile, note: String, now: Date = .now) {
        self.init(kind: .file, name: file.url.lastPathComponent, folder: (file.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath, bytes: file.size, days: max(0, Int(now.timeIntervalSince(max(file.opened, file.modified)) / 86_400)), note: note)
    }
    public init(_ project: OldProject, now: Date = .now) {
        self.init(kind: .project, name: project.name, folder: (project.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath, bytes: project.size, days: max(0, Int(now.timeIntervalSince(project.weight.worked) / 86_400)), note: project.hold ?? project.caution)
    }
    /// Its command line stays here. Nil for anything in use, because nothing about that is in question.
    public init?(_ one: Running) {
        guard one.group != .inUse else { return nil }
        self.init(kind: .program, name: Secrets.hide(one.name), folder: one.project.map { Secrets.hide($0) }, bytes: one.memory, note: one.group == .leftover ? "left over: \(one.reason)" : one.group == .idle ? "open and quiet" : "running on purpose")
    }
    public init(_ use: StartupUse) { self.init(kind: .startup, name: use.name, bytes: use.memory ?? 0, note: use.advice.map { "may not be needed: \($0)" } ?? use.note) }
}

/// Lets a connected provider say what's most worth doing. It answers with numbers from the list, so it can't name a file, a size or a tool of its own,
/// and what comes back only ever opens a page where the person decides.
public struct MacAdvice: Equatable, Sendable {
    public struct Suggestion: Equatable, Sendable, Identifiable {
        public let title: String, why: String, things: [MacThing]
        public var kind: MacThing.Kind { things[0].kind }
        /// Added up here, never by the provider.
        public var bytes: Int64 { things.reduce(0) { $0 + $1.bytes } }
        public var id: String { title }
        public init(title: String, why: String, things: [MacThing]) { self.title = title; self.why = why; self.things = things }
    }
    public let by: String, suggestions: [Suggestion]
    public init(by: String, suggestions: [Suggestion]) { self.by = by; self.suggestions = suggestions }
    static let most = 5

    static func sent(_ things: [MacThing]) -> [MacThing] { MacThing.Kind.allCases.flatMap { kind in things.filter { $0.kind == kind }.prefix(kind.most) } }

    static func prompt(_ things: [MacThing], free: Int64, total: Int64, memoryIsLow: Bool) throws -> AIPrompt {
        struct Item: Encodable { let id: Int, kind: MacThing.Kind, name: String, folder: String?, megabytes: Int?, daysUntouched: Int?, note: String? }
        struct All: Encodable { let diskGigabytes: Int, freeGigabytes: Int, memoryIsLow: Bool, things: [Item] }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let items = things.enumerated().map { i, t in Item(id: i, kind: t.kind, name: t.name, folder: t.folder, megabytes: t.kind == .startup && t.bytes == 0 ? nil : Int(t.bytes / 1_000_000), daysUntouched: t.days, note: t.note) }
        return AIPrompt(instructions: """
            Someone wants to know what on their Mac is most worth tidying. Below is what the app found: old files, projects nobody has worked on for a while, programs that are running, and programs that start at login.
            Give up to \(most) suggestions, the most worthwhile first. Fewer good ones are better than filling the list, and none at all is a fine answer.
            Each suggestion is about things of one kind that belong together. List their ids in things. Use only ids from the list, each at most once.
            title is a short plain sentence of 50 characters at most that says what to do, such as "Archive three websites from 2024". why is one short plain sentence for someone who isn't technical.
            Don't give sizes, because the app adds them up itself. Don't promise a faster Mac. Don't tell them to delete anything that looks irreplaceable, such as photos, contracts, tax papers or backups. They go through everything themselves before anything happens.
            """, data: String(decoding: try encoder.encode(All(diskGigabytes: Int(total / 1_000_000_000), freeGigabytes: Int(free / 1_000_000_000), memoryIsLow: memoryIsLow, things: items)), as: UTF8.self), schema: """
            {"type":"object","additionalProperties":false,"required":["suggestions"],"properties":{"suggestions":{"type":"array","items":{"type":"object","additionalProperties":false,"required":["title","why","things"],"properties":{"title":{"type":"string"},"why":{"type":"string"},"things":{"type":"array","items":{"type":"integer"}}}}}}}
            """)
    }

    public static func ask(about things: [MacThing], free: Int64, total: Int64, memoryIsLow: Bool, provider: AIProvider) async throws -> MacAdvice {
        let sent = sent(things); guard !sent.isEmpty else { return .init(by: provider.name, suggestions: []) }
        return try check(await provider.reply(to: prompt(sent, free: free, total: total, memoryIsLow: memoryIsLow)), sent: sent, by: provider.name)
    }

    static func check(_ data: Data, sent: [MacThing], by: String) throws -> MacAdvice {
        struct One: Decodable { let title: String, why: String, things: [Int] }
        struct Reply: Decodable { let suggestions: [One] }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw AIFailure.unreadable }
        var used: Set<Int> = [], titles: Set<String> = [], kept: [Suggestion] = []
        for one in reply.suggestions where kept.count < most {
            // What wasn't on the list doesn't exist. A mix of kinds keeps the first, since each opens one page.
            let ids = one.things.filter { sent.indices.contains($0) && !used.contains($0) }, title = one.title.tidy(70)
            guard let kind = ids.first.map({ sent[$0].kind }), !title.isEmpty, !titles.contains(title) else { continue }
            var mine: [MacThing] = []; for id in ids where sent[id].kind == kind && used.insert(id).inserted { mine.append(sent[id]) }
            titles.insert(title); kept.append(.init(title: title, why: one.why.tidy(160), things: mine))
        }
        return .init(by: by, suggestions: kept)
    }
}
