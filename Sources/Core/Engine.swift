import Foundation
import Registry

/// What a tool's engine is given. Engines write into `workspace`; only the job puts files in place.
public struct Work: Sendable {
    public let inputs: [URL]
    public let settings: SettingValues
    public let workspace: URL
    public let progress: @Sendable (Double) -> Void

    public var format: Format? { settings["format"]?.text.flatMap(Format.init) }
    public func scratch(_ ext: String) -> URL { workspace.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext) }
}

public struct Made: Sendable {
    public let file: URL, name: String, original: URL
    /// What else changed, when that isn't plain from the file, such as "Now 1280 × 720 to fit."
    public let note: String?
    public init(_ file: URL, name: String, from original: URL, note: String? = nil) { self.file = file; self.name = name; self.original = original; self.note = note }
}

extension Work {
    /// One result for each file, with progress across all of them.
    func each(_ make: (_ input: URL, _ progress: @escaping @Sendable (Double) -> Void) async throws -> URL) async throws -> [Made] {
        var made: [Made] = []
        for (i, input) in inputs.enumerated() {
            try Task.checkCancellation()
            let count = Double(inputs.count), report = progress
            try await made.append(Made(make(input) { report((Double(i) + $0) / count) }, name: input.stem, from: input))
            progress(Double(i + 1) / count)
        }
        return made
    }
}

extension Made {
    /// The same result with something added to its name.
    func named(_ extra: String) -> Made { Made(file, name: "\(name) \(extra)", from: original, note: note) }
}

/// Throws if a smaller version isn't smaller, so nobody swaps a good file for a worse one that saves nothing.
func mustBeSmaller(_ file: URL, than original: URL) throws {
    let size = { (url: URL) in (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0 }
    guard size(file) < size(original) * 97 / 100 else { throw Problem("“\(original.lastPathComponent)” is already about as small as it can be.") }
}

public protocol Engine: Sendable {
    func run(_ work: Work) async throws -> [Made]
}

public enum Engines {
    public static func engine(for tool: Tool) -> Engine? {
        switch tool.id {
        case "convert-images": ConvertImages()
        case "convert-video": ConvertVideo()
        case "compress-video": CompressVideo()
        case "video-to-gif": VideoToGIF()
        case "extract-audio", "convert-audio": SaveAudio()
        case "compress-audio": CompressAudio()
        case "compress-images": CompressImages()
        case "remove-background": RemoveBackground()
        case "images-to-pdf": ImagesToPDF()
        case "pdf-to-images": PDFToImages()
        case "convert-documents", "word-to-pdf": ConvertDocuments()
        case "office-to-pdf": OfficeToPDF()
        case "transcribe": Transcribe()
        case "extract-text": ExtractText()
        case "mute-video": MuteVideo()
        case "change-speed": ChangeSpeed()
        case "resize-video": ReshapeVideo()
        case "merge-videos": MergeVideos()
        case "replace-audio": ReplaceAudio()
        case "extract-frames": ExtractFrames()
        case "burn-subtitles": BurnSubtitles()
        case "clean-audio": CleanAudio()
        case "resize-images": ResizeImages()
        case "upscale-image": UpscaleImages()
        case "rotate-images": RotateImages()
        case "remove-metadata": RemoveMetadata()
        case "blur-faces": BlurFaces()
        case "beautify-screenshot": Beautify()
        case "watermark": Watermark()
        case "compress-pdf": CompressPDF()
        case "split-pdf": SplitPDF()
        case "searchable-pdf": SearchablePDF()
        case "pdf-to-word": PDFToWord()
        case "crop-pdf": CropPDF()
        case "scan-document": ScanDocument()
        case "lock-pdf": LockPDF()
        case "unlock-pdf": UnlockPDF()
        case "zip": Zip()
        case "unzip": Unzip()
        case "trim-video", "trim-audio": Trim()
        case "mark-up": MarkUpPicture()
        case "redact": Redact()
        case "organize-pdf": OrganizePDF()
        case "fill-sign": FillPDF()
        case "merge-pdfs": MergePDFs()
        case "record-screen": SaveRecording()
        default: nil
        }
    }
}

extension URL {
    var stem: String { deletingPathExtension().lastPathComponent }
}
