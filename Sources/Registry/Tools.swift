import Foundation

public enum ToolCategory: String, CaseIterable, Codable, Sendable {
    case video, audio, images, docs, text, files, mac, developer
    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// Everything the app knows about a tool. The Finder menu, menu bar, window, search and AI all read this.
public struct Tool: Identifiable, Sendable {
    public enum Place: Sendable { case finder, menuBar, window }
    public enum Status: Sendable { case ready, building }
    public enum Engine: String, Sendable { case apple, ffmpeg, disk, ai, recorder, text, mac, language, own, panel }

    public let id: String, name: String, summary: String
    public let category: ToolCategory
    public let accepts: Set<FileKind>
    public let minimumFiles: Int
    public let engine: Engine
    public let places: Set<Place>
    public let settings: [Setting]
    /// The verb on the run button, which the finished job repeats.
    public let verb: String
    /// Building tools never reach the interface.
    /// Whether the whole selection makes one result, rather than one for each file.
    public let joins: Bool
    public let status: Status

    public func takes(_ kinds: [FileKind]) -> Bool {
        guard !accepts.isEmpty, kinds.count >= minimumFiles, kinds.allSatisfy(accepts.contains) else { return false }
        // A video and the one thing going into it.
        return !isPair || kinds.count == 2 && Set(kinds) == accepts
    }

    public var isPair: Bool { ["replace-audio", "burn-subtitles"].contains(id) }

    /// Conversions run on their own. The rest need the window, because people review something first.
    public var runsInQueue: Bool { (engine == .apple || engine == .ffmpeg) && !needsWords }
    /// It can't start until something has been typed, such as a password.
    public var needsWords: Bool { hasEditor || settings.contains { if case .words = $0.control { $0.initial == .text("") } else { false } } }
    /// The tool this one is a tab of. The app shows, counts and browses the panel, and search still finds the tab.
    public var panel: String? { category == .developer && engine != .panel ? "developer" : nil }
    /// It has an editor of its own in the window, such as Trim.
    public var hasEditor: Bool { settings.contains { $0.control == .edits } }

    public var defaults: SettingValues { Dictionary(uniqueKeysWithValues: settings.map { ($0.id, $0.initial) }) }

    /// The settings that make a difference with these values. The width of a GIF means nothing for an MP4.
    public func shown(_ values: SettingValues) -> [Setting] {
        let format = (values["format"] ?? defaults["format"])?.text
        return settings.filter { $0.only == nil || $0.only?.rawValue == format }
    }

    public struct BadSetting: Error, Equatable { public let id: String }

    /// Fills in what’s missing and refuses anything this tool doesn't offer.
    public func checked(_ values: SettingValues) throws -> SettingValues {
        var result = defaults
        for (id, value) in values {
            guard let setting = settings.first(where: { $0.id == id }), setting.allows(value) else { throw BadSetting(id: id) }
            result[id] = value
        }
        return result
    }
}

public enum Tools {
    public static let all: [Tool] = [
        tool("record-screen", "Record Screen", "Zooms in on every click", .video, [], .recorder, [.menuBar, .window],
             [Setting("format", "Save as", .choice([.init("mp4", "MP4"), .init("gif", "GIF")]), initial: .text("mp4")), Setting("size", "Size", .choice([.init("hd", "1080p"), .init("4k", "4K")]), initial: .text("hd"))], verb: "Record", .ready),
        tool("trim-video", "Trim Video", "Keep only the good part", .video, [.video], .ffmpeg, everywhere,
             [edits, Setting("quick", "Faster, but cuts less exactly", .toggle, initial: .flag(false))], verb: "Save", .ready),
        tool("compress-video", "Compress Video", "Down to the size you choose", .video, [.video], .ffmpeg, everywhere,
             [target([5, 10, 25, 50, 100, 500]), Setting("compatible", "Plays on older devices", .toggle, initial: .flag(false))], verb: "Compress", .ready),
        tool("convert-video", "Convert Video", "MP4, MOV, WebM or GIF", .video, [.video], .ffmpeg, [.menuBar, .window], [format([.mp4, .mov, .gif, .mp3, .webm]), choice("width", "GIF width", gifWidths, first: "720", only: .gif)], verb: "Convert", .ready),
        tool("video-to-gif", "Video to GIF", "A loop, ready to paste", .video, [.video], .ffmpeg, everywhere,
             [choice("width", "Width", gifWidths, first: "720"), choice("fps", "Frames a second", ["10": "10", "15": "15", "25": "25"], first: "15")], verb: "Make GIF", .ready),
        tool("trim-audio", "Trim Audio", "Cut a recording down", .audio, [.audio], .ffmpeg, everywhere, [edits], verb: "Save", .ready),
        tool("extract-audio", "Extract Audio", "Save just the sound", .audio, [.video], .ffmpeg, everywhere, [format([.m4a, .mp3, .wav, .flac])], verb: "Extract", .ready),
        tool("mute-video", "Mute Video", "The same video, silent", .video, [.video], .ffmpeg, everywhere, verb: "Mute", .ready),
        tool("change-speed", "Change Speed", "Same voices, new speed", .video, [.video, .audio], .ffmpeg, [.menuBar, .window],
             [choice("speed", "Speed", ["0.25": "0.25x", "0.5": "0.5x", "0.75": "0.75x", "1.25": "1.25x", "1.5": "1.5x", "2": "2x", "4": "4x"], first: "1.5")], verb: "Change Speed", .ready),
        tool("resize-video", "Resize & Rotate Video", "New size, shape or direction", .video, [.video], .ffmpeg, [.menuBar, .window],
             [choice("size", "Size", ["keep": "Keep", "2160": "4K", "1080": "1080p", "720": "720p", "480": "480p"], first: "1080"), choice("shape", "Crop to", ["keep": "Keep", "wide": "16:9", "square": "Square", "tall": "9:16", "post": "4:5"]), choice("turn", "Turn", ["none": "Leave", "left": "Left", "right": "Right", "half": "Half turn", "mirror": "Mirror"])], verb: "Save Video", .ready),
        tool("merge-videos", "Merge Videos", "Clips joined end to end", .video, [.video], .ffmpeg, everywhere,
             [choice("size", "Size", ["largest": "Largest clip", "2160": "4K", "1080": "1080p", "720": "720p"])], minimum: 2, verb: "Merge", .ready),
        tool("replace-audio", "Replace Audio", "New sound for a video", .video, [.video, .audio], .ffmpeg, everywhere,
             [Setting("keep", "Keep the old sound underneath", .toggle, initial: .flag(false))], minimum: 2, verb: "Replace Sound", .ready),
        tool("extract-frames", "Extract Frames", "Stills from a video", .video, [.video], .ffmpeg, [.menuBar, .window],
             [choice("every", "One picture every", ["0.5": "Half second", "1": "Second", "5": "5 seconds", "10": "10 seconds", "60": "Minute"], first: "1")], verb: "Save Pictures", .ready),
        tool("burn-subtitles", "Burn In Subtitles", "Captions that always show", .video, [.video, .subtitle], .apple, everywhere,
             [choice("size", "Text size", ["small": "Small", "medium": "Medium", "large": "Large"], first: "medium")], minimum: 2, verb: "Add Subtitles", .ready),
        tool("convert-audio", "Convert Audio", "MP3, M4A, WAV or FLAC", .audio, [.audio], .ffmpeg, [.menuBar, .window], [format([.mp3, .m4a, .wav, .flac])], verb: "Convert", .ready),
        tool("compress-audio", "Compress Audio", "Sound files, down to size", .audio, [.audio], .ffmpeg, everywhere, [target([1, 2, 5, 10, 25, 50])], verb: "Compress", .ready),
        tool("clean-audio", "Clean Up Audio", "Less noise, even volume", .audio, [.audio, .video], .ffmpeg, everywhere,
             [choice("strength", "Noise removal", ["light": "Light", "medium": "Medium", "strong": "Strong"], first: "medium")], verb: "Clean Up", .ready),
        tool("mark-up", "Mark Up", "Arrows, boxes and words", .images, [.image], .apple, everywhere, [edits], verb: "Save", .ready),
        tool("redact", "Redact", "Cover it up for good", .docs, [.image, .pdf], .apple, [.menuBar, .window], [edits], verb: "Save", .ready),
        tool("convert-images", "Convert Images", "JPEG, PNG, HEIC, WebP or PDF", .images, [.image], .apple, [.menuBar, .window],
             [format([.jpeg, .png, .heic, .webp, .pdf, .tiff]), Setting("quality", "Quality", .range(0.4...1, step: 0.05, unit: "%"), initial: .number(0.85))], verb: "Convert", .ready),
        tool("upscale-image", "Upscale Image", "Larger and sharper, to 4K", .images, [.image], .apple, everywhere,
             [choice("size", "Make it", ["2x": "2x", "4k": "4K", "max": "Max"], first: "4k"), Setting("model", "Model", .words(hint: "fast"), initial: .text("fast"))], verb: "Upscale", .ready),
        tool("compress-images", "Compress Images", "Under the size you need", .images, [.image], .apple, everywhere,
             [target([0.5, 1, 2, 5, 10, 25])], verb: "Compress", .ready),
        tool("remove-background", "Remove Background", "Lift the subject out", .images, [.image], .apple, everywhere,
             [Setting("trim", "Trim to the subject", .toggle, initial: .flag(false))], verb: "Remove Background", .ready),
        tool("resize-images", "Resize Images", "Smaller, same proportions", .images, [.image], .apple, everywhere,
             [choice("size", "Longest side", ["half": "Half", "quarter": "Quarter", "2560": "2560", "1920": "1920", "1280": "1280", "800": "800", "400": "400"], first: "half")], verb: "Resize", .ready),
        tool("organize-pdf", "Organize PDF", "Reorder or remove pages", .docs, [.pdf], .apple, everywhere, [edits, Setting("part", "Only the pages chosen", .toggle, initial: .flag(false))], verb: "Save", .ready),
        tool("fill-sign", "Fill & Sign", "Forms, ticks and signature", .docs, [.pdf], .apple, everywhere,
             [edits, Setting("flatten", "Lock the answers in", .toggle, initial: .flag(true))], verb: "Save", .ready),
        tool("merge-pdfs", "Merge PDFs", "Several files, one document", .docs, [.pdf, .image], .apple, everywhere, minimum: 2, verb: "Merge", .ready),
        tool("images-to-pdf", "Images to PDF", "One page for each picture", .docs, [.image], .apple, everywhere,
             [choice("page", "Page size", ["fit": "Match the picture", "a4": "A4", "letter": "US Letter"])], joins: true, verb: "Make PDF", .ready),
        tool("pdf-to-images", "PDF to Images", "Every page as a picture", .docs, [.pdf], .apple, [.menuBar, .window],
             [format([.png, .jpeg]), choice("dpi", "Sharpness", ["72": "Screen", "150": "Good", "300": "Print"], first: "150")], verb: "Convert", .ready),
        tool("rotate-images", "Rotate Images", "Turn or mirror pictures", .images, [.image], .apple, [.menuBar, .window],
             [choice("turn", "Turn", ["right": "Right", "left": "Left", "half": "Half turn", "mirror": "Mirror", "flip": "Upside down"])], verb: "Turn", .ready),
        tool("remove-metadata", "Remove Metadata", "No place or camera inside", .images, [.image, .video], .apple, [.menuBar, .window], verb: "Remove Details", .ready),
        tool("blur-faces", "Blur Faces", "Every face it finds", .images, [.image], .apple, [.menuBar, .window],
             [choice("style", "Cover with", ["blur": "Blur", "solid": "Solid shape"])], verb: "Blur Faces", .ready),
        tool("beautify-screenshot", "Beautify Screenshot", "Color and a soft shadow", .images, [.image], .apple, [.menuBar, .window],
             [choice("backdrop", "Background", ["green": "Green", "blue": "Blue", "orange": "Orange", "pink": "Pink", "amber": "Amber", "foam": "Light", "night": "Dark"]), Setting("space", "Space around", .range(0.02...0.2, step: 0.01, unit: "%"), initial: .number(0.08))], verb: "Beautify", .ready),
        tool("watermark", "Watermark", "Your name on every picture", .images, [.image], .apple, [.menuBar, .window],
             [Setting("words", "Text", .words(hint: "Your name"), initial: .text("")), choice("place", "Where", ["corner": "Corner", "middle": "Middle", "tiled": "All over"]), Setting("strength", "Strength", .range(0.1...1, step: 0.05, unit: "%"), initial: .number(0.5))], verb: "Add Watermark", .ready),
        tool("compress-pdf", "Compress PDF", "Lighter pictures, sharp text", .docs, [.pdf], .apple, everywhere, [target([1, 2, 5, 10, 25, 50])], verb: "Compress", .ready),
        tool("split-pdf", "Split PDF", "One document into several", .docs, [.pdf], .apple, everywhere,
             [choice("every", "New file every", ["1": "Page", "2": "2 pages", "5": "5 pages", "10": "10 pages", "half": "Half"])], verb: "Split", .ready),
        tool("searchable-pdf", "Make PDF Searchable", "Find words in a scan", .docs, [.pdf], .apple, everywhere, verb: "Make Searchable", .ready),
        tool("pdf-to-word", "PDF to Word", "Editable words, plain layout", .docs, [.pdf], .apple, [.menuBar, .window], verb: "Make Word File", .ready),
        tool("crop-pdf", "Crop PDF", "Trim wide margins", .docs, [.pdf], .apple, [.menuBar, .window],
             [choice("margin", "Leave", ["none": "No margin", "small": "A little", "wide": "Some"], first: "small")], verb: "Crop", .ready),
        tool("scan-document", "Scan Document", "Paper to a flat PDF", .docs, [.image], .apple, [.menuBar, .window],
             [choice("look", "Look", ["paper": "Clean paper", "colour": "Natural"])], joins: true, verb: "Make Scan", .ready),
        tool("lock-pdf", "Add Password", "Lock a PDF", .docs, [.pdf], .apple, [.finder, .menuBar, .window], [Setting("password", "Password", .words(hint: "At least 4 characters", secret: true), initial: .text(""))], verb: "Lock", .ready),
        tool("unlock-pdf", "Remove Password", "When you know the password", .docs, [.pdf], .apple, [.menuBar, .window], [Setting("password", "Its password", .words(hint: "Password", secret: true), initial: .text(""))], verb: "Unlock", .ready),
        tool("convert-documents", "Convert Documents", "Word, text, Markdown and HTML", .docs, [.document], .apple, [.menuBar, .window], [format([.pdf, .docx, .markdown, .txt, .html, .rtf])], verb: "Convert", .ready),
        tool("word-to-pdf", "Word to PDF", "Ready to send or print", .docs, [.document], .apple, [.menuBar, .window], [format([.pdf])], verb: "Make PDF", .ready),
        tool("office-to-pdf", "PowerPoint & Excel to PDF", "Slides and sheets to send", .docs, [.office], .apple, [.menuBar, .window], [format([.pdf])], verb: "Make PDF", .ready),
        tool("extract-text", "Extract Text", "From photos, scans and PDFs", .docs, [.image, .pdf], .apple, everywhere, verb: "Extract Text", .ready),
        tool("storage-explorer", "Storage Explorer", "See what’s filling the disk", .files, [.folder], .disk, [.menuBar, .window], verb: "Scan", .ready),
        tool("find-duplicates", "Find Duplicates", "Exact copies only", .files, [.folder], .disk, everywhere, verb: "Find Duplicates", .ready),
        tool("archive-projects", "Archive Old Projects", "Pack away old projects", .files, [.folder], .disk, [.menuBar, .window], verb: "Find Projects", .ready),
        tool("unzip", "Unzip", "Open zip, tar, 7z and more", .files, [.archive], .apple, everywhere, verb: "Unzip", .ready),
        tool("screenshot", "Screenshot", "An area, window or screen", .images, [], .own, [.menuBar, .window], verb: "Take", .ready),
        tool("color-picker", "Color Picker", "Any color on screen", .images, [], .own, [.menuBar, .window], verb: "Pick", .ready),
        tool("capture-text", "Capture Text", "Words you can't select", .text, [], .own, [.menuBar, .window], verb: "Capture", .ready),
        tool("record-audio", "Record Audio", "Your voice, as a file", .audio, [], .own, [.menuBar, .window], verb: "Record", .ready),
        tool("download-video", "Download Video", "From a link, onto your Mac", .video, [], .own, [.menuBar, .window], verb: "Download", .ready),
        tool("media-info", "Media Info", "Size, length and what's inside", .video, [.video, .audio, .image], .own, everywhere, verb: "Look", .ready),
        tool("web-to-pdf", "Web Page to PDF", "A page as it looks today", .docs, [], .own, [.menuBar, .window], verb: "Save", .ready),
        tool("batch-rename", "Batch Rename", "New names for many files", .files, Set(FileKind.allCases), .disk, everywhere, verb: "Rename", .ready),
        tool("organize-downloads", "Organize Downloads", "Loose files into tidy folders", .files, [.folder], .disk, [.menuBar, .window], verb: "Look", .ready),
        tool("organize-mac", "Organize My Mac", "One home for every folder", .files, [.folder], .ai, [.menuBar, .window], verb: "Suggest", .ready),
        tool("rules", "Rules", "New files, handled for you", .files, [.folder], .ai, [.menuBar, .window], verb: "Make Rule", .ready),
        tool("zip", "Zip", "One file, easy to send", .files, Set(FileKind.allCases).subtracting([.archive]), .apple, everywhere, joins: true, verb: "Zip", .ready),
        tool("free-up-space", "Free Up Space", "Old files you won't miss", .files, [], .ai, [.menuBar, .window], verb: "Find Files", .ready),
        tool("screenshot-sweep", "Screenshot Sweep", "Clear out old screenshots", .files, [], .ai, [.menuBar, .window], verb: "Find Screenshots", .ready),
        tool("ask", "Ask", "Say what you need", .files, [], .ai, [.menuBar, .window], verb: "Ask", .ready),
        tool("qr-code", "QR Code", "For a link or a note", .files, [], .text, [.menuBar, .window], verb: "Make", .ready),
        tool("transcribe", "Transcribe", "Speech into text or subtitles", .text, [.audio, .video], .apple, everywhere,
             [choice("as", "Save as", ["text": "Text", "srt": "SRT subtitles", "vtt": "VTT subtitles"]),
              choice("language", "Spoken language", ["auto": "This Mac's", "en-US": "English", "es-ES": "Spanish", "fr-FR": "French", "de-DE": "German", "it-IT": "Italian", "pt-BR": "Portuguese", "ja-JP": "Japanese", "ko-KR": "Korean", "zh-CN": "Chinese"])], verb: "Transcribe", .ready),
        tool("summarize", "Summarize", "The main points, in short", .text, [.document, .pdf], .language, [.menuBar, .window], verb: "Summarize", .ready),
        tool("ask-document", "Ask a Document", "Answers, with their source", .text, [.document, .pdf], .language, [.menuBar, .window], verb: "Ask", .ready),
        tool("translate", "Translate", "Without leaving your Mac", .text, [.document, .pdf], .language, [.menuBar, .window], verb: "Translate", .ready),
        tool("text-to-speech", "Text to Speech", "Hear it, or save it as sound", .text, [.document, .pdf], .language, [.menuBar, .window], verb: "Read Out", .ready),
        tool("word-counter", "Word Counter", "Words and time to read", .text, [.document, .pdf], .text, [.menuBar, .window], verb: "Count", .ready),
        tool("case-converter", "Case Converter", "Title, camel, snake and more", .text, [], .text, [.menuBar, .window], verb: "Convert", .ready),
        tool("developer", "Developer", "14 small tools in one place", .developer, Set(FileKind.allCases).subtracting([.folder]), .panel, [.menuBar, .window], verb: "Open", .ready),
        tool("json-formatter", "JSON Formatter", "Tidy it, or find the slip", .developer, [], .text, [.menuBar, .window],
             [choice("indent", "Indent", ["2": "2 spaces", "4": "4 spaces", "tab": "Tabs", "none": "One line"]), Setting("sort", "Sort names", .toggle, initial: .flag(false))], verb: "Format", .ready),
        tool("csv-json", "CSV and JSON", "Turn either into the other", .developer, [], .text, [.menuBar, .window], verb: "Convert", .ready),
        tool("base64", "Base64", "Encode or decode text", .developer, [], .text, [.menuBar, .window],
             [choice("do", "Direction", ["encode": "Encode", "decode": "Decode"]), Setting("web", "Safe for web addresses", .toggle, initial: .flag(false))], verb: "Convert", .ready),
        tool("hash-generator", "Hash Generator", "Check nothing has changed", .developer, Set(FileKind.allCases).subtracting([.folder]), .text, [.menuBar, .window], verb: "Hash", .ready),
        tool("uuid-generator", "UUID Generator", "Random or in time order", .developer, [], .text, [.menuBar, .window],
             [choice("kind", "Kind", ["4": "Random", "7": "In time order"]), Setting("count", "How many", .range(1...50, step: 1, unit: ""), initial: .number(1)), Setting("upper", "Capital letters", .toggle, initial: .flag(false))], verb: "Make", .ready),
        tool("password-generator", "Password Generator", "Long, random and only yours", .developer, [], .text, [.menuBar, .window],
             [Setting("length", "Length", .range(8...64, step: 1, unit: "characters"), initial: .number(20)), Setting("digits", "Numbers", .toggle, initial: .flag(true)), Setting("symbols", "Symbols", .toggle, initial: .flag(true)), Setting("clear", "Leave out look-alikes, such as l and 1", .toggle, initial: .flag(true))], verb: "Make", .ready),
        tool("timestamp-converter", "Timestamp Converter", "Unix time to dates and back", .developer, [], .text, [.menuBar, .window], verb: "Convert", .ready),
        tool("jwt-decoder", "JWT Decoder", "See what's inside a token", .developer, [], .text, [.menuBar, .window], verb: "Decode", .ready),
        tool("diff-checker", "Diff Checker", "What changed between two texts", .developer, [], .text, [.menuBar, .window], verb: "Compare", .ready),
        tool("regex-tester", "Regex Tester", "Try a pattern on real text", .developer, [], .text, [.menuBar, .window],
             [Setting("case", "Ignore capitals", .toggle, initial: .flag(false)), Setting("lines", "^ and $ match each line", .toggle, initial: .flag(false))], verb: "Test", .ready),
        tool("coordinate-picker", "Coordinate Picker", "Where it is, and how big", .developer, [], .own, [.menuBar, .window], verb: "Pick", .ready),
        tool("clean-links", "Clean Links", "Addresses without tracking", .developer, [], .text, [.menuBar, .window], verb: "Clean", .ready),
        tool("unicode-inspector", "Unicode Inspector", "Find hidden and odd characters", .developer, [], .text, [.menuBar, .window], verb: "Inspect", .ready),
        tool("lorem-ipsum", "Lorem Ipsum", "Filler text", .developer, [], .text, [.menuBar, .window],
             [choice("unit", "Make", ["paragraphs": "Paragraphs", "sentences": "Sentences", "words": "Words"]), Setting("count", "How many", .range(1...50, step: 1, unit: ""), initial: .number(3))], verb: "Make", .ready),
        tool("slow-mac", "What\u{2019}s Slowing My Mac", "And what you can safely quit", .mac, [], .mac, [.menuBar, .window], verb: "Look", .ready),
        tool("keep-awake", "Keep Awake", "No sleeping until you say so", .mac, [], .mac, [.menuBar, .window], verb: "Keep Awake", .ready),
        tool("clipboard-history", "Clipboard History", "What you copied earlier", .mac, [], .mac, [.menuBar, .window], verb: "Open", .ready),
        tool("eject-disks", "Eject All Disks", "Every drive and card", .mac, [], .mac, [.menuBar, .window], verb: "Eject", .ready),
        tool("wifi-qr", "Wi-Fi Password & QR", "Guests join by camera", .mac, [], .mac, [.menuBar, .window], verb: "Make", .ready),
        tool("battery-health", "Battery Health", "What it holds, and its cycles", .mac, [], .mac, [.menuBar, .window], verb: "Check", .ready),
        tool("network-speed", "Network Speed Test", "Download, upload and delay", .mac, [], .mac, [.menuBar, .window], verb: "Test", .ready),
        tool("disk-speed", "Disk Speed Test", "How fast a drive really is", .mac, [], .mac, [.menuBar, .window], verb: "Test", .ready),
        tool("uninstall-app", "Uninstall App", "The app and its leftovers", .mac, [], .mac, [.menuBar, .window], verb: "Find", .ready),
        tool("startup-items", "Login Items", "What starts by itself", .mac, [], .mac, [.menuBar, .window], verb: "Open", .ready),
        tool("presentation-mode", "Presentation Mode", "A clean desktop that stays on", .mac, [], .mac, [.menuBar, .window], verb: "Start", .ready),
        tool("clean-keyboard", "Clean Keyboard", "Keys off while you wipe", .mac, [], .mac, [.menuBar, .window], verb: "Start", .ready),
        tool("dead-pixels", "Dead Pixel Test", "Plain colors, whole screen", .mac, [], .mac, [.menuBar, .window], verb: "Start", .ready),
        tool("display-control", "Display Control", "Every size it can show", .mac, [], .mac, [.menuBar, .window], verb: "Open", .ready),
        tool("mouse-fixes", "Mouse Fixes", "Wheel and pointer speed", .mac, [], .mac, [.menuBar, .window], verb: "Open", .ready),
        tool("hidden-settings", "Hidden Settings", "Switches macOS doesn't show", .mac, [], .mac, [.menuBar, .window], verb: "Open", .ready),
        tool("damaged-app", "Fix \u{201C}App Is Damaged\u{201D}", "When a good app won't open", .mac, [], .mac, [.menuBar, .window], verb: "Check", .ready),
        tool("reset-permissions", "Reset Permissions", "Make an app ask again", .mac, [], .mac, [.menuBar, .window], verb: "Reset", .ready),
    ]

    /// What the app shows and counts: finished tools, with a panel counted once however many tabs it has.
    public static let ready = all.filter { $0.status == .ready && $0.panel == nil }
    /// Everything finished that does a job itself, tabs included.
    public static let working = all.filter { $0.status == .ready && $0.engine != .panel }
    public static func tabs(of panel: String) -> [Tool] { working.filter { $0.panel == panel } }
    /// Only finished tools can be looked up, so an unfinished one can't be started by a menu or by the AI.
    public static func find(_ id: String) -> Tool? { all.first { $0.id == id && $0.status == .ready } }

    /// The tool that turns this kind of file into other formats.
    public static func converter(for kind: FileKind) -> Tool? {
        switch kind {
        case .image: find("convert-images")
        case .video: find("convert-video")
        case .audio: find("convert-audio")
        case .document: find("convert-documents")
        case .pdf: find("pdf-to-images")
        case .office: find("office-to-pdf")
        case .archive, .subtitle, .folder, .other: nil
        }
    }

    private static let everywhere: Set<Tool.Place> = [.finder, .menuBar, .window]

    private static let edits = Setting("edits", "Changes", .edits, initial: .text(""))

    private static func target(_ picks: [Double]) -> Setting { Setting("target", "Make it smaller than", .size(picks: picks), initial: .number(TargetSize.automatic)) }

    private static func format(_ formats: [Format]) -> Setting {
        Setting("format", "Convert to", .choice(formats.map { .init($0.rawValue, $0.title) }), initial: .text(formats[0].rawValue))
    }

    private static let gifWidths: KeyValuePairs<String, String> = ["480": "480", "720": "720", "1080": "1080"]

    private static func choice(_ id: String, _ title: String, _ options: KeyValuePairs<String, String>, first: String? = nil, only: Format? = nil) -> Setting {
        Setting(id, title, .choice(options.map { .init($0.key, $0.value) }), initial: .text(first ?? options[0].key), only: only)
    }

    private static func tool(_ id: String, _ name: String, _ summary: String, _ category: ToolCategory, _ accepts: Set<FileKind>, _ engine: Tool.Engine,
                             _ places: Set<Tool.Place>, _ settings: [Setting] = [], minimum: Int = 1, joins: Bool = false, verb: String, _ status: Tool.Status = .building) -> Tool {
        Tool(id: id, name: name, summary: summary, category: category, accepts: accepts, minimumFiles: minimum, engine: engine,
             places: places, settings: settings, verb: verb, joins: joins || minimum > 1, status: status)
    }
}
