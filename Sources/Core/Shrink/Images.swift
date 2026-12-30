import CoreGraphics
import Foundation
import ImageIO
import Registry
import UniformTypeIdentifiers

/// Makes a picture fit a size in its own format, keeping its date, place and colours. Quality gives way first, then the number of pixels.
struct CompressImages: Engine {
    func run(_ work: Work) async throws -> [Made] {
        try await work.toSize { input, aim, progress in
            let source = try Pictures.open(input), ext = input.pathExtension.lowercased()
            guard CGImageSourceGetCount(source) == 1 || ["heic", "heif"].contains(ext) else { throw Problem("“\(aim.name)” is animated or has several pages, which this tool leaves alone.") }
            let picture = Shrinking(input: input, source: source, aim: aim, work: work, progress: progress)
            switch CGImageSourceGetType(source).flatMap({ UTType($0 as String) }) {
            case .jpeg?, .heic?, .heif?: return try await picture.lossy(ext: ext.isEmpty ? "jpg" : ext) { try picture.copy(side: $0, quality: $1, to: $2) }
            case .webP?: return try await picture.lossy(ext: "webp") { try await picture.webp(side: $0, quality: $1, to: $2) }
            case .png?: return try await picture.png()
            default: throw Problem("This kind of image can't be made smaller as it is. Convert it to JPEG or HEIC instead.")
            }
        }
    }
}

private struct Shrinking: @unchecked Sendable {
    let input: URL, source: CGImageSource, aim: Aim, work: Work
    let progress: @Sendable (Double) -> Void
    /// Below this a photo starts to show blocks, so pixels go before quality does.
    static let good = 0.5

    private var size: (w: Int, h: Int) {
        let info = Pictures.properties(source), w = info[kCGImagePropertyPixelWidth] as? Int ?? 0, h = info[kCGImagePropertyPixelHeight] as? Int ?? 0
        return (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 ? (h, w) : (w, h)
    }
    var full: Int { max(size.w, size.h) }
    /// A quarter of each side, or 640 pixels, whichever is larger. Any smaller and it's a thumbnail of the picture.
    var smallest: Int { min(full, max(640, full / 4)) }
    /// Read back from the finished picture, because ImageIO can round the shorter side either way.
    func note(_ file: URL, _ side: Int) throws -> String? {
        guard side < full else { return nil }
        let info = Pictures.properties(try Pictures.open(file)), turned = (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        guard let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return "Now \(turned ? h : w) × \(turned ? w : h) to fit."
    }

    func lossy(ext: String, _ encode: (_ side: Int, _ quality: Double, _ out: URL) async throws -> Void) async throws -> Smaller {
        func make(_ side: Int, _ quality: Double) async throws -> URL { try Task.checkCancellation(); let out = work.scratch(ext); try await encode(side, quality, out); return out }
        var side = full, file = try await make(side, Self.good), at = Self.good
        progress(0.15)
        if file.weight > aim.limit, aim.automatic { return Smaller(file: file) }
        while file.weight > aim.limit {
            if side == smallest {
                at = 0.35; file = try await make(side, at)
                guard file.weight <= aim.limit else { throw aim.tooFar(file.weight) }
                break
            }
            side = max(smallest, Int(Double(side) * min(0.92, (Double(aim.limit) / Double(file.weight)).squareRoot() * 0.97)))
            file = try await make(side, at)
        }
        progress(0.3)
        let fixed = side
        file = try await closest(under: aim.limit, from: (at, file), step: { progress(0.3 + 0.1 * Double($0 + 1)) }) { try await make(fixed, $0) }
        return Smaller(file: file, note: try note(file, side))
    }

    /// Straight from the file, which keeps its details and colour profile.
    func copy(side: Int, quality: Double, to out: URL) throws {
        guard let type = CGImageSourceGetType(source), let destination = CGImageDestinationCreateWithURL(out as CFURL, type, 1, nil) else { throw Problem("This Mac can't write that format.") }
        var options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        if side < full { options[kCGImageDestinationImageMaxPixelSize] = side }
        CGImageDestinationAddImageFromSource(destination, source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Problem("“\(aim.name)” couldn't be compressed.") }
    }

    /// `turned` applies the camera's rotation. A PNG keeps its own note about that, so its pixels stay as they lie.
    private func scaled(_ side: Int, turned: Bool) throws -> CGImage {
        guard side < full else { return try Pictures.upright(source, name: aim.name) }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: turned, kCGImageSourceThumbnailMaxPixelSize: side]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw Problem("“\(aim.name)” is damaged and can't be read.") }
        return image
    }

    func webp(side: Int, quality: Double, to out: URL) async throws {
        let plain = work.scratch("png"); defer { try? FileManager.default.removeItem(at: plain) }
        try Pictures.write(Pictures.redraw(scaled(side, turned: true), onWhite: false), type: .png, to: plain)
        try await FFmpeg.run(["-i", FFmpeg.file(plain), "-frames:v", "1", "-c:v", "libwebp", "-quality", String(format: "%.1f", quality * 100), FFmpeg.file(out)])
    }

    /// PNG has no quality to turn down: the same pixels packed tighter, then fewer colours if nobody would see it, then fewer pixels.
    func png() async throws -> Smaller {
        func pack(_ side: Int, hard: Bool = false) async throws -> URL {
            try Task.checkCancellation()
            var from = input
            if side < full { from = work.scratch("png"); try Pictures.write(scaled(side, turned: false), type: .png, to: from) }
            let made = try await PNG.pack(from, details: input, hard: hard, scratch: work.scratch)
            // The untouched pixels win whenever they fit.
            if made.same.weight <= aim.limit { return made.same }
            return made.few.flatMap { $0.shift < (aim.automatic ? 0.012 : 0.02) ? $0.file : nil } ?? made.same
        }
        var first = try await pack(full, hard: aim.automatic)
        progress(0.2)
        if aim.automatic { return Smaller(file: first) }
        if first.weight > aim.limit, Double(first.weight) < Double(aim.limit) * 1.18 { first = try await pack(full, hard: true); progress(0.3) }
        if first.weight <= aim.limit { return Smaller(file: first) }
        // The weight follows a power of the side, near 2 for most pictures. Two tries tell which, so the next lands close.
        var tried = [(side: full, weight: Double(first.weight))], best: (side: Int, file: URL)?, over = full
        for i in 0..<6 {
            let last = tried.last!, power = tried.count > 1 ? { let a = tried[tried.count - 2]; return a.side == last.side ? 2 : min(3, max(1, log(a.weight / last.weight) / log(Double(a.side) / Double(last.side)))) }() : 2
            let guess = Double(last.side) * pow(Double(aim.limit) * 0.965 / last.weight, 1 / power)
            let side = min(over - 1, max(best.map { $0.side + 1 } ?? smallest, Int(guess)))
            guard side >= smallest else { break }
            let file = try await pack(side), weight = file.weight
            tried.append((side, Double(weight))); progress(0.3 + 0.11 * Double(i + 1))
            if weight <= aim.limit {
                if weight > best?.file.weight ?? 0 { best = (side, file) }
                if Double(weight) > Double(aim.limit) * 0.92 || over - side < 16 { break }
            } else if side == smallest { throw aim.tooFar(weight) }
            else { over = side }
        }
        // Guesses that kept landing over still have the smallest size to fall back on.
        if best == nil { let file = try await pack(smallest); guard file.weight <= aim.limit else { throw aim.tooFar(file.weight) }; best = (smallest, file) }
        return Smaller(file: best!.file, note: try note(best!.file, best!.side))
    }
}
