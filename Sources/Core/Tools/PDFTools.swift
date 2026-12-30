import AppKit
import CoreImage
import Foundation
import PDFKit
import Quartz
import Registry
import Vision

extension PDFs {
    /// Runs a change over every page and saves the result as a new file.
    static func save(_ document: PDFDocument, to out: URL, options: [PDFDocumentWriteOption: Any] = [:]) throws {
        guard document.write(to: out, withOptions: options) else { throw Problem("The new PDF couldn't be written.") }
    }
    static func pages(_ range: Range<Int>, of document: PDFDocument, name: String) throws -> PDFDocument {
        let part = PDFDocument()
        for i in range {
            guard let page = document.page(at: i)?.copy() as? PDFPage else { throw Problem("Page \(i + 1) of “\(name)” can't be read.") }
            part.insert(page, at: part.pageCount)
        }
        return part
    }
}

struct CompressPDF: Engine {
    func run(_ work: Work) async throws -> [Made] {
        try await work.each { input, _ in
            let document = try PDFs.open(input, name: input.lastPathComponent), out = work.scratch("pdf")
            // Pictures become JPEGs at 150 dots an inch. Words, lines and links stay as they are.
            // PDFKit's own "optimize for screen" option leaves pictures inside existing PDFs alone, so this uses a Quartz filter.
            let pictures: [String: Any] = ["Compression Quality": 0.6, "ImageCompression": "ImageJPEGCompress", "ImageScaleSettings": ["ImageResolution": 150, "ImageScaleInterpolate": 3]]
            guard let filter = QuartzFilter(properties: ["Domains": ["Applications": true], "FilterType": 1, "Name": "Lighter", "FilterData": ["ColorSettings": ["ImageSettings": pictures]]]) else { throw Problem("This Mac couldn't prepare the compression.") }
            try PDFs.save(document, to: out, options: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter])
            guard PDFDocument(url: out)?.pageCount == document.pageCount else { throw Problem("“\(input.lastPathComponent)” couldn't be compressed.") }
            try mustBeSmaller(out, than: input)
            return out
        }.map { $0.named("smaller") }
    }
}

struct SplitPDF: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let every = work.settings["every"]?.text ?? "1"
        return try await work.each { input, progress in
            let name = input.lastPathComponent, document = try PDFs.open(input, name: name), count = document.pageCount
            let size = every == "half" ? (count + 1) / 2 : Int(every) ?? 1
            guard count > size else { throw Problem(count == 1 ? "“\(name)” has only one page." : "“\(name)” has only \(count) pages, so there's nothing to split.") }
            let folder = work.workspace.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for start in stride(from: 0, to: count, by: size) {
                try Task.checkCancellation()
                let end = min(count, start + size), a = numbered(start + 1, of: count), b = numbered(end, of: count)
                try PDFs.save(PDFs.pages(start..<end, of: document, name: name), to: folder.appendingPathComponent("\(input.stem) \(end - start == 1 ? "page \(a)" : "pages \(a)-\(b)").pdf"))
                progress(Double(end) / Double(count))
            }
            return folder
        }.map { $0.named("split") }
    }
}

// MARK: Scans

struct SearchablePDF: Engine {
    func run(_ work: Work) async throws -> [Made] {
        try await work.each { input, progress in
            let document = try PDFs.open(input, name: input.lastPathComponent), out = work.scratch("pdf")
            let found = try Scans.addText(to: document, at: out, progress: progress)
            guard found.scans > 0 else { throw Problem("“\(input.lastPathComponent)” already has text you can search.") }
            guard found.words > 0 else { throw Problem("No text could be read in “\(input.lastPathComponent)”.") }
            return out
        }.map { $0.named("searchable") }
    }
}

enum Scans {
    static func isScan(_ page: PDFPage) -> Bool { (page.string ?? "").filter { !$0.isWhitespace }.count <= 12 }

    /// Puts invisible words over each scanned page, right where they're printed. The page itself is drawn as it was.
    static func addText(to document: PDFDocument, at out: URL, progress: (Double) -> Void = { _ in }) throws -> (scans: Int, words: Int) {
        let result = PDFDocument()
        var scans = 0, words = 0
        for i in 0..<document.pageCount {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = document.page(at: i) else { return }
                if isScan(page) {
                    scans += 1
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate; request.automaticallyDetectsLanguage = true
                    try Reader.perform(request, on: PDFs.picture(of: page, dpi: 200))
                    let lines = (request.results ?? []).compactMap { r in r.topCandidates(1).first.map { ($0.string, r.boundingBox) } }
                    words += lines.count
                    if !lines.isEmpty, let made = try overlaid(page, lines) { result.insert(made, at: result.pageCount); return }
                }
                if let copy = page.copy() as? PDFPage { result.insert(copy, at: result.pageCount) }
            }
            progress(Double(i + 1) / Double(max(1, document.pageCount)))
        }
        try PDFs.save(result, to: out)
        return (scans, words)
    }

    private static func overlaid(_ page: PDFPage, _ lines: [(String, CGRect)]) throws -> PDFPage? {
        let box = page.bounds(for: .cropBox), sideways = page.rotation % 180 != 0
        var sheet = CGRect(origin: .zero, size: sideways ? CGSize(width: box.height, height: box.width) : box.size)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &sheet, nil) else { throw Problem("The new PDF couldn't be written.") }
        context.beginPage(mediaBox: &sheet)
        context.saveGState(); page.draw(with: .cropBox, to: context); context.restoreGState()
        context.setTextDrawingMode(.invisible)
        for (text, b) in lines {
            let place = CGRect(x: b.minX * sheet.width, y: b.minY * sheet.height, width: b.width * sheet.width, height: b.height * sheet.height)
            let font = CTFontCreateWithName("Helvetica" as CFString, max(1, place.height * 0.8), nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font])), width = CTLineGetTypographicBounds(line, nil, nil, nil)
            guard width > 0 else { continue }
            // Stretched to cover the printed line, so selecting it highlights the right words.
            context.saveGState()
            context.translateBy(x: place.minX, y: place.minY + place.height * 0.2); context.scaleBy(x: place.width / width, y: 1)
            context.textPosition = .zero; CTLineDraw(line, context)
            context.restoreGState()
        }
        context.endPage(); context.closePDF()
        return PDFDocument(data: data as Data)?.page(at: 0)?.copy() as? PDFPage
    }

    /// Finds the sheet of paper in a photo and straightens it. A photo with no clear sheet is used whole.
    static func flatten(_ image: CGImage, clean: Bool) throws -> CGImage {
        var picture = CIImage(cgImage: image)
        let request = VNDetectDocumentSegmentationRequest()
        try Reader.perform(request, on: image)
        if let sheet = request.results?.first, sheet.confidence > 0.6 {
            let size = picture.extent.size, at = { (p: CGPoint) in CIVector(x: p.x * size.width, y: p.y * size.height) }
            picture = picture.applyingFilter("CIPerspectiveCorrection", parameters: ["inputTopLeft": at(sheet.topLeft), "inputTopRight": at(sheet.topRight), "inputBottomLeft": at(sheet.bottomLeft), "inputBottomRight": at(sheet.bottomRight)])
            // The edge found can be a hair outside the paper, which leaves a sliver of desk.
            picture = picture.cropped(to: picture.extent.insetBy(dx: picture.extent.width * 0.007, dy: picture.extent.height * 0.007))
        }
        // Lifts shadows and greyish paper to white.
        if clean { picture = picture.applyingFilter("CIDocumentEnhancer", parameters: ["inputAmount": 1.0]) }
        guard let result = CIContext().createCGImage(picture, from: picture.extent.integral, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { throw Problem("The scan couldn't be drawn.") }
        return result
    }
}

struct ScanDocument: Engine {
    func run(_ work: Work) async throws -> [Made] {
        guard let first = work.inputs.first else { throw Problem("Choose a photo first.") }
        let clean = work.settings["look"]?.text != "colour", count = Double(work.inputs.count)
        var sheets: [URL] = []
        for (i, input) in work.inputs.enumerated() {
            try Task.checkCancellation()
            let flat = try Scans.flatten(Pictures.still(input), clean: clean), page = work.scratch("jpg")
            // A resolution that makes the long side eleven inches, about a sheet of paper.
            try Pictures.write(flat, type: .jpeg, quality: 0.8, dpi: Double(max(flat.width, flat.height)) / 11, to: page)
            sheets.append(page); work.progress(Double(i + 1) / count * 0.5)
        }
        let plain = work.scratch("pdf"), out = work.scratch("pdf")
        try PDFs.pages(from: sheets, to: plain)
        let progress = work.progress
        _ = try Scans.addText(to: PDFs.open(plain, name: first.lastPathComponent), at: out) { progress(0.5 + $0 / 2) }
        return [Made(out, name: "\(first.stem) scan", from: first)]
    }
}

struct CropPDF: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let gap: CGFloat = ["none": 0, "small": 14, "wide": 36][work.settings["margin"]?.text ?? "small"] ?? 14
        return try await work.each { input, progress in
            let document = try PDFs.open(input, name: input.lastPathComponent), out = work.scratch("pdf"), count = document.pageCount
            var boxes: [CGRect?] = [], shared: [String: CGRect] = [:]
            let key = { (box: CGRect) in "\(Int(box.width))x\(Int(box.height))" }
            for i in 0..<count {
                try Task.checkCancellation()
                guard let page = document.page(at: i) else { boxes.append(nil); continue }
                let used = try autoreleasepool { try Self.used(page) }
                boxes.append(used)
                if let used { let k = key(page.bounds(for: .cropBox)); shared[k] = shared[k]?.union(used) ?? used }
                progress(Double(i + 1) / Double(max(1, count)))
            }
            var changed = false
            for i in 0..<count {
                // Pages of one size get one crop, so they don't jump around when read.
                guard let page = document.page(at: i), let area = shared[key(page.bounds(for: .cropBox))] else { continue }
                let old = page.bounds(for: .cropBox), new = area.insetBy(dx: -gap, dy: -gap).intersection(old)
                if old.width - new.width > 4 || old.height - new.height > 4 { page.setBounds(new, for: .cropBox); changed = true }
            }
            guard changed else { throw Problem("“\(input.lastPathComponent)” has no wide margins to trim.") }
            try PDFs.save(document, to: out)
            return out
        }.map { $0.named("cropped") }
    }
    /// The part of the page with anything on it, in the page's own measurements.
    static func used(_ page: PDFPage) throws -> CGRect? {
        guard let flat = page.copy() as? PDFPage else { return nil }
        flat.rotation = 0
        // A page can only be drawn while it belongs to a document.
        let holder = PDFDocument(); holder.insert(flat, at: 0)
        defer { withExtendedLifetime(holder) {} }
        let image = try PDFs.picture(of: flat, dpi: 72), w = image.width, h = image.height
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h { for x in 0..<w where data[y * w + x] < 245 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        guard x1 >= x0 else { return nil }
        let box = page.bounds(for: .cropBox), sx = box.width / CGFloat(w), sy = box.height / CGFloat(h)
        return CGRect(x: box.minX + CGFloat(x0) * sx, y: box.minY + CGFloat(h - 1 - y1) * sy, width: CGFloat(x1 - x0 + 1) * sx, height: CGFloat(y1 - y0 + 1) * sy)
    }
}

// MARK: Passwords

struct LockPDF: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let password = work.settings["password"]?.text ?? ""
        guard password.count >= 4 else { throw Problem("Use a password of at least 4 characters.") }
        return try await work.each { input, _ in
            let document = try PDFs.open(input, name: input.lastPathComponent), out = work.scratch("pdf")
            try PDFs.save(document, to: out, options: [.userPasswordOption: password, .ownerPasswordOption: password])
            // Never hand back a file that only looks locked.
            guard let check = PDFDocument(url: out), check.isLocked, check.unlock(withPassword: password) else { throw Problem("The PDF couldn't be locked.") }
            return out
        }.map { $0.named("locked") }
    }
}

struct UnlockPDF: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let password = work.settings["password"]?.text ?? ""
        return try await work.each { input, _ in
            let name = input.lastPathComponent, out = work.scratch("pdf")
            guard let document = PDFDocument(url: input) else { throw Problem("“\(name)” can't be opened as a PDF.") }
            guard document.isEncrypted else { throw Problem("“\(name)” has no password.") }
            guard document.unlock(withPassword: password), !document.isLocked else { throw Problem("That password doesn't open “\(name)”.") }
            // Copying the pages leaves the lock behind.
            let open = try PDFs.pages(0..<document.pageCount, of: document, name: name)
            open.documentAttributes = document.documentAttributes
            if let outline = document.outlineRoot { open.outlineRoot = outline }
            try PDFs.save(open, to: out)
            guard PDFDocument(url: out)?.isEncrypted == false else { throw Problem("The password couldn't be removed.") }
            return out
        }.map { $0.named("unlocked") }
    }
}

// MARK: Word

struct PDFToWord: Engine {
    func run(_ work: Work) async throws -> [Made] {
        try await work.each { input, progress in
            let document = try PDFs.open(input, name: input.lastPathComponent), text = NSMutableAttributedString(), out = work.scratch("docx")
            for i in 0..<document.pageCount {
                try Task.checkCancellation()
                guard let page = document.page(at: i) else { continue }
                let part = try autoreleasepool { try Self.words(on: page) }
                if text.length > 0, part.length > 0 { text.append(NSAttributedString(string: "\u{0C}")) }
                text.append(part)
                progress(Double(i + 1) / Double(document.pageCount))
            }
            guard text.string.contains(where: { !$0.isWhitespace }) else { throw Problem("No text was found in “\(input.lastPathComponent)”.") }
            let data = try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
            try data.write(to: out)
            return out
        }
    }

    /// A PDF breaks every line where it ran out of paper. This joins them back into paragraphs that flow.
    static func words(on page: PDFPage) throws -> NSAttributedString {
        let result = NSMutableAttributedString()
        if Scans.isScan(page) {
            let read = try Reader.text(in: PDFs.picture(of: page, dpi: 200))
            return NSAttributedString(string: read.isEmpty ? "" : read + "\n", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        }
        let lines = (page.selection(for: page.bounds(for: .cropBox))?.selectionsByLine() ?? []).compactMap { line -> (text: NSAttributedString, box: CGRect, size: CGFloat)? in
            guard let text = line.attributedString, text.string.contains(where: { !$0.isWhitespace }) else { return nil }
            let size = (text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? 12
            return (text, line.bounds(for: page), size)
        }
        guard let right = lines.map(\.box.maxX).max(), let left = lines.map(\.box.minX).min() else { return result }
        for (i, line) in lines.enumerated() {
            let piece = plain(line.text)
            if i > 0 {
                let last = lines[i - 1], bullet = line.text.string.trimmingCharacters(in: .whitespaces).range(of: #"^([•◦▪‣\-–*]|\d+[.)]|[a-z][.)])\s"#, options: .regularExpression) != nil
                let gap = last.box.minY - line.box.maxY, sameLine = abs(last.box.midY - line.box.midY) < min(last.box.height, line.box.height) * 0.4
                let filled = last.box.maxX > left + (right - left) * 0.82, close = gap < max(last.box.height, line.box.height) * 0.75 && gap > -last.box.height * 2
                if sameLine { result.append(NSAttributedString(string: "\t")) }
                else if filled, close, !bullet, abs(last.size - line.size) < 0.6 {
                    // A word split by a hyphen at the edge goes back together.
                    if result.string.hasSuffix("-"), result.string.dropLast().last?.isLowercase == true, piece.string.first?.isLowercase == true { result.deleteCharacters(in: NSRange(location: result.length - 1, length: 1)) }
                    else if !result.string.hasSuffix(" ") { result.append(NSAttributedString(string: " ")) }
                } else { result.append(NSAttributedString(string: gap > line.box.height * 0.9 ? "\n\n" : "\n")) }
            }
            result.append(piece)
        }
        result.append(NSAttributedString(string: "\n"))
        return result
    }

    /// Keeps bold, italic, size and colour. Fonts packed in the PDF aren't on this Mac, so they become a close one that is.
    private static func plain(_ text: NSAttributedString) -> NSAttributedString {
        let trimmed = text.string.trimmingCharacters(in: .newlines), result = NSMutableAttributedString(string: trimmed), offset = (text.string as NSString).range(of: trimmed).location
        guard offset != NSNotFound else { return result }
        text.enumerateAttributes(in: NSRange(location: offset, length: result.length)) { found, range, _ in
            let old = found[.font] as? NSFont ?? .systemFont(ofSize: 12), traits = old.fontDescriptor.symbolicTraits, name = old.fontName.lowercased()
            let serif = ["times", "georgia", "garamond", "serif", "roman", "cambria", "palatino", "book"].contains { name.contains($0) } && !name.contains("sans")
            var font = NSFont(name: old.familyName ?? "", size: old.pointSize).flatMap { NSFontManager.shared.availableFontFamilies.contains($0.familyName ?? "") ? $0 : nil } ?? NSFont(name: serif ? "Times New Roman" : "Helvetica", size: old.pointSize) ?? .systemFont(ofSize: old.pointSize)
            if traits.contains(.bold) || name.contains("bold") { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
            if traits.contains(.italic) || name.contains("italic") || name.contains("oblique") { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var keep: [NSAttributedString.Key: Any] = [.font: font]
            keep[.foregroundColor] = found[.foregroundColor]; keep[.link] = found[.link]
            result.setAttributes(keep, range: NSRange(location: range.location - offset, length: range.length))
        }
        return result
    }
}
