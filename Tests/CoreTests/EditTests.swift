import AppKit
import CoreText
import Foundation
import PDFKit
import Registry
import Testing
@testable import Core

/// Every readable part of a file: the file itself, and each compressed piece of a PDF opened up.
func insides(_ url: URL) throws -> Data {
    let data = try Data(contentsOf: url)
    var all = data, from = data.startIndex
    while let start = data.range(of: Data("stream".utf8), in: from..<data.endIndex), let end = data.range(of: Data("endstream".utf8), in: start.upperBound..<data.endIndex) {
        var body = data[start.upperBound..<end.lowerBound]
        while let c = body.first, c == 10 || c == 13 { body = body.dropFirst() }
        if let open = try? (Data(body.dropFirst(2)) as NSData).decompressed(using: .zlib) { all.append(open as Data) }
        from = end.upperBound
    }
    return all
}

/// The drawing instructions of one page, whether they're in one piece or several.
func instructions(_ url: URL, page: Int) throws -> Data {
    let document = try #require(CGPDFDocument(url as CFURL)), page = try #require(document.page(at: page)?.dictionary), all = NSMutableData()
    defer { withExtendedLifetime(document) {} }
    func add(_ s: CGPDFStreamRef) { var how = CGPDFDataFormat.raw; if let d = CGPDFStreamCopyData(s, &how) { all.append(d as Data) } }
    var one: CGPDFStreamRef?, several: CGPDFArrayRef?
    if CGPDFDictionaryGetStream(page, "Contents", &one), let one { add(one) }
    else if CGPDFDictionaryGetArray(page, "Contents", &several), let several { for i in 0..<CGPDFArrayGetCount(several) { var s: CGPDFStreamRef?; if CGPDFArrayGetStream(several, i, &s), let s { add(s) } } }
    #expect(all.length > 60)
    return all as Data
}

@Suite(.serialized) @MainActor struct EditToolTests {
    func pdf(_ f: Fixture, _ name: String, _ pages: [[String]], turned: Int = 0) throws -> URL {
        let url = f.folder.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let c = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        for lines in pages {
            c.beginPDFPage(nil)
            for (i, line) in lines.enumerated() { c.textPosition = CGPoint(x: 72, y: 700 - Double(i) * 40); CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: [.font: NSFont(name: "Helvetica", size: 18)!])), c) }
            c.endPDFPage()
        }
        c.closePDF()
        if turned != 0 { let d = try #require(PDFDocument(url: url)); for i in 0..<d.pageCount { d.page(at: i)?.rotation = turned }; #expect(d.write(to: url)) }
        return url
    }
    func pixel(_ image: CGImage, _ x: Double, _ y: Double) throws -> [Int] {
        let c = try Pictures.canvas(image.width, image.height, like: image, clear: false)
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = try #require(c.data?.assumingMemoryBound(to: UInt8.self)), i = Int(y * Double(image.height - 1)) * c.bytesPerRow + Int(x * Double(image.width - 1)) * 4
        return (0..<3).map { Int(data[i + $0]) }
    }

    @Test func trimmingKeepsTheRightParts() async throws {
        let f = try Fixture(), clip = f.folder.appendingPathComponent("Clip.mp4")
        // Red, then green, then blue, a second each.
        try await FFmpeg.run(["-f", "lavfi", "-i", "color=red:s=320x180:d=1:r=30", "-f", "lavfi", "-i", "color=lime:s=320x180:d=1:r=30", "-f", "lavfi", "-i", "color=blue:s=320x180:d=1:r=30", "-f", "lavfi", "-i", "sine=d=3", "-filter_complex", "[0][1][2]concat=n=3[v]", "-map", "[v]", "-map", "3:a", "-c:v", "h264_videotoolbox", "-g", "15", "-c:a", "aac", FFmpeg.file(clip)])
        func at(_ time: Double, _ url: URL) async throws -> [Int] {
            let still = f.folder.appendingPathComponent("still-\(UUID()).png")
            try await FFmpeg.run(["-ss", "\(time)", "-i", FFmpeg.file(url), "-frames:v", "1", FFmpeg.file(still)])
            return try pixel(Pictures.still(still), 0.5, 0.5).map { $0 > 128 ? 1 : 0 }
        }
        let cut = try await finish("trim-video", [clip], ["edits": Edits(keep: [.init(0, 0.8), .init(2.2, 3)]).setting])
        #expect(cut.state == .done, "\(cut.state)")
        let media = try await Media.read(made(cut))
        #expect(abs(media.duration - 1.6) < 0.1 && media.audio == "aac"); #expect(try await at(0.4, made(cut)) == [1, 0, 0]); #expect(try await at(1.2, made(cut)) == [0, 0, 1])
        let quick = try await finish("trim-video", [clip], ["edits": Edits(keep: [.init(1, 2)]).setting, "quick": .flag(true)])
        #expect(try await at(0.5, made(quick)) == [0, 1, 0]); #expect(try await abs(Media.read(made(quick)).duration - 1) < 0.2)
        #expect(f.names.filter { !$0.hasPrefix("still") } == ["Clip trimmed 2.mp4", "Clip trimmed.mp4", "Clip.mp4"])

        for ext in ["mp3", "wav", "flac", "m4a"] {
            let song = f.folder.appendingPathComponent("Song.\(ext)")
            try await FFmpeg.run(["-f", "lavfi", "-i", "sine=d=3", "-metadata", "title=Tide", FFmpeg.file(song)])
            let job = try await finish("trim-audio", [song], ["edits": Edits(keep: [.init(0.5, 1), .init(2, 2.5)]).setting])
            #expect(job.state == .done, "\(ext): \(job.state)"); #expect(try await abs(Media.read(made(job)).duration - 1) < 0.1); #expect(try made(job).pathExtension == ext)
        }
        let whole = try await finish("trim-video", [clip], ["edits": Edits(keep: [.init(0, 3)]).setting])
        #expect(whole.state == .failed("Everything is still being kept. Move an end, or cut out a part."))
        #expect(Trim.tidy([.init(2, 9), .init(-1, 0.5), .init(0.4, 1), .init(1.5, 1.4)], length: 3) == [.init(0, 1), .init(2, 3)])
    }

    @Test func marksLandWhereTheyWereDrawn() async throws {
        let f = try Fixture(), photo = try f.photo("Shot.png", .png, grain: 0)
        var box = Mark(.cover, [.init(0.1, 0.1), .init(0.3, 0.3)]); box.color = 0
        var dot = Mark(.number, [.init(0.8, 0.8)]); dot.text = "1"; dot.color = 0x00FF00
        var words = Mark(.text, [.init(0.4, 0.5)]); words.text = "Look here"; words.size = 2; words.color = 0
        let job = try await finish("mark-up", [photo], ["edits": Edits(marks: [box, dot, words, Mark(.arrow, [.init(0.4, 0.9), .init(0.6, 0.7)]), Mark(.pen, [.init(0.1, 0.5), .init(0.2, 0.6), .init(0.3, 0.5)]), Mark(.highlight, [.init(0.5, 0.1), .init(0.7, 0.2)])]).setting])
        #expect(job.state == .done, "\(job.state)")
        let image = try Pictures.still(made(job)), before = try Pictures.still(photo)
        #expect(try pixel(image, 0.2, 0.2) == [0, 0, 0]); #expect(try pixel(image, 0.35, 0.35) == pixel(before, 0.35, 0.35)); #expect(try pixel(image, 0.775, 0.8)[1] > 200)
        #expect(try Reader.text(in: image).contains("Look here")); #expect(image.width == before.width)
        #expect(try await finish("mark-up", [photo], ["edits": Edits().setting]).state == .failed("Draw something on the picture first."))
    }

    @Test func redactedPicturesHaveNothingUnderneath() async throws {
        let f = try Fixture(), note = try f.words("Note.png", ["Dear Harbour Office", "My code is Seagull99", "Regards"])
        let marks = try Sensitive.find(.words("seagull99"), in: note)
        #expect(marks.count == 1)
        let job = try await finish("redact", [note], ["edits": Edits(marks: marks).setting])
        let read = try Reader.text(in: Pictures.still(made(job)))
        #expect(!read.lowercased().contains("seagull")); #expect(read.contains("Harbour Office") && read.contains("Regards") && read.contains("My code"))
    }

    @Test func redactedPDFsHaveNothingUnderneath() async throws {
        let f = try Fixture(), secret = "Seagull99"
        for turned in [0, 90, 180, 270] {
            let file = try pdf(f, "Lease \(turned).pdf", [["Tenant agreement", "First page"], ["The code is \(secret)", "Call +1 415 555 0132 or a.reed@example.com", "Card 4111 1111 1111 1111", "Kept line of words"], ["Last page"]], turned: turned)
            // The usual ways hidden words survive: a link to the page, its name in the outline, a note, and the document's details.
            let d = try #require(PDFDocument(url: file)), two = try #require(d.page(at: 1)), link = PDFAnnotation(bounds: .init(x: 72, y: 600, width: 90, height: 20), forType: .link, withProperties: nil)
            link.destination = PDFDestination(page: two, at: .zero); d.page(at: 0)?.addAnnotation(link)
            let remark = PDFAnnotation(bounds: .init(x: 300, y: 300, width: 20, height: 20), forType: .text, withProperties: nil); remark.contents = secret; two.addAnnotation(remark)
            let root = PDFOutline(), entry = PDFOutline(); entry.label = secret; entry.destination = PDFDestination(page: two, at: .zero); root.insertChild(entry, at: 0); d.outlineRoot = root
            d.documentAttributes = [PDFDocumentAttribute.titleAttribute: secret]
            #expect(d.write(to: file)); #expect(PDFDocument(url: file)?.string?.contains(secret) == true)
            let original = try insides(file); #expect(original.range(of: Data(secret.utf8)) != nil, "the check itself can see the secret")

            let marks = try Sensitive.find(.words(secret), in: file) + Sensitive.find(.details, in: file)
            #expect(marks.count == 4 && marks.allSatisfy { $0.page == 1 }, "\(turned): \(marks.count)")
            let job = try await finish("redact", [file], ["edits": Edits(marks: marks).setting])
            #expect(job.state == .done, "\(job.state)")
            let result = try #require(PDFDocument(url: made(job))), words = result.string ?? "", raw = try insides(made(job))
            #expect(result.pageCount == 3)
            for hidden in [secret, "415 555", "a.reed", "4111"] { #expect(!words.contains(hidden)); #expect(raw.range(of: Data(hidden.utf8)) == nil, "\(turned): \(hidden) is still in the file") }
            // The original's drawing instructions for that page must be gone as well, whatever way they were written.
            let body = try instructions(file, page: 2)
            // The first line printed is the one with the code.
            let line = try #require(body.range(of: Data("] TJ".utf8))), secretLine = body[max(body.startIndex, line.lowerBound - 60)..<line.upperBound]
            #expect(original.range(of: secretLine) != nil); #expect(raw.range(of: secretLine) == nil, "\(turned): \(String(decoding: secretLine, as: UTF8.self))")
            let seen = try Reader.text(in: PDFs.picture(of: result.page(at: 1)!, dpi: 200))
            #expect(!seen.contains("Seagull") && !seen.contains("4111") && seen.contains("Kept line of words"), "\(turned): \(seen)")
            #expect(words.contains("Tenant agreement") && words.contains("Last page") && words.contains("Kept line"))
        }
    }

    @Test func detailsAreSpotted() {
        func found(_ text: String) -> [String] { Sensitive.ranges(.details, in: text).map { (text as NSString).substring(with: $0) } }
        #expect(found("Card 4111 1111 1111 1111 on file") == ["4111 1111 1111 1111"]); #expect(Sensitive.isCard("4111-1111-1111-1111") && !Sensitive.isCard("4111 1111 1111 1112"))
        #expect(found("Pay DE89 3704 0044 0532 0130 00 today") == ["DE89 3704 0044 0532 0130 00"])
        #expect(found("SSN 078-05-1120") == ["078-05-1120"]); #expect(found("Ordinary words, 12 boats and 3 ropes") == [])
    }

    @Test func pagesCanBeMovedTurnedAndTakenOut() async throws {
        let f = try Fixture(), file = try pdf(f, "Book.pdf", [["Alpha"], ["Bravo"], ["Charlie"], ["Delta"]])
        let d = try #require(PDFDocument(url: file)), link = PDFAnnotation(bounds: .init(x: 72, y: 600, width: 90, height: 20), forType: .link, withProperties: nil)
        link.destination = PDFDestination(page: d.page(at: 1)!, at: .zero); d.page(at: 0)?.addAnnotation(link); #expect(d.write(to: file))
        let job = try await finish("organize-pdf", [file], ["edits": Edits(pages: [.init(3), .init(0, turns: 1), .init(2, turns: -1)]).setting])
        #expect(job.state == .done, "\(job.state)")
        let result = try #require(PDFDocument(url: made(job)))
        #expect((0..<result.pageCount).map { result.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) } == ["Delta", "Alpha", "Charlie"]); #expect((0..<3).map { result.page(at: $0)?.rotation } == [0, 90, 270])
        let body = try instructions(file, page: 2)
        #expect(try insides(file).range(of: body.suffix(60)) != nil)
        #expect(try insides(made(job)).range(of: body.suffix(60)) == nil, "a deleted page is still inside the file")
        #expect(try await finish("organize-pdf", [file], ["edits": Edits(pages: (0..<4).map { .init($0) }).setting]).state == .failed("Nothing has changed yet."))
        #expect(try await finish("organize-pdf", [file], ["edits": Edits(pages: [.init(9)]).setting]).state == .failed("Page 10 can't be read."))
    }

    @Test func formsAreFilledSignedAndLocked() async throws {
        let f = try Fixture(), file = try pdf(f, "Form.pdf", [["Name", "Agree"]]), d = try #require(PDFDocument(url: file)), page = try #require(d.page(at: 0))
        let name = PDFAnnotation(bounds: .init(x: 200, y: 690, width: 300, height: 30), forType: .widget, withProperties: nil); name.widgetFieldType = .text; name.fieldName = "name"; name.font = .systemFont(ofSize: 16); page.addAnnotation(name)
        let agree = PDFAnnotation(bounds: .init(x: 200, y: 650, width: 24, height: 24), forType: .widget, withProperties: nil); agree.widgetFieldType = .button; agree.widgetControlType = .checkBoxControl; agree.fieldName = "agree"; agree.buttonWidgetStateString = "Yes"; page.addAnnotation(agree)
        #expect(d.write(to: file))
        let fields = try FormField.all(in: file)
        #expect(fields.map(\.name) == ["name", "agree"] && fields.map(\.kind) == [.text(lines: false), .tick], "\(fields)")
        var sign = Mark(.signature, [.init(0.3, 0.7), .init(0.6, 0.8)]); sign.color = 0x111188; sign.strokes = [[.init(0, 0.5), .init(0.3, 0), .init(0.6, 1), .init(1, 0.5)]]
        var date = Mark(.text, [.init(0.1, 0.6)]); date.text = "29 December"; date.color = 0
        let answers = [Edits.Field(fields[0].id, "Åse Reed"), Edits.Field(fields[1].id, "on")]
        let job = try await finish("fill-sign", [file], ["edits": Edits(marks: [sign, date], fields: answers).setting])
        #expect(job.state == .done, "\(job.state)"); #expect(try made(job).lastPathComponent == "Form signed.pdf")
        let done = try #require(PDFDocument(url: made(job))), sheet = try #require(done.page(at: 0))
        #expect(sheet.annotations.isEmpty); #expect(try Reader.text(in: PDFs.picture(of: sheet, dpi: 200)).contains("29 December")); #expect(sheet.string?.contains("Reed") == true && sheet.string?.contains("29 December") == true, "\(sheet.string ?? "")")
        if let keep = ProcessInfo.processInfo.environment["PK_KEEP"] { try Pictures.write(PDFs.picture(of: sheet, dpi: 100), type: .png, to: URL(fileURLWithPath: keep).appendingPathComponent("form.png")) }
        let picture = try PDFs.picture(of: sheet, dpi: 100), empty = try PDFs.picture(of: page, dpi: 100), tick = CGRect(x: 200 / 612.0, y: 1 - 674 / 792.0, width: 24 / 612.0, height: 24 / 792.0)
        func dark(_ image: CGImage, _ r: CGRect) throws -> Int { try (0..<400).filter { try pixel(image, r.minX + r.width * Double($0 % 20) / 20, r.minY + r.height * Double($0 / 20) / 20).reduce(0, +) < 380 }.count }
        #expect(try dark(picture, tick) > dark(empty, tick) + 5, "the tick can't be seen"); #expect(try dark(picture, CGRect(x: 0.3, y: 0.7, width: 0.3, height: 0.1)) > 3)
        let open = try await finish("fill-sign", [file], ["edits": Edits(fields: answers).setting, "flatten": .flag(false)])
        #expect(try PDFDocument(url: made(open))?.page(at: 0)?.annotations.first?.widgetStringValue == "Åse Reed")
        #expect(try FormField.all(in: file)[0].value.isEmpty, "the original stays empty")
    }

    /// A form written out by hand, whose boxes bring their own tick, the way most real forms do.
    @Test func aFormsOwnTickIsUsed() async throws {
        let f = try Fixture(), file = f.folder.appendingPathComponent("Real.pdf")
        let on = "0 0 1 rg 6 6 12 12 re f", off = "1 1 1 rg 0 0 24 24 re f"
        let form = { (s: String) in "<< /Type /XObject /Subtype /Form /BBox [0 0 24 24] /Resources << >> /Length \(s.count) >>\nstream\n\(s)\nendstream" }
        let button = { (rect: String, parent: String) in "<< /Type /Annot /Subtype /Widget /F 4 /Rect [\(rect)] \(parent) /MK << /CA (4) >> /AS /Off /AP << /N << /Yes 5 0 R /Off 6 0 R >> >> >>" }
        let objects = ["<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R 7 0 R] >> >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>", "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Annots [4 0 R 7 0 R] >>",
                       button("100 200 124 224", "/FT /Btn /T (agree) /V /Off"), form(on), form(off), button("100 100 124 124", "/FT /Btn /T (post) /V /Off")]
        var text = "%PDF-1.5\n", places: [Int] = []
        for (i, o) in objects.enumerated() { places.append(text.utf8.count); text += "\(i + 1) 0 obj\n\(o)\nendobj\n" }
        let table = text.utf8.count
        text += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n" + places.map { String(format: "%010d 00000 n \n", $0) }.joined() + "trailer << /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n"
        try Data(text.utf8).write(to: file)
        let fields = try FormField.all(in: file)
        #expect(fields.map(\.name) == ["agree", "post"] && fields.allSatisfy { $0.kind == .tick })
        let job = try await finish("fill-sign", [file], ["edits": Edits(fields: [.init(fields[0].id, "on")]).setting])
        #expect(job.state == .done, "\(job.state)")
        let done = try #require(PDFDocument(url: made(job))), picture = try PDFs.picture(of: done.page(at: 0)!, dpi: 144)
        #expect(try pixel(picture, 112 / 300.0, 1 - 212 / 300.0)[2] > 200 && pixel(picture, 112 / 300.0, 1 - 212 / 300.0)[0] < 60, "the form's own blue tick")
        #expect(try pixel(picture, 112 / 300.0, 1 - 112 / 300.0) == [255, 255, 255], "the other box stays empty")
    }
}
