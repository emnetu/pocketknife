import AppKit
import AVFoundation
import Foundation
import PDFKit
import Registry
import Testing
@testable import Core

extension Fixture {
    /// A film with plenty going on, which is hard to squeeze, or a plain one, which is easy.
    func film(_ name: String, size: String = "1280x720", seconds: Double = 6, fps: Int = 30, busy: Bool = true, sound: Bool = true, extra: [String] = []) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        try await FFmpeg.run(["-f", "lavfi", "-i", "testsrc2=s=\(size):d=\(seconds):r=\(fps)" + (busy ? ",noise=alls=9:allf=t" : "")] + (sound ? ["-f", "lavfi", "-i", "anoisesrc=c=pink:a=0.3:d=\(seconds)"] : [])
            + ["-c:v", "h264_videotoolbox", "-b:v", "18M", "-pix_fmt", "yuv420p"] + (sound ? ["-c:a", "aac", "-ac", "2"] : []) + extra + [FFmpeg.file(url)])
        return url
    }
    func hiss(_ name: String, seconds: Double, _ codec: [String]) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        try await FFmpeg.run(["-f", "lavfi", "-i", "anoisesrc=c=pink:a=0.3:d=\(seconds):r=44100", "-ac", "2"] + codec + [FFmpeg.file(url)])
        return url
    }
}

/// Runs a tool at a target and checks the one promise all four make: under it, and not far under.
@MainActor @discardableResult private func hit(_ id: String, _ file: URL, _ target: Double, atLeast: Double, _ more: SettingValues = [:]) async throws -> (url: URL, job: Job)? {
    let before = try Data(contentsOf: file), job = try await finish(id, [file], more.merging(["target": .number(target)]) { $1 })
    #expect(job.state == .done, "\(file.lastPathComponent) at \(TargetSize.words(target)): \(job.state)"); guard job.state == .done else { return nil }
    let url = try made(job), part = Double(bytes(url)) / (target * 1_000_000)
    print("SIZE", file.lastPathComponent, bytes(file), "->", bytes(url), String(format: "%.1f%% of", part * 100), TargetSize.words(target), job.notes)
    #expect(part < 1 && part > atLeast, "\(file.lastPathComponent): \(bytes(url)) for \(TargetSize.words(target))")
    #expect(try Data(contentsOf: file) == before, "the original changed")
    return (url, job)
}

/// Films and sound.
@Suite(.serialized) @MainActor struct TargetToolTests {
    @Test func filmsLandJustUnder() async throws {
        let f = try Fixture(), film = try await f.film("Film.mp4")
        for target in [8.0, 5, 2.5] { try await hit("compress-video", film, target, atLeast: 0.85) }
        let old = try #require(try await hit("compress-video", film, 4, atLeast: 0.85, ["compatible": .flag(true)]))
        let media = try await Media.read(old.url); #expect(media.video == "h264" && media.audio == "aac" && abs(media.duration - 6) < 0.1)
    }

    @Test func pictureSizeGivesWayBeforeTheFilmFallsApart() async throws {
        let f = try Fixture(), film = try await f.film("Tall.mp4", size: "1080x1920", fps: 60), small = try #require(try await hit("compress-video", film, 1, atLeast: 0.6)), media = try await Media.read(small.url)
        #expect(media.height > media.width && media.width < 1080 && media.width >= 360, "\(media.width) x \(media.height)"); #expect(media.framesASecond < 31); #expect(abs(media.duration - 6) < 0.15)
        let note = try #require(small.job.notes.first); #expect(note.contains("\(media.width) × \(media.height)") && note.contains("30 frames"), "\(note)")
    }

    @Test func aFilmThatCantFitSaysHowFarItCanGo() async throws {
        let f = try Fixture(), film = try await f.film("Film.mp4"), job = try await finish("compress-video", [film], ["target": .number(0.05)])
        #expect(why(job).contains("can’t get under 50 KB") && why(job).contains("down to about"), "\(why(job))"); #expect(f.names == ["Film.mp4"])
        // And the way out it offers works.
        try await hit("compress-video", film, try #require(job.least), atLeast: 0.4)
    }

    @Test func plainFilmsAndSilentOnesFit() async throws {
        let f = try Fixture(), plain = try await f.film("Slides.mp4", busy: false, sound: false)
        let made = try #require(try await hit("compress-video", plain, Double(bytes(plain)) / 1_000_000 * 0.6, atLeast: 0.1)); #expect(try await Media.read(made.url).audio == nil)
    }

    @Test func soundLandsJustUnder() async throws {
        let f = try Fixture()
        for (name, codec, target, ending, kind) in [("Song.mp3", ["-c:a", "libmp3lame", "-b:a", "320k"], 1.0, "mp3", "mp3"), ("Talk.m4a", ["-c:a", "aac_at", "-b:a", "256k"], 0.7, "m4a", "aac"), ("Take.wav", [], 1, "m4a", "aac"), ("Take.flac", [], 0.9, "m4a", "aac"), ("Quiet.mp3", ["-c:a", "libmp3lame", "-b:a", "320k"], 0.3, "mp3", "mp3"), ("Memo.m4a", ["-c:a", "aac_at", "-b:a", "256k"], 0.25, "m4a", "aac")] as [(String, [String], Double, String, String)] {
            let sound = try await f.hiss(name, seconds: 60, codec); guard let made = try await hit("compress-audio", sound, target, atLeast: 0.8) else { continue }
            let media = try await Media.read(made.url); #expect(made.url.pathExtension == ending && media.audio == kind && abs(media.duration - 60) < 0.3, "\(media)")
            #expect((media.channels == 1) == (target <= 0.3)); #expect(made.job.notes.isEmpty == (name.hasSuffix("3") && target > 0.3 || name == "Talk.m4a"), "\(name): \(made.job.notes)")
        }
        let long = try await f.hiss("Long.mp3", seconds: 120, ["-c:a", "libmp3lame", "-b:a", "128k"]), job = try await finish("compress-audio", [long], ["target": .number(0.1)])
        #expect(why(job).contains("down to about"), "\(why(job))"); try await hit("compress-audio", long, try #require(job.least), atLeast: 0.7)
    }

    @Test func coverAndTitleStayOnASmallerSong() async throws {
        let f = try Fixture(), cover = try f.photo("Cover.png", .png, width: 1400, height: 1400), song = f.folder.appendingPathComponent("Song.mp3")
        try await FFmpeg.run(["-f", "lavfi", "-i", "anoisesrc=c=pink:a=0.3:d=40", "-i", FFmpeg.file(cover), "-map", "0:a", "-map", "1:v", "-c:a", "libmp3lame", "-b:a", "320k", "-c:v", "mjpeg", "-q:v", "2", "-disposition:v", "attached_pic", "-metadata", "title=Low Tide", FFmpeg.file(song)])
        let made = try #require(try await hit("compress-audio", song, 0.8, atLeast: 0.8)); #expect(try await Media.read(made.url).hasCover)
        let titles = try await AVURLAsset(url: made.url).load(.commonMetadata).filter { $0.commonKey == .commonKeyTitle }; #expect(try await titles.first?.load(.stringValue) == "Low Tide")
    }

    @Test func forecastsAgreeWithWhatHappens() async throws {
        let f = try Fixture(), film = try await f.film("Film.mp4", size: "1920x1080", fps: 60, busy: false), video = try #require(Tools.find("compress-video"))
        let said = try #require(try await Rehearsal.forecast(video, film, ["target": .number(2)])), real = try #require(try await hit("compress-video", film, 2, atLeast: 0.4)); #expect(said.size == 1_999_999); #expect(said.note == real.job.notes.first, "\(String(describing: said.note)) and \(real.job.notes)")
        await #expect(throws: CantReach.self) { try await Rehearsal.forecast(video, film, ["target": .number(0.03)]) }
        #expect(try await Rehearsal.forecast(video, film, ["target": .number(500)]) == nil)
    }

    @Test func brightFilmsStayBright() async throws {
        let f = try Fixture(), film = f.folder.appendingPathComponent("Sunset.mov")
        try await FFmpeg.run(["-f", "lavfi", "-i", "testsrc2=s=1920x1080:d=4:r=30,noise=alls=6:allf=t,format=p010le,setparams=color_primaries=bt2020:color_trc=arib-std-b67:colorspace=bt2020nc", "-c:v", "hevc_videotoolbox", "-profile:v", "main10", "-b:v", "30M", "-tag:v", "hvc1", "-color_primaries", "bt2020", "-color_trc", "arib-std-b67", "-colorspace", "bt2020nc", FFmpeg.file(film)])
        #expect(try await Media.read(film).isHDR)
        let made = try #require(try await hit("compress-video", film, 3, atLeast: 0.8, ["compatible": .flag(true)])), media = try await Media.read(made.url)
        #expect(media.isHDR && media.video == "hevc", "\(media)")
    }
}

/// Pictures and PDFs, which run beside the films.
@Suite(.serialized) @MainActor struct TargetPageToolTests {
    @Test func photosLandJustUnderAndKeepTheirDetails() async throws {
        let f = try Fixture()
        for (name, type) in [("Photo.jpg", UTType.jpeg), ("Photo.heic", .heic)] {
            let photo = try f.photo(name, type, width: 2400, height: 1600), whole = Double(bytes(photo)) / 1_000_000
            for part in [0.7, 0.4] { let made = try #require(try await hit("compress-images", photo, whole * part, atLeast: 0.9)); #expect(try size(made.url) == [2400, 1600]) ; #expect(made.job.notes.isEmpty) }
            // So small that pixels have to go too.
            let tiny = try #require(try await hit("compress-images", photo, 0.12, atLeast: 0.85)), now = try size(tiny.url)
            #expect(now[0] < 2400 && now[0] >= 640 && abs(Double(now[0]) / Double(now[1]) - 1.5) < 0.01, "\(now)"); #expect(tiny.job.notes.first?.contains("\(now[0]) × \(now[1])") == true, "\(tiny.job.notes)")
            let info = Pictures.properties(try Pictures.open(tiny.url)); #expect((info[kCGImagePropertyProfileName] as? String)?.contains("P3") == true)
            // HEIC gets even this one under 10 KB.
            if type == .heic { continue }
            let rough = try f.photo("Rough \(name)", type, width: 2400, height: 1600, grain: 60), job = try await finish("compress-images", [rough], ["target": .number(0.01)]); #expect(why(job).contains("down to about"), "\(why(job))"); try await hit("compress-images", rough, try #require(job.least), atLeast: 0.7)
        }
    }

    @Test func turnedPhotosStayTheRightWayUp() async throws {
        let f = try Fixture(), flat = try f.photo("Flat.jpg", .jpeg, width: 2000, height: 1200), turned = f.folder.appendingPathComponent("Turned.jpg")
        let out = try #require(CGImageDestinationCreateWithURL(turned as CFURL, UTType.jpeg.identifier as CFString, 1, nil)); CGImageDestinationAddImage(out, try Pictures.upright(Pictures.open(flat), name: ""), [kCGImagePropertyOrientation: 6, kCGImageDestinationLossyCompressionQuality: 0.98] as CFDictionary); #expect(CGImageDestinationFinalize(out))
        for target in [0.5, 0.08] {
            let made = try #require(try await hit("compress-images", turned, target, atLeast: 0.8)), shown = try Pictures.upright(Pictures.open(made.url), name: ""); #expect(shown.height > shown.width)
            if let note = made.job.notes.first { #expect(note.contains("\(shown.width) × \(shown.height)"), "\(note) but \(shown.width) x \(shown.height)") }
            #expect(try close(color(made.url, 0.1, 0.9), color(turned, 0.1, 0.9)) && close(color(made.url, 0.9, 0.1), color(turned, 0.9, 0.1)))
        }
    }

    @Test func webPAndPNGFitTheirOwnWay() async throws {
        let f = try Fixture(), photo = try f.photo("Photo.png", .png, width: 1600, height: 1200, grain: 4), webp = f.folder.appendingPathComponent("Photo.webp")
        try await FFmpeg.run(["-i", FFmpeg.file(photo), "-c:v", "libwebp", "-quality", "98", FFmpeg.file(webp)])
        // WebP only has 128 steps of coarseness, and on grain like this one step can take off a fifth.
        try await hit("compress-images", webp, Double(bytes(webp)) / 1_000_000 * 0.5, atLeast: 0.7)
        let small = try #require(try await hit("compress-images", photo, 0.6, atLeast: 0.7)); #expect(small.url.pathExtension == "png"); #expect(try size(small.url)[0] >= 640)
        // When the very same pixels fit, those are what you get.
        let plain = try f.photo("Shot.png", .png, width: 900, height: 600, grain: 1), packed = try await PNG.pack(plain, details: plain) { f.folder.appendingPathComponent("\(UUID().uuidString).\($0)") }.same
        if bytes(packed) < bytes(plain) { let same = try #require(try await hit("compress-images", plain, Double(bytes(packed) + 500) / 1_000_000, atLeast: 0.9)); #expect(try PNG.difference(plain, same.url) == 0) }
    }

    @Test func aSeeThroughPictureStaysSeeThrough() async throws {
        let f = try Fixture(), photo = try f.photo("Photo.png", .png, width: 1600, height: 1200, grain: 4), clear = f.folder.appendingPathComponent("Logo.png"), image = NSImage(size: .init(width: 1500, height: 1500), flipped: false) { _ in NSBezierPath(ovalIn: .init(x: 100, y: 100, width: 1300, height: 1300)).addClip(); NSImage(contentsOf: photo)?.draw(in: .init(x: 0, y: 0, width: 1500, height: 1500), from: .zero, operation: .sourceOver, fraction: 0.8); return true }
        try Pictures.write(try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil)), type: .png, to: clear)
        let less = try #require(try await hit("compress-images", clear, Double(bytes(clear)) / 1_000_000 * 0.35, atLeast: 0.6)); #expect(try color(less.url, 0.01, 0.01)[3] == 0)
    }

    @Test func pdfsLandJustUnderAndKeepTheirWords() async throws {
        let f = try Fixture(), pages = try (0..<3).map { try f.photo("p\($0).jpg", .jpeg, width: 2600, height: 1800, grain: 10) }, pictures = try made(try await finish("images-to-pdf", pages, ["page": .text("a4")]))
        let words = f.folder.appendingPathComponent("Words.pdf"); var box = CGRect(x: 0, y: 0, width: 612, height: 792); let c = try #require(CGContext(words as CFURL, mediaBox: &box, nil))
        c.beginPDFPage(nil); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false); ("The harbour opens at nine" as NSString).draw(at: .init(x: 90, y: 600), withAttributes: [.font: NSFont(name: "Helvetica", size: 13)!]); NSGraphicsContext.current = nil; c.endPDFPage(); c.closePDF()
        let book = try made(try await finish("merge-pdfs", [pictures, words])), whole = Double(bytes(book)) / 1_000_000
        for part in [0.6, 0.3] { let less = try #require(try await hit("compress-pdf", book, whole * part, atLeast: 0.55)), pdf = try #require(PDFDocument(url: less.url)); #expect(pdf.pageCount == 4 && pdf.string?.contains("harbour opens at nine") == true) }
        let job = try await finish("compress-pdf", [book], ["target": .number(0.02)]); #expect(why(job).contains("down to about"), "\(why(job))"); try await hit("compress-pdf", book, try #require(job.least), atLeast: 0.7)
    }

    @Test func filesAlreadyUnderAreLeftAlone() async throws {
        let f = try Fixture(), photo = try f.photo("Photo.jpg", .jpeg), job = try await finish("compress-images", [photo], ["target": .number(10)])
        #expect(why(job) == "“Photo.jpg” is already under 10 MB."); #expect(f.names == ["Photo.jpg"])
    }

    @Test func withNoSizeChosenFilesShrinkWithoutLosingPixels() async throws {
        let f = try Fixture(), photo = try f.photo("Photo.png", .png, width: 1200, height: 900, grain: 12), job = try await finish("compress-images", [photo])
        if job.state == .done { #expect(try size(made(job)) == [1200, 900]); #expect(try bytes(made(job)) < bytes(photo)) } else { #expect(why(job).contains("already about as small")) }
        #expect(job.notes.isEmpty)
    }
}

@Suite struct AskSizeTests {
    private func files(_ megabytes: [Double]) throws -> [URL] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try megabytes.enumerated().map { i, size in
            let url = folder.appendingPathComponent("IMG_\(i).jpg"); FileManager.default.createFile(atPath: url.path, contents: nil)
            let file = try FileHandle(forWritingTo: url); try file.truncate(atOffset: UInt64(size * 1_000_000)); try file.close(); return url
        }
    }
    /// Whatever number the model makes up, the one in the request wins.
    private func ask(_ text: String, _ sizes: [Double], model: Double? = nil) async throws -> Answer {
        let files = try files(sizes); defer { if let one = files.first { try? FileManager.default.removeItem(at: one.deletingLastPathComponent()) } }
        let settings = model.map { "[{\"id\":\"target\",\"value\":\($0)}]" } ?? "[]"
        return try await Asker(MockProvider { _ in "{\"do\":\"tool\",\"title\":\"T\",\"reason\":\"R\",\"query\":null,\"tool\":\"compress-images\",\"files\":\(Array(files.indices)),\"settings\":\(settings),\"choices\":[]}" }).ask(text, files: files)
    }
    private func target(_ answer: Answer) -> Double? { if case .action(_, _, let settings, _) = answer { settings["target"]?.number } else { nil } }

    @Test func smallEnoughToEmailMeansAllOfThem() async throws {
        let answer = try await ask("make these small enough to email", [12, 9, 1.5], model: 25), each = try #require(target(answer))
        #expect(each * 2 + 1.5 <= 14 && each > 6); guard case .action(_, _, _, let reason) = answer else { return }; #expect(reason == "With each file under 6.2 MB, all 3 fit in one email.")
        #expect(target(try await ask("compress this for an e-mail", [40])) == 14)
        #expect(try await ask("make these small enough to email", [3, 4]) == .fits("These already fit in one email, at 7 MB together."))
    }
    @Test func aSizeInTheRequestIsTheSize() async throws {
        #expect(target(try await ask("get this under 2.5 MB", [12], model: 9)) == 2.5); #expect(target(try await ask("under 2 MB each for email", [12, 8])) == 2)
        #expect(target(try await ask("get these under 10 MB in total", [12, 12])) == 5); #expect(target(try await ask("email this 50 MB photo", [49])) == 14)
        #expect(try await ask("make it under 20 MB", [12]) == .fits("“IMG_0.jpg” is under 20 MB already."))
    }
    @Test func withNoSizeItPicksOneToShow() async throws { #expect(target(try await ask("make this smaller", [12])) == 5); #expect(target(try await ask("make this 12 MB photo smaller", [11.8], model: 3)) == 3); #expect(target(try await ask("shrink some photos under 3 MB", [])) == 3) }
}

@Suite struct ShrinkPlanTests {
    private func film(_ w: Int, _ h: Int, fps: String = "30", seconds: Double, sound: Bool = true) -> Media { var m = Media(); m.duration = seconds; m.video = "h264"; m.audio = sound ? "aac" : nil; m.width = w; m.height = h; m.rate = fps; return m }
    private func plan(_ media: Media, _ size: Double, old: Bool = false) throws -> FilmPlan { try FilmPlan(media, aim: Aim(name: "Film.mov", target: size, limit: TargetSize.bytes(size) - 1, automatic: false), compatible: old) }

    @Test func aRoomyTargetKeepsEveryPixel() throws { #expect(try plan(film(1920, 1080, seconds: 60), 50).note == nil) }
    @Test func aTightTargetGivesUpPixelsAndNeverGrowsThem() throws {
        var last = Int.max
        for size in [100.0, 25, 10, 5, 3] {
            let plan = try plan(film(3840, 2160, fps: "60000/1001", seconds: 60), size), short = plan.levels[plan.at].short ?? 2160
            #expect(plan.fits && short <= last && short <= 2160, "\(size): \(short)"); last = short
        }
        #expect(last < 1080)
    }
    @Test func anHourInTenMegabytesIsRefused() throws { let plan = try plan(film(1920, 1080, seconds: 3600), 10); #expect(!plan.fits && plan.least > 20_000_000) }
    @Test func theOlderFormatNeedsMoreRoom() throws { let media = film(1920, 1080, seconds: 60); #expect(try plan(media, 10, old: true).at >= plan(media, 10).at) }
    @Test func smallAndOddFilmsStillPlan() throws { for (w, h) in [(320, 180), (101, 77), (1080, 1920), (5120, 1440)] { #expect(try plan(film(w, h, seconds: 5), 20).fits) } }
}
