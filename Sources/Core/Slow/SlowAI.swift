import Foundation

/// Lets a connected provider explain the list and sort what this Mac couldn't. It answers with ids, and can only make the choice more careful,
/// except where the rules on this Mac found nothing against calling something a leftover.
public enum SlowAI {
    public static let limit = 60
    public struct Sorted: Equatable, Sendable { public var list: [Running], by: String }

    /// What's sent. Nothing in use is, because nothing about it is in question.
    static func asked(_ list: [Running]) -> [Running] { Array(list.filter { $0.group != .inUse }.prefix(limit)) }

    static func prompt(_ list: [Running]) throws -> AIPrompt {
        struct Item: Encodable { let id: Int, name: String, command: String, app: String?, project: String?, startedBy: String, ports: [UInt16], minutesIdle: Int?, daysRunning: Double, megabytes: Int, now: String, canBeLeftover: Bool }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let items = list.enumerated().map { i, r in
            Item(id: i, name: r.name, command: r.isApp ? "" : r.command, app: r.app?.deletingPathExtension().lastPathComponent, project: r.project.map { Secrets.hide($0) },
                 startedBy: r.root.job.map { Secrets.hide($0) } ?? (r.members.contains(where: \.byAgent) ? "an AI agent" : r.isApp ? "the person" : r.root.parent == 1 ? "a program that has quit" : "a program that is still open"),
                 ports: r.ports, minutesIdle: r.idle.map { Int($0 / 60) }, daysRunning: (max(0, -r.root.key.started.timeIntervalSinceNow) / 8640).rounded() / 10, megabytes: Int(r.memory / 1_000_000), now: word(r.group), canBeLeftover: r.group == .leftover || r.mayGo)
        }
        return AIPrompt(instructions: """
            A Mac is slowing down. Below are programs running on it, with what the app worked out about each. For every id, say which group it belongs in and why.
            "leftover": nobody needs it any more, such as a development server for a closed project, a helper of an app that quit, or something a finished AI agent left behind. Only for items where canBeLeftover is true.
            "idle": an app or agent that is open and could be closed, if the person wants to.
            "on purpose": it waits, serves, syncs, runs on a schedule, or keeps something going, such as a webhook listener, a database or a tunnel.
            "not sure": whenever you can't tell. That is a good answer. Quitting something that was needed is far worse than leaving it.
            reason is one short plain sentence for someone who isn't a programmer: what the program is, and why it is or isn't safe to quit. Don't promise how much memory comes back.
            Give every id exactly once, and no others.
            """, data: String(decoding: try encoder.encode(["programs": items]), as: UTF8.self), schema: """
            {"type":"object","additionalProperties":false,"required":["programs"],"properties":{"programs":{"type":"array","items":{"type":"object","additionalProperties":false,"required":["id","group","reason"],"properties":{"id":{"type":"integer"},"group":{"type":"string","enum":["leftover","idle","on purpose","not sure"]},"reason":{"type":"string"}}}}}}
            """)
    }
    private static func word(_ g: Running.Group) -> String { switch g { case .leftover: "leftover"; case .idle: "idle"; default: "on purpose" } }

    public static func sort(_ list: [Running], provider: AIProvider) async throws -> Sorted {
        let sent = asked(list); guard !sent.isEmpty else { return Sorted(list: list, by: provider.name) }
        return Sorted(list: try check(await provider.reply(to: prompt(sent)), list: list), by: provider.name)
    }

    static func check(_ data: Data, list: [Running]) throws -> [Running] {
        struct Pick: Decodable { let id: Int, group: String, reason: String }
        struct Reply: Decodable { let programs: [Pick] }
        let sent = asked(list)
        guard let picks = try? JSONDecoder().decode(Reply.self, from: data).programs, picks.allSatisfy({ sent.indices.contains($0.id) && ["leftover", "idle", "on purpose", "not sure"].contains($0.group) }), Set(picks.map(\.id)).count == picks.count else { throw AIFailure.unreadable }
        let said = Dictionary(uniqueKeysWithValues: picks.map { (sent[$0.id].id, $0) })
        return list.map { one in
            guard sent.contains(where: { $0.id == one.id }) else {
                // Beyond what was sent, nobody but this Mac has had a look.
                return one
            }
            var r = one
            // Not mentioned is the same as not sure.
            guard let pick = said[r.id], pick.group != "not sure" else {
                if r.group == .leftover { r.group = .onPurpose; r.reason = said[r.id].map { tidy($0.reason) } ?? "Not sure what this is for, so it stays." }
                return r
            }
            switch (pick.group, r.group) {
            case ("leftover", .leftover): r.reason = tidy(pick.reason)
            case ("leftover", _): if r.mayGo { r.group = .leftover; r.reason = tidy(pick.reason) }
            case ("idle", .leftover) where !r.isApp: r.group = .onPurpose; r.reason = tidy(pick.reason)
            case ("on purpose", .idle), ("on purpose", .leftover): r.group = .onPurpose; r.reason = tidy(pick.reason)
            case ("on purpose", .onPurpose), ("idle", .idle): r.reason = tidy(pick.reason)
            default: break
            }
            return r
        }.sorted { ($0.group.rawValue, -$0.memory, $0.id) < ($1.group.rawValue, -$1.memory, $1.id) }
    }
    private static func tidy(_ text: String) -> String { text.tidy(140) }
}
