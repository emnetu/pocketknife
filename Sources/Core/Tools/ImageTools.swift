import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import Registry
import UniformTypeIdentifiers
import Vision

extension Pictures {
    /// Saves a changed picture in its own format where macOS can write it, and as PNG otherwise.
    /// `details` brings the date, place and camera along.
    static func save(_ image: CGImage, like input: URL, in work: Work, quality: Double = 0.92, details: Bool = true) async throws -> URL {
        let source = try open(input), type = CGImageSourceGetType(source).flatMap { UTType($0 as String) } ?? .png
        if type == .webP {
            let out = work.scratch("webp"), plain = work.scratch("png")
            try write(image, type: .png, to: plain)
            defer { try? FileManager.default.removeItem(at: plain) }
            try await FFmpeg.run(["-i", FFmpeg.file(plain), "-frames:v", "1", "-c:v", "libwebp", "-quality", "90", FFmpeg.file(out)])
            return out
        }
        // A picture that has gained see-through parts can't stay a JPEG.
        let keep = [.jpeg, .heic, .tiff, .png].contains(type) && !(type == .jpeg && hasAlpha(image))
        let ext = input.pathExtension.lowercased(), out = work.scratch(keep && !ext.isEmpty ? ext : (keep ? type : .png).preferredFilenameExtension ?? "png")
        guard let destination = CGImageDestinationCreateWithURL(out as CFURL, (keep ? type : .png).identifier as CFString, 1, nil) else { throw Problem("This Mac can't write that format.") }
        var info = details ? properties(source) : [:]
        if details {
            // The pixels are already the right way up, and these describe the old ones.
            info[kCGImagePropertyOrientation] = 1
            for key in [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight, kCGImagePropertyDepth, kCGImagePropertyHasAlpha, kCGImagePropertyProfileName, kCGImagePropertyColorModel] { info[key] = nil }
            if var tiff = info[kCGImagePropertyTIFFDictionary] as? [CFString: Any] { tiff[kCGImagePropertyTIFFOrientation] = 1; info[kCGImagePropertyTIFFDictionary] = tiff }
            if var exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any] { exif[kCGImagePropertyExifPixelXDimension] = image.width; exif[kCGImagePropertyExifPixelYDimension] = image.height; info[kCGImagePropertyExifDictionary] = exif }
        } else if let dpi = properties(source)[kCGImagePropertyDPIWidth] { info[kCGImagePropertyDPIWidth] = dpi; info[kCGImagePropertyDPIHeight] = dpi }
        info[kCGImageDestinationLossyCompressionQuality] = quality
        CGImageDestinationAddImage(destination, image, info as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Problem("The new picture couldn't be written.") }
        return out
    }

    static func still(_ input: URL) throws -> CGImage {
        let source = try open(input)
        guard CGImageSourceGetCount(source) == 1 || CGImageSourceGetType(source).flatMap({ UTType($0 as String) }) != .gif else { throw Problem("“\(input.lastPathComponent)” is animated, which this tool leaves alone.") }
        return try upright(source, name: input.lastPathComponent)
    }

    /// Whether any of it really is see-through. Many screenshots could be, but aren't.
    static func isSeeThrough(_ image: CGImage) -> Bool {
        guard hasAlpha(image), let small = CGContext(data: nil, width: 96, height: 96, bitsPerComponent: 8, bytesPerRow: 96, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
        small.draw(image, in: CGRect(x: 0, y: 0, width: 96, height: 96))
        guard let data = small.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        return (0..<96 * 96).contains { data[$0] < 250 }
    }

    /// A blank sheet in the picture's own colours.
    static func canvas(_ width: Int, _ height: Int, like image: CGImage, clear: Bool? = nil) throws -> CGContext {
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: ((clear ?? hasAlpha(image)) ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue) else { throw Problem("This picture is too large to work on.") }
        context.interpolationQuality = .high
        return context
    }
}
extension CGContext {
    func finished() throws -> CGImage { if let image = makeImage() { image } else { throw Problem("The new picture couldn't be drawn.") } }
}

struct ResizeImages: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let size = work.settings["size"]?.text ?? "1920"
        return try await work.each { input, _ in
            let image = try Pictures.still(input), long = max(image.width, image.height)
            let target = size == "half" ? long / 2 : size == "quarter" ? long / 4 : Int(size) ?? 1920
            guard target < long else { throw Problem("“\(input.lastPathComponent)” is already \(long) pixels or smaller on its longest side.") }
            let scale = Double(max(1, target)) / Double(long), w = max(1, Int((Double(image.width) * scale).rounded())), h = max(1, Int((Double(image.height) * scale).rounded()))
            let context = try Pictures.canvas(w, h, like: image)
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return try await Pictures.save(context.finished(), like: input, in: work)
        }.map { $0.named(Int(size) == nil ? size : "\(size)px") }
    }
}

struct RotateImages: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let turn = work.settings["turn"]?.text ?? "right"
        return try await work.each { input, _ in try await Pictures.save(Self.turned(Pictures.still(input), turn), like: input, in: work, quality: 0.95) }
            .map { $0.named("turned") }
    }
    static func turned(_ image: CGImage, _ turn: String) throws -> CGImage {
        let side = ["left", "right"].contains(turn), w = side ? image.height : image.width, h = side ? image.width : image.height
        let context = try Pictures.canvas(w, h, like: image)
        switch turn {
        case "left": context.translateBy(x: CGFloat(w), y: 0); context.rotate(by: .pi / 2)
        case "right": context.translateBy(x: 0, y: CGFloat(h)); context.rotate(by: -.pi / 2)
        case "half": context.translateBy(x: CGFloat(w), y: CGFloat(h)); context.rotate(by: .pi)
        case "mirror": context.translateBy(x: CGFloat(w), y: 0); context.scaleBy(x: -1, y: 1)
        default: context.translateBy(x: 0, y: CGFloat(h)); context.scaleBy(x: 1, y: -1)
        }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return try context.finished()
    }
}

// MARK: Hidden details

struct RemoveMetadata: Engine {
    func run(_ work: Work) async throws -> [Made] {
        try await work.each { input, progress in
            if FileKind(url: input) == .video {
                let media = try await Media.read(input), ext = Media.keeps(input) ?? "mp4", out = work.scratch(ext)
                try media.needPicture(input)
                let copy = Media.keeps(input) != nil ? ["-c", "copy"] + (media.video == "hevc" && ext != "mkv" ? ["-tag:v", "hvc1"] : []) : ["-vf", Media.even] + media.picture + Media.sound
                // Only picture and sound come across. Phones keep the place in a track of its own.
                try await FFmpeg.run(["-i", FFmpeg.file(input), "-map", "0:V:0", "-map", "0:a?", "-map_metadata", "-1", "-map_metadata:s", "-1", "-map_chapters", "-1", "-dn", "-sn", "-fflags", "+bitexact", "-flags:v", "+bitexact", "-flags:a", "+bitexact"] + copy + (["mkv", "webm"].contains(ext) ? [] : Media.quickStart) + [FFmpeg.file(out)], length: media.duration, progress: progress)
                return out
            }
            let source = try Pictures.open(input), info = Pictures.properties(source), type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
            let upright = (info[kCGImagePropertyOrientation] as? Int ?? 1) == 1, data = try Data(contentsOf: input)
            // JPEG and PNG can lose the details and keep every pixel exactly.
            if type == .jpeg, upright, let clean = Bare.jpeg(data) { let out = work.scratch(input.pathExtension); try clean.write(to: out); return out }
            if type == .png, upright, let clean = Bare.png(data) { let out = work.scratch(input.pathExtension); try clean.write(to: out); return out }
            return try await Pictures.save(Pictures.still(input), like: input, in: work, quality: 0.95, details: false)
        }.map { $0.named("clean") }
    }
}

/// Copies only the parts of a file that draw the picture. Anything unknown is left behind.
enum Bare {
    static func jpeg(_ data: Data) -> Data? {
        let b = [UInt8](data)
        guard b.count > 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }
        var out = Data([0xFF, 0xD8]), i = 2
        while i + 3 < b.count {
            guard b[i] == 0xFF else { return nil }
            let mark = b[i + 1]
            if mark == 0xFF { i += 1; continue }
            // The end of the picture. Phones add a second one after it, with details of its own.
            if mark == 0xD9 { out += [0xFF, 0xD9]; return out }
            let end = i + 2 + Int(b[i + 2]) << 8 + Int(b[i + 3])
            guard end <= b.count, end > i + 3 else { return nil }
            let body = b[(i + 4)..<end], profile = mark == 0xE2 && body.starts(with: Array("ICC_PROFILE".utf8)), adobe = mark == 0xEE && body.starts(with: Array("Adobe".utf8))
            let drops = (0xE0...0xEF).contains(mark) && !profile && !adobe && mark != 0xE0 || mark == 0xFE
            let thumbnail = mark == 0xE0 && !body.starts(with: Array("JFIF\0".utf8))
            if !drops, !thumbnail { out += b[i..<end] }
            i = end
            guard mark == 0xDA else { continue }
            // The picture itself runs until a marker that isn't an escaped byte or a restart.
            let start = i
            while i + 1 < b.count, !(b[i] == 0xFF && b[i + 1] != 0 && !(0xD0...0xD7).contains(b[i + 1])) { i += 1 }
            out += b[start..<i]
        }
        // It ran out before the end marker, as damaged files do.
        return i + 1 < b.count && b[i] == 0xFF && b[i + 1] == 0xD9 ? out + [0xFF, 0xD9] : nil
    }
    static func png(_ data: Data) -> Data? {
        let b = [UInt8](data), keeps: Set<String> = ["IHDR", "PLTE", "IDAT", "IEND", "tRNS", "iCCP", "sRGB", "gAMA", "cHRM", "cICP", "pHYs", "sBIT", "acTL", "fcTL", "fdAT"]
        guard b.count > 8, b[0] == 0x89 else { return nil }
        var out = Data(b[0..<8]), i = 8
        while i + 12 <= b.count {
            let length = b[i..<i + 4].reduce(0) { $0 << 8 | Int($1) }, end = i + 12 + length
            guard end <= b.count else { return nil }
            let kind = String(decoding: b[i + 4..<i + 8], as: UTF8.self)
            if keeps.contains(kind) { out += b[i..<end] }
            if kind == "IEND" { return out }
            i = end
        }
        return nil
    }
}

// MARK: Faces

struct BlurFaces: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let solid = work.settings["style"]?.text == "solid"
        return try await work.each { input, _ in
            let image = try Pictures.still(input), faces = try Faces.find(in: image)
            guard !faces.isEmpty else { throw Problem("No faces were found in “\(input.lastPathComponent)”.") }
            // The old details can hold a small copy of the original picture, faces and all.
            return try await Pictures.save(Faces.cover(faces, in: image, solid: solid), like: input, in: work, details: false)
        }.map { $0.named(solid ? "faces covered" : "faces blurred") }
    }
}

enum Faces {
    /// Boxes in pixels from the bottom left. Big pictures are searched in pieces too, which finds small faces.
    static func find(in image: CGImage) throws -> [CGRect] {
        let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var tiles = [whole]
        if max(image.width, image.height) > 1600 {
            for x in 0..<3 { for y in 0..<3 { tiles.append(CGRect(x: whole.width * 0.25 * Double(x), y: whole.height * 0.25 * Double(y), width: whole.width / 2, height: whole.height / 2).integral.intersection(whole)) } }
        }
        var found: [CGRect] = []
        for tile in tiles {
            try Task.checkCancellation()
            // Cropping counts from the top left.
            guard let piece = image.cropping(to: CGRect(x: tile.minX, y: whole.height - tile.maxY, width: tile.width, height: tile.height)) else { continue }
            var results: [VNFaceObservation] = []
            // The older detector finds some faces the newer one misses, and a missed face is the costly mistake here.
            for revision in VNDetectFaceRectanglesRequest.supportedRevisions.sorted().reversed() {
                let request = VNDetectFaceRectanglesRequest()
                request.revision = revision
                try Reader.perform(request, on: piece)
                results += request.results ?? []
            }
            for face in results {
                let b = face.boundingBox, box = CGRect(x: tile.minX + b.minX * tile.width, y: tile.minY + b.minY * tile.height, width: b.width * tile.width, height: b.height * tile.height)
                if !found.contains(where: { $0.contains(CGPoint(x: box.midX, y: box.midY)) && $0.width > box.width * 0.7 }) { found.append(box) }
            }
        }
        return found
    }

    /// Replaces the pixels, so there is nothing underneath to recover.
    static func cover(_ faces: [CGRect], in image: CGImage, solid: Bool) throws -> CGImage {
        let context = try Pictures.canvas(image.width, image.height, like: image), whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: whole)
        for face in faces {
            // Hair, ears and chin as well.
            let area = face.insetBy(dx: -face.width * 0.22, dy: -face.height * 0.3).integral.intersection(whole)
            guard area.width > 1, area.height > 1, let piece = image.cropping(to: CGRect(x: area.minX, y: whole.height - area.maxY, width: area.width, height: area.height)) else { continue }
            // Six blocks across is all that's kept of a face, and then those are smoothed.
            let small = try Pictures.canvas(6, 7, like: image, clear: false)
            small.interpolationQuality = .medium
            small.draw(piece, in: CGRect(x: 0, y: 0, width: 6, height: 7))
            context.saveGState()
            context.addEllipse(in: area); context.clip()
            if solid { context.setFillColor(CGColor(gray: 0.12, alpha: 1)); context.fill(area) } else { context.interpolationQuality = .high; context.draw(try small.finished(), in: area) }
            context.restoreGState()
        }
        return try context.finished()
    }
}

// MARK: Dressing up

struct Beautify: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let backdrop = work.settings["backdrop"]?.text.flatMap(Edit.Backdrop.init(rawValue:)) ?? .green, space = work.settings["space"]?.number ?? 0.08
        return try await work.each { input, _ in
            let image = try Pictures.still(input), out = work.scratch("png")
            let dpi = Pictures.properties(try Pictures.open(input))[kCGImagePropertyDPIWidth] as? Double
            try Pictures.write(Self.framed(image, backdrop: backdrop, space: space), type: .png, dpi: dpi, to: out)
            return out
        }.map { $0.named("framed") }
    }
    static func framed(_ image: CGImage, backdrop: Edit.Backdrop, space: Double) throws -> CGImage {
        let long = Double(max(image.width, image.height)), gap = (long * space).rounded(), w = image.width + Int(gap) * 2, h = image.height + Int(gap) * 2
        let context = try Pictures.canvas(w, h, like: image, clear: false), (a, b) = Stage.colors(backdrop)
        func color(_ v: UInt32) -> CGColor { CGColor(srgbRed: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: 1) }
        if let fade = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color(a), color(b)] as CFArray, locations: nil) {
            context.drawLinearGradient(fade, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        // Window screenshots bring their own round corners and shadow.
        let clear = Pictures.isSeeThrough(image)
        let place = CGRect(x: gap, y: gap, width: Double(image.width), height: Double(image.height)), round = clear ? 0 : min(long * 0.012, Double(min(image.width, image.height)) * 0.1)
        let shape = CGPath(roundedRect: place, cornerWidth: round, cornerHeight: round, transform: nil)
        if !clear {
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -gap * 0.14), blur: gap * 0.5, color: CGColor(gray: 0, alpha: 0.38))
            context.addPath(shape); context.setFillColor(CGColor(gray: 0, alpha: 1)); context.fillPath()
            context.restoreGState()
        }
        context.addPath(shape); context.clip()
        context.draw(image, in: place)
        return try context.finished()
    }
}

struct Watermark: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let words = (work.settings["words"]?.text ?? "").trimmingCharacters(in: .whitespaces), place = work.settings["place"]?.text ?? "corner", strength = work.settings["strength"]?.number ?? 0.5
        guard !words.isEmpty else { throw Problem("Type the text to put on your pictures.") }
        return try await work.each { input, _ in try await Pictures.save(Self.marked(Pictures.still(input), words, place: place, strength: strength), like: input, in: work) }
            .map { $0.named("watermarked") }
    }
    static func marked(_ image: CGImage, _ words: String, place: String, strength: Double) throws -> CGImage {
        let context = try Pictures.canvas(image.width, image.height, like: image), w = Double(image.width), h = Double(image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        func line(_ size: Double) -> (CTLine, CGRect) {
            let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
            let text = NSAttributedString(string: words, attributes: [.init(kCTFontAttributeName as String): font, .init(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: strength)])
            let line = CTLineCreateWithAttributedString(text)
            return (line, CTLineGetBoundsWithOptions(line, []))
        }
        // A dark edge keeps white words readable on a white picture.
        let base = min(w, h) * (place == "middle" ? 0.12 : 0.045)
        context.setShadow(offset: .zero, blur: base * 0.22, color: CGColor(gray: 0, alpha: min(1, strength * 1.1)))
        var (mark, box) = line(base)
        let room = w * (place == "tiled" ? 0.5 : 0.9)
        if box.width > room { (mark, box) = line(base * room / box.width) }
        switch place {
        case "middle": context.textPosition = CGPoint(x: (w - box.width) / 2, y: (h - box.height) / 2 - box.minY); CTLineDraw(mark, context)
        case "tiled":
            context.translateBy(x: w / 2, y: h / 2); context.rotate(by: .pi / 7)
            let reach = (w * w + h * h).squareRoot() / 2, across = box.width + base * 2.4, down = box.height + base * 2.6
            for (row, y) in stride(from: -reach, through: reach, by: down).enumerated() { for x in stride(from: -reach - (row % 2 == 0 ? 0 : across / 2), through: reach, by: across) { context.textPosition = CGPoint(x: x, y: y); CTLineDraw(mark, context) } }
        default: context.textPosition = CGPoint(x: w - box.width - base * 0.8, y: base * 0.8 - box.minY); CTLineDraw(mark, context)
        }
        return try context.finished()
    }
}
