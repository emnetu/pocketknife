import Foundation
import FoundationModels
import Registry

/// Ask for the model on this Mac. It's much smaller than the others, so it gets short questions with only possible answers to pick from.
/// Its replies go through the same check as everyone else's.
@available(macOS 26, *)
enum SmallAsk {
    static func ask(_ text: String, files: [URL], tools: [Registry.Tool]) async throws -> Answer {
        do { return try await files.isEmpty ? look(String(text.prefix(1_000)), tools) : use(String(text.prefix(1_000)), files, tools) }
        catch let problem as Problem { throw AIFailure.said(problem.errorDescription ?? "Apple's model couldn't answer.") }
    }

    private static func answer(_ parts: [DynamicGenerationSchema.Property], _ how: String, _ text: String) async throws -> GeneratedContent {
        if let why = Writer.macProblem { throw AIFailure.said(why) }
        let session = LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: how)
        let form = try GenerationSchema(root: .init(name: "Answer", properties: parts), dependencies: [])
        do { return try await session.respond(to: "Request: \(text)", schema: form, options: brief).content }
        catch is CancellationError { throw CancellationError() }
        catch {
            // Harmless requests are sometimes turned away for how they're worded, so it's put another way once.
            let again = LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: how)
            if let made = try? await again.respond(to: "Someone using a file converter typed this into its search box: “\(text)”. Fill in the form for it.", schema: form, options: brief).content { return made }
            throw AIFailure.said("Apple's model couldn't answer that. Try other words, or connect another provider in Settings.") }
    }
    /// Now and then it never stops writing by itself. No answer here needs more than this.
    private static var brief: GenerationOptions { .init(sampling: .greedy, maximumResponseTokens: 500) }
    private static func one(_ name: String, _ of: [String], _ about: String) -> DynamicGenerationSchema.Property { .init(name: name, description: about, schema: .init(name: name, anyOf: of)) }

    /// Nothing attached: look for files, or offer some for clearing out.
    private static func look(_ text: String, _ tools: [Registry.Tool]) async throws -> Answer {
        let said = try await answer([
            one("do", ["find files", "clear out files", "something else"], "What they want. Clear out means delete, clean or remove. Something else is anything that isn't about finding or deleting files."),
            .init(name: "words", description: "Only names or topics that would be written in the file name, such as lease or invoice. Empty for general requests.", schema: .init(arrayOf: .init(type: String.self), maximumElements: 3)),
            one("kind", ["any"] + FileQuery.Kind.allCases.map(\.rawValue), "The kind of file. Installers are app downloads. Archives are zip files."),
            one("place", FileQuery.Place.allCases.map(\.rawValue), "The folder they name, or anywhere"),
            one("time", ["any time", "added recently", "old", "not opened for long"], "Old means made long ago. Not opened for long means they haven't used it."),
            .init(name: "days", description: "How many days they mean: a week is 7, a month 30, a year 365. 0 when no time is given.", schema: .init(type: Int.self)),
            one("order", FileQuery.Order.allCases.map(\.rawValue), "biggest when they mention size, oldest when they ask for old ones, otherwise newest"),
            .init(name: "title", description: "At most six words that name what is being looked for", schema: .init(type: String.self)),
        ], "You turn one request about files on a Mac into a search. Fill in only what the request says.", text)
        let what = try said.value(String.self, forProperty: "do"), title = try said.value(String.self, forProperty: "title")
        guard what != "something else" else { return .unsure("This can find files, or pick some to clear out. To change a file, attach it first.") }
        // Offering to clear things out has to be something they really asked for.
        if what == "clear out files", Reading.language(of: text) == "en" || text.count < 25, !["clean", "clear", "delet", "remov", "rid ", "free", "trash", "tidy", "purge", "throw", "bin ", "junk"].contains(where: text.lowercased().contains) { return .unsure("This can find files, or pick some to clear out. Say which files you mean.") }
        let kind = FileQuery.Kind(rawValue: try said.value(String.self, forProperty: "kind")), days = min(36_500, max(0, try said.value(Int.self, forProperty: "days")))
        var time = try said.value(String.self, forProperty: "time"), order = try said.value(String.self, forProperty: "order")
        // Only words the person really used, and none that just repeat the kind or the place.
        let place = try said.value(String.self, forProperty: "place"), low = text.lowercased()
        let dull = Set(FileQuery.Kind.allCases.map(\.rawValue) + FileQuery.Place.allCases.map(\.rawValue) + ["file", "folder", "thing", "zip", "photo", "picture", "movie", "song", "app", "download", "big", "biggest", "large", "largest", "small", "new", "newest", "latest", "old", "oldest", "recent", "year", "month", "week", "day", "everything", "stuff"])
        var words = try said.value([String].self, forProperty: "words").flatMap { $0.lowercased().split(separator: " ").map(String.init) }.filter { low.contains($0) && !dull.contains($0) && !dull.contains($0.hasSuffix("s") ? String($0.dropLast()) : $0) }
        // A name typed with a capital, past the first word, is always worth looking for.
        for name in text.split(whereSeparator: { !$0.isLetter && $0 != "-" }).dropFirst() where name.count > 2 && name.first!.isUppercase && name.dropFirst().contains(where: \.isLowercase) {
            let name = name.lowercased(), one = name.hasSuffix("s") ? String(name.dropLast()) : name
            if !words.contains(where: { $0.contains(name) || name.contains($0) }), !dull.contains(name), !dull.contains(one), !months.contains(name) { words.append(name) }
        }
        let spoken = Set(low.split { !$0.isLetter }.map(String.init)), named = spoken.contains(place) || ["\(place) folder", "\(place.dropLast()) folder"].contains { low.contains($0) }
        // Plain words the model sometimes misses.
        let kinds = spoken.contains("pdf") || spoken.contains("pdfs") ? ["pdf"] : kind.map { [$0.rawValue] } ?? []
        if time == "old", !spoken.isDisjoint(with: ["last", "past", "yesterday", "today", "recently"]), spoken.isDisjoint(with: ["ago", "older", "before", "since", "old"]) { time = "added recently"; order = "newest" }
        let query: [String: Any?] = ["words": words, "kinds": kinds, "place": named ? place : "anywhere",
            // A month back rarely means exactly thirty days, so this looks twice as far.
            "addedWithinDays": time == "added recently" ? (days == 0 ? 30 : days * 2) : nil, "olderThanDays": time == "old" ? (days == 0 ? 90 : days) : nil, "unopenedDays": time == "not opened for long" ? (days == 0 ? 180 : days) : nil,
            "minMegabytes": nil, "order": order]
        return try check(["do": what == "find files" ? "find" : "clean", "title": title, "reason": "These match what you asked for.", "query": query.compactMapValues { $0 }], [], tools)
    }

    /// Files attached: pick a tool that takes them, then its settings.
    private static func use(_ text: String, _ files: [URL], _ tools: [Registry.Tool]) async throws -> Answer {
        let fit = tools.filter { $0.takes(files.map(FileKind.init(url:))) }
        guard !fit.isEmpty else { return .unsure("No tool here takes those files together.") }
        guard let said = try? await answer([one("tool", fit.map(\.name) + ["None of these"], "The one tool that does what they ask")],
            "Someone attached \(files.count) \(FileKind(url: files[0]).rawValue) file\(files.count == 1 ? "" : "s"). Pick the tool that does what they ask.\n" + fit.map { "\($0.name): \($0.summary)" }.joined(separator: "\n"), text) else {
            try Task.checkCancellation()
            // The model turned the words away. A tool with one of them in its name is still a fair guess, and it waits for Run like any other.
            let spoken = Set(text.lowercased().split { !$0.isLetter }.map(String.init)).subtracting(["to", "and", "a", "video", "image", "images", "pdf", "document", "documents", "audio"])
            let near = fit.filter { !spoken.isDisjoint(with: $0.name.lowercased().split(separator: " ").map(String.init)) }
            guard near.count == 1 else { throw AIFailure.said("Apple's model couldn't answer that. Try other words, or connect another provider in Settings.") }
            return try check(["do": "tool", "title": near[0].name, "reason": near[0].summary, "tool": near[0].id, "files": Array(files.indices)], files, tools)
        }
        guard let tool = fit.first(where: { $0.name == (try? said.value(String.self, forProperty: "tool")) }) else { return .unsure("None of the tools for these files does that.") }
        var settings: [[String: Any]] = []
        let open = tool.settings.filter { setting in if setting.isSecret || setting.only != nil { return false }; return switch setting.control { case .choice, .toggle: true; default: false } }
        if !open.isEmpty {
            // "Usual" keeps the tool's own setting, so a small model doesn't change what nobody mentioned.
            let picked = try await answer(open.map { setting in
                if case .choice(let options) = setting.control { return one(setting.id, ["usual"] + options.map(\.title), "\(setting.title). Usual unless the request clearly asks for another") }
                return one(setting.id, ["usual", "yes", "no"], "\(setting.title). Usual unless the request clearly asks for it")
            }, "Set up the tool \(tool.name) for the request. Choose usual for everything the request doesn't mention.", text)
            for setting in open {
                guard let value = try? picked.value(String.self, forProperty: setting.id), value != "usual" else { continue }
                if case .choice(let options) = setting.control, let id = options.first(where: { $0.title == value })?.id { settings.append(["id": setting.id, "value": id]) }
                if case .toggle = setting.control { settings.append(["id": setting.id, "value": value == "yes"]) }
            }
        }
        return try check(["do": "tool", "title": tool.name, "reason": tool.summary, "tool": tool.id, "files": Array(files.indices), "settings": settings], files, tools)
    }

    private static let months: Set<String> = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "mac", "pdf", "finder"]

    private static func check(_ reply: [String: Any], _ files: [URL], _ tools: [Registry.Tool]) throws -> Answer {
        try Asker.check(JSONSerialization.data(withJSONObject: ["files": [Int](), "settings": [Any](), "choices": [String]()].merging(reply) { $1 }), files: files, tools: tools)
    }
}
