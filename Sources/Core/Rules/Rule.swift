import Foundation
import Registry

/// Something Pocketknife keeps doing by itself, after the person has seen it and said yes.
public struct Rule: Codable, Identifiable, Equatable, Sendable {
    /// Which new things it's about.
    public struct Match: Codable, Equatable, Sendable {
        public enum What: String, Codable, CaseIterable, Sendable { case anything, files, folders, projects, repositories }
        public var what = What.anything
        public var kinds: [FileQuery.Kind] = []
        /// In lower case, without the dot.
        public var endings: [String] = []
        /// At least one of these has to be in the name.
        public var words: [String] = []
        public init(what: What = .anything, kinds: [FileQuery.Kind] = [], endings: [String] = [], words: [String] = []) { self.what = what; self.kinds = kinds; self.endings = endings; self.words = words }
    }
    public enum Action: Codable, Equatable, Sendable {
        /// Always the same folder. `makes` when it wasn't there yet, so the first move makes it.
        case move(to: URL, makes: Bool)
        /// One of the app's own tools. `replaces` when the original goes to the Trash once the new file is in place.
        case tool(id: String, settings: SettingValues, replaces: Bool)
        /// A name from what's in the file, when its own says nothing. Read on this Mac, whoever is connected.
        case name
        /// Someone has to judge where each thing belongs: the AI, or plain rules on this Mac when nothing is connected.
        case sort
    }
    /// Where the person put something the rule wasn't sure about. Nil when they said to leave it.
    public struct Choice: Codable, Equatable, Sendable {
        public let name: String, kind: String, ending: String, to: URL?
    }

    public let id: UUID
    /// What the person typed.
    public var words: String
    public var name: String
    public var folders: [URL]
    public var match: Match
    public var action: Action
    public var isPaused = false
    /// Why it paused itself. Nil when the person did.
    public var trouble: String?
    /// Times it failed in a row.
    var failures = 0
    public internal(set) var choices: [Choice] = []
    public internal(set) var count = 0
    public let created: Date

    public init(id: UUID = UUID(), words: String, name: String, folders: [URL], match: Match = Match(), action: Action, created: Date = .now) {
        self.id = id; self.words = words; self.name = name; self.folders = folders; self.match = match; self.action = action; self.created = created
    }

    public var isFixed: Bool { action != .sort }
    static let mostFailures = 3
    /// Asking the AI fails for passing reasons, so it's tried over two hours or so.
    static let mostAsks = 5
}

// MARK: What a tool may do on its own

extension Rule {
    /// Tools that take one file, need no choices made while they run, and are safe to repeat.
    static let tools: Set<String> = ["convert-images", "compress-images", "resize-images", "remove-background", "remove-metadata", "upscale-image", "images-to-pdf", "scan-document",
        "convert-video", "compress-video", "video-to-gif", "mute-video", "extract-audio", "convert-audio", "compress-audio", "clean-audio",
        "compress-pdf", "searchable-pdf", "pdf-to-word", "pdf-to-images", "convert-documents", "word-to-pdf", "office-to-pdf", "extract-text", "transcribe", "unzip"]
    public static var usable: [Tool] { Tools.ready.filter { tools.contains($0.id) && Engines.engine(for: $0) != nil } }
    /// Where the new file is the old one in another form. The rest keep the original unless the person says otherwise.
    public static func replacesByDefault(_ tool: String) -> Bool { ["convert-images", "convert-video", "convert-audio", "searchable-pdf"].contains(tool) }
}

// MARK: Matching

extension Rule.Match {
    func takes(_ item: Arrival) -> Bool {
        switch what {
        case .anything: break
        case .files: if item.isFolder { return false }
        case .folders: if !item.isFolder { return false }
        case .projects: if item.project == nil { return false }
        case .repositories: if item.project?.isRepository != true { return false }
        }
        let ending = item.url.pathExtension.lowercased()
        if !endings.isEmpty, item.isFolder || !endings.contains(ending) { return false }
        if !kinds.isEmpty, item.isFolder || FileQuery.kinds(of: item.url.path).isDisjoint(with: kinds) { return false }
        let name = item.url.lastPathComponent.lowercased()
        return words.isEmpty || words.contains { name.contains($0.lowercased()) }
    }
}

extension Rule {
    /// Whether this is for it at all. A tool also has to take that kind of file, and not one that's already what it makes.
    func takes(_ item: Arrival) -> Bool {
        guard match.takes(item) else { return false }
        if action == .name { return !item.isFolder && NameIdeas.reads(item.url) }
        guard case .tool(let id, let settings, _) = action else { return true }
        guard !item.isFolder, let tool = Tools.find(id), tool.takes([FileKind(url: item.url)]) else { return false }
        return settings["format"]?.text.flatMap(Format.init)?.matches(item.url.pathExtension) != true
    }

    // MARK: In words

    /// "HEIC and PNG files", for the card.
    public var things: String {
        let kinds = match.kinds.map { kind in switch kind { case .image: "pictures"; case .video: "videos"; case .audio: "sound files"; case .pdf: "PDFs"; case .document: "documents"; case .installer: "installers"; case .archive: "archives"; case .screenshot: "screenshots" } }
        var text = match.endings.isEmpty ? kinds.isEmpty ? { switch match.what { case .anything: "everything new"; case .files: "files"; case .folders: "folders"; case .projects: "projects"; case .repositories: "Git repositories" } }() : kinds.formatted(.list(type: .and))
            : match.endings.map { $0.uppercased() }.formatted(.list(type: .and)) + " files"
        if case .tool(let id, _, _) = action, match.endings.isEmpty, kinds.isEmpty, let tool = Tools.find(id) {
            text = tool.accepts.sorted { $0.rawValue < $1.rawValue }.map { $0.counted(2).drop { !$0.isLetter } }.map(String.init).formatted(.list(type: .and))
        }
        if action == .name, text == "everything new" || text == "files" { text = "documents and pictures" }
        if !match.words.isEmpty { text += " with " + match.words.map { "“\($0)”" }.formatted(.list(type: .or)) + " in the name" }
        return text
    }
    /// "Downloads and Desktop"
    public var places: String { folders.map(\.lastPathComponent).formatted(.list(type: .and)) }
    /// What it does with them, as a sentence.
    public var does: String {
        switch action {
        case .move(let to, let makes): return "Move to \(to.lastPathComponent)" + (makes ? ", a new folder" : "")
        case .tool(let id, let settings, let replaces):
            guard let tool = Tools.find(id) else { return "A tool that isn’t here any more" }
            let format = settings["format"]?.text.flatMap(Format.init).map { "Convert to \($0.title)" }
            return (tool.name.hasPrefix("Convert") ? format ?? tool.name : tool.name) + (replaces ? ", and put the original in the Trash" : ", and keep the original")
        case .name: return "Name each one by what’s in it, if its name says nothing"
        case .sort: return "Put each one where it belongs"
        }
    }
}
