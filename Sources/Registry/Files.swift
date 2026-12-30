import Foundation
import UniformTypeIdentifiers

/// What a file is, as far as choosing a tool goes.
public enum FileKind: String, CaseIterable, Codable, Sendable {
    case image, video, audio, pdf, document, office, archive, subtitle, folder, other

    public init(url: URL) {
        let ext = url.pathExtension.lowercased()
        if url.hasDirectoryPath, ext.isEmpty || UTType(filenameExtension: ext)?.conforms(to: .package) != true {
            self = .folder
            return
        }
        self.init(fileExtension: ext)
    }

    public init(fileExtension raw: String) {
        let ext = raw.lowercased()
        if Self.documents.contains(ext) { self = .document; return }
        if ["ppt", "pptx", "xls", "xlsx", "csv"].contains(ext) { self = .office; return }
        if ["zip", "tar", "gz", "tgz", "bz2", "tbz", "xz", "txz", "7z"].contains(ext) { self = .archive; return }
        if ["srt", "vtt"].contains(ext) { self = .subtitle; return }
        // macOS doesn't always know these without an app that declares them.
        if ["mkv", "webm", "flv", "wmv", "ogv"].contains(ext) { self = .video; return }
        if ["ogg", "opus", "oga", "wma"].contains(ext) { self = .audio; return }
        guard let type = UTType(filenameExtension: ext) else { self = .other; return }
        if type.conforms(to: .pdf) { self = .pdf }
        else if type.conforms(to: .svg) { self = .other }
        else if type.conforms(to: .image) { self = .image }
        else if type.conforms(to: .audio) { self = .audio }
        else if type.conforms(to: .movie) || type.conforms(to: .video) { self = .video }
        else { self = .other }
    }

    static let documents: Set<String> = ["doc", "docx", "rtf", "rtfd", "odt", "txt", "md", "markdown", "html", "htm"]

    public func counted(_ n: Int) -> String {
        let one: String, many: String
        switch self {
        case .image: (one, many) = ("image", "images")
        case .video: (one, many) = ("video", "videos")
        case .audio: (one, many) = ("audio file", "audio files")
        case .pdf: (one, many) = ("PDF", "PDFs")
        case .document: (one, many) = ("document", "documents")
        case .office: (one, many) = ("slide deck or sheet", "slide decks and sheets")
        case .archive: (one, many) = ("archive", "archives")
        case .subtitle: (one, many) = ("subtitle file", "subtitle files")
        case .folder: (one, many) = ("folder", "folders")
        case .other: (one, many) = ("file", "files")
        }
        return "\(n) \(n == 1 ? one : many)"
    }
}

/// A format a file can be turned into.
public enum Format: String, CaseIterable, Codable, Sendable {
    case jpeg, png, heic, webp, tiff, pdf, mp4, mov, webm, gif, mp3, m4a, wav, flac, txt, markdown, docx, rtf, html

    public var title: String {
        switch self {
        case .webp: "WebP"
        case .webm: "WebM"
        case .txt: "Plain text"
        case .markdown: "Markdown"
        case .docx: "Word"
        default: rawValue.uppercased()
        }
    }

    public var fileExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .markdown: "md"
        default: rawValue
        }
    }

    /// Whether a file with this extension is already in this format.
    public func matches(_ ext: String) -> Bool {
        let ext = ext.lowercased()
        switch self {
        case .jpeg: return ["jpg", "jpeg", "jpe"].contains(ext)
        case .heic: return ["heic", "heif"].contains(ext)
        case .tiff: return ["tif", "tiff"].contains(ext)
        case .markdown: return ["md", "markdown"].contains(ext)
        case .html: return ["html", "htm"].contains(ext)
        default: return ext == rawValue
        }
    }

    /// Likeliest first.
    public static func targets(for kind: FileKind) -> [Format] {
        switch kind {
        case .image: [.jpeg, .png, .heic, .webp, .pdf, .tiff]
        case .video: [.mp4, .mov, .gif, .mp3, .webm]
        case .audio: [.mp3, .m4a, .wav, .flac]
        case .document: [.pdf, .txt, .markdown, .docx, .rtf, .html]
        case .pdf: [.png, .jpeg, .txt]
        case .office: [.pdf]
        case .archive, .subtitle, .folder, .other: []
        }
    }
}
