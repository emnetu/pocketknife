import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Registry

struct MergePDFs: Engine {
    func run(_ work: Work) async throws -> [Made] {
        guard let first = work.inputs.first, work.inputs.count > 1 else { throw Problem("Choose at least two files to merge.") }
        let merged = PDFDocument()
        for (i, input) in work.inputs.enumerated() {
            try Task.checkCancellation()
            var source = input
            if FileKind(url: input) == .image {
                source = work.scratch("pdf")
                try PDFs.pages(from: [input], to: source)
            }
            let document = try PDFs.open(source, name: input.lastPathComponent)
            for p in 0..<document.pageCount {
                guard let page = document.page(at: p)?.copy() as? PDFPage else { throw Problem("Page \(p + 1) of “\(input.lastPathComponent)” can't be read.") }
                merged.insert(page, at: merged.pageCount)
            }
            work.progress(Double(i + 1) / Double(work.inputs.count + 1))
        }
        let out = work.scratch("pdf")
        guard merged.write(to: out) else { throw Problem("The merged PDF couldn't be written.") }
        return [Made(out, name: "\(first.stem) merged", from: first)]
    }
}

enum PDFs {
    static func open(_ url: URL, name: String) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else { throw Problem("“\(name)” can't be opened as a PDF.") }
        guard !document.isLocked else { throw Problem("“\(name)” needs a password. Open it in Preview and save an unlocked copy first.") }
        return document
    }

    /// One page for each picture, sized to the picture at its own resolution.
    static func pages(from images: [URL], to out: URL) throws {
        guard let context = CGContext(out as CFURL, mediaBox: nil, nil) else { throw Problem("The PDF couldn't be written.") }
        for url in images {
            let source = try Pictures.open(url)
            let image = try Pictures.upright(source, name: url.lastPathComponent)
            let dpi = max(72, Pictures.properties(source)[kCGImagePropertyDPIWidth] as? Double ?? 72)
            var box = CGRect(x: 0, y: 0, width: Double(image.width) * 72 / dpi, height: Double(image.height) * 72 / dpi)
            context.beginPage(mediaBox: &box)
            context.draw(image, in: box)
            context.endPage()
        }
        context.closePDF()
    }
}
