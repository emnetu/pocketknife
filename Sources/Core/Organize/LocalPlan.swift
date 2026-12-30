import Foundation
import Registry

/// Suggestions from fixed rules, for when no provider is connected. They only join up what's plainly the same, and bring stray projects home.
public enum LocalPlan {
    /// Words people use for the folder their projects live in.
    private static let work: Set<String> = ["dev", "devs", "develop", "development", "developer", "code", "codes", "coding", "project", "projects", "repo", "repos", "repositories", "git", "github", "gitlab", "src", "source", "workspace", "workspaces", "programming", "software", "my", "the", "and", "folder", "files"]
    private static let own: Set<String> = ["my", "the", "and", "folder", "files"]

    static func isHome(ofProjects item: FolderItem, _ map: FolderMap) -> Bool {
        let words = PlanCheck.words(item.name).filter { Int($0) == nil }
        guard item.kind == .folder, item.stays == nil, !words.isEmpty, words.allSatisfy(work.contains), !words.allSatisfy(own.contains) else { return false }
        return item.children.contains { map[$0].isProject }
    }
    /// "Tax-2023" and "tax 2023 " are the same name. "Tax 2023" and "Tax 2024" aren't.
    private static func key(_ name: String) -> String { PlanCheck.words(name).joined(separator: " ") }

    /// Without AI, a note only counts when it names a folder to leave alone.
    public static func understands(_ wish: String, on map: FolderMap) -> Bool { !PlanCheck.pinned(by: [wish], on: map).isEmpty }

    public static func make(for map: FolderMap, wishes: [String] = []) -> FolderPlan {
        var changes: [FolderChange] = [], folders: [NewFolder] = [], used = Set<Int>()
        let pinned = PlanCheck.pinned(by: wishes, on: map)
        func free(_ id: Int) -> Bool { !used.contains(id) && !pinned.contains { map.isInside(id, $0) } && map[id].stays == nil }
        func add(_ change: FolderChange) { if used.insert(change.id).inserted { changes.append(change) } }
        /// Places people drop things. The same name in two of these is the same idea. The same name in two clients' folders isn't.
        let loose = map.items.filter { $0.isLoose && $0.isReadable }

        // One home for projects.
        let homes = map.items.filter { item in isHome(ofProjects: item, map) && free(item.id) && loose.contains { $0.id == item.parent } }
        var home: Int?
        if let best = homes.max(by: { rank($0, map) < rank($1, map) }) {
            home = best.id
            let joined = homes.filter { $0.id != best.id && $0.canEmpty }
            for other in joined { add(.init(id: other.id, into: best.id, merges: true, reason: "\(other.name) and \(best.name) both hold projects, so they become one.")) }
            if !joined.isEmpty, key(best.name) != "projects" { add(.init(id: best.id, into: best.parent == 0 ? nil : 0, name: "Projects", reason: "The one place for projects, made from \((joined.count + 1)) folders.")) }
        }
        let strays = loose.flatMap(\.children).filter { map[$0].isProject && free($0) }
        if home == nil, strays.count >= 3 { folders.append(.init(id: -1, name: "Projects", parent: 0)); home = -1 }
        if let home { for id in strays where map[id].parent != home {
            guard case .project(let kind) = map[id].kind, let parent = map[id].parent else { continue }
            add(.init(id: id, into: home, reason: "\(kind.title) that was on its own in \(parent == 0 ? map.root.lastPathComponent : map[parent].name)."))
        } }

        // Folders with one name, written two ways or lying in two places.
        let plain = loose.flatMap(\.children).filter { map[$0].kind == .folder && free($0) }
        for (name, same) in Dictionary(grouping: plain, by: { key(map[$0].name) }) where same.count > 1 && !name.isEmpty {
            guard let best = same.max(by: { (map[$0].parent == 0 ? 1 : 0, map[$0].weight.files, $1) < (map[$1].parent == 0 ? 1 : 0, map[$1].weight.files, $0) }) else { continue }
            for id in same.sorted() where id != best && map[id].canEmpty { add(.init(id: id, into: best, merges: true, reason: "The same name as the “\(map[best].name)” in \(map[best].parent == 0 ? map.root.lastPathComponent : map[map[best].parent!].name).")) }
        }

        // Files left in the home folder itself go where macOS keeps their kind.
        if map.isHome {
            func standard(_ name: String) -> Int? { map[0].children.first { map[$0].name == name && map[$0].canHold } }
            for id in map[0].children where map[id].kind == .file && free(id) {
                let into = switch FileKind(fileExtension: map[id].url.pathExtension) { case .image: standard("Pictures"); case .video: standard("Movies"); case .pdf, .document, .office: standard("Documents"); default: Int?.none }
                if let into { add(.init(id: id, into: into, reason: "It was loose in your home folder.")) }
            }
        }
        return PlanCheck.checked(FolderPlan(folders: folders, changes: changes.sorted { $0.id < $1.id }, by: nil), on: map, pinned: pinned)
    }
    /// Already called Projects, then not inside another folder, then the fullest.
    private static func rank(_ item: FolderItem, _ map: FolderMap) -> Int { (item.name.lowercased() == "projects" ? 1_000_000 : 0) + (item.parent == 0 ? 100_000 : 0) + (item.canEmpty ? 0 : 10_000) + min(9_999, item.children.count) }
}
