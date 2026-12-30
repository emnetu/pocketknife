import Foundation

/// A folder that isn't there yet. Its number is below zero, so it can't be mistaken for something on the disk.
public struct NewFolder: Identifiable, Equatable, Sendable {
    public let id: Int, name: String, parent: Int
    public init(id: Int, name: String, parent: Int) { self.id = id; self.name = name; self.parent = parent }
}

/// One suggestion: something goes somewhere else, gets another name, or is emptied into another folder.
public struct FolderChange: Identifiable, Equatable, Sendable {
    /// The item it's about. There's one change for each at most.
    public let id: Int
    /// The folder it goes into. Nil when it stays where it is.
    public internal(set) var into: Int?
    public internal(set) var name: String?
    /// What's in it goes into the other folder, and then this one is gone.
    public internal(set) var merges: Bool
    public let reason: String
    public init(id: Int, into: Int? = nil, name: String? = nil, merges: Bool = false, reason: String) { self.id = id; self.into = into; self.name = name; self.merges = merges; self.reason = reason }
}

public struct FolderPlan: Equatable, Sendable {
    public internal(set) var folders: [NewFolder], changes: [FolderChange]
    /// Who made it: a provider's name, or nil for the rules on this Mac.
    public let by: String?
    /// Suggestions that didn't pass the app's own checks, and why.
    public internal(set) var refused: [Refused] = []
    public struct Refused: Equatable, Sendable { public let id: Int?, why: String }
    public init(folders: [NewFolder] = [], changes: [FolderChange], by: String?) { self.folders = folders; self.changes = changes; self.by = by }
}

/// How everything would look once the ticked changes are made, and the single steps that lead there.
public struct Settled: Sendable {
    public struct Node: Equatable, Sendable {
        public internal(set) var name: String, parent: Int?
        public internal(set) var children: [Int] = []
        /// Its name now, when that would change.
        public internal(set) var was: String?
        public internal(set) var isMoved = false
        /// The change that did this. Things inside a folder that's emptied share that folder's change.
        public internal(set) var change: Int?
    }
    public enum Step: Equatable, Sendable { case make(Int), move(Int), empty(Int) }
    public internal(set) var nodes: [Int: Node] = [:]
    public internal(set) var steps: [Step] = []
    /// Folders that end up empty and go to the Trash.
    public internal(set) var gone: [Int] = []
    /// Changes that can't be made together with the rest.
    public internal(set) var problems: [Int: String] = [:]
    /// How many files and folders change place or name, each project and each folder counted once.
    public var count: Int { steps.reduce(0) { if case .move = $1 { $0 + 1 } else { $0 } } }
    public var made: Int { steps.reduce(0) { if case .make = $1 { $0 + 1 } else { $0 } } }

    public func path(_ id: Int) -> String {
        var parts: [String] = [], at: Int? = id
        while let i = at, i != 0, let node = nodes[i] { parts.append(node.name); at = node.parent }
        return parts.reversed().joined(separator: "/")
    }
    mutating func edit(_ id: Int, _ change: (inout Node) -> Void) { if var node = nodes[id] { change(&node); nodes[id] = node } }
    mutating func place(_ id: Int, _ parent: Int) {
        if let old = nodes[id]?.parent { edit(old) { $0.children.removeAll { $0 == id } } }
        edit(id) { $0.parent = parent }; edit(parent) { $0.children.append(id) }
    }
    func isInside(_ id: Int, _ folder: Int) -> Bool { var at: Int? = id, n = 0; while let i = at, n < 200 { if i == folder { return true }; at = nodes[i]?.parent; n += 1 }; return false }
}

extension String {
    /// How macOS compares names on most disks: capitals, and accents written two ways, count as the same.
    var sameName: String { precomposedStringWithCanonicalMapping.lowercased() }
}

extension FolderPlan {
    /// Works out the result of the ticked changes. `off` holds the ones someone unticked.
    public func settled(on map: FolderMap, without off: Set<Int> = []) -> Settled {
        var skip = off, problems: [Int: String] = [:]
        // A change that can't go ahead is left out, which can free or block others, so this repeats until nothing is left to drop.
        while true {
            var result = attempt(map, skip)
            let new = result.problems.filter { !skip.contains($0.key) }
            problems.merge(new) { a, _ in a }
            if new.isEmpty { result.problems = problems; return result }
            skip.formUnion(new.keys)
        }
    }

    private func attempt(_ map: FolderMap, _ skip: Set<Int>) -> Settled {
        var s = Settled()
        for item in map.items { s.nodes[item.id] = .init(name: item.name, parent: item.parent, children: item.children) }
        let on = changes.filter { !skip.contains($0.id) && map.holds($0.id) && $0.id != 0 }, new = Dictionary(folders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Only new folders that get something are made, with the ones around them.
        var needed = Set<Int>()
        for change in on { var at = change.into, n = 0; while let i = at, let folder = new[i], n < 20 { needed.insert(i); at = folder.parent; n += 1 } }
        for folder in folders.sorted(by: { $0.id > $1.id }) where needed.contains(folder.id) { s.nodes[folder.id] = .init(name: folder.name, parent: folder.parent, isMoved: true) }
        for id in needed { if let parent = s.nodes[id]?.parent { s.nodes[parent]?.children.append(id) } }
        let start = s

        func canHold(_ id: Int) -> Bool { id < 0 ? s.nodes[id] != nil : map.holds(id) && map[id].canHold }

        for change in on where !change.merges {
            if let into = change.into, into != s.nodes[change.id]?.parent {
                guard canHold(into) else { s.problems[change.id] = "The folder it would go to isn’t part of this plan."; continue }
                guard !s.isInside(into, change.id) else { s.problems[change.id] = "A folder can’t go inside itself."; continue }
                s.place(change.id, into); s.nodes[change.id]?.isMoved = true
            }
            if let name = change.name, name != s.nodes[change.id]?.name { s.edit(change.id) { $0.was = $0.name; $0.name = name } }
            s.nodes[change.id]?.change = change.id
        }
        // Folders that are emptied. If the folder they go into is emptied too, everything ends up in the last one.
        let merging = Dictionary(on.filter(\.merges).compactMap { c in c.into.map { (c.id, $0) } }, uniquingKeysWith: { a, _ in a })
        for change in on where change.merges {
            var target = change.into ?? change.id, n = 0
            while let next = merging[target], n < 50 { target = next; n += 1 }
            guard n < 50, target != change.id, canHold(target), !s.isInside(target, change.id) else { s.problems[change.id] = "These folders would go into each other."; continue }
            pour(change.id, target, change.id, map, &s, own: Set(merging.keys))
        }
        guard s.problems.isEmpty else { return s }

        // A name that's taken gets a number. What was already there keeps its own.
        for (parent, node) in s.nodes where !s.gone.contains(parent) {
            var taken = Set(parent >= 0 ? map[parent].fixed.map(\.sameName) : []), arriving: [Int] = []
            for child in node.children { if start.nodes[child]?.parent == parent, start.nodes[child]?.name == s.nodes[child]?.name { taken.insert(s.nodes[child]!.name.sameName) } else { arriving.append(child) } }
            for child in arriving.sorted() {
                let name = s.nodes[child]!.name
                if taken.insert(name.sameName).inserted { continue }
                if child > 0, let change = on.first(where: { $0.id == child }), change.name != nil { s.problems[child] = "There’s already something called “\(name)” there."; continue }
                if child < 0 { for change in on where change.into == child { s.problems[change.id] = "There’s already something called “\(name)” there." }; continue }
                let isFile = map[child].kind == .file, ext = isFile ? (name as NSString).pathExtension : "", stem = isFile ? (name as NSString).deletingPathExtension : name
                var n = 2, made = name
                repeat { made = "\(stem) \(n)" + (ext.isEmpty ? "" : ".\(ext)"); n += 1 } while !taken.insert(made.sameName).inserted
                s.edit(child) { $0.was = $0.was ?? name; $0.name = made }
            }
        }
        guard s.problems.isEmpty else { return s }
        let names = s.nodes.mapValues(\.name)
        for id in names.keys { s.edit(id) { $0.children.sort { names[$0]!.localizedStandardCompare(names[$1]!) == .orderedAscending } } }
        order(start, map, on, &s)
        return s
    }

    /// Moves everything in one folder to another. Two plain folders with one name become one, all the way down.
    /// `busy` holds the folders being emptied right now, and `own` the ones another change takes care of.
    private func pour(_ from: Int, _ to: Int, _ change: Int, _ map: FolderMap, _ s: inout Settled, busy: Set<Int> = [], own: Set<Int> = []) {
        let busy = busy.union([from])
        // "new/new" flattened: the outer one keeps its place and takes what's in the inner one, since both can't have the name at once.
        if s.nodes[from]?.parent == to, let inner = s.nodes[from]?.children.first(where: { $0 > 0 && !own.contains($0) && map[$0].canEmpty && s.nodes[$0]!.name.sameName == s.nodes[from]!.name.sameName }) {
            for child in s.nodes[from]!.children where child > 0 && child != inner && !own.contains(child) { s.place(child, to); s.edit(child) { $0.isMoved = true; $0.change = $0.change ?? change } }
            pour(inner, from, change, map, &s, busy: busy, own: own); s.nodes[from]?.change = change; return
        }
        for child in s.nodes[from]?.children ?? [] where child > 0 && !own.contains(child) {
            if map[child].canEmpty, let twin = s.nodes[to]?.children.first(where: { $0 > 0 && $0 != child && !busy.contains($0) && !own.contains($0) && !s.gone.contains($0) && map[$0].canHold && !map[$0].isWhole && s.nodes[$0]!.name.sameName == s.nodes[child]!.name.sameName }) {
                pour(child, twin, change, map, &s, busy: busy, own: own)
            } else { s.place(child, to); s.edit(child) { $0.isMoved = true; $0.change = $0.change ?? change } }
        }
        if let parent = s.nodes[from]?.parent { s.nodes[parent]?.children.removeAll { $0 == from } }
        s.nodes[from]?.change = change; s.gone.append(from)
    }

    /// Finds an order in which every single step has a free name to go to, by trying it out on the map.
    private func order(_ start: Settled, _ map: FolderMap, _ on: [FolderChange], _ s: inout Settled) {
        var live = LiveTree(map), makes = s.nodes.keys.filter { $0 < 0 }.sorted(by: >), empties = s.gone
        var moves = s.nodes.keys.filter { id in id > 0 && !s.gone.contains(id) && (start.nodes[id]!.parent != s.nodes[id]!.parent || start.nodes[id]!.name != s.nodes[id]!.name) }.sorted()
        while true {
            var changed = false
            makes.removeAll { id in let n = s.nodes[id]!; guard live.make(id, n.name, in: n.parent!) else { return false }; s.steps.append(.make(id)); changed = true; return true }
            moves.removeAll { id in let n = s.nodes[id]!; guard live.move(id, n.name, to: n.parent!) else { return false }; s.steps.append(.move(id)); changed = true; return true }
            empties.removeAll { id in guard live.empty(id) else { return false }; s.steps.append(.empty(id)); changed = true; return true }
            if !changed { break }
        }
        for id in moves + empties { s.problems[s.nodes[id]?.change ?? id] = "Its new name is still in use by something else that moves." }
        for id in makes { for change in on where change.into == id { s.problems[change.id] = "There’s already something called “\(s.nodes[id]!.name)” there." } }
    }
}

/// Where everything is at one moment while a plan is carried out, on paper or for real.
struct LiveTree {
    let map: FolderMap
    private var name: [Int: String] = [:], parent: [Int: Int] = [:], taken: [Int: [String: Int]] = [:]
    private var counts: [Int: Int] = [:]
    /// Folders whose contents changed, so they no longer match what was read.
    private(set) var touched = Set<Int>()

    init(_ map: FolderMap) {
        self.map = map
        for item in map.items {
            name[item.id] = item.name; if let p = item.parent { parent[item.id] = p; taken[p, default: [:]][item.name.sameName] = item.id; counts[p, default: 0] += 1 }
            for fixed in item.fixed { taken[item.id, default: [:]][fixed.sameName] = Int.min }
        }
    }
    func url(_ id: Int) -> URL? {
        var parts: [String] = [], at = id
        while at != 0 { guard let n = name[at], let p = parent[at] else { return nil }; parts.append(n); at = p }
        return parts.reversed().reduce(map.root) { $0.appendingPathComponent($1) }
    }
    func isFree(_ new: String, in folder: Int, for id: Int) -> Bool { let holder = taken[folder]?[new.sameName]; return holder == nil || holder == id }
    private func isInside(_ id: Int, _ folder: Int) -> Bool { var at: Int? = id; while let i = at { if i == folder { return true }; at = parent[i] }; return false }
    private mutating func touch(_ id: Int) { var at: Int? = id; while let i = at { touched.insert(i); at = parent[i] } }

    mutating func make(_ id: Int, _ new: String, in folder: Int) -> Bool {
        guard name[folder] != nil, isFree(new, in: folder, for: id) else { return false }
        name[id] = new; parent[id] = folder; taken[folder, default: [:]][new.sameName] = id; counts[folder, default: 0] += 1; touch(folder); return true
    }
    mutating func move(_ id: Int, _ new: String, to folder: Int) -> Bool {
        guard let old = parent[id], let was = name[id], name[folder] != nil, isFree(new, in: folder, for: id), !isInside(folder, id) else { return false }
        touch(old); taken[old]?[was.sameName] = nil; counts[old, default: 1] -= 1
        name[id] = new; parent[id] = folder; taken[folder, default: [:]][new.sameName] = id; counts[folder, default: 0] += 1; touch(folder); return true
    }
    mutating func empty(_ id: Int) -> Bool {
        guard let p = parent[id], let n = name[id], counts[id, default: 0] == 0 else { return false }
        touch(p); taken[p]?[n.sameName] = nil; counts[p, default: 1] -= 1; name[id] = nil; parent[id] = nil; return true
    }
}
