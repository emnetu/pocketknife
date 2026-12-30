import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Registry
import UniformTypeIdentifiers

/// Makes pictures larger with a model on this Mac. Every model goes through `Upscaler.enlarge`.
struct UpscaleImages: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let size = work.settings["size"]?.text.flatMap(UpscaleSize.init) ?? .fourK
        let model = try UpscaleModel.find(work.settings["model"]?.text ?? "fast")
        let made = try await work.each { input, progress in
            let source = try Pictures.open(input), ext = input.pathExtension.lowercased()
            guard CGImageSourceGetCount(source) == 1 || ["heic", "heif"].contains(ext) else { throw Problem("“\(input.lastPathComponent)” is animated or has several pages, which can't be upscaled.") }
            let image = try Pictures.upright(source, name: input.lastPathComponent)
            guard let to = size.result(width: image.width, height: image.height) else { throw Problem(Upscaler.already(input.lastPathComponent, image.width, image.height, size)) }
            let large = try await Upscaler.enlarge(image, to: to, model: model, workspace: work.workspace, progress: progress)
            // PNG and TIFF lose nothing. The other two stay as they were, at high quality. Anything else becomes a PNG.
            let type: UTType = switch CGImageSourceGetType(source).flatMap({ UTType($0 as String) }) { case .jpeg?: .jpeg; case .heic?, .heif?: .heic; case .tiff?: .tiff; default: .png }
            let out = work.scratch(type.preferredFilenameExtension.map { $0 == "jpeg" ? "jpg" : $0 } ?? "png")
            try Upscaler.write(large, like: source, type: type, to: out)
            return out
        }
        return made.map { $0.named(size == .max ? "max" : size.title) }
    }
}

extension UpscaleModel {
    static func find(_ id: String) throws -> UpscaleModel {
        guard let model = (curated + AddedModels.saved(in: ModelStore.usual)).first(where: { $0.id == id }) else { throw Problem("That upscaling model isn't in the app any more. Choose another.") }
        return model
    }
}

public enum Upscaler {
    static func already(_ name: String, _ width: Int, _ height: Int, _ size: UpscaleSize) -> String {
        size == .fourK ? "“\(name)” is already 4K or larger, at \(width) by \(height). To go bigger, open it in Pocketknife and choose 2x or Max."
            : "“\(name)” is already as large as this goes, at \(width) by \(height)."
    }

    /// One picture at a time: two at once would need twice the memory and take just as long.
    private actor Turn {
        private var busy = false, waiting: [CheckedContinuation<Void, Never>] = []
        func take() async { if busy { await withCheckedContinuation { waiting.append($0) } } else { busy = true } }
        func give() { if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() } }
    }
    private static let turn = Turn()

    private struct Request: Encodable { let family: String, files: [String: [String]], input: String, width: Int, height: Int, output: String, toWidth: Int, toHeight: Int }
    private struct Line: Decodable { let progress: Double?, seconds: Double?, loading: Double?, peak: Int? }

    public static func enlarge(_ image: CGImage, to: (width: Int, height: Int), model: UpscaleModel, workspace: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> CGImage {
        let mac = Mac.this
        guard model.fits(mac) else { throw Problem("\(model.name) needs a Mac with \(model.memory) GB of memory. This one has \(mac.memory) GB, so choose Fast.") }
        guard model.hasRoom(width: to.width, height: to.height, on: mac) else { throw Problem(model.tooLarge()) }
        let files = try ModelStore.files(model), pixels = try Pixels(image)
        await turn.take()
        do {
            try Task.checkCancellation()
            let clear = pixels.alpha != nil, share = clear ? 0.8 : 1.0
            var colour = try await run(pixels.colour, image.width, image.height, to, model, files, workspace) { progress($0 * share) }
            // The edges of a cut-out are part of the picture, so they get sharpened too.
            var alpha: Data?
            if let old = pixels.alpha {
                let fast = UpscaleModel.curated[0]
                alpha = try await run(old, image.width, image.height, to, fast, ModelStore.files(fast), workspace) { progress(share + $0 * (1 - share)) }
            }
            await turn.give()
            return try Pixels.image(&colour, alpha: alpha, width: to.width, height: to.height, space: pixels.space)
        } catch { await turn.give(); throw error }
    }

    /// A small part of a picture, before and after, to judge a model by before spending a minute on all of it.
    public struct Trial: Sendable { public let before: CGImage, after: CGImage, part: CGRect }

    /// The part a trial shows, as fractions of the picture. `spot` is its middle.
    public static func part(of width: Int, _ height: Int, size: UpscaleSize, at spot: CGPoint) -> CGRect? {
        guard let to = size.result(width: width, height: height) else { return nil }
        let factor = Double(to.width) / Double(width), w = min(1, 1024 / factor / Double(width)), h = min(1, 768 / factor / Double(height))
        return CGRect(x: min(max(spot.x - w / 2, 0), 1 - w), y: min(max(spot.y - h / 2, 0), 1 - h), width: w, height: h)
    }
    public static func trial(_ file: URL, size: UpscaleSize, model: UpscaleModel, at spot: CGPoint, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Trial {
        let image = try Pictures.upright(Pictures.open(file), name: file.lastPathComponent), w = Double(image.width), h = Double(image.height)
        guard let to = size.result(width: image.width, height: image.height), let part = part(of: image.width, image.height, size: size, at: spot) else { throw Problem(already(file.lastPathComponent, image.width, image.height, size)) }
        guard let crop = image.cropping(to: CGRect(x: part.minX * w, y: part.minY * h, width: part.width * w, height: part.height * h).integral) else { throw Problem("That part of the picture couldn't be read.") }
        let space = FileManager.default.temporaryDirectory.appendingPathComponent("upscale-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: space, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: space) }
        let factor = Double(to.width) / w
        let after = try await enlarge(crop, to: (Int((Double(crop.width) * factor).rounded()), Int((Double(crop.height) * factor).rounded())), model: model, workspace: space, progress: progress)
        return Trial(before: crop, after: after, part: part)
    }

    /// The size of a picture as people see it, without opening all of it.
    public static func dimensions(_ file: URL) -> (width: Int, height: Int)? {
        guard let source = try? Pictures.open(file) else { return nil }
        let info = Pictures.properties(source)
        guard let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 ? (h, w) : (w, h)
    }

    private static func run(_ pixels: Data, _ width: Int, _ height: Int, _ to: (width: Int, height: Int), _ model: UpscaleModel, _ files: [String: [String]], _ workspace: URL, _ progress: @escaping @Sendable (Double) -> Void) async throws -> Data {
        let input = workspace.appendingPathComponent(UUID().uuidString), output = workspace.appendingPathComponent(UUID().uuidString)
        defer { for file in [input, output] { try? FileManager.default.removeItem(at: file) } }
        try pixels.write(to: input)
        let request = Request(family: model.family.rawValue, files: files, input: input.path, width: width, height: height, output: output.path, toWidth: to.width, toHeight: to.height)
        let program = Helper.upscaler.appendingPathComponent("pkupscale")
        guard FileManager.default.isExecutableFile(atPath: program.path) else { throw Problem("The upscaler is missing from the app. Download the app again.") }
        do {
            try await Helper.run(program, [String(decoding: JSONEncoder().encode(request), as: UTF8.self)]) { line in
                guard let said = try? JSONDecoder().decode(Line.self, from: Data(line.utf8)) else { return }
                if let value = said.progress { progress(value) }
                if let seconds = said.seconds { Pace.note(model, seconds: seconds, width: to.width, height: to.height) }
            }
        } catch let failed as HelperFailed {
            // Killed from outside nearly always means the Mac ran out of memory.
            throw Problem(failed.status == 9 ? "This Mac ran out of memory. Close some apps, or choose Fast or a smaller size." : failed.message.split(separator: "\n").last.map(String.init) ?? "The upscaler stopped without saying why.")
        }
        let result = try Data(contentsOf: output)
        guard result.count == to.width * to.height * 3 else { throw Problem("The upscaler didn't finish the picture.") }
        return result
    }

    static func write(_ image: CGImage, like source: CGImageSource, type: UTType, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { throw Problem("This Mac can't write that format.") }
        // The date, place and camera stay. The turn and the old size don't, because neither is true any more.
        var info = Pictures.properties(source)
        for key in [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight, kCGImagePropertyProfileName, kCGImagePropertyColorModel, kCGImagePropertyDepth] { info[key] = nil }
        info[kCGImagePropertyOrientation] = 1
        if var tiff = info[kCGImagePropertyTIFFDictionary] as? [CFString: Any] { tiff[kCGImagePropertyTIFFOrientation] = 1; info[kCGImagePropertyTIFFDictionary] = tiff }
        if var exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any] { exif[kCGImagePropertyExifPixelXDimension] = image.width; exif[kCGImagePropertyExifPixelYDimension] = image.height; info[kCGImagePropertyExifDictionary] = exif }
        info[kCGImageDestinationLossyCompressionQuality] = 0.92
        CGImageDestinationAddImage(destination, image, info as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Problem("The larger picture couldn't be written.") }
    }
}

/// How this Mac compares with the estimate for each model, learned from its own runs.
public enum Pace {
    /// Checks keep theirs apart from the person's own.
    nonisolated(unsafe) public static var store = UserDefaults.standard
    public static func of(_ model: UpscaleModel) -> Double { let value = store.double(forKey: "upscale.pace.\(model.id)"); return value > 0 ? value : 1 }
    /// Whether the time shown comes from this Mac, rather than from a similar one.
    public static func isKnown(_ model: UpscaleModel) -> Bool { store.double(forKey: "upscale.pace.\(model.id)") > 0 }
    static func note(_ model: UpscaleModel, seconds: Double, width: Int, height: Int) {
        // Small pictures, and previews of a part, say little about large ones: most of their time is starting up.
        guard width * height > 3_000_000 else { return }
        let new = seconds / model.seconds(width: width, height: height), old = of(model)
        // One slow run while the Mac was busy shouldn't change the estimate much.
        store.set(isKnown(model) ? min(new, old * 2) * 0.4 + old * 0.6 : min(new, 5), forKey: "upscale.pace.\(model.id)")
    }
}

/// A picture as plain numbers, which is what the models work on.
struct Pixels {
    var colour: Data, alpha: Data?
    let space: CGColorSpace

    init(_ image: CGImage) throws {
        // The numbers stay in the picture's own colours, so nothing vivid is lost on the way.
        let own = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput && !CGColorSpaceUsesExtendedRange($0) && !CGColorSpaceUsesITUR_2100TF($0) ? $0 : nil }
        space = own ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let w = image.width, h = image.height, clear = Pictures.hasAlpha(image)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: (clear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue) else { throw Problem("This picture is too large to upscale.") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = context.data else { throw Problem("This picture is too large to upscale.") }
        let from = UnsafeRawBufferPointer(start: data, count: w * h * 4)
        var rgb = [UInt8](repeating: 0, count: w * h * 3), solid = true
        for i in 0..<w * h {
            let a = clear ? Int(from[i * 4 + 3]) : 255
            if a != 255 { solid = false }
            for c in 0..<3 { rgb[i * 3 + c] = a == 0 ? 0 : a == 255 ? from[i * 4 + c] : UInt8(min(255, (Int(from[i * 4 + c]) * 255 + a / 2) / a)) }
        }
        if !solid {
            var mask = [UInt8](repeating: 0, count: w * h * 3), known = [Bool](repeating: false, count: w * h)
            for i in 0..<w * h { let a = from[i * 4 + 3]; known[i] = a > 8; for c in 0..<3 { mask[i * 3 + c] = a } }
            Self.spread(&rgb, known, w, h)
            alpha = Data(mask)
        }
        colour = Data(rgb)
    }

    /// Carries the edge colours out into the clear part, so no dark line appears around a cut-out.
    private static func spread(_ rgb: inout [UInt8], _ start: [Bool], _ w: Int, _ h: Int) {
        var known = start, edge = (0..<w * h).filter { start[$0] }
        for _ in 0..<24 where !edge.isEmpty {
            var next: [Int] = []
            for i in edge {
                let x = i % w, y = i / w
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] where x + dx >= 0 && x + dx < w && y + dy >= 0 && y + dy < h {
                    let j = (y + dy) * w + x + dx
                    if !known[j] { known[j] = true; next.append(j); for c in 0..<3 { rgb[j * 3 + c] = rgb[i * 3 + c] } }
                }
            }
            edge = next
        }
    }

    static func image(_ rgb: inout Data, alpha: Data?, width: Int, height: Int, space: CGColorSpace) throws -> CGImage {
        var data = rgb, each = 3, info = CGImageAlphaInfo.none
        if let alpha {
            var both = [UInt8](repeating: 0, count: width * height * 4)
            rgb.withUnsafeBytes { c in alpha.withUnsafeBytes { a in for i in 0..<width * height { both[i * 4] = c[i * 3]; both[i * 4 + 1] = c[i * 3 + 1]; both[i * 4 + 2] = c[i * 3 + 2]; both[i * 4 + 3] = a[i * 3 + 1] } } }
            data = Data(both); each = 4; info = .last
        }
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: each * 8, bytesPerRow: width * each, space: space, bitmapInfo: CGBitmapInfo(rawValue: info.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw Problem("The larger picture couldn't be drawn.") }
        return image
    }
}
