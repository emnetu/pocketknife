import AppKit
import AVFoundation
import Foundation
import PDFKit
import Registry
import Testing
@testable import Core

extension Fixture {
    /// A made-up photo with soft gradients and grain, so there's something to compress.
    func photo(_ name: String, _ type: UTType, width: Int = 900, height: Int = 600, grain: Int = 14) throws -> URL {
        var random = SystemRandomNumberGenerator(), pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height { for x in 0..<width {
            let i = (y * width + x) * 4, n = grain == 0 ? 0 : Int.random(in: -grain...grain, using: &random)
            pixels[i] = UInt8(clamping: x * 255 / width + n); pixels[i + 1] = UInt8(clamping: y * 255 / height + n); pixels[i + 2] = UInt8(clamping: 140 + n)
        } }
        let context = try #require(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let url = folder.appendingPathComponent(name)
        try Pictures.write(try #require(context.makeImage()), type: type, quality: type == .png ? nil : 0.98, dpi: 144, to: url)
        return url
    }
    func words(_ name: String, _ lines: [String]) throws -> URL {
        let size = CGSize(width: 1000, height: 120 + lines.count * 80)
        let image = NSImage(size: size, flipped: true) { _ in
            NSColor.white.setFill(); CGRect(origin: .zero, size: size).fill()
            for (i, line) in lines.enumerated() { (line as NSString).draw(at: .init(x: 60, y: 50 + i * 80), withAttributes: [.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black]) }
            return true
        }
        let url = folder.appendingPathComponent(name)
        try Pictures.write(try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil)), type: .png, to: url)
        return url
    }
    func text(_ name: String, _ content: String) throws -> URL { let url = folder.appendingPathComponent(name); try Data(content.utf8).write(to: url); return url }
    func sample(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Replies/\(name)"), to: url)
        return url
    }
}
func bytes(_ url: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0 }

@Suite(.serialized) @MainActor struct MediaToolTests {
    @Test func compressedVideoIsSmallerAndWhole() async throws {
        let f = try Fixture(), clip = f.folder.appendingPathComponent("Clip.mp4")
        try await FFmpeg.run(["-f", "lavfi", "-i", "testsrc2=s=1921x1201:d=2:r=30,noise=alls=12:allf=t,crop=1921:1201", "-f", "lavfi", "-i", "sine=d=2", "-c:v", "mpeg4", "-q:v", "2", FFmpeg.file(clip)])
        for (settings, short, codec) in [(["size": .text("same")], 1200, "hevc"), (["size": .text("tiny"), "compatible": .flag(true)], 720, "h264")] as [(SettingValues, Int, String)] {
            let job = try await finish("compress-video", [clip], settings)
            #expect(job.state == .done, "\(job.state)")
            let file = try made(job), media = try await Media.read(file)
            #expect(bytes(file) < bytes(clip)); #expect(media.video == codec && media.audio == "aac"); #expect(abs(media.duration - 2) < 0.1)
            let track = try #require(try await AVURLAsset(url: file).loadTracks(withMediaType: .video).first)
            #expect(try await Int(track.load(.naturalSize).height) == short)
        }
        #expect(f.names == ["Clip smaller 2.mp4", "Clip smaller.mp4", "Clip.mp4"])
    }

    @Test func squeezedVideoIsRefusedNotMadeWorse() async throws {
        let f = try Fixture(), clip = f.folder.appendingPathComponent("Tiny.mp4")
        try await FFmpeg.run(["-f", "lavfi", "-i", "color=c=blue:s=320x180:d=1", "-c:v", "h264_videotoolbox", "-b:v", "20k", FFmpeg.file(clip)])
        let job = try await finish("compress-video", [clip], ["compatible": .flag(true)])
        guard case .failed(let why) = job.state else { if bytes(try made(job)) < bytes(clip) { return }; Issue.record("saved a bigger file"); return }
        #expect(why.contains("already")); #expect(f.names == ["Tiny.mp4"])
    }

    @Test func soundComesOutInEveryFormat() async throws {
        let f = try Fixture(), clip = try await f.video("Clip.mov", ["-c:v", "h264_videotoolbox", "-c:a", "aac"])
        for (format, codec) in [("m4a", "aac"), ("mp3", "mp3"), ("wav", "pcm_s16le"), ("flac", "flac")] {
            let job = try await finish("extract-audio", [clip], ["format": .text(format)])
            #expect(job.state == .done, "\(format): \(job.state)")
            let media = try await Media.read(made(job)); #expect(media.audio == codec && media.video == nil)
        }
        let song = f.folder.appendingPathComponent("Clip.flac")
        for format in ["mp3", "m4a", "wav"] {
            let job = try await finish("convert-audio", [song], ["format": .text(format)])
            #expect(try await abs(Media.read(made(job)).duration - 1) < 0.1, "\(format)")
        }
        let silent = try await finish("extract-audio", [try await f.video("Silent.mov", ["-c:v", "h264_videotoolbox"], sound: false)])
        #expect(silent.state == .failed("This file has no sound."))
    }

    @Test func coverArtAndTitleSurvive() async throws {
        let f = try Fixture(), cover = try f.image("Cover.jpg", .jpeg), song = f.folder.appendingPathComponent("Song.mp3")
        try await FFmpeg.run(["-f", "lavfi", "-i", "sine=d=1", "-i", FFmpeg.file(cover), "-map", "0:a", "-map", "1:v", "-c:a", "libmp3lame", "-c:v", "mjpeg", "-disposition:v", "attached_pic", "-metadata", "title=Low Tide", FFmpeg.file(song)])
        for format in ["m4a", "flac"] {
            let file = try made(try await finish("convert-audio", [song], ["format": .text(format)]))
            #expect(try await Media.read(file).hasCover, "\(format)")
            if format == "m4a" { let titles = try await AVURLAsset(url: file).load(.commonMetadata).filter { $0.commonKey == .commonKeyTitle }; #expect(try await titles.first?.load(.stringValue) == "Low Tide") }
        }
    }

    @Test func gifHasTheChosenWidthAndSpeed() async throws {
        let f = try Fixture(), clip = f.folder.appendingPathComponent("Clip.mp4")
        try await FFmpeg.run(["-f", "lavfi", "-i", "testsrc2=s=1280x720:d=1:r=30", "-c:v", "h264_videotoolbox", FFmpeg.file(clip)])
        let gif = try made(try await finish("video-to-gif", [clip], ["width": .text("480"), "fps": .text("10")]))
        #expect(try size(gif) == [480, 270]); #expect(try CGImageSourceGetCount(Pictures.open(gif)) == 10)
    }
}

@Suite(.serialized) @MainActor struct PictureToolTests {
    @Test func photosGetSmallerAndKeepTheirDetails() async throws {
        let f = try Fixture()
        for (name, type) in [("Photo.jpg", UTType.jpeg), ("Photo.heic", .heic)] {
            let photo = try f.photo(name, type), file = try made(try await finish("compress-images", [photo]))
            #expect(bytes(file) < bytes(photo)); #expect(try size(file) == [900, 600])
            let info = Pictures.properties(try Pictures.open(file))
            #expect(info[kCGImagePropertyDPIWidth] as? Int == 144); #expect((info[kCGImagePropertyProfileName] as? String)?.contains("P3") == true)
        }
        #expect(f.names.contains("Photo smaller.jpg"))
    }

    @Test func screenshotsKeepTheirPixelsAndColours() async throws {
        let f = try Fixture(), shot = try f.photo("Shot.png", .png, grain: 0)
        let job = try await finish("compress-images", [shot], ["quality": .number(0.7)])
        #expect(job.state == .done, "\(job.state)")
        let file = try made(job), info = Pictures.properties(try Pictures.open(file))
        #expect(bytes(file) < bytes(shot)); #expect(try size(file) == [900, 600])
        #expect(info[kCGImagePropertyDPIWidth] as? Int == 144); #expect((info[kCGImagePropertyProfileName] as? String)?.contains("P3") == true)
        let changed = try PNG.difference(shot, file); #expect(changed < 0.013)
        // At the top setting nothing visible may change at all.
        let best = try await finish("compress-images", [shot], ["quality": .number(0.95)])
        if best.state == .done { let changed = try PNG.difference(shot, made(best)); #expect(changed < 0.002) }
    }

    @Test func clearPNGStaysClear() async throws {
        let f = try Fixture(), url = f.folder.appendingPathComponent("Logo.png")
        let image = NSImage(size: .init(width: 600, height: 600), flipped: false) { _ in NSColor.systemTeal.setFill(); NSBezierPath(ovalIn: .init(x: 100, y: 100, width: 400, height: 400)).fill(); return true }
        try Pictures.write(try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil)), type: .png, to: url)
        let job = try await finish("compress-images", [url])
        #expect(job.state == .done, "\(job.state)")
        let result = try Pictures.upright(Pictures.open(made(job)), name: ""), rep = NSBitmapImageRep(cgImage: result)
        #expect(Pictures.hasAlpha(result)); #expect(rep.colorAt(x: 5, y: 5)?.alphaComponent == 0); #expect((rep.colorAt(x: result.width / 2, y: result.height / 2)?.alphaComponent ?? 0) > 0.99)
    }

    @Test func animatedPicturesAreLeftAlone() async throws {
        let f = try Fixture(), gif = f.folder.appendingPathComponent("Loop.gif")
        try await FFmpeg.run(["-f", "lavfi", "-i", "testsrc2=s=64x64:d=1:r=5", FFmpeg.file(gif)])
        guard case .failed(let why) = try await finish("compress-images", [gif]).state else { Issue.record("compressed an animation"); return }
        #expect(why.contains("animated"))
    }

    @Test func subjectIsLiftedOut() async throws {
        let f = try Fixture(), url = f.folder.appendingPathComponent("Mug.png")
        let image = NSImage(size: .init(width: 800, height: 800), flipped: false) { r in
            NSGradient(starting: .init(white: 0.92, alpha: 1), ending: .init(white: 0.8, alpha: 1))!.draw(in: r, angle: 90)
            NSColor.systemRed.setFill(); NSBezierPath(roundedRect: .init(x: 240, y: 180, width: 280, height: 400), xRadius: 30, yRadius: 30).fill()
            NSColor.systemRed.setStroke(); let handle = NSBezierPath(ovalIn: .init(x: 470, y: 290, width: 160, height: 190)); handle.lineWidth = 36; handle.stroke()
            return true
        }
        try Pictures.write(try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil)), type: .png, to: url)
        let job = try await finish("remove-background", [url])
        #expect(job.state == .done, "\(job.state)"); guard job.state == .done else { return }
        let result = try Pictures.upright(Pictures.open(made(job)), name: ""), rep = NSBitmapImageRep(cgImage: result), w = result.width
        #expect((rep.colorAt(x: 10, y: 10)?.alphaComponent ?? 1) < 0.05); #expect((rep.colorAt(x: w * 38 / 80, y: w * 42 / 80)?.alphaComponent ?? 0) > 0.95)
        let trimmed = try made(try await finish("remove-background", [url], ["trim": .flag(true)]))
        #expect(try size(trimmed)[0] < w)
    }
}

@Suite(.serialized) @MainActor struct DocumentToolTests {
    @Test func picturesBecomeOnePDF() async throws {
        let f = try Fixture(), a = try f.photo("A.jpg", .jpeg), b = try f.image("B.png", .png, width: 300, height: 700), c = try f.image("C.png", .png)
        let file = try made(try await finish("images-to-pdf", [a, b, c], ["page": .text("a4")])), pdf = try #require(PDFDocument(url: file))
        #expect(file.lastPathComponent == "A and 2 more.pdf"); #expect(pdf.pageCount == 3)
        #expect(pdf.page(at: 0)?.bounds(for: .mediaBox).size == CGSize(width: 842, height: 595)); #expect(pdf.page(at: 1)?.bounds(for: .mediaBox).size == CGSize(width: 595, height: 842))
        #expect(bytes(file) < bytes(a) * 2, "photos aren't unpacked: \(bytes(file)) from \(bytes(a))")
    }

    @Test func pdfPagesBecomePicturesInTheirOwnFolder() async throws {
        let f = try Fixture(), pages = try (0..<11).map { try f.image("p\($0).png", .png, width: 200, height: 100) }
        let pdf = try made(try await finish("images-to-pdf", pages)), job = try await finish("pdf-to-images", [pdf], ["format": .text("jpeg"), "dpi": .text("150")])
        #expect(job.state == .done, "\(job.state)")
        let folder = try made(job), names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(names.count == 11 && names.first == "p0 and 10 more page 01.jpg", "\(names)")
        let first = folder.appendingPathComponent(names[0]), info = Pictures.properties(try Pictures.open(first))
        #expect(info[kCGImagePropertyDPIWidth] as? Int == 150)
        let expected = try #require(PDFDocument(url: pdf)?.page(at: 0)).bounds(for: .cropBox).width * 150 / 72
        #expect(abs(Double(try size(first)[0]) - expected) <= 1)
        // Undo must not take someone's own file with it.
        try Data("mine".utf8).write(to: folder.appendingPathComponent("mine.txt"))
        #expect(throws: Problem.self) { try job.outputs[0].trash() }
        #expect(FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func turnedPagesComeOutTheRightWayUp() async throws {
        let f = try Fixture(), source = try made(try await finish("images-to-pdf", [try f.image("Wide.png", .png, width: 400, height: 100)]))
        let document = try #require(PDFDocument(url: source)); document.page(at: 0)?.rotation = 90
        let turned = f.folder.appendingPathComponent("Turned.pdf"); #expect(document.write(to: turned))
        let picture = try made(try await finish("pdf-to-images", [turned], ["dpi": .text("72")]))
        #expect(try size(picture) == [100, 400])
        let rep = NSBitmapImageRep(cgImage: try Pictures.upright(Pictures.open(picture), name: "")), middle = rep.colorAt(x: 50, y: 200)
        #expect((middle?.redComponent ?? 0) > 0.7 && (middle?.greenComponent ?? 1) < 0.5, "the page is drawn, not blank")
    }

    @Test func textIsReadFromPicturesScansAndPDFs() async throws {
        let f = try Fixture(), shot = try f.words("Sign.png", ["The harbour opens at nine", "Tickets cost twelve pounds"])
        let read = try String(contentsOf: made(try await finish("extract-text", [shot])), encoding: .utf8)
        #expect(read.contains("harbour opens at nine") && read.contains("Tickets cost twelve pounds"), "\(read)")
        let scan = try made(try await finish("images-to-pdf", [shot])), again = try await finish("extract-text", [scan])
        #expect(try String(contentsOf: made(again), encoding: .utf8).contains("harbour opens at nine"))
        #expect(try await finish("extract-text", [try f.image("Blank.png", .png)]).state == .failed("No text was found in “Blank.png”."))
    }

    static let notes = "# Trip notes\n\nPack **light** and bring a [map](https://example.com/map).\n\n- Boots\n- Rope\n  - Short one\n\n1. Walk\n2. Rest\n\n| Item | Cost |\n| --- | --- |\n| Tent | 40 |\n\n> Mind the *tide*.\n\n```\nlet x = 1 < 2\n```\n"

    @Test func markdownGoesToEveryFormatAndBack() async throws {
        let f = try Fixture(), notes = try f.text("Notes.md", Self.notes)
        for format in ["html", "docx", "rtf", "txt"] {
            let job = try await finish("convert-documents", [notes], ["format": .text(format)])
            #expect(job.state == .done, "\(format): \(job.state)"); #expect(try bytes(made(job)) > 100)
        }
        let html = try String(contentsOf: f.folder.appendingPathComponent("Notes.html"), encoding: .utf8)
        for piece in ["<h1>Trip notes</h1>", "<strong>light</strong>", "href=\"https://example.com/map\"", "<td>Tent</td>", "<blockquote>", "let x = 1 &lt; 2"] { #expect(html.contains(piece), "\(piece) in \(html.suffix(900))") }
        let back = try String(contentsOf: made(try await finish("convert-documents", [f.folder.appendingPathComponent("Notes.html")], ["format": .text("markdown")])), encoding: .utf8)
        #expect(back == Self.notes, "\(back)")
        #expect(try String(contentsOf: f.folder.appendingPathComponent("Notes.txt"), encoding: .utf8).contains("Pack light and bring a map"))
    }

    @Test func wordKeepsItsStructure() async throws {
        let f = try Fixture(), report = try f.sample("Report.docx")
        let text = try String(contentsOf: made(try await finish("convert-documents", [report], ["format": .text("markdown")])), encoding: .utf8)
        for piece in ["# Quarterly report", "## Costs", "**Bold words**", "- First point\n- Second point", "| Paper | 12.50 |"] { #expect(text.contains(piece), "\(piece) in \(text.prefix(500))") }
        let plain = try String(contentsOf: made(try await finish("convert-documents", [report], ["format": .text("txt")])), encoding: .utf8)
        #expect(plain.contains("Quarterly report") && plain.contains("Second point"))
    }

    @Test func wordBecomesAPagedPDF() async throws {
        let f = try Fixture(), file = try made(try await finish("word-to-pdf", [try f.sample("Report.docx")])), pdf = try #require(PDFDocument(url: file))
        #expect(pdf.pageCount == 3 || pdf.pageCount == 2, "\(pdf.pageCount) pages")
        #expect(pdf.page(at: 0)?.bounds(for: .mediaBox).size == CGSize(width: 612, height: 792))
        let line = try #require(pdf.findString("Quarterly report", withOptions: []).first), page = try #require(pdf.page(at: 0)), box = line.bounds(for: page)
        // 20 point bold Helvetica sets this about 160 points wide, starting at the one-inch margin.
        #expect(abs(box.width - 160) < 14 && abs(box.minX - 72) < 4, "\(box)")
        #expect((line.attributedString?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.familyName?.contains("Helvetica") == true)
        #expect(pdf.string?.contains("Quarterly report") == true && pdf.string?.contains("Paragraph 39") == true)
        if let keep = ProcessInfo.processInfo.environment["PK_KEEP"] { try? FileManager.default.copyItem(at: file, to: URL(fileURLWithPath: keep).appendingPathComponent("Report.pdf")) }
    }

    @Test func markdownAndTextBecomePDF() async throws {
        let f = try Fixture()
        _ = try f.image("map.png", .png, width: 200, height: 120)
        for (file, words) in [(try f.text("Notes.md", Self.notes + "\n![Map](map.png)\n"), "Trip notes"), (try f.text("Plain.txt", "One <b>line</b> & another\nSecond"), "One <b>line</b> & another"), (try f.text("Page.html", "<h1>Hello</h1><script>document.body.innerHTML='changed'</script>"), "Hello")] {
            let job = try await finish("convert-documents", [file], ["format": .text("pdf")])
            #expect(job.state == .done, "\(file.lastPathComponent): \(job.state)"); guard job.state == .done else { continue }
            let read = try PDFDocument(url: made(job))?.string ?? ""
            #expect(read.contains(words), "\(read)")
            if let keep = ProcessInfo.processInfo.environment["PK_KEEP"] { try? FileManager.default.copyItem(at: made(job), to: URL(fileURLWithPath: keep).appendingPathComponent(file.lastPathComponent + ".pdf")) }
        }
    }

    @Test func damagedDocumentsFailPlainly() async throws {
        let f = try Fixture(), bad = f.folder.appendingPathComponent("Bad.docx"); try Data(repeating: 7, count: 400).write(to: bad)
        for format in ["pdf", "markdown", "txt"] {
            let job = try await finish("convert-documents", [bad], ["format": .text(format)])
            if case .failed = job.state { continue }
            Issue.record("\(format) made something from a damaged file: \(job.outputs.map(\.url.lastPathComponent))")
        }
        #expect(f.names == ["Bad.docx"])
    }
}
