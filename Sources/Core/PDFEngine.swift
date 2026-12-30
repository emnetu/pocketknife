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
    static func pages(from images: [URL], to out: URL, paper: CGSize? = nil, progress: (Double) -> Void = { _ in }) throws {
        guard let context = CGContext(out as CFURL, mediaBox: nil, nil) else { throw Problem("The PDF couldn't be written.") }
        for (i, url) in images.enumerated() {
            try Task.checkCancellation()
            let source = try Pictures.open(url)
            let image = try Pictures.upright(source, name: url.lastPathComponent)
            let dpi = max(72, Pictures.properties(source)[kCGImagePropertyDPIWidth] as? Double ?? 72)
            var box = CGRect(x: 0, y: 0, width: Double(image.width) * 72 / dpi, height: Double(image.height) * 72 / dpi)
            var place = box
            if let paper {
                // The page turns to suit the picture, which fills it inside a margin.
                let wide = box.width > box.height
                let sheet = CGRect(x: 0, y: 0, width: wide ? paper.height : paper.width, height: wide ? paper.width : paper.height), room = sheet.insetBy(dx: 28, dy: 28)
                let fit = min(room.width / box.width, room.height / box.height)
                place = CGRect(x: sheet.midX - box.width * fit / 2, y: sheet.midY - box.height * fit / 2, width: box.width * fit, height: box.height * fit)
                box = sheet
            }
            context.beginPage(mediaBox: &box)
            context.draw(image, in: place)
            context.endPage()
            progress(Double(i + 1) / Double(images.count))
        }
        context.closePDF()
    }
}

struct ImagesToPDF: Engine {
    func run(_ work: Work) async throws -> [Made] {
        guard let first = work.inputs.first else { throw Problem("Choose some pictures first.") }
        let out = work.scratch("pdf")
        let paper: CGSize? = switch work.settings["page"]?.text { case "a4": .init(width: 595, height: 842); case "letter": .init(width: 612, height: 792); default: nil }
        try PDFs.pages(from: work.inputs, to: out, paper: paper, progress: work.progress)
        return [Made(out, name: work.inputs.count > 1 ? "\(first.stem) and \(work.inputs.count - 1) more" : first.stem, from: first)]
    }
}

struct PDFToImages: Engine {
    func run(_ work: Work) async throws -> [Made] {
        guard let format = work.format else { throw Problem("Choose a format first.") }
        let dpi = work.settings["dpi"]?.text.flatMap(Double.init) ?? 150
        return try await work.each { input, progress in
            let document = try PDFs.open(input, name: input.lastPathComponent), count = document.pageCount
            guard count > 0 else { throw Problem("“\(input.lastPathComponent)” has no pages.") }
            // Several pages go in a folder of their own, so they don't flood the one they came from.
            let folder = work.workspace.appendingPathComponent(UUID().uuidString, isDirectory: true)
            if count > 1 { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            let digits = String(count).count
            var last = work.scratch(format.fileExtension)
            for i in 0..<count {
                try Task.checkCancellation()
                guard let page = document.page(at: i) else { throw Problem("Page \(i + 1) of “\(input.lastPathComponent)” can't be read.") }
                if count > 1 {
                    let number = String(repeating: "0", count: digits - String(i + 1).count) + String(i + 1)
                    last = folder.appendingPathComponent("\(input.stem) page \(number)").appendingPathExtension(format.fileExtension)
                }
                try autoreleasepool { try Pictures.write(PDFs.picture(of: page, dpi: dpi), type: format == .png ? .png : .jpeg, quality: format == .png ? nil : 0.9, dpi: dpi, to: last) }
                progress(Double(i + 1) / Double(count))
            }
            return count > 1 ? folder : last
        }
    }
}

extension PDFs {
    /// Draws a page the way Preview shows it: turned, cropped, with its notes, on white.
    static func picture(of page: PDFPage, dpi: Double) throws -> CGImage {
        let box = page.bounds(for: .cropBox), sideways = page.rotation % 180 != 0
        let size = sideways ? CGSize(width: box.height, height: box.width) : box.size
        let scale = min(dpi / 72, 12_000 / max(size.width, size.height, 1))
        let w = max(1, Int((size.width * scale).rounded())), h = max(1, Int((size.height * scale).rounded()))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Problem("This page is too large to turn into a picture.") }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: context)
        guard let image = context.makeImage() else { throw Problem("This page couldn't be drawn.") }
        return image
    }
}
