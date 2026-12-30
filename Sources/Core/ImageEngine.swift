import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Registry
import UniformTypeIdentifiers
import Vision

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

    static func write(_ image: CGImage, type: UTType, quality: Double? = nil, dpi: Double? = nil, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { throw Problem("This Mac can't write \(type.preferredFilenameExtension ?? "that format").") }
        var options: [CFString: Any] = [:]
        options[kCGImageDestinationLossyCompressionQuality] = quality
        if let dpi { options[kCGImagePropertyDPIWidth] = dpi; options[kCGImagePropertyDPIHeight] = dpi }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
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

/// Makes a picture lighter in its own format, keeping its size, date, place and colours.
struct CompressImages: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let quality = work.settings["quality"]?.number ?? 0.7
        return try await work.each { input, _ in
            let source = try Pictures.open(input), ext = input.pathExtension.lowercased(), out = work.scratch(ext.isEmpty ? "jpg" : ext)
            guard CGImageSourceGetCount(source) == 1 || ["heic", "heif"].contains(ext) else { throw Problem("“\(input.lastPathComponent)” is animated or has several pages, which this tool leaves alone.") }
            switch CGImageSourceGetType(source).flatMap({ UTType($0 as String) }) {
            case .jpeg?, .heic?, .heif?:
                guard let destination = CGImageDestinationCreateWithURL(out as CFURL, CGImageSourceGetType(source)!, 1, nil) else { throw Problem("This Mac can't write that format.") }
                CGImageDestinationAddImageFromSource(destination, source, CGImageSourceGetPrimaryImageIndex(source), [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                guard CGImageDestinationFinalize(destination) else { throw Problem("“\(input.lastPathComponent)” couldn't be compressed.") }
            case .webP?: try await Pictures.convert(input, to: .webp, quality: quality, at: out, scratch: work.scratch("png"))
            case .png?: try await PNG.compress(input, to: out, quality: quality, scratch: work.scratch)
            default: throw Problem("This kind of image can't be made smaller as it is. Convert it to JPEG or HEIC instead.")
            }
            try mustBeSmaller(out, than: input)
            return out
        }.map { Made($0.file, name: "\($0.name) smaller", from: $0.original) }
    }
}

enum PNG {
    /// Fewer colours when nobody would see it, and otherwise a tighter pack of exactly the same pixels.
    static func compress(_ input: URL, to out: URL, quality: Double, scratch: (String) -> URL) async throws {
        let few = scratch("png"), same = scratch("png")
        async let a: Void = FFmpeg.run(["-i", FFmpeg.file(input), "-filter_complex", "[0:v]format=rgba,split[a][b];[a]palettegen[p];[b][p]paletteuse=dither=sierra2_4a", "-frames:v", "1", "-pred", "none", "-compression_level", "9", FFmpeg.file(few)])
        async let b: Void = FFmpeg.run(["-i", FFmpeg.file(input), "-frames:v", "1", "-pred", "mixed", "-compression_level", "9", FFmpeg.file(same)])
        _ = try await (a, b)
        // FFmpeg's palette is either clear or solid, which would leave soft edges jagged, so those keep every colour.
        let pixels = try bytes(input), soft = stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] != 0 && pixels[$0] != 255 }
        // At 70% quality this allows about one step in a hundred of difference; at 95%, almost none.
        let close = try !soft && difference(input, few) < (1 - quality) * 0.04
        try carryDetails(from: input, to: close ? few : same)
        try FileManager.default.moveItem(at: close ? few : same, to: out)
    }

    private static func bytes(_ url: URL) throws -> [UInt8] {
        let image = try Pictures.upright(Pictures.open(url), name: url.lastPathComponent)
        // Both in the same plain colours, because only the numbers matter here.
        let plain = image.copy(colorSpace: CGColorSpaceCreateDeviceRGB()) ?? image, w = image.width, h = image.height
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Problem("This image is too large to compress.") }
        context.draw(plain, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = context.data else { return [] }
        return [UInt8](UnsafeRawBufferPointer(start: data, count: w * h * 4))
    }

    /// How far apart two pictures are on average, from 0 to 1.
    static func difference(_ a: URL, _ b: URL) throws -> Double {
        let x = try bytes(a), y = try bytes(b)
        guard x.count == y.count, !x.isEmpty else { return 1 }
        var sum = 0
        for i in x.indices { let d = Int(x[i]) - Int(y[i]); sum += d * d }
        return (Double(sum) / Double(x.count)).squareRoot() / 255
    }

    /// Copies the colour profile, resolution and camera details, which FFmpeg may drop or change.
    static func carryDetails(from: URL, to: URL) throws {
        let kinds: Set<String> = ["iCCP", "sRGB", "gAMA", "cHRM", "cICP", "pHYs", "eXIf", "tIME", "iTXt"]
        let old = chunks(try Data(contentsOf: from)), new = chunks(try Data(contentsOf: to))
        guard let header = new.first else { return }
        var result = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + header.bytes
        for c in old where kinds.contains(c.kind) { result += c.bytes }
        for c in new.dropFirst() where !kinds.contains(c.kind) && !["tEXt", "zTXt"].contains(c.kind) { result += c.bytes }
        try result.write(to: to)
    }
    private static func chunks(_ data: Data) -> [(kind: String, bytes: Data)] {
        var result: [(String, Data)] = [], at = 8
        let data = Data(data)
        while at + 12 <= data.count {
            let length = data[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }, end = at + 12 + length
            guard length >= 0, end <= data.count else { break }
            result.append((String(decoding: data[at + 4..<at + 8], as: UTF8.self), data[at..<end])); at = end
        }
        return result
    }
}

struct RemoveBackground: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let trim = work.settings["trim"]?.flag ?? false
        return try await work.each { input, _ in
            let image = try Pictures.upright(Pictures.open(input), name: input.lastPathComponent)
            let request = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: image)
            try handler.perform([request])
            guard let found = request.results?.first, !found.allInstances.isEmpty else { throw Problem("No clear subject was found in “\(input.lastPathComponent)”.") }
            let cut = try found.generateMaskedImage(ofInstances: found.allInstances, from: handler, croppedToInstancesExtent: trim)
            let picture = CIImage(cvPixelBuffer: cut), space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
            guard let result = CIContext().createCGImage(picture, from: picture.extent, format: .RGBA8, colorSpace: space) else { throw Problem("The cut-out couldn't be drawn.") }
            let out = work.scratch("png")
            try Pictures.write(result, type: .png, to: out)
            return out
        }.map { Made($0.file, name: "\($0.name) cut out", from: $0.original) }
    }
}
