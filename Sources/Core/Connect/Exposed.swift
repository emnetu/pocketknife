import Foundation
import Registry

extension JSON {
    static func map(_ pairs: KeyValuePairs<String, JSON>) -> JSON { .object(pairs.map { .init(key: $0.key, value: $0.value) }) }
    static func whole(_ n: Int) -> JSON { .number(String(n)) }
    static func real(_ n: Double) -> JSON { n == n.rounded() && abs(n) < 1e15 ? .number(String(Int(n))) : .number(String(n)) }
    static func strings(_ list: [String]) -> JSON { .array(list.map(JSON.string)) }
    subscript(_ key: String) -> JSON? { if case .object(let pairs) = self { pairs.last { $0.key == key }?.value } else { nil } }
    var text: String? { if case .string(let v) = self { v } else { nil } }
    var number: Double? { if case .number(let v) = self { Double(v) } else { nil } }
    var flag: Bool? { if case .flag(let v) = self { v } else { nil } }
    var list: [JSON]? { if case .array(let v) = self { v } else { nil } }
    var pairs: [Pair]? { if case .object(let v) = self { v } else { nil } }
}

/// One thing another AI app may ask for. Those that work on files take their settings, and the values allowed in them, from the tool registry.
struct Exposed: Sendable {
    enum Job: Sendable {
        /// Tools from the registry. With several, the kind of file decides which one runs.
        case tools([String])
        case duplicates, storage, cleanup, status
    }
    let name: String, title: String, about: String, job: Job

    /// This list is everything. A tool that isn't on it can't be reached, whatever it's called in a request.
    /// Left out on purpose: text and developer tools, which an AI does itself, and anything with a password, the clipboard, permissions or a setting of this Mac.
    static let all: [Exposed] = [
        .init(name: "convert_files", title: "Convert Files", about: "Convert images, videos, audio, documents, slides, sheets or PDF pages to another format. Images: jpeg, png, heic, webp, pdf, tiff. Videos: mp4, mov, webm, gif, or mp3 for just the sound. Audio: mp3, m4a, wav, flac. Documents: pdf, docx, markdown, txt, html, rtf. PowerPoint, Excel and CSV: pdf. PDFs: png or jpeg, one picture a page.",
              job: .tools(["convert-images", "convert-video", "convert-audio", "convert-documents", "office-to-pdf", "pdf-to-images"])),
        .init(name: "compress_files", title: "Compress Files", about: "Make videos, images, audio or PDFs smaller. With under_mb, each file lands just under that size, such as 25 for a 25 MB limit. It says so if that would ruin the file.",
              job: .tools(["compress-video", "compress-images", "compress-audio", "compress-pdf"])),
        .init(name: "upscale_image", title: "Upscale Image", about: "Make images larger and sharper with a model on this Mac. Can take a minute or more.", job: .tools(["upscale-image"])),
        .init(name: "remove_background", title: "Remove Background", about: "Cut the subject out of images. Saves a PNG with a clear background.", job: .tools(["remove-background"])),
        .init(name: "blur_faces", title: "Blur Faces", about: "Find every face in photos and cover it so it can't be recovered. Detection can miss a face, so tell the person to look before sharing.", job: .tools(["blur-faces"])),
        .init(name: "resize_images", title: "Resize Images", about: "Make images smaller in pixels, with the same proportions.", job: .tools(["resize-images"])),
        .init(name: "remove_metadata", title: "Remove Metadata", about: "Save copies of images or videos without the place, camera and other hidden details.", job: .tools(["remove-metadata"])),
        .init(name: "trim", title: "Trim", about: "Keep one part of a video or audio file, from start to end in seconds.", job: .tools(["trim-video", "trim-audio"])),
        .init(name: "merge_files", title: "Merge Files", about: "Join PDFs and images into one PDF, or videos into one video, in the order given.", job: .tools(["merge-pdfs", "merge-videos"])),
        .init(name: "burn_subtitles", title: "Burn In Subtitles", about: "Draw captions onto a video for good. Give one video and one SRT or VTT file, which transcribe can make.", job: .tools(["burn-subtitles"])),
        .init(name: "clean_audio", title: "Clean Up Audio", about: "Lower background noise and even out the volume of audio or a video's sound.", job: .tools(["clean-audio"])),
        .init(name: "extract_text", title: "Extract Text", about: "Read the text in photos, scans, screenshots and PDFs with Apple's recognition on this Mac. The text comes back to you, unless save_file is true.", job: .tools(["extract-text"])),
        .init(name: "transcribe", title: "Transcribe", about: "Turn speech in audio or video into text or subtitles, on this Mac. The words come back to you, unless save_file is true. Long recordings take minutes.", job: .tools(["transcribe"])),
        .init(name: "split_pdf", title: "Split PDF", about: "Cut a PDF into several smaller ones.", job: .tools(["split-pdf"])),
        .init(name: "searchable_pdf", title: "Make PDF Searchable", about: "Add selectable, searchable text to a scanned PDF.", job: .tools(["searchable-pdf"])),
        .init(name: "find_duplicates", title: "Find Duplicates", about: "Find files in a folder that are exactly the same, compared byte for byte. Changes nothing. To remove extras, pass them to suggest_cleanup with copy_of set to the one being kept.", job: .duplicates),
        .init(name: "storage_report", title: "Storage Report", about: "List the largest folders and files in a folder. Changes nothing.", job: .storage),
        .init(name: "suggest_cleanup", title: "Suggest a Cleanup", about: "Suggest files to move to the Trash. This never moves anything. It makes a list that waits in Pocketknife, where the person looks at it and decides. You can't approve it, and suggesting again doesn't either. Tell the person to open Pocketknife.", job: .cleanup),
        .init(name: "check_status", title: "Check Status", about: "See how a job that's still running is doing, or what the person decided about a suggested cleanup. Asking doesn't hurry or approve anything.", job: .status),
    ]
    static func find(_ name: String) -> Exposed? { all.first { $0.name == name } }

    var tools: [Tool] { if case .tools(let ids) = job { ids.compactMap(Tools.find) } else { [] } }
    /// Tools whose result is words. They come back as words, or go into a file and stay out of the answer.
    var givesWords: Bool { ["extract_text", "transcribe"].contains(name) }

    /// What the registry calls it, and what it's called here, where there's no control beside it to explain it.
    private static let names = ["target": "under_mb"]
    /// Models other than the built-in one are downloads of several gigabytes that the person picks in the app.
    private static let hidden: Set<String> = ["model"]
    /// The settings of all its tools. A secret or an edit made by hand never gets this far.
    var settings: [(name: String, setting: Setting)] {
        var all: [(name: String, setting: Setting)] = []
        for setting in tools.flatMap(\.settings) where !setting.isSecret && !Self.hidden.contains(setting.id) {
            let name = Self.names[setting.id] ?? setting.id
            if let i = all.firstIndex(where: { $0.name == name }) {
                // The same setting in two tools, such as the format, offers what either does. Each tool still checks its own.
                if case .choice(let had) = all[i].setting.control, case .choice(let more) = setting.control { all[i].setting = Setting(setting.id, setting.title, .choice(had + more.filter { !had.contains($0) }), initial: all[i].setting.initial) }
            } else { all.append((name, setting)) }
        }
        return all
    }

    // MARK: What the AI app is told

    var described: JSON {
        var properties: [JSON.Pair] = [], required: [String] = []
        func add(_ name: String, _ value: JSON, needed: Bool = false) { properties.append(.init(key: name, value: value)); if needed { required.append(name) } }
        func text(_ about: String) -> JSON { .map(["type": .string("string"), "description": .string(about)]) }
        func switched(_ about: String) -> JSON { .map(["type": .string("boolean"), "description": .string(about)]) }
        switch job {
        case .tools:
            add("files", .map(["type": .string("array"), "items": .map(["type": .string("string")]), "minItems": .whole(tools.map(\.minimumFiles).min() ?? 1), "maxItems": .whole(Request.mostFiles), "description": .string("Full paths of files on this Mac.")]), needed: true)
            for (name, setting) in settings { let isNeeded = name == "format"; add(name, Self.schema(name, setting, showsDefault: tools.count == 1), needed: isNeeded) }
            if name == "trim" {
                add("start", .map(["type": .string("number"), "minimum": .whole(0), "description": .string("Where the part to keep begins, in seconds.")]), needed: true)
                add("end", .map(["type": .string("number"), "minimum": .whole(0), "description": .string("Where it ends, in seconds.")]), needed: true)
            }
            if givesWords { add("save_file", switched("Save the words as a new file and return only where it is, so they aren't sent to you. Default false.")) }
            add("save_to", text("Full path of an existing folder for the new files. Leave out to save next to each original."))
        case .duplicates: add("folder", text("Full path of the folder to look in."), needed: true)
        case .storage: add("folder", text("Full path of the folder to measure."), needed: true)
        case .cleanup:
            add("files", .map(["type": .string("array"), "minItems": .whole(1), "maxItems": .whole(Plans.mostFiles), "items": .map([
                "type": .string("object"), "properties": .map(["path": text("Full path of the file."), "copy_of": text("Full path of an identical file that stays, if there is one.")]), "required": .strings(["path"]), "additionalProperties": .flag(false)])]), needed: true)
            add("reason", text("Why these could go, in one short sentence the person will read."), needed: true)
        case .status:
            add("id", text("The id you were given."), needed: true)
            add("stop", switched("Stop a running job. It can't do anything to a suggested cleanup."))
        }
        return .map(["name": .string(name), "title": .string(title), "description": .string(about),
                     "inputSchema": .map(["type": .string("object"), "properties": .object(properties), "required": .strings(required), "additionalProperties": .flag(false)]),
                     "annotations": .map(["title": .string(title), "readOnlyHint": .flag(isReadOnly), "destructiveHint": .flag(false), "idempotentHint": .flag(isReadOnly), "openWorldHint": .flag(false)])])
    }
    private var isReadOnly: Bool { switch job { case .duplicates, .storage, .status: true; default: false } }

    private static func schema(_ name: String, _ setting: Setting, showsDefault: Bool) -> JSON {
        var pairs: [JSON.Pair] = [], about = setting.title
        switch setting.control {
        case .choice(let options):
            pairs = [.init(key: "type", value: .string("string")), .init(key: "enum", value: .strings(options.map(\.id)))]
            let named = options.filter { $0.title.lowercased() != $0.id.lowercased() }
            if !named.isEmpty, name != "format" { about += ": " + named.map { "\($0.id) is \($0.title)" }.joined(separator: ", ") }
        case .range(let range, _, let unit):
            pairs = [.init(key: "type", value: .string("number")), .init(key: "minimum", value: .real(range.lowerBound)), .init(key: "maximum", value: .real(range.upperBound))]
            if unit == "%" { about += ", where 1 is 100%" }
        case .size:
            pairs = [.init(key: "type", value: .string("number")), .init(key: "exclusiveMinimum", value: .whole(0))]
            about = "The size each file must stay under, in megabytes of 1,000,000 bytes. Leave out for a sensible smaller size"
        case .toggle: pairs = [.init(key: "type", value: .string("boolean"))]
        case .words, .edits: pairs = [.init(key: "type", value: .string("string"))]
        }
        pairs.append(.init(key: "description", value: .string(about + ".")))
        if showsDefault, name != "under_mb" {
            switch setting.initial { case .text(let v) where !v.isEmpty: pairs.append(.init(key: "default", value: .string(v))); case .flag(let v): pairs.append(.init(key: "default", value: .flag(v))); case .number(let v): pairs.append(.init(key: "default", value: .real(v))); default: break }
        }
        return .object(pairs)
    }
}

/// A request for work on files, checked before anything is opened. Anything it doesn't know is an error, never ignored.
struct Request: Sendable {
    static let mostFiles = 100
    struct Piece: Sendable { let tool: Tool, files: [URL], settings: SettingValues }
    let pieces: [Piece], destination: Destination, returnsWords: Bool
    /// Files already under the size asked for. They stay as they are.
    var small: [URL] = []

    init(_ exposed: Exposed, _ arguments: JSON, limits: Limits) throws {
        guard let pairs = arguments.pairs else { throw Problem("The arguments have to be an object.") }
        let own = Dictionary(uniqueKeysWithValues: exposed.settings.map { ($0.name, $0.setting) })
        var given: [(Setting, SettingValue)] = [], files: [URL] = [], start: Double?, end: Double?, saves = false, folder: URL?
        guard Set(pairs.map(\.key)).count == pairs.count else { throw Problem("An argument was given twice.") }
        for pair in pairs {
            switch pair.key {
            case "files":
                guard let list = pair.value.list, !list.isEmpty else { throw Problem("files has to be a list of full paths.") }
                guard list.count <= Self.mostFiles else { throw Problem("That's \(list.count) files. Send at most \(Self.mostFiles) at a time.") }
                files = try list.map { item in guard let path = item.text else { throw Problem("files has to be a list of full paths.") }; return try Self.file(path) }
            case "save_to":
                guard let path = pair.value.text else { throw Problem("save_to has to be the full path of a folder.") }
                let place = try Self.address(path)
                if let why = limits.refusal(into: place) { throw Problem("Nothing can be saved in “\(place.lastPathComponent)”. \(why)") }
                folder = place
            case "save_file" where exposed.givesWords:
                guard let on = pair.value.flag else { throw Problem("save_file is true or false.") }
                saves = on
            case "start" where exposed.name == "trim": start = pair.value.number
            case "end" where exposed.name == "trim": end = pair.value.number
            default:
                guard let setting = own[pair.key] else { throw Problem("\(exposed.name) has no “\(pair.key.prefix(40))”.") }
                let value: SettingValue? = switch pair.value { case .string(let v): .text(v); case .number: pair.value.number.map(SettingValue.number); case .flag(let v): .flag(v); default: nil }
                guard let value, setting.allows(value) else { throw Problem("\(pair.key) can't be \(pair.value.written(indent: nil).prefix(60)).") }
                given.append((setting, value))
            }
        }
        guard !files.isEmpty else { throw Problem("files is missing.") }
        if own["format"] != nil, !pairs.contains(where: { $0.key == "format" }) { throw Problem("format is missing.") }
        // One and the same file twice would only make the same thing twice.
        let isOrdered = exposed.name == "merge_files"
        if !isOrdered { var seen = Set<String>(); files = files.filter { seen.insert($0.path).inserted } }

        if exposed.name == "trim" {
            guard let start, let end, start.isFinite, end.isFinite, start >= 0, end > start else { throw Problem("start and end are in seconds, and end comes after start.") }
            given.append((Setting("edits", "", .edits, initial: .text("")), Edits(keep: [.init(start, end)]).setting))
        }
        let tools = exposed.tools
        func piece(_ tool: Tool, _ files: [URL]) throws -> Piece {
            var values: SettingValues = [:]
            for (setting, value) in given {
                guard tool.settings.contains(where: { $0.id == setting.id && $0.allows(value) }) else {
                    let allowed = tool.settings.first { $0.id == setting.id }.flatMap { if case .choice(let o) = $0.control { o.map(\.id).joined(separator: ", ") } else { nil } }
                    let name = exposed.settings.first { $0.setting.id == setting.id }?.name ?? setting.id
                    throw Problem("“\(files[0].lastPathComponent)” can't use \(name) \(value.said)." + (allowed.map { " It can use: \($0)." } ?? ""))
                }
                values[setting.id] = value
            }
            return Piece(tool: tool, files: files, settings: tool.settled(values, for: files.map(\.weight)))
        }
        if tools.contains(where: \.joins) || tools.contains(where: \.isPair) {
            guard let tool = tools.first(where: { $0.takes(files.map(FileKind.init(url:))) }) else { throw Problem("\(exposed.name) can't use these files together. \(exposed.about)") }
            pieces = [try piece(tool, files)]
        } else {
            var made: [Piece] = [], left: [URL] = []
            for file in files {
                guard let tool = tools.first(where: { $0.takes([FileKind(url: file)]) }) else { throw Problem("\(exposed.name) can't use “\(file.lastPathComponent)”.") }
                let one = try piece(tool, [file])
                if let size = tool.target(in: Dictionary(uniqueKeysWithValues: given.map { ($0.0.id, $0.1) })), file.weight < TargetSize.bytes(size) { left.append(file) } else { made.append(one) }
            }
            pieces = made; small = left
        }
        returnsWords = exposed.givesWords && !saves
        destination = folder.map(Destination.folder) ?? .besideOriginal
        if returnsWords, folder != nil { throw Problem("save_to needs save_file to be true.") }
    }

    /// A full path. The AI app's own current folder means nothing here, so a short one isn't guessed at.
    static func address(_ raw: String) throws -> URL {
        let path = raw.hasPrefix("~/") || raw == "~" ? URL.homeDirectory.path + raw.dropFirst() : raw
        guard path.hasPrefix("/"), !path.contains("\0"), path.utf8.count < Int(PATH_MAX) else { throw Problem("“\(raw.prefix(80))” isn't a full path. Paths start with / or ~/.") }
        return URL(fileURLWithPath: path).standardizedFileURL
    }
    static func file(_ raw: String) throws -> URL {
        let url = try address(raw); var info = stat()
        guard stat(url.path, &info) == 0 else { throw Problem(errno == EACCES || errno == EPERM ? "macOS doesn't let this app read “\(url.lastPathComponent)”." : "There's no file at \(url.path).") }
        guard info.st_mode & S_IFMT == S_IFREG else { throw Problem("“\(url.lastPathComponent)” isn't a single file.") }
        return url
    }
}

extension SettingValue {
    fileprivate var said: String { switch self { case .text(let v): String(v.prefix(40)); case .number(let v): "\(v)"; case .flag(let v): "\(v)" } }
}
