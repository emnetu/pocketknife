import CoreImage
import Registry
import SwiftUI
import Vision

/// What's in a picture, found on this Mac, so the tools offered first are the ones that would do something.
struct FileLook: Equatable, Sendable {
    let image: CGImage
    /// What kind of file it is now, as people say it.
    var format = ""
    /// Nil until someone has looked. Places are from 0 to 1, from the top left.
    var faces: [CGRect] = [], words = 0
    var cutout: CGImage?
    var looked = false

    static func quick(_ url: URL) async -> FileLook? { await Picture.load(url, side: 900).map { FileLook(image: $0.image, format: FileFacts.format(url)) } }
    func full() async -> FileLook {
        let image = image, format = format
        return await Task.detached(priority: .userInitiated) {
            var result = FileLook(image: image, format: format); result.looked = true
            let faces = VNDetectFaceRectanglesRequest(), text = VNRecognizeTextRequest(), subject = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: image)
            text.recognitionLevel = .fast; text.usesLanguageCorrection = false
            for request in [faces, text, subject] as [VNRequest] { try? handler.perform([request]) }
            result.faces = (faces.results ?? []).map { CGRect(x: $0.boundingBox.minX, y: 1 - $0.boundingBox.maxY, width: $0.boundingBox.width, height: $0.boundingBox.height) }
            result.words = (text.results ?? []).filter { ($0.topCandidates(1).first?.confidence ?? 0) > 0.4 }.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ").split(separator: " ").filter { $0.count > 2 }.count
            if let found = subject.results?.first, !found.allInstances.isEmpty, let cut = try? found.generateMaskedImage(ofInstances: found.allInstances, from: handler, croppedToInstancesExtent: false) {
                let picture = CIImage(cvPixelBuffer: cut); result.cutout = CIContext().createCGImage(picture, from: picture.extent)
            }
            return result
        }.value
    }
    /// Where a place in the picture lands when the picture fills `space`.
    func place(_ r: CGRect, in space: CGSize) -> CGPoint {
        let w = Double(image.width), h = Double(image.height), k = max(space.width / w, space.height / h)
        return .init(x: r.midX * w * k - (w * k - space.width) / 2, y: r.midY * h * k - (h * k - space.height) / 2)
    }

    /// The tools that suit this file, likeliest first, and a word on why when there's a reason to give.
    func rank(_ tools: [Tool]) -> [(tool: Tool, why: String?)] {
        func score(_ t: Tool) -> (Double, String?) {
            switch t.id {
            case "extract-text": looked && words >= 6 ? (10, "\(words) words found") : (looked ? 0.5 : 5, nil)
            case "blur-faces": !faces.isEmpty ? (9, faces.count == 1 ? "1 face found" : "\(faces.count) faces found") : (looked ? 0.1 : 4, nil)
            case "remove-background": cutout != nil ? (8, nil) : (looked ? 0.2 : 7, nil)
            case "compress-images": (7.5, nil)
            case "upscale-image": (max(image.width, image.height) < 1600 ? 7.2 : 4, nil)
            case "resize-images": (6, nil)
            case "beautify-screenshot": (looked && words >= 6 ? 6.5 : 3, nil)
            case "remove-metadata": (4.5, nil)
            default: (2, nil)
            }
        }
        return tools.map { ($0, score($0)) }.sorted { $0.1.0 > $1.1.0 }.map { ($0.0, $0.1.1) }
    }
    static func == (a: FileLook, b: FileLook) -> Bool { a.image === b.image && a.looked == b.looked }
}
