import Foundation
import Registry

/// Asks a provider for one clear structure. It gets names, places, sizes, dates and kinds, never what's in a file, and answers with numbers.
public enum FolderPlanner {
    static let most = 260

    /// What a file is, in a word or two.
    static func word(_ url: URL) -> String {
        switch FileKind(fileExtension: url.pathExtension) { case .image: "picture"; case .video: "video"; case .audio: "sound file"; case .pdf: "PDF"; case .document: "document"; case .office: "slide deck or sheet"; case .archive: "archive"; default: url.pathExtension.isEmpty ? "file" : "\(url.pathExtension.lowercased()) file" }
    }

    /// What's sent: every folder and project first, then loose files, newest first. Files in named folders are only counted.
    static func sent(_ map: FolderMap) -> [Int] {
        func depth(_ id: Int) -> Int { var n = 0, at = map[id].parent; while let i = at { n += 1; at = map[i].parent }; return n }
        let folders = map.items.filter { $0.isFolder && $0.id != 0 }.map { ($0.id, depth($0.id)) }.sorted { ($0.1, $0.0) < ($1.1, $1.0) }.map(\.0)
        let files = map.items.filter { item in item.kind == .file && item.parent.map { map[$0].isLoose || PlanCheck.isGeneric(map[$0].name) && $0 != 0 } == true }.sorted { $0.weight.worked > $1.weight.worked }.map(\.id)
        let some = Array(folders.prefix(max(most - 80, most - files.count)))
        return (some + files.prefix(most - some.count)).sorted()
    }

    static func prompt(_ map: FolderMap, wishes: [String], earlier: FolderPlan?, now: Date = .now) throws -> AIPrompt {
        struct Item: Encodable { let id: Int, `in`: Int, name: String, kind: String, files: Int?, megabytes: Double, changed: String?, holds: String?, stays: Bool? }
        struct Was: Encodable { let id: Int, into: Int?, name: String?, merge: Bool }
        struct New: Encodable { let id: Int, name: String, `in`: Int }
        struct Sent: Encodable { let start: String, items: [Item]; let earlierFolders: [New]?, earlierChanges: [Was]? }
        let ids = sent(map), known = Set(ids), encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let items = ids.compactMap { id -> Item? in
            let item = map[id], w = item.weight
            // Something whose folder didn't fit in the list can't be placed.
            guard let parent = item.parent, parent == 0 || known.contains(parent) else { return nil }
            let kind = switch item.kind { case .folder: "folder"; case .project(let k): "project, " + k.title; case .file: word(item.url) }
            return Item(id: id, in: parent, name: item.name, kind: kind, files: item.isFolder ? w.files : nil, megabytes: (Double(w.disk) / 100_000).rounded() / 10,
                        changed: w.worked == .distantPast ? nil : w.worked.formatted(.iso8601.year().month()), holds: item.isFolder && !w.kinds().isEmpty ? w.kinds() : nil, stays: item.stays != nil ? true : nil)
        }
        let data = Sent(start: map.isHome ? "Home" : map.root.lastPathComponent, items: items, earlierFolders: earlier?.folders.map { .init(id: $0.id, name: $0.name, in: $0.parent) }, earlierChanges: earlier?.changes.map { .init(id: $0.id, into: $0.into, name: $0.name, merge: $0.merges) })
        return AIPrompt(instructions: """
            Someone's folders have grown messy over the years. Propose one clean structure that they would recognize as their own, and that is easy to search. They review everything before anything moves.
            Each item has an id, and "in" is the id of the folder it's in. 0 is the folder they started from. New folders you make get ids -1, -2 and so on.
            How to do it:
            - Keep it shallow: a few clear top-level folders. Merge folders that hold the same kind of thing. Three folders for code become one "Projects".
            - Keep names that already mean something, such as "UW Capstone Project". Rename a plain folder only to line it up with others or when merging. Never use names like "Misc", "Other" or "Files".
            - Projects move whole. Never put anything in a project, and never rename a project or a file.
            - Items with "stays" can't move or be renamed, but folders among them can still take things in. Desktop, Documents, Downloads, Pictures, Movies and Music are the Mac's own.
            - Fewer changes are better. Leave alone whatever is already in a sensible place. At most 80 changes.
            How to answer:
            - "folders": only the new folders you need, each with its name and the id of the folder it goes in.
            - "changes": one for each item that changes. "into" is the folder it goes into, or null to leave it where it is. "name" is a new name, or null. "merge" is true when everything in this folder should go into "into" and this folder should disappear.
            - "reason": one short plain sentence to the person, about why. No ids in it.
            Use only ids from the list, or new ones you made.
            \(wishes.isEmpty ? "" : "They looked at an earlier plan and asked for this. Follow it:\n" + wishes.map { "- " + $0.tidy(300) }.joined(separator: "\n"))
            """, data: String(decoding: try encoder.encode(data), as: UTF8.self), schema: """
            {"type":"object","additionalProperties":false,"required":["folders","changes"],"properties":{\
            "folders":{"type":"array","items":{"type":"object","additionalProperties":false,"required":["id","name","in"],"properties":{"id":{"type":"integer"},"name":{"type":"string"},"in":{"type":"integer"}}}},\
            "changes":{"type":"array","items":{"type":"object","additionalProperties":false,"required":["id","into","name","merge","reason"],"properties":{"id":{"type":"integer"},"into":{"type":["integer","null"]},"name":{"type":["string","null"]},"merge":{"type":"boolean"},"reason":{"type":"string"}}}}}}
            """)
    }

    public static func plan(_ map: FolderMap, wishes: [String] = [], earlier: FolderPlan? = nil, provider: AIProvider) async throws -> FolderPlan {
        try check(await provider.reply(to: prompt(map, wishes: wishes, earlier: earlier)), map, wishes: wishes, by: provider.name)
    }

    static func check(_ data: Data, _ map: FolderMap, wishes: [String] = [], by: String) throws -> FolderPlan {
        struct New: Decodable { let id: Int, name: String, `in`: Int }
        struct Change: Decodable { let id: Int, into: Int?, name: String?, merge: Bool?, reason: String }
        struct Reply: Decodable { let folders: [New], changes: [Change] }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw AIFailure.unreadable }
        let raw = FolderPlan(folders: reply.folders.map { .init(id: $0.id, name: $0.name.trimmingCharacters(in: .whitespacesAndNewlines), parent: $0.in) },
                             changes: reply.changes.map { .init(id: $0.id, into: $0.into, name: $0.name.flatMap { $0.isEmpty ? nil : $0.trimmingCharacters(in: .whitespacesAndNewlines) }, merges: $0.merge ?? false, reason: $0.reason.tidy(140)) }, by: by)
        return PlanCheck.checked(raw, on: map, sent: Set(sent(map)).union([0]), pinned: PlanCheck.pinned(by: wishes, on: map))
    }

    // MARK: Questions

    /// What the app itself knows about one item, in a sentence or two. This is also the answer when no provider is connected.
    public static func facts(_ id: Int, _ map: FolderMap, now: Date = .now) -> String {
        guard map.holds(id) else { return "A new folder. Nothing is in it yet." }
        let item = map[id], w = item.weight, size = w.disk.formatted(.byteCount(style: .file)).replacingOccurrences(of: "kB", with: "KB")
        let when = w.worked == .distantPast ? "" : " Last changed in \(w.worked.formatted(.dateTime.month(.wide).year()))."
        switch item.kind {
        case .file: return "A \(word(item.url)), \(size).\(when)"
        case .project(let kind): return "\(kind.title) with \(w.files.formatted()) files, \(size).\(when)" + (w.madeAgain > w.disk / 3 ? " \(w.madeAgain.formatted(.byteCount(style: .file))) of it a build can make again." : "")
        case .folder:
            if w.files == 0 { return "An empty folder." }
            let names = item.children.sorted { map[$0].weight.disk > map[$1].weight.disk }.prefix(3).map { map[$0].name }
            return "\(w.files.formatted()) files, \(size)\(w.kinds(3).isEmpty ? "" : ": mostly " + w.kinds(3))." + (names.isEmpty ? "" : " The biggest things in it are \(names.formatted(.list(type: .and))).") + when
        }
    }

    static func question(_ text: String, about id: Int, _ map: FolderMap, _ plan: FolderPlan, _ settled: Settled) throws -> AIPrompt {
        struct Inside: Encodable { let name: String, kind: String, files: Int?, changed: String? }
        struct About: Encodable { let name: String, now: String, after: String, facts: String, holds: String, inside: [Inside], reason: String?, stays: String?, beside: [String] }
        let change = settled.nodes[id]?.change.flatMap { c in plan.changes.first { $0.id == c } }, item = map.holds(id) ? map[id] : nil, node = settled.nodes[id]
        // A project's own files are never listed in the map, so their names are left out here too.
        let inside = (item?.children ?? node?.children.filter { $0 > 0 } ?? []).prefix(40).map { map[$0] }.map { Inside(name: $0.name, kind: $0.kind == .file ? "file" : $0.isProject ? "project" : "folder", files: $0.isFolder ? $0.weight.files : nil, changed: $0.weight.worked == .distantPast ? nil : $0.weight.worked.formatted(.iso8601.year().month())) }
        let about = About(name: node?.name ?? item?.name ?? "", now: item.map { map.path($0.id) } ?? "It’s new", after: settled.gone.contains(id) ? "Emptied into another folder" : settled.path(id), facts: facts(id, map), holds: item?.weight.kinds(8) ?? "", inside: Array(inside), reason: change?.reason, stays: item?.stays,
                          beside: (node?.parent.flatMap { settled.nodes[$0]?.children } ?? []).prefix(25).compactMap { settled.nodes[$0]?.name })
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return AIPrompt(instructions: """
            Someone is looking at a plan for tidying their folders and has a question about one item in it. Answer in one or two short plain sentences.
            Use only what's in the data. You can't see inside files, so if the data doesn't say, say that. Don't promise to change anything: to change the plan they untick the item or write what they want under it.
            Their question: \(text.tidy(300))
            """, data: String(decoding: try encoder.encode(about), as: UTF8.self), schema: #"{"type":"object","additionalProperties":false,"required":["answer"],"properties":{"answer":{"type":"string"}}}"#)
    }
    public static func answer(_ text: String, about id: Int, _ map: FolderMap, _ plan: FolderPlan, _ settled: Settled, provider: AIProvider) async throws -> String {
        struct Reply: Decodable { let answer: String }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: await provider.reply(to: question(text, about: id, map, plan, settled))), !reply.answer.isEmpty else { throw AIFailure.unreadable }
        return reply.answer.tidy(400)
    }
    /// With no provider: the reason, and what the app knows.
    public static func answer(about id: Int, _ map: FolderMap, _ plan: FolderPlan, _ settled: Settled) -> String {
        let change = settled.nodes[id]?.change.flatMap { c in plan.changes.first { $0.id == c } }
        return [change?.reason, map.holds(id) ? map[id].stays : nil, facts(id, map)].compactMap { $0 }.joined(separator: " ")
    }
}
