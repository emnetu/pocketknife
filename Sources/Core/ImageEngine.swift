import CoreGraphics
import Foundation
import ImageIO
import Registry
import UniformTypeIdentifiers

struct ConvertImages: Engine {
    func run(_ work: Work) async throws -> [Made] {
        guard let format = work.format else { throw Problem("Choose a format first.") }
        let quality = work.settings["quality"]?.number ?? 0.85
        var made: [Made] = []
        for (i, input) in work.inputs.enumerated() {
            try Task.checkCancellation()
            let out = work.scratch(format.fileExtension)
            try await Pictures.convert(input, to: format, quality: quality, at: out, scratch: work.scratch("png"))
            made.append(Made(out, name: input.stem, from: input))
            work.progress(Double(i + 1) / Double(work.inputs.count))
        }
        return made
    }
}

enum Pictures {
    static func open(_ url: URL) throws -> CGImageSource {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            throw Problem("“\(url.lastPathComponent)” can't be opened as an image.")
        }
        return source
    }

    static func properties(_ source: CGImageSource) -> [CFString: Any] {
        CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
    }

    /// The picture as people see it, with the camera's rotation applied.
    static func upright(_ source: CGImageSource, name: String) throws -> CGImage {
        let info = properties(source)
        let turned = (info[kCGImagePropertyOrientation] as? Int ?? 1) != 1
        let side = max(info[kCGImagePropertyPixelWidth] as? Int ?? 0, info[kCGImagePropertyPixelHeight] as? Int ?? 0)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side]
        guard let image = turned ? CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) : CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw Problem("“\(name)” is damaged and can't be read.") }
        return image
    }

    static func hasAlpha(_ image: CGImage) -> Bool {
        ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
    }

    /// Redraws in sRGB, on white if asked.
    static func redraw(_ image: CGImage, onWhite: Bool) throws -> CGImage {
        let info = onWhite ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info.rawValue)
        else { throw Problem("This image is too large to convert.") }
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        if onWhite { context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); context.fill(frame) }
        context.draw(image, in: frame)
        guard let result = context.makeImage() else { throw Problem("This image is too large to convert.") }
        return result
    }

    static func write(_ image: CGImage, type: UTType, quality: Double? = nil, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { throw Problem("This Mac can't write \(type.preferredFilenameExtension ?? "that format").") }
        CGImageDestinationAddImage(destination, image, quality.map { [kCGImageDestinationLossyCompressionQuality: $0] as CFDictionary })
        guard CGImageDestinationFinalize(destination) else { throw Problem("The converted image couldn't be written.") }
    }

    static func convert(_ input: URL, to format: Format, quality: Double, at out: URL, scratch: URL) async throws {
        let source = try open(input)
        switch format {
        case .jpeg, .heic:
            let type: UTType = format == .jpeg ? .jpeg : .heic
            let image = try upright(source, name: input.lastPathComponent)
            if format == .jpeg, hasAlpha(image) {
                try write(redraw(image, onWhite: true), type: type, quality: quality, to: out)
            } else {
                // Straight from the source, which keeps the date, place, camera and colour profile.
                guard let destination = CGImageDestinationCreateWithURL(out as CFURL, type.identifier as CFString, 1, nil) else { throw Problem("This Mac can't write \(format.title).") }
                CGImageDestinationAddImageFromSource(destination, source, 0, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                guard CGImageDestinationFinalize(destination) else { throw Problem("“\(input.lastPathComponent)” couldn't be converted.") }
            }
        case .png: try write(upright(source, name: input.lastPathComponent), type: .png, to: out)
        case .tiff: try write(upright(source, name: input.lastPathComponent), type: .tiff, to: out)
        case .webp:
            // macOS reads WebP but can't write it.
            try write(redraw(upright(source, name: input.lastPathComponent), onWhite: false), type: .png, to: scratch)
            defer { try? FileManager.default.removeItem(at: scratch) }
            try await FFmpeg.run(["-i", FFmpeg.file(scratch), "-frames:v", "1", "-c:v", "libwebp", "-quality", String(Int(quality * 100)), FFmpeg.file(out)])
        case .pdf: try PDFs.pages(from: [input], to: out)
        default: throw Problem("Images can't be converted to \(format.title).")
        }
    }
}
