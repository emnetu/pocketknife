import Foundation
import Registry

/// Turns a sentence into a rule for the person to look at. Nothing is turned on here.
public enum RuleWriter {
    public enum Draft: Equatable, Sendable {
        case rule(Rule)
        /// It could mean different things, or something's missing. One short question, or what rules can do instead.
        case ask(String)
    }

    /// Folders a sentence may be about: the ones macOS makes, and what's in the home folder down to the second level. Only names.
    static func places(_ map: FolderMap) -> [Int] {
        func depth(_ id: Int) -> Int { var n = 0, at = map[id].parent; while let i = at { n += 1; at = map[i].parent }; return n }
        return map.items.filter { $0.id != 0 && $0.canHold && map.limits.refusal(into: $0.url) == nil }.map { ($0.id, depth($0.id)) }.filter { $0.1 <= 3 }.sorted { ($0.1, $0.0) < ($1.1, $1.0) }.prefix(200).map(\.0).sorted()
    }

    public static func draft(_ text: String, earlier: Rule? = nil, home: URL = .homeDirectory, limits: Limits = .standard, provider: AIProvider?) async throws -> Draft {
        let map = try await FolderMap.read(home, home: home, limits: limits, weighing: false), places = places(map)
        guard let provider else { return local(text, map: map, places: places) }
        return try check(await provider.reply(to: prompt(text, earlier: earlier, map: map, places: places)), text, map: map, places: places)
    }

    // MARK: With a provider

    static func prompt(_ text: String, earlier: Rule?, map: FolderMap, places: [Int]) throws -> AIPrompt {
        struct Folder: Encodable { let id: Int, path: String }
        struct Item: Encodable { let id: String, does: String, accepts: [String], settings: [String: String] }
        struct Sent: Encodable { let request: String, itNowSays: String?, folders: [Folder], tools: [Item] }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = Sent(request: String(text.prefix(1_000)), itNowSays: earlier.map { "\($0.words). It watches \($0.places) for \($0.things): \($0.does)" }, folders: places.map { Folder(id: $0, path: map.path($0)) }, tools: Rule.usable.map { tool in
            Item(id: tool.id, does: "\(tool.name). \(tool.summary)", accepts: tool.accepts.map(\.rawValue).sorted(), settings: Dictionary(uniqueKeysWithValues: tool.settings.compactMap { setting in
                switch setting.control {
                case .choice(let options): (setting.id, "one of: " + options.map(\.id).joined(separator: ", "))
                case .range(let range, _, _): (setting.id, "number from \(range.lowerBound) to \(range.upperBound)")
                case .toggle: (setting.id, "true or false")
                case .size: (setting.id, "megabytes each file must end up under. Leave it out unless they gave a size")
                case .words, .edits: nil
                }
            }))
        })
        return AIPrompt(instructions: """
            You turn one sentence into a standing rule for new files on someone's Mac. They see the rule and confirm it before it runs. The app watches folders and acts on each new thing that lands right in them.
            "do" is one of:
            - "sort": each file has to be judged, as in "keep my Downloads tidy". Use this whenever the right place depends on the file.
            - "move": everything it's about goes to one folder. Give "into", the id of a folder that's there, or null and "newFolder", a name for a new one in the home folder.
            - "tool": one of the tools runs on each file. Give "tool" and only the settings they asked for.
            - "name": each new file gets a name from what's in it, as in "name my downloads by what's in them" or "give new files proper names". The app reads the file on their Mac for this. It can't follow a pattern of theirs, such as a date first, so that's "ask".
            - "ask": it isn't clear, or rules can't do it. Rules can't delete things, send things, run at a set time, or act on what's in a file except to name it. Put one short question, or what a rule could do instead, in "reason", in at most 30 words.
            "watch": ids of the folders to watch. If they don't say, it's Downloads. "Everything" or "all my new files" means Desktop and Downloads.
            What it's about, all optional:
            - "what": "anything", "files", "folders", "projects" (folders with code), or "repositories" (cloned with Git).
            - "endings": file endings without the dot, such as "heic". Give every ending that means the same, such as "heic" and "heif".
            - "kinds": broader kinds of file. Leave it empty if endings say it.
            - "words": words that have to be in the name, only if they said so.
            "replaces": for a tool, whether the original should go to the Trash once the new file is there. True for a conversion, false when the new file is an extra, such as text from a picture. null for the rest.
            "name": 2 to 4 words for the rule. "reason": one short plain sentence.
            """, data: String(decoding: try encoder.encode(data), as: UTF8.self), schema: schema)
    }
    private static let schema: String = {
        func list(_ values: [String]) -> String { "[" + values.map { "\"\($0)\"" }.joined(separator: ",") + "]" }
        return """
        {"type":"object","additionalProperties":false,"required":["do","name","reason","watch","what","endings","kinds","words","into","newFolder","tool","settings","replaces"],"properties":{\
        "do":{"type":"string","enum":["sort","move","tool","name","ask"]},"name":{"type":"string"},"reason":{"type":"string"},"watch":{"type":"array","items":{"type":"integer"}},\
        "what":{"type":"string","enum":\(list(Rule.Match.What.allCases.map(\.rawValue)))},"endings":{"type":"array","items":{"type":"string"}},"kinds":{"type":"array","items":{"type":"string","enum":\(list(FileQuery.Kind.allCases.map(\.rawValue)))}},"words":{"type":"array","items":{"type":"string"}},\
        "into":{"type":["integer","null"]},"newFolder":{"type":["string","null"]},"tool":{"type":["string","null"]},\
        "settings":{"type":"array","items":{"type":"object","additionalProperties":false,"required":["id","value"],"properties":{"id":{"type":"string"},"value":{"type":["string","number","boolean"]}}}},"replaces":{"type":["boolean","null"]}}}
        """
    }()

    /// Every part has to be something the app already has. The rule is checked again before it's turned on.
    static func check(_ data: Data, _ text: String, map: FolderMap, places: [Int]) throws -> Draft {
        struct Pair: Decodable { let id: String, value: SettingValue }
        struct Reply: Decodable { let `do`: String, name: String, reason: String, watch: [Int], what: String, endings: [String], kinds: [String], words: [String], into: Int?, newFolder: String?, tool: String?, settings: [Pair], replaces: Bool? }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data), let what = Rule.Match.What(rawValue: reply.what) else { throw AIFailure.unreadable }
        if reply.do == "ask" { return .ask(reply.reason.tidy(320)) }
        let known = Set(places), kinds = reply.kinds.compactMap(FileQuery.Kind.init)
        guard !reply.watch.isEmpty, reply.watch.allSatisfy(known.contains), kinds.count == reply.kinds.count else { throw AIFailure.unreadable }
        let endings = reply.endings.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }.filter { !$0.isEmpty && $0.count < 12 && $0.allSatisfy { $0.isLetter || $0.isNumber } }
        let match = Rule.Match(what: what, kinds: endings.isEmpty ? kinds : [], endings: Array(endings.prefix(12)), words: reply.words.map { $0.tidy(40) }.filter { !$0.isEmpty }.prefix(6).map { $0 })
        let action: Rule.Action
        switch reply.do {
        case "sort": action = .sort
        case "name": action = .name
        case "move":
            if let into = reply.into { guard known.contains(into) else { throw AIFailure.unreadable }; action = .move(to: map[into].url, makes: false) }
            else if let name = reply.newFolder?.trimmingCharacters(in: .whitespacesAndNewlines), let to = folder(called: name, map) { action = to }
            else { return .ask("Which folder should they go into?") }
        case "tool":
            guard let tool = Rule.usable.first(where: { $0.id == reply.tool }), Set(reply.settings.map(\.id)).count == reply.settings.count,
                  let settings = try? tool.checked(Dictionary(uniqueKeysWithValues: reply.settings.map { ($0.id, $0.value) })) else { throw AIFailure.unreadable }
            action = .tool(id: tool.id, settings: settings, replaces: reply.replaces ?? Rule.replacesByDefault(tool.id))
        default: throw AIFailure.unreadable
        }
        return .rule(Rule(words: text.tidy(300), name: reply.name.isEmpty ? title(action) : reply.name.tidy(40), folders: reply.watch.reduce(into: []) { list, id in if !list.contains(map[id].url) { list.append(map[id].url) } }, match: match, action: action))
    }

    /// One that's there under that name, or a new one in the home folder.
    private static func folder(called name: String, _ map: FolderMap) -> Rule.Action? {
        if let there = map[0].children.first(where: { map[$0].name.sameName == name.sameName && map[$0].canHold }) { return .move(to: map[there].url, makes: false) }
        let url = map.root.appendingPathComponent(name, isDirectory: true)
        return PlanCheck.problem(name) == nil && !MoveLog.exists(url) ? .move(to: url, makes: true) : nil
    }
    static func title(_ action: Rule.Action) -> String {
        switch action {
        case .sort: "Keep it tidy"
        case .name: "Name by what’s inside"
        case .move(let to, _): "Move to \(to.lastPathComponent)"
        case .tool(let id, let settings, _): settings["format"]?.text.flatMap(Format.init).map { "Convert to \($0.title)" } ?? Tools.find(id)?.name ?? "Rule"
        }
    }

    // MARK: With nothing connected

    /// Plain sentences only: tidy a folder, put one kind of thing in one place, or turn one kind of file into another.
    static func local(_ text: String, map: FolderMap, places: [Int]) -> Draft {
        let low = " " + text.lowercased().replacingOccurrences(of: "’", with: "'").map { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "-" || $0 == "." ? String($0) : " " }.joined().split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".'-")) }.filter { !$0.isEmpty }.joined(separator: " ") + " "
        func has(_ words: String...) -> Bool { words.contains { low.contains(" \($0) ") } }
        func called(_ part: String) -> Int? {
            let part = " \(part) "
            return places.filter { map[$0].name.count > 1 && part.contains(" \(map[$0].name.lowercased()) ") }.min { (map[$0].name.count * -1, map.path($0).count) < (map[$1].name.count * -1, map.path($1).count) }
        }
        func standard(_ name: String) -> URL? { map[0].children.first { map[$0].name == name }.map { map[$0].url } }

        // The place it should end up is said last, after "into" or "to".
        let mover = has("put", "move", "send", "file", "drop", "keep", "place", "store", "save"), cut = ["into", "in", "to", "under"].compactMap { low.range(of: " \($0) ", options: .backwards) }.max { $0.lowerBound < $1.lowerBound }
        let before = cut.map { String(low[..<$0.lowerBound]) } ?? low, after = cut.map { String(low[$0.upperBound...]).trimmingCharacters(in: .whitespaces) } ?? ""

        func watched(in part: String) -> [URL] {
            var found: [URL] = []; let part = part + " "
            if part.contains(" desktop "), let url = standard("Desktop") { found.append(url) }
            if part.contains(" download") , let url = standard("Downloads") { found.append(url) }
            for name in ["Documents", "Pictures", "Movies", "Music"] where part.contains(" \(name.lowercased()) ") { if let url = standard(name) { found.append(url) } }
            if found.isEmpty, let id = called(part.trimmingCharacters(in: .whitespaces)) { found = [map[id].url] }
            return found
        }
        let usual = [standard("Downloads")].compactMap { $0 }
        func rule(_ folders: [URL], _ match: Rule.Match, _ action: Rule.Action) -> Draft { folders.isEmpty ? .ask("Which folder should it watch?") : .rule(Rule(words: text.tidy(300), name: title(action), folders: folders, match: match, action: action)) }

        if has("delete", "trash", "erase", "remove") && !has("background") { return .ask("Rules never delete things. They can move, convert or tidy new files.") }

        // "Name my downloads by what's in them"
        if has("rename", "renames", "renaming") || low.hasPrefix(" name ") || low.hasPrefix(" call ") || has("name", "names") && has("give", "fix", "change", "better", "proper", "accurate") {
            guard !has("date", "number", "prefix", "pattern") else { return .ask("A rule can name new files by what’s in them. For names that follow a pattern, use Batch Rename.") }
            var folders = watched(in: low); if folders.isEmpty { folders = usual }
            let about = thing(low) ?? .init()
            return rule(folders, about.what == .files || about.what == .anything ? about : .init(), .name)
        }

        // "Convert any HEIC I download to JPG"
        if let hit = Finding.hits(text.trimmingCharacters(in: CharacterSet(charactersIn: " ."))).first, hit.score >= 1_000, let tool = Rule.usable.first(where: { $0.id == hit.tool.id }), let settings = try? tool.checked(hit.settings) {
            let folders = watched(in: low)
            return rule(folders.isEmpty ? usual : folders, Rule.Match(endings: hit.from.map(same) ?? []), .tool(id: tool.id, settings: settings, replaces: Rule.replacesByDefault(tool.id)))
        }
        let match = thing(before)
        if mover, !after.isEmpty, !has("tidy", "organized", "organised", "clean", "order") {
            let name = after.split(separator: " ").filter { !["my", "the", "a", "an", "folder", "called", "named", "new"].contains(String($0)) }.joined(separator: " ")
            let target: Rule.Action? = called(name).flatMap { map[$0].name.lowercased() == name ? .move(to: map[$0].url, makes: false) : nil }
                ?? folder(called: original(name, in: text), map)
            if let target, let match { let folders = watched(in: before); return rule(folders.isEmpty ? usual : folders, match, target) }
        }
        if has("tidy", "organize", "organise", "organized", "organised", "sort", "clean", "neat", "order", "belong", "belongs", "right place") {
            var folders = watched(in: low)
            if folders.isEmpty { folders = has("everything", "all") ? [standard("Desktop"), standard("Downloads")].compactMap { $0 } : usual }
            return rule(folders, Rule.Match(), .sort)
        }
        return .ask("Without an AI connected, rules understand plain sentences, such as “keep my Downloads tidy” or “convert any HEIC I download to JPG”.")
    }
    /// The name as it was typed, capitals included.
    private static func original(_ name: String, in text: String) -> String { text.range(of: name, options: [.caseInsensitive, .backwards]).map { String(text[$0]) } ?? name }
    private static func same(_ ending: String) -> [String] {
        for group in [["heic", "heif"], ["jpg", "jpeg"], ["tif", "tiff"], ["doc", "docx"], ["md", "markdown"], ["htm", "html"]] where group.contains(ending) { return group }
        return ending == "word" ? ["doc", "docx"] : ending == "text" ? ["txt"] : [ending]
    }
    /// What a sentence is about. Nil when it isn't something this knows, so it doesn't end up meaning everything.
    private static func thing(_ part: String) -> Rule.Match? {
        let words = Set(part.split(separator: " ").map { w in w.count > 3 && w.hasSuffix("s") ? String(w.dropLast()) : String(w) })
        func any(_ list: String...) -> Bool { !words.isDisjoint(with: list) }
        if any("repo", "repositorie", "repository", "clone", "cloned") { return .init(what: .repositories) }
        if any("project") { return .init(what: .projects) }
        if any("screenshot") { return .init(kinds: [.screenshot]) }
        if any("installer", "dmg") { return .init(kinds: [.installer]) }
        let kinds: [(FileQuery.Kind, Set<String>)] = [(.image, ["photo", "picture", "image"]), (.video, ["video", "movie", "clip"]), (.audio, ["song", "music", "audio", "recording", "podcast"]), (.pdf, ["pdf"]), (.document, ["document", "doc"]), (.archive, ["zip", "archive"])]
        let named = kinds.filter { !words.isDisjoint(with: $0.1) }.map(\.0)
        if !named.isEmpty { return .init(kinds: named) }
        if let ending = words.first(where: { $0.count <= 5 && FileKind(fileExtension: $0) != .other }) { return .init(endings: same(ending)) }
        if any("folder") { return .init(what: .folders) }
        return any("everything", "file", "anything", "all") ? .init() : nil
    }
}
