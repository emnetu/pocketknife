import Foundation

/// One file proposed for removal. Nothing happens to it until it's been reviewed and confirmed.
public struct Proposal: Identifiable, Equatable, Sendable {
    public let file: FoundFile, reason: String
    public let sure: Bool
    /// Whether this Mac knows a way to get it back, whoever picked it. Nil when that isn't the question, as with a second copy.
    public let canGetBack: Bool?
    public init(file: FoundFile, reason: String, sure: Bool, canGetBack: Bool? = nil) { self.file = file; self.reason = reason; self.sure = sure; self.canGetBack = canGetBack }
    public var id: String { file.path }
}

public struct FreeUpPlan: Equatable, Sendable {
    public let target: Int64
    /// Enough to reach the target, biggest first.
    public let picked: [Proposal]
    /// More that could go, not picked.
    public let others: [Proposal]
    /// Who chose: a provider's name, or nil for the rules on this Mac.
    public let by: String?
    public init(target: Int64, picked: [Proposal], others: [Proposal], by: String?) { self.target = target; self.picked = picked; self.others = others; self.by = by }
    public var total: Int64 { picked.reduce(0) { $0 + $1.file.size } }
    public var reachesTarget: Bool { total >= target }
}

public enum FreeUp {
    /// Weighs a file by the rules on this Mac: 0 is keep, 1 is safe to lose. Nil means don't offer it.
    static func judge(_ file: IndexedFile, now: Date = .now) -> (score: Double, reason: String)? {
        let idle = now.timeIntervalSince(max(file.lastUsed, file.added)) / 86_400
        let kinds = FileQuery.kinds(of: file.path), inDownloads = file.path.contains("/Downloads/")
        let since = idle > 730 ? "\(Int(idle / 365)) years" : idle > 365 ? "a year" : "\(max(1, Int(idle / 30))) months"
        if kinds.contains(.installer), idle > 14, isDownloaded(file.path) { return (0.95, "An installer you can download again.") }
        if kinds.contains(.installer), idle > 60 { return (0.55, "A disk image or installer not opened in \(since).") }
        if kinds.contains(.archive), idle > 14, Unpacked.isBeside(file.path) { return (0.9, "Everything in it is already unpacked beside it.") }
        // Old isn't the same as unwanted. Only what can be got back is ever picked for someone, so these are offered and left alone.
        if kinds.contains(.archive), inDownloads, idle > 60 { return (0.55, "A download not opened in \(since).") }
        if kinds.contains(.screenshot), idle > 180 { return (0.55, "A screenshot from over \(since) ago.") }
        if inDownloads, idle > 90 { return (0.5, "A download not opened in \(since).") }
        if kinds.contains(.video), idle > 365 { return (0.45, "A video not opened in \(since).") }
        if idle > 730 { return (0.35, "Not opened in \(since).") }
        return nil
    }

    /// From here up, a file can be downloaded or unpacked again.
    static let recoverable = 0.6

    /// Whether this Mac knows a way to get a file back.
    public static func canGetBack(_ file: IndexedFile) -> Bool { (judge(file)?.score ?? 0) >= recoverable }

    static let origin = "com.apple.metadata:kMDItemWhereFroms"
    /// Whether macOS noted the web address it was downloaded from, so there's somewhere to get it again.
    /// Being in Downloads proves nothing: a backup someone made can be saved or AirDropped there, and AirDrop and Mail leave a note without a web address.
    static func isDownloaded(_ path: String) -> Bool {
        let size = getxattr(path, origin, nil, 0, 0, 0); guard size > 0 else { return false }
        var data = Data(count: size); guard data.withUnsafeMutableBytes({ getxattr(path, origin, $0.baseAddress, size, 0, 0) }) == size else { return false }
        guard let first = (try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String])?.first, let url = URL(string: first) else { return false }
        return ["http", "https"].contains(url.scheme?.lowercased()) && url.host()?.isEmpty == false
    }

    /// The files worth considering, best candidates first.
    public static func candidates(_ files: [IndexedFile], limits: Limits = .standard, now: Date = .now) -> [(file: FoundFile, score: Double, reason: String)] {
        files.compactMap { file in
            guard let judged = judge(file, now: now), let found = file.fresh(limits), found.size > 0 else { return nil }
            return (found, judged.score, judged.reason)
        }
        // Size counts, but a sure thing beats a big maybe.
        .sorted { $0.score * log2(Double($0.file.size) + 2) > $1.score * log2(Double($1.file.size) + 2) }
    }

    static func plan(_ proposals: [Proposal], target: Int64, by: String?) -> FreeUpPlan {
        var total: Int64 = 0, picked: [Proposal] = [], others: [Proposal] = []
        for proposal in proposals.sorted(by: { ($0.sure ? 1 : 0, $0.file.size) > ($1.sure ? 1 : 0, $1.file.size) }) {
            if total < target, proposal.sure { picked.append(proposal); total += proposal.file.size } else { others.append(proposal) }
        }
        return FreeUpPlan(target: target, picked: picked.sorted { $0.file.size > $1.file.size }, others: others.sorted { $0.file.size > $1.file.size }, by: by)
    }

    /// With no provider, or when one can't answer.
    public static func localPlan(_ candidates: [(file: FoundFile, score: Double, reason: String)], target: Int64) -> FreeUpPlan {
        plan(candidates.map { Proposal(file: $0.file, reason: $0.reason, sure: $0.score >= recoverable, canGetBack: $0.score >= recoverable) }, target: target, by: nil)
    }

    public static func plan(_ candidates: [(file: FoundFile, score: Double, reason: String)], target: Int64, provider: AIProvider) async throws -> FreeUpPlan {
        let sent = Array(candidates.prefix(200).map(\.file)), back = Set(candidates.filter { $0.score >= recoverable }.map(\.file.path))
        guard !sent.isEmpty else { return localPlan([], target: target) }
        return try check(await provider.reply(to: prompt(sent, target: target)), files: sent, target: target, by: provider.name, back: back)
    }

    static func prompt(_ files: [FoundFile], target: Int64, now: Date = .now) throws -> AIPrompt {
        struct Item: Encodable { let id: Int, name: String, folder: String, megabytes: Double, daysSinceOpened: Int, daysSinceChanged: Int }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let items = files.enumerated().map { i, file in
            Item(id: i, name: file.url.lastPathComponent, folder: (file.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath, megabytes: (Double(file.size) / 100_000).rounded() / 10,
                 daysSinceOpened: Int(now.timeIntervalSince(file.opened) / 86_400), daysSinceChanged: Int(now.timeIntervalSince(file.modified) / 86_400))
        }
        return AIPrompt(instructions: """
            Someone wants to free up about \(target / 1_000_000) MB on their Mac. From the list, choose files they are least likely to miss. They review everything before it moves to the Trash.
            Choose things that can be downloaded or made again first: installers, archives already unpacked, exports, old downloads. Prefer a few big files over many small ones.
            Never choose anything that looks irreplaceable or legal: original photos and home videos, tax, contracts, IDs, project sources, backups with a person's name.
            Put files you chose with confidence in "remove", and ones worth a look but doubtful in "unsure". Use only ids from the list, each at most once. reason is one short plain sentence for that file, without its name.
            """, data: String(decoding: try encoder.encode(["files": items]), as: UTF8.self), schema: """
            {"type":"object","additionalProperties":false,"required":["remove","unsure"],"properties":{"remove":\(list),"unsure":\(list)}}
            """)
    }
    private static let list = #"{"type":"array","items":{"type":"object","additionalProperties":false,"required":["id","reason"],"properties":{"id":{"type":"integer"},"reason":{"type":"string"}}}}"#

    static func check(_ data: Data, files: [FoundFile], target: Int64, by: String, back: Set<String> = []) throws -> FreeUpPlan {
        struct Pick: Decodable { let id: Int, reason: String }
        struct Reply: Decodable { let remove: [Pick], unsure: [Pick] }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw AIFailure.unreadable }
        let ids = (reply.remove + reply.unsure).map(\.id)
        guard ids.allSatisfy(files.indices.contains), Set(ids).count == ids.count else { throw AIFailure.unreadable }
        // The provider only sees names and dates, so whether a file can be got back is always this Mac's own answer.
        func proposal(_ pick: Pick, sure: Bool) -> Proposal { Proposal(file: files[pick.id], reason: pick.reason.tidy(120), sure: sure, canGetBack: back.contains(files[pick.id].path)) }
        return plan(reply.remove.map { proposal($0, sure: true) } + reply.unsure.map { proposal($0, sure: false) }, target: target, by: by)
    }
}
