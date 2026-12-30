import Foundation

public enum ToolCategory: String, CaseIterable, Codable, Sendable {
    case video, audio, images, docs, files
    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// Everything the app knows about a tool. The Finder menu, menu bar, window, search and AI all read this.
public struct Tool: Identifiable, Sendable {
    public enum Place: Sendable { case finder, menuBar, window }
    public enum Status: Sendable { case ready, building }
    public enum Engine: String, Sendable { case apple, ffmpeg, disk, ai, recorder }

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
    public let status: Status

    public func takes(_ kinds: [FileKind]) -> Bool {
        !accepts.isEmpty && kinds.count >= minimumFiles && kinds.allSatisfy(accepts.contains)
    }

    /// Conversions run on their own. The rest need the window, because people review something first.
    public var runsInQueue: Bool { engine == .apple || engine == .ffmpeg }

    public var defaults: SettingValues { Dictionary(uniqueKeysWithValues: settings.map { ($0.id, $0.initial) }) }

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
        tool("record-screen", "Record Screen", "Demos that zoom on every click", .video, [], .recorder, [.menuBar, .window],
             [Setting("format", "Save as", .choice([.init("mp4", "MP4"), .init("gif", "GIF")]), initial: .text("mp4")), Setting("size", "Size", .choice([.init("hd", "1080p"), .init("4k", "4K")]), initial: .text("hd"))], verb: "Record", .ready),
        tool("compress-video", "Compress Video", "Smaller files that look the same", .video, [.video], .ffmpeg, everywhere, verb: "Compress"),
        tool("convert-video", "Convert Video", "MP4, MOV, WebM or GIF", .video, [.video], .ffmpeg, [.menuBar, .window], [format([.mp4, .mov, .webm, .gif])], verb: "Convert", .ready),
        tool("video-to-gif", "Video to GIF", "A loop, ready to paste", .video, [.video], .ffmpeg, everywhere, verb: "Make GIF"),
        tool("extract-audio", "Extract Audio", "Save just the sound", .audio, [.video], .ffmpeg, everywhere, verb: "Extract"),
        tool("convert-audio", "Convert Audio", "MP3, M4A, WAV or FLAC", .audio, [.audio], .ffmpeg, [.menuBar, .window], [format([.mp3, .m4a, .wav, .flac])], verb: "Convert"),
        tool("convert-images", "Convert Images", "JPEG, PNG, HEIC, WebP or PDF", .images, [.image], .apple, [.menuBar, .window],
             [format([.jpeg, .png, .heic, .webp, .pdf, .tiff]), Setting("quality", "Quality", .range(0.4...1, step: 0.05, unit: "%"), initial: .number(0.85))], verb: "Convert", .ready),
        tool("compress-images", "Compress Images", "Lighter photos, same size", .images, [.image], .apple, everywhere, verb: "Compress"),
        tool("remove-background", "Remove Background", "Lift the subject out", .images, [.image], .apple, everywhere, verb: "Remove background"),
        tool("merge-pdfs", "Merge PDFs", "Several files, one document", .docs, [.pdf, .image], .apple, everywhere, minimum: 2, verb: "Merge", .ready),
        tool("images-to-pdf", "Images to PDF", "One page for each picture", .docs, [.image], .apple, everywhere, verb: "Make PDF"),
        tool("pdf-to-images", "PDF to Images", "Every page as a picture", .docs, [.pdf], .apple, [.menuBar, .window], verb: "Convert"),
        tool("convert-documents", "Convert Documents", "Word, text, Markdown and HTML", .docs, [.document], .apple, [.menuBar, .window], verb: "Convert"),
        tool("word-to-pdf", "Word to PDF", "Ready to send or print", .docs, [.document], .apple, [.menuBar, .window], verb: "Make PDF"),
        tool("extract-text", "Extract Text", "From photos, scans and PDFs", .docs, [.image, .pdf], .apple, everywhere, verb: "Extract text"),
        tool("storage-explorer", "Storage Explorer", "See what’s filling the disk", .files, [.folder], .disk, [.menuBar, .window], verb: "Scan", .ready),
        tool("find-duplicates", "Find Duplicates", "Exact copies only", .files, [.folder], .disk, everywhere, verb: "Find duplicates", .ready),
        tool("free-up-space", "Free Up Space", "Pick a target, review the list", .files, [], .ai, [.menuBar, .window], verb: "Find files", .ready),
        tool("screenshot-sweep", "Screenshot Sweep", "Clear out old screenshots", .files, [], .ai, [.menuBar, .window], verb: "Find screenshots", .ready),
        tool("ask", "Ask", "Say what you need", .files, [], .ai, [.menuBar, .window], verb: "Ask", .ready),
    ]

    public static let ready = all.filter { $0.status == .ready }
    /// Only finished tools can be looked up, so an unfinished one can't be started by a menu or by the AI.
    public static func find(_ id: String) -> Tool? { ready.first { $0.id == id } }

    /// The tool that turns this kind of file into other formats.
    public static func converter(for kind: FileKind) -> Tool? {
        switch kind {
        case .image: find("convert-images")
        case .video: find("convert-video")
        case .audio: find("convert-audio")
        case .document: find("convert-documents")
        case .pdf: find("pdf-to-images")
        case .folder, .other: nil
        }
    }

    private static let everywhere: Set<Tool.Place> = [.finder, .menuBar, .window]

    private static func format(_ formats: [Format]) -> Setting {
        Setting("format", "Convert to", .choice(formats.map { .init($0.rawValue, $0.title) }), initial: .text(formats[0].rawValue))
    }

    private static func tool(_ id: String, _ name: String, _ summary: String, _ category: ToolCategory, _ accepts: Set<FileKind>, _ engine: Tool.Engine,
                             _ places: Set<Tool.Place>, _ settings: [Setting] = [], minimum: Int = 1, verb: String, _ status: Tool.Status = .building) -> Tool {
        Tool(id: id, name: name, summary: summary, category: category, accepts: accepts, minimumFiles: minimum, engine: engine,
             places: places, settings: settings, verb: verb, status: status)
    }
}
