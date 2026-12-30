import AVFoundation
import CoreGraphics
import Foundation
import PDFKit
import Registry

/// What the editors show while someone works. Nothing here writes a file.
public enum Peek {
    /// How many pages there are to work on. A picture counts as one.
    public static func pages(_ file: URL) throws -> Int { FileKind(url: file) == .image ? 1 : try PDFs.open(file, name: file.lastPathComponent).pageCount }

    /// Every page's size as people see it, without drawing any.
    public static func sizes(_ file: URL) throws -> [CGSize] {
        if FileKind(url: file) == .image { let image = try Pictures.still(file); return [CGSize(width: image.width, height: image.height)] }
        let document = try PDFs.open(file, name: file.lastPathComponent), sizes = (0..<document.pageCount).compactMap { document.page(at: $0).map(PDFs.shownSize) }
        guard !sizes.isEmpty else { throw Problem("“\(file.lastPathComponent)” has no pages.") }
        return sizes
    }

    /// One page the way it looks, with its long side at most `longest`.
    public static func page(_ number: Int, of file: URL, longest: Double = 1800) throws -> CGImage {
        if FileKind(url: file) == .image {
            let image = try Pictures.still(file), scale = min(1, longest / Double(max(image.width, image.height)))
            guard scale < 1 else { return image }
            let c = try Pictures.canvas(max(1, Int(Double(image.width) * scale)), max(1, Int(Double(image.height) * scale)), like: image)
            c.draw(image, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
            return try c.finished()
        }
        let document = try PDFs.open(file, name: file.lastPathComponent)
        guard let page = document.page(at: number) else { throw Problem("Page \(number + 1) can't be read.") }
        let size = PDFs.shownSize(page)
        return try PDFs.picture(of: page, dpi: 72 * longest / max(size.width, size.height, 1))
    }

    public struct Clip: Sendable {
        public let length: Double, hasPicture: Bool
        /// Loudness along the file, from 0 to 1.
        public let wave: [Float]
        public let frames: [CGImage]
    }

    /// A strip of stills and a waveform to trim by.
    public static func clip(_ file: URL, frames: Int = 12, bars: Int = 240) async throws -> Clip {
        let media = try await Media.read(file)
        guard media.duration > 0.1 else { throw Problem("“\(file.lastPathComponent)” is too short to trim.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trim-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        async let wave: [Float] = media.audio == nil ? [] : loudness(file, media.duration, bars, folder)
        var stills: [CGImage] = []
        if media.video != nil {
            // Jumping to each moment is far quicker than reading a long video from end to end.
            for i in 0..<frames {
                try Task.checkCancellation()
                let still = folder.appendingPathComponent("\(i).jpg")
                try? await FFmpeg.run(["-ss", "\(media.duration * (Double(i) + 0.5) / Double(frames))", "-i", FFmpeg.file(file), "-frames:v", "1", "-vf", "scale=160:-2", FFmpeg.file(still)])
                if let image = try? Pictures.still(still) { stills.append(image) }
            }
        }
        return try await Clip(length: media.duration, hasPicture: media.video != nil, wave: wave, frames: stills)
    }

    /// A frame from a film macOS can't show itself, such as an MKV. A little way in, because many start black.
    public static func frame(_ film: URL, longest: Int = 1400) async throws -> CGImage {
        let media = try await Media.read(film)
        guard media.video != nil else { throw Problem("“\(film.lastPathComponent)” has no picture.") }
        let still = FileManager.default.temporaryDirectory.appendingPathComponent("frame-\(UUID().uuidString).png"); defer { try? FileManager.default.removeItem(at: still) }
        try await FFmpeg.run(["-ss", "\(min(media.duration * 0.1, 10))", "-i", FFmpeg.file(film), "-map", "0:V:0", "-frames:v", "1", "-vf", "scale=iw*sar:ih,setsar=1,scale='min(\(longest),iw)':'min(\(longest),ih)':force_original_aspect_ratio=decrease", FFmpeg.file(still)])
        // Copied out, because the file goes away.
        let image = try Pictures.still(still), c = try Pictures.canvas(image.width, image.height, like: image)
        c.draw(image, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
        return try c.finished()
    }

    private static func loudness(_ file: URL, _ length: Double, _ bars: Int, _ folder: URL) async throws -> [Float] {
        // Eight thousand samples a second is plenty for a picture of the sound, and small even for hours of it.
        let raw = folder.appendingPathComponent("sound.raw")
        try await FFmpeg.run(["-i", FFmpeg.file(file), "-map", "0:a:0", "-ac", "1", "-ar", "8000", "-f", "s16le", FFmpeg.file(raw)])
        let data = try Data(contentsOf: raw, options: .mappedIfSafe)
        return data.withUnsafeBytes { bytes in
            let samples = bytes.bindMemory(to: Int16.self), each = max(1, samples.count / bars)
            let peaks = stride(from: 0, to: samples.count, by: each).prefix(bars).map { start in Float(samples[start..<min(samples.count, start + each)].reduce(0) { max($0, abs(Int($1))) }) / 32768 }
            let top = max(0.05, peaks.max() ?? 1)
            return peaks.map { $0 / top }
        }
    }
}
