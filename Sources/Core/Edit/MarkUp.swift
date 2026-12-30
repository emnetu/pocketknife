import CoreGraphics
import Foundation
import PDFKit
import Registry
import Vision

struct MarkUpPicture: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let marks = try work.edits().marks
        guard !marks.isEmpty else { throw Problem("Draw something on the picture first.") }
        return try await work.each { input, _ in try await Pictures.save(Self.drawn(marks, on: Pictures.still(input)), like: input, in: work) }.map { $0.named("marked up") }
    }
    static func drawn(_ marks: [Mark], on image: CGImage) throws -> CGImage {
        let c = try Pictures.canvas(image.width, image.height, like: image), size = CGSize(width: image.width, height: image.height)
        c.draw(image, in: CGRect(origin: .zero, size: size))
        for mark in marks { mark.draw(in: c, size: size) }
        return try c.finished()
    }
}

/// Destroys what's under each box. A picture loses the pixels, and a PDF page is turned into a picture without them.
struct Redact: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let covers = try work.edits().marks.filter { $0.kind == .cover && $0.frame.width > 0 && $0.frame.height > 0 }
        guard !covers.isEmpty else { throw Problem("Draw a box over something to hide first.") }
        return try await work.each { input, progress in
            if FileKind(url: input) == .image {
                // No details come along: a photo can carry a small copy of itself from before the change.
                return try await Pictures.save(MarkUpPicture.drawn(covers, on: Pictures.still(input)), like: input, in: work, details: false)
            }
            let document = try PDFs.open(input, name: input.lastPathComponent), result = PDFDocument(), out = work.scratch("pdf")
            for i in 0..<document.pageCount {
                try Task.checkCancellation()
                try autoreleasepool {
                    guard let page = document.page(at: i) else { throw Problem("Page \(i + 1) can't be read.") }
                    let mine = covers.filter { $0.page == i }
                    // Every page is drawn afresh. Copying one brings its links along, and a link to a covered page would bring that page's words with it.
                    let new = mine.isEmpty ? try PDFs.redrawn(page) : try Self.covered(page, mine)
                    result.insert(new, at: result.pageCount)
                }
                progress(Double(i + 1) / Double(document.pageCount))
            }
            try PDFs.save(result, to: out)
            return out
        }.map { $0.named("redacted") }
    }

    private static func covered(_ page: PDFPage, _ covers: [Mark]) throws -> PDFPage {
        let picture = try MarkUpPicture.drawn(covers, on: PDFs.picture(of: page, dpi: 200)), size = PDFs.shownSize(page)
        // Reads what's left, so the rest of the page can still be searched.
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate; request.automaticallyDetectsLanguage = true
        try? Reader.perform(request, on: picture)
        return try PDFs.sheet(size) { c in
            c.draw(picture, in: CGRect(origin: .zero, size: size))
            Scans.hide((request.results ?? []).compactMap { r in r.topCandidates(1).first.map { ($0.string, r.boundingBox) } }, in: c, size)
        }
    }
}

extension PDFs {
    /// A page as people see it, after any turn.
    static func shownSize(_ page: PDFPage) -> CGSize {
        let box = page.bounds(for: .cropBox)
        return page.rotation % 180 != 0 ? CGSize(width: box.height, height: box.width) : box.size
    }

    /// A new page with whatever `draw` puts on it.
    static func sheet(_ size: CGSize, draw: (CGContext) throws -> Void) throws -> PDFPage {
        var box = CGRect(origin: .zero, size: size)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw Problem("The new PDF couldn't be written.") }
        context.beginPage(mediaBox: &box); context.saveGState()
        try draw(context)
        context.restoreGState(); context.endPage(); context.closePDF()
        guard let page = PDFDocument(data: data as Data)?.page(at: 0)?.copy() as? PDFPage else { throw Problem("The new PDF couldn't be written.") }
        return page
    }

    /// The same page drawn again, words still as words, with notes and form answers now part of it.
    static func redrawn(_ page: PDFPage, adding marks: [Mark] = []) throws -> PDFPage {
        let size = shownSize(page)
        return try sheet(size) { c in
            c.saveGState(); page.draw(with: .cropBox, to: c); c.restoreGState()
            for mark in marks { mark.draw(in: c, size: size) }
        }
    }

    /// Where part of a page is on screen, from 0 to 1 and from the top left, after any turn.
    static func shown(_ rect: CGRect, on page: PDFPage) -> CGRect {
        let box = page.bounds(for: .cropBox)
        guard box.width > 0, box.height > 0 else { return .zero }
        let r = CGRect(x: (rect.minX - box.minX) / box.width, y: (box.maxY - rect.maxY) / box.height, width: rect.width / box.width, height: rect.height / box.height)
        switch ((page.rotation % 360) + 360) % 360 {
        case 90: return CGRect(x: 1 - r.maxY, y: r.minX, width: r.height, height: r.width)
        case 180: return CGRect(x: 1 - r.maxX, y: 1 - r.maxY, width: r.width, height: r.height)
        case 270: return CGRect(x: r.minY, y: 1 - r.maxX, width: r.height, height: r.width)
        default: return r
        }
    }
}

/// Finds things people usually want hidden. It only suggests: they check and can remove each box.
public enum Sensitive {
    public enum Look: Equatable, Sendable { case words(String), details }

    /// Email addresses, phone numbers, links, card and account numbers, US social security numbers.
    static func ranges(_ look: Look, in text: String) -> [NSRange] {
        let whole = NSRange(text.startIndex..., in: text)
        switch look {
        case .words(let words):
            let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty, let find = try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: words).replacingOccurrences(of: " ", with: "\\s+"), options: .caseInsensitive) else { return [] }
            return find.matches(in: text, range: whole).map(\.range)
        case .details:
            var found: [NSRange] = []
            let kinds: NSTextCheckingResult.CheckingType = [.link, .phoneNumber]
            if let detector = try? NSDataDetector(types: kinds.rawValue) { found += detector.matches(in: text, range: whole).map(\.range) }
            let patterns: [(String, (String) -> Bool)] = [
                (#"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, { _ in true }),
                (#"\b(?:\d[ -]?){12,18}\d\b"#, isCard),
                (#"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){2,7}(?: ?[A-Z0-9]{1,3})?\b"#, { $0.filter(\.isNumber).count >= 8 }),
                (#"\b\d{3}-\d{2}-\d{4}\b"#, { _ in true })]
            for (pattern, fits) in patterns {
                guard let find = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
                found += find.matches(in: text, range: whole).map(\.range).filter { r in Range(r, in: text).map { fits(String(text[$0])) } ?? false }
            }
            var kept: [NSRange] = []
            for r in found.sorted(by: { ($0.location, -$0.length) < ($1.location, -$1.length) }) where !kept.contains(where: { NSIntersectionRange($0, r).length == r.length }) { kept.append(r) }
            return kept
        }
    }

    /// The check digit every payment card number ends with.
    static func isCard(_ text: String) -> Bool {
        let digits = text.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count), Set(digits).count > 1 else { return false }
        return digits.reversed().enumerated().reduce(0) { sum, d in sum + (d.offset % 2 == 0 ? d.element : (d.element * 2 > 9 ? d.element * 2 - 9 : d.element * 2)) } % 10 == 0
    }

    private static func cover(_ r: CGRect, page: Int) -> Mark {
        // A little wider and taller than the words, so no edge of a letter is left.
        let x = r.height * 0.12, y = r.height * 0.12
        return Mark(.cover, [.init(max(0, r.minX - x), max(0, r.minY - y)), .init(min(1, r.maxX + x), min(1, r.maxY + y))], page: page)
    }

    public static func find(_ look: Look, in file: URL) throws -> [Mark] {
        if FileKind(url: file) == .image { return try read(look, in: Pictures.still(file), page: 0) }
        let document = try PDFs.open(file, name: file.lastPathComponent)
        return try (0..<document.pageCount).flatMap { i -> [Mark] in
            try Task.checkCancellation()
            guard let page = document.page(at: i) else { return [] }
            return try autoreleasepool {
                if Scans.isScan(page) { return try read(look, in: PDFs.picture(of: page, dpi: 200), page: i) }
                return ranges(look, in: page.string ?? "").flatMap { range in
                    (page.selection(for: range)?.selectionsByLine() ?? []).map { cover(PDFs.shown($0.bounds(for: page), on: page), page: i) }
                }.filter { $0.frame.width > 0 }
            }
        }
    }

    private static func read(_ look: Look, in image: CGImage, page: Int) throws -> [Mark] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate; request.automaticallyDetectsLanguage = true
        try Reader.perform(request, on: image)
        return (request.results ?? []).flatMap { line -> [Mark] in
            guard let read = line.topCandidates(1).first else { return [] }
            return ranges(look, in: read.string).compactMap { range in
                guard let r = Range(range, in: read.string), let b = (try? read.boundingBox(for: r))?.boundingBox else { return nil }
                return cover(CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height), page: page)
            }
        }
    }
}
