import Foundation
import Registry

/// What Ask can answer with. Each one is a card the app already knows how to draw.
public enum Answer: Equatable, Sendable {
    case found(title: String, FileQuery)
    case clean(title: String, reason: String, FileQuery)
    case action(tool: String, files: [URL], settings: SettingValues, reason: String)
    case question(String, choices: [String])
    /// There's nothing to do, because the files are small enough already.
    case fits(String)
    case unsure(String)
}

public struct Asker: Sendable {
    let provider: AIProvider
    public init(_ provider: AIProvider) { self.provider = provider }

    public func ask(_ text: String, files: [URL]) async throws -> Answer {
        let tools = Tools.ready.filter(\.runsInQueue)
        if #available(macOS 26, *), provider is MacProvider { return Self.sized(try await SmallAsk.ask(text, files: files, tools: tools), for: text) }
        return Self.sized(try Self.check(await provider.reply(to: Self.prompt(text, files: files, tools: tools)), files: files, tools: tools), for: text)
    }

    /// Sizes are sums, so the app does them and not the model. It reads the size out of the request, and works out what fits in one email.
    static func sized(_ answer: Answer, for text: String) -> Answer {
        guard case .action(let id, let files, var settings, var reason) = answer, let tool = Tools.find(id), let setting = tool.sizeSetting else { return answer }
        let weights = files.map(\.weight), largest = weights.max() ?? 0, all = weights.reduce(0, +), several = files.count > 1
        let words = Set(text.lowercased().split { !$0.isLetter }.map(String.init)), mails = !words.isDisjoint(with: ["email", "emails", "emailing", "mail", "mailing", "gmail", "outlook"]) || text.lowercased().contains("e-mail")
        let together = several && !words.isDisjoint(with: ["together", "total", "altogether", "combined"])
        let said = TargetSize.mention(in: text).flatMap { $0.asked || files.isEmpty || TargetSize.bytes($0.size) <= largest ? $0.size : nil }
        if let said, !together {
            if !files.isEmpty, largest < TargetSize.bytes(said) { return .fits(several ? "These are all under \(TargetSize.words(said)) already." : "“\(files[0].lastPathComponent)” is under \(TargetSize.words(said)) already.") }
            settings[setting.id] = .number(said)
        } else if said != nil || mails {
            let total = said ?? TargetSize.email, place = said == nil ? "one email" : TargetSize.words(total)
            if files.isEmpty { settings[setting.id] = .number(total) }
            else if let each = TargetSize.share(total, among: weights) {
                settings[setting.id] = .number(each)
                reason = several ? "With each file under \(TargetSize.words(each)), all \(files.count) fit in \(place)." : "Small enough for \(place)."
            } else { return .fits("\(several ? "These already fit" : "“\(files[0].lastPathComponent)” already fits") in \(place), at \(TargetSize.words(Double(all) / 1_000_000))\(several ? " together" : "").") }
        } else if !files.isEmpty { settings = tool.settled(settings, for: weights) }
        return .action(tool: id, files: files, settings: settings, reason: reason)
    }

    static func prompt(_ text: String, files: [URL], tools: [Tool]) throws -> AIPrompt {
        struct File: Encodable { let id: Int, name: String, kind: String, bytes: Int }
        struct Item: Encodable { let id: String, does: String, accepts: [String], minimumFiles: Int, settings: [String: String] }
        struct Payload: Encodable { let request: String, attachedFiles: [File], tools: [Item] }
        let payload = Payload(request: String(text.prefix(2_000)),
            attachedFiles: files.prefix(200).enumerated().map { i, url in File(id: i, name: url.lastPathComponent, kind: FileKind(url: url).rawValue, bytes: (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) },
            tools: tools.map { tool in
                Item(id: tool.id, does: "\(tool.name). \(tool.summary)", accepts: tool.accepts.map(\.rawValue).sorted(), minimumFiles: tool.minimumFiles, settings: Dictionary(uniqueKeysWithValues: tool.settings.filter { !$0.isSecret }.map { setting in
                    switch setting.control {
                    case .choice(let options): (setting.id, "one of: " + options.map(\.id).joined(separator: ", "))
                    case .range(let range, _, _): (setting.id, "number from \(range.lowerBound) to \(range.upperBound)")
                    case .toggle: (setting.id, "true or false")
                    case .size: (setting.id, "the size in megabytes each file must end up under, such as 2.5. Leave it out unless they gave a size")
                    case .words(let hint, _): (setting.id, "short text, such as: \(hint)")
                    case .edits: (setting.id, "not available")
                    }
                }))
            })
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return AIPrompt(instructions: """
            You turn one request about someone's own files on their Mac into a single next step. You can't see their disk: describe what to look for and the app searches.
            Set "do" to one of:
            - "find": they want to locate files. Fill in query.
            - "clean": they want to clear files out. Fill in query with what to propose. The app shows a list and they decide.
            - "tool": they want something done to the attached files, or to files you can describe. Use a tool id from tools, only its own settings, and attached file ids. If no file is attached, leave files empty.
            - "question": it could mean two or more quite different things. Ask one short question with 2 to 4 short choices.
            - "unsure": none of these fit. Say briefly in reason what you can do instead.
            In query, words are distinctive words likely to be in the file name, never generic ones like "file" or "biggest". Use kinds, place, days and size for everything else, and null when it doesn't matter. "Last month" is about 60 days.
            title is at most 6 words. reason is one plain sentence.
            """, data: String(decoding: try encoder.encode(payload), as: UTF8.self), schema: schema)
    }

    private struct Reply: Decodable {
        struct Pair: Decodable { let id: String, value: SettingValue }
        struct Query: Decodable { let words: [String], kinds: [String], place: String, addedWithinDays: Int?, olderThanDays: Int?, unopenedDays: Int?, minMegabytes: Double?, order: String }
        let `do`: String, title: String, reason: String
        let query: Query?, tool: String?, files: [Int], settings: [Pair], choices: [String]
    }

    /// Nothing from the model gets past here unless it names something the app already has.
    static func check(_ data: Data, files: [URL], tools: [Tool]) throws -> Answer {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw AIFailure.unreadable }
        let title = reply.title.tidy(60), reason = reply.reason.tidy(200)
        switch reply.do {
        case "find": return .found(title: title, try query(reply.query))
        case "clean":
            let query = try query(reply.query)
            // "Everything" is not a cleanup.
            guard query != FileQuery(place: query.place, order: query.order) else { return .unsure("Say what kind of files to clear out, such as old installers or screenshots.") }
            return .clean(title: title, reason: reason, query)
        case "tool":
            guard let id = reply.tool, let tool = tools.first(where: { $0.id == id }) else { throw AIFailure.unreadable }
            guard reply.files.allSatisfy(files.indices.contains), Set(reply.files).count == reply.files.count else { throw AIFailure.unreadable }
            let chosen = reply.files.map { files[$0] }
            guard chosen.isEmpty || tool.takes(chosen.map(FileKind.init(url:))) else { return .unsure("\(tool.name) can’t use those files.") }
            guard Set(reply.settings.map(\.id)).count == reply.settings.count, !tool.settings.contains(where: { s in s.isSecret && reply.settings.contains { $0.id == s.id } }),
                  let settings = try? tool.checked(Dictionary(uniqueKeysWithValues: reply.settings.map { ($0.id, $0.value) })) else { throw AIFailure.unreadable }
            return .action(tool: id, files: chosen, settings: settings, reason: reason)
        case "question":
            let choices = reply.choices.map { $0.tidy(40) }.filter { !$0.isEmpty }
            guard (2...4).contains(choices.count), !title.isEmpty else { throw AIFailure.unreadable }
            return .question(reason.isEmpty ? title : reason, choices: choices)
        case "unsure": return .unsure(reason)
        default: throw AIFailure.unreadable
        }
    }

    private static func query(_ raw: Reply.Query?) throws -> FileQuery {
        guard let raw, let place = FileQuery.Place(rawValue: raw.place), let order = FileQuery.Order(rawValue: raw.order) else { throw AIFailure.unreadable }
        let kinds = raw.kinds.compactMap(FileQuery.Kind.init)
        guard kinds.count == raw.kinds.count else { throw AIFailure.unreadable }
        func days(_ n: Int?) throws -> Int? { if let n, !(0...36_500).contains(n) { throw AIFailure.unreadable }; return n == 0 ? nil : n }
        if let least = raw.minMegabytes, !least.isFinite || least < 0 { throw AIFailure.unreadable }
        return FileQuery(words: raw.words.map { $0.tidy(60) }.filter { !$0.isEmpty }.prefix(6).map { $0 }, kinds: kinds, place: place, addedWithinDays: try days(raw.addedWithinDays),
                         olderThanDays: try days(raw.olderThanDays), unopenedDays: try days(raw.unopenedDays), minMegabytes: raw.minMegabytes == 0 ? nil : raw.minMegabytes, order: order)
    }

    /// Every property is required, with null for "doesn't matter", because one provider insists on it.
    static let schema: String = {
        func list(_ values: [String]) -> String { "[" + values.map { "\"\($0)\"" }.joined(separator: ",") + "]" }
        return """
        {"type":"object","additionalProperties":false,"required":["do","title","reason","query","tool","files","settings","choices"],"properties":{\
        "do":{"type":"string","enum":["find","clean","tool","question","unsure"]},"title":{"type":"string"},"reason":{"type":"string"},\
        "query":{"anyOf":[{"type":"null"},{"type":"object","additionalProperties":false,"required":["words","kinds","place","addedWithinDays","olderThanDays","unopenedDays","minMegabytes","order"],"properties":{\
        "words":{"type":"array","items":{"type":"string"}},"kinds":{"type":"array","items":{"type":"string","enum":\(list(FileQuery.Kind.allCases.map(\.rawValue)))}},\
        "place":{"type":"string","enum":\(list(FileQuery.Place.allCases.map(\.rawValue)))},"addedWithinDays":{"type":["integer","null"]},"olderThanDays":{"type":["integer","null"]},\
        "unopenedDays":{"type":["integer","null"]},"minMegabytes":{"type":["number","null"]},"order":{"type":"string","enum":\(list(FileQuery.Order.allCases.map(\.rawValue)))}}}]},\
        "tool":{"type":["string","null"]},"files":{"type":"array","items":{"type":"integer"}},\
        "settings":{"type":"array","items":{"type":"object","additionalProperties":false,"required":["id","value"],"properties":{"id":{"type":"string"},"value":{"type":["string","number","boolean"]}}}},\
        "choices":{"type":"array","items":{"type":"string"}}}}
        """
    }()
}

extension String {
    /// One line, no control characters, not too long. For anything a model wrote that people will read.
    func tidy(_ limit: Int) -> String {
        let clean = String(unicodeScalars.map { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) ? " " : Character($0) }).trimmingCharacters(in: .whitespaces)
        return clean.count > limit ? clean.prefix(limit - 1) + "…" : clean
    }
}
