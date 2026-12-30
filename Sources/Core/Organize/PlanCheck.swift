import Foundation

/// What a plan has to pass before anyone sees it, whoever made it.
enum PlanCheck {
    /// Names that say nothing about what's inside.
    static let generic: Set<String> = ["misc", "miscellaneous", "stuff", "things", "other", "others", "various", "general", "files", "file", "folder", "folders", "new folder", "untitled", "untitled folder", "random", "unsorted", "sorted", "organized", "organised", "data", "my files", "my stuff", "temp", "tmp", "items", "content", "contents", "assorted", "everything", "mixed", "junk", "to sort"]

    static func words(_ name: String) -> [String] {
        var spaced = "", last: Character = " "
        for c in name { if c.isUppercase, last.isLowercase { spaced += " " }; spaced.append(c.isLetter || c.isNumber ? c : " "); last = c }
        return spaced.lowercased().split(separator: " ").map(String.init)
    }
    static func isGeneric(_ name: String) -> Bool { let low = words(name).filter { Int($0) == nil }.joined(separator: " "); return low.isEmpty || generic.contains(low) }
    /// Why a folder can't be called this.
    static func problem(_ name: String) -> String? {
        if name.isEmpty || name.hasPrefix(".") || name.contains("/") || name.contains(":") || name.utf8.count > 120 || name != name.trimmingCharacters(in: .whitespacesAndNewlines) || name.unicodeScalars.contains(where: { $0.value < 32 }) { return "The name it was given can’t be used." }
        if Disk.isPackage(name) || Projects.isMadeAgain(name) || Projects.isMarker(name) || Weight.libraryEndings.contains((name as NSString).pathExtension.lowercased()) { return "The name it was given can’t be used." }
        return isGeneric(name) && Int(name) == nil ? "“\(name)” says nothing about what’s in it." : nil
    }
    /// Whether a new name still says what the old one did: at least one real word is shared.
    static func keepsMeaning(_ old: String, _ new: String) -> Bool {
        func stem(_ w: String) -> String { w.count > 3 && w.hasSuffix("s") ? String(w.dropLast()) : w }
        let a = Set(words(old).map(stem)), b = Set(words(new).map(stem))
        return a.isEmpty || !a.isDisjoint(with: b) || a.joined() == b.joined()
    }

    /// The parts of a plan that are safe and make sense. The rest is left out and counted, never guessed at.
    static func checked(_ plan: FolderPlan, on map: FolderMap, sent: Set<Int>? = nil, pinned: Set<Int> = []) -> FolderPlan {
        var result = FolderPlan(changes: [], by: plan.by), folders: [Int: NewFolder] = [:]
        func refuse(_ id: Int?, _ why: String) { result.refused.append(.init(id: id, why: why)) }
        func isPinned(_ id: Int) -> Bool { pinned.contains { map.isInside(id, $0) } }

        // New folders, outermost first.
        var waiting = plan.folders.filter { $0.id < 0 }
        while true {
            let ready = waiting.filter { $0.parent >= 0 || folders[$0.parent] != nil }
            if ready.isEmpty { break }
            waiting.removeAll { w in ready.contains(w) }
            for folder in ready where folders[folder.id] == nil {
                if let why = problem(folder.name) { refuse(nil, why); continue }
                if folder.parent >= 0 {
                    guard map.holds(folder.parent), map[folder.parent].canHold, !isPinned(folder.parent), map.limits.refusal(into: map[folder.parent].url) == nil else { refuse(nil, "Nothing new can be made there."); continue }
                } else if folders[folders[folder.parent]!.parent] != nil { refuse(nil, "That would be too deep."); continue }
                folders[folder.id] = folder
            }
        }
        // A new folder with the name of one that's already there is that folder.
        var same: [Int: Int] = [:]
        for folder in folders.values.sorted(by: { $0.id > $1.id }) where folder.parent >= 0 {
            if let there = map[folder.parent].children.first(where: { map[$0].name.sameName == folder.name.sameName && map[$0].canHold }) { same[folder.id] = there; folders[folder.id] = nil }
        }
        folders = folders.mapValues { f in same[f.parent].map { NewFolder(id: f.id, name: f.name, parent: $0) } ?? f }

        var seen = Set<Int>()
        for var change in plan.changes {
            change.into = change.into.map { same[$0] ?? $0 }
            guard map.holds(change.id), change.id != 0, sent?.contains(change.id) ?? true, seen.insert(change.id).inserted else { refuse(nil, "It wasn’t about anything in your folders."); continue }
            let item = map[change.id]
            if change.into == change.id { if change.merges { continue }; change.into = nil }
            if let why = item.stays { refuse(item.id, why); continue }
            if isPinned(item.id) { refuse(item.id, "You asked to keep it as it is."); continue }
            if let into = change.into {
                if into >= 0 {
                    guard map.holds(into), sent?.contains(into) ?? true, map[into].canHold else { refuse(item.id, "Only plain folders can take things in."); continue }
                    guard !isPinned(into) else { refuse(item.id, "You asked to keep “\(map[into].name)” as it is."); continue }
                    guard !map.isInside(into, item.id) else { refuse(item.id, "A folder can’t go inside itself."); continue }
                    if let why = map.limits.refusal(into: map[into].url) { refuse(item.id, why); continue }
                } else if folders[into] == nil { refuse(item.id, "The folder it would go to isn’t there."); continue }
                var at = into; while at < 0 { at = folders[at]?.parent ?? 0 }
                guard map[at].isCloud == item.isCloud else { refuse(item.id, "One place is in iCloud and the other isn’t."); continue }
            }
            if change.merges {
                guard change.into != nil, item.kind == .folder else { refuse(item.id, "Only plain folders can be merged. Projects stay whole."); continue }
                guard item.canEmpty else { refuse(item.id, item.fixed.isEmpty && !item.holdsFixed ? "There’s too much in it to merge safely." : "It holds hidden files, links, apps or archived projects that have to stay where they are."); continue }
                change.name = nil
            }
            if change.name == item.name { change.name = nil }
            if let name = change.name {
                // Files and projects keep the names they have. Folders get a new one only to line up or to merge.
                if item.kind != .folder { change.name = nil }
                else if let why = problem(name) { refuse(item.id, why); change.name = nil }
                else if !keepsMeaning(item.name, name), !isGeneric(item.name), !plan.changes.contains(where: { $0.merges && (same[$0.into ?? 0] ?? $0.into) == item.id }) { refuse(item.id, "“\(name)” would lose what “\(item.name)” means."); change.name = nil }
            }
            guard change.merges || change.name != nil || change.into != nil && change.into != item.parent else { continue }
            if change.into == item.parent, !change.merges { change.into = nil }
            result.changes.append(change)
        }
        result.folders = folders.values.sorted { $0.id > $1.id }
        // What can't be done together with the rest is left out here, so the preview starts with a plan that works.
        var plan = reused(result, on: map)
        for (id, why) in plan.settled(on: map).problems.sorted(by: { $0.key < $1.key }) { plan.changes.removeAll { $0.id == id }; plan.refused.append(.init(id: id, why: why)) }
        return plan
    }

    /// When folders are emptied into a new one beside them, the fullest of them becomes that folder instead. Less has to move, and fewer paths break.
    private static func reused(_ plan: FolderPlan, on map: FolderMap) -> FolderPlan {
        var plan = plan
        for folder in plan.folders {
            let into = plan.changes.filter { $0.merges && $0.into == folder.id && map[$0.id].parent == folder.parent }
            guard let best = into.max(by: { (map[$0.id].children.count, $1.id) < (map[$1.id].children.count, $0.id) }) else { continue }
            plan.folders = plan.folders.filter { $0.id != folder.id }.map { $0.parent == folder.id ? NewFolder(id: $0.id, name: $0.name, parent: best.id) : $0 }
            plan.changes = plan.changes.compactMap { change in
                var change = change
                if change.id == best.id { return map[best.id].name == folder.name ? nil : FolderChange(id: best.id, name: folder.name, reason: best.reason) }
                if change.into == folder.id { change.into = best.id }
                // Something that was in the chosen folder all along doesn't move.
                return change.into == map[change.id].parent && !change.merges && change.name == nil ? nil : change
            }
        }
        return plan
    }

    /// Folders someone asked to leave alone, such as "keep my Desktop as it is". The rules hold to these whatever the AI answers.
    static func pinned(by wishes: [String], on map: FolderMap) -> Set<Int> {
        var found = Set<Int>()
        for part in wishes.flatMap({ $0.lowercased().components(separatedBy: CharacterSet(charactersIn: ".,;\n")).flatMap { $0.components(separatedBy: " but ") } }) {
            let part = part.replacingOccurrences(of: "’", with: "'"), starts = ["don't ", "do not ", "dont ", "never "].contains { part.contains($0) } && ["touch", "move", "change", "rename", "reorganize", "reorganise"].contains { part.contains($0) }
            let ends = (part.contains("keep ") || part.contains("leave ")) && ["as it is", "as is", "as they are", "alone", "where it is", "where they are", "the same", "untouched", "unchanged", "how it is"].contains { part.contains($0) }
            guard starts || ends else { continue }
            for item in map.items where item.isFolder && item.id != 0 && item.name.count > 1 { if (" " + part + " ").range(of: "[^\\p{L}\\p{N}]" + NSRegularExpression.escapedPattern(for: item.name.lowercased()) + "[^\\p{L}\\p{N}]", options: .regularExpression) != nil { found.insert(item.id) } }
        }
        return found
    }
}
