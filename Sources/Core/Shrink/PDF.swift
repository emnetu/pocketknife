import Foundation
import PDFKit
import Quartz
import Registry

/// Makes the pictures inside a PDF lighter until it fits. Words, lines and links stay as they are.
struct CompressPDF: Engine {
    func run(_ work: Work) async throws -> [Made] {
        try await work.toSize { input, aim, progress in
            let document = try PDFs.open(input, name: aim.name)
            // A page saved from a phone can claim to be four feet wide. Dots an inch mean little there, so large pages count in pixels: 2,000 along the long side is still easy to read.
            let inches = (0..<document.pageCount).compactMap { document.page(at: $0)?.bounds(for: .mediaBox) }.map { max($0.width, $0.height) / 72 }.min() ?? 11, least = min(100, max(20, 2_000 / inches))
            // From 100 dots an inch, where small print in a scan can still be read, up to 300, which prints well.
            // PDFKit's own "optimize for screen" option leaves pictures inside existing PDFs alone, so this uses a Quartz filter.
            func make(_ at: Double) throws -> URL {
                try Task.checkCancellation()
                let out = work.scratch("pdf"), pictures: [String: Any] = ["Compression Quality": 0.4 + 0.45 * at, "ImageCompression": "ImageJPEGCompress", "ImageScaleSettings": ["ImageResolution": Int(least * pow(3, at)), "ImageScaleInterpolate": 3]]
                guard let filter = QuartzFilter(properties: ["Domains": ["Applications": true], "FilterType": 1, "Name": "Lighter", "FilterData": ["ColorSettings": ["ImageSettings": pictures]]]) else { throw Problem("This Mac couldn't prepare the compression.") }
                try autoreleasepool { try PDFs.save(document, to: out, options: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter]) }
                guard PDFDocument(url: out)?.pageCount == document.pageCount else { throw Problem("“\(aim.name)” couldn't be compressed.") }
                return out
            }
            let start = aim.automatic ? 0.4 : 0, file = try make(start)
            progress(0.2)
            if file.weight > aim.limit { if aim.automatic { return Smaller(file: file) }; throw aim.tooFar(file.weight) }
            return Smaller(file: try await closest(under: aim.limit, from: (start, file), step: { progress(0.2 + 0.11 * Double($0 + 1)) }) { try make($0) })
        }
    }
}
