import CryptoKit
import AppKit
import Foundation
import Network
import PDFKit
import Registry
import Testing
@testable import Core

/// A tiny web server on this Mac, so no test goes out to the internet.
final class LocalSite: @unchecked Sendable {
    private let listener: NWListener, pages: [String: (type: String, body: Data)]
    private(set) var base = ""
    init(_ pages: [String: (type: String, body: Data)]) async throws {
        self.pages = pages
        let setup = NWParameters.tcp; setup.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: setup)
        listener.newConnectionHandler = { [pages] line in
            line.start(queue: .global())
            line.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
                let first = String(decoding: data ?? Data(), as: UTF8.self).split(separator: " ").dropFirst().first.map(String.init) ?? "/", page = pages[first.components(separatedBy: "?")[0]]
                let isHead = data?.starts(with: Data("HEAD".utf8)) == true
                var reply = Data("HTTP/1.1 \(page == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: \(page?.type ?? "text/plain")\r\nContent-Length: \(page?.body.count ?? 0)\r\nConnection: close\r\n\r\n".utf8)
                if !isHead { reply += page?.body ?? Data() }
                line.send(content: reply, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in line.cancel() })
            }
        }
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            let once = Once(); listener.stateUpdateHandler = { if case .ready = $0 { once.run { ready.resume() } } }; listener.start(queue: .global())
        }
        base = "http://localhost:\(listener.port!.rawValue)"
    }
    deinit { listener.cancel() }
}

@Suite(.serialized) @MainActor struct CaptureTests {
    func film(_ f: Fixture) async throws -> URL {
        let out = f.folder.appendingPathComponent("Harbour.mp4")
        try await FFmpeg.run(["-f", "lavfi", "-i", "testsrc2=s=320x180:r=25:d=2", "-f", "lavfi", "-i", "sine=440:d=2", "-c:v", "h264_videotoolbox", "-b:v", "500k", "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest", FFmpeg.file(out)])
        return out
    }

    @Test func mediaIsDescribedInPlainWords() async throws {
        let f = try Fixture(), rows = Dictionary(uniqueKeysWithValues: try await MediaInfo.read(film(f)).map { ($0.title, $0.text) })
        #expect(rows["Picture"]?.hasPrefix("H.264, 320 × 180, 25 frames a second") == true && rows["Sound"]?.contains("AAC, 44.1 kHz, mono") == true && rows["Length"]?.hasPrefix("2") == true && rows["Size on disk"] != nil, "\(rows)")
        let photo = try f.image("Turned.jpg", .jpeg, width: 60, height: 40, orientation: 6), seen = Dictionary(uniqueKeysWithValues: try await MediaInfo.read(photo).map { ($0.title, $0.text) })
        #expect(seen["Dimensions"]?.hasPrefix("40 × 60") == true && seen["Kind"] == "JPEG", "\(seen)")
        let broken = try f.text("Broken.mp4", "no"); await #expect(throws: Problem.self) { try await MediaInfo.read(broken) }
        #expect(MediaInfo.clock(3_725) == "1:02:05" && MediaInfo.clock(65) == "1:05")
    }

    /// The picture is stood in for: a test can't be allowed to see the screen.
    @Test func screenshotsAreSavedAndRead() async throws {
        let f = try Fixture(), picture = f.folder.appendingPathComponent("words.png"), image = NSImage(size: .init(width: 700, height: 160), flipped: false) { box in
            NSColor.white.setFill(); box.fill(); NSAttributedString(string: "Harbour opens at nine", attributes: [.font: NSFont.systemFont(ofSize: 48)]).draw(at: .init(x: 30, y: 50)); return true }
        try #require(NSBitmapImageRep(data: image.tiffRepresentation!)?.representation(using: .png, properties: [:])).write(to: picture)
        func program(_ body: String) throws { let file = f.folder.appendingPathComponent("stand-in"); try Data("#!/bin/bash\n\(body)\n".utf8).write(to: file); chmod(file.path, 0o755); Shot.program = file }
        let real = Shot.program; defer { Shot.program = real }
        let results = f.folder.appendingPathComponent("Results")
        try program("cp '\(picture.path)' \"${@: -1}\"")
        let one = try #require(try await Shot.take(.area, in: results)), two = try #require(try await Shot.take(.area, in: results))
        #expect(one != two && one.lastPathComponent.hasPrefix("Screenshot 20") && one.pathExtension == "png"); #expect(try Data(contentsOf: one) == Data(contentsOf: picture))
        #expect(try await Shot.words() == "Harbour opens at nine")
        try program("exit 1"); #expect(try await Shot.take(.window, in: results) == nil); #expect(try await Shot.words() == nil)
        try program("echo 'could not create image from display' >&2; exit 1"); do { _ = try await Shot.take(.screen, in: results); Issue.record("no permission, no problem?") } catch { #expect(error.localizedDescription.contains("Privacy")) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: results.path).count == 2)
        #expect(Shot.arguments(.window, shadow: false, to: picture) == ["-i", "-W", "-x", "-o", "-t", "png", picture.path]); #expect(!Shot.arguments(.screen, shadow: true, to: picture).contains("-i"))
    }

    @Test func coloursAndPlacesAreWrittenRight() throws {
        let orange = try #require(Tint(NSColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1)))
        #expect(orange.ways.map(\.text) == ["#FF8000", "rgb(255, 128, 0)", "hsl(30, 100%, 50%)", "Color(red: 1, green: 0.5, blue: 0)"])
        #expect(try #require(Tint(.black)).ways[2].text == "hsl(0, 0%, 0%)" && #require(Tint(.white)).hex == "#FFFFFF")
        let wide = try #require(Tint(NSColor(displayP3Red: 1, green: 0, blue: 0, alpha: 1))); #expect(wide.hex.hasPrefix("#FF"))
        #expect(Spot.point(.init(x: 10.6, y: 890), mainHeight: 900) == .init(x: 10, y: 10)); #expect(Spot.text(Spot.rect(from: .init(x: 50, y: 40), to: .init(x: 10, y: 90))) == "10, 40, 40, 50")
    }

    @Test func webPagesBecomePDFs() async throws {
        let f = try Fixture(), tall = (1...120).map { "<p>Line \($0) of the harbour news</p>" }.joined()
        let site = try await LocalSite(["/": ("text/html; charset=utf-8", Data("<html><head><title>Harbour: news/today</title></head><body><h1>Åse's page</h1><p id=a></p>\(tall)<script>document.getElementById('a').textContent='Written by a script'</script></body></html>".utf8)), "/file.zip": ("application/zip", Data([1, 2])), "/away": ("text/html", Data("<script>location='file:///etc/hosts'</script>still here".utf8))])
        let pages = try await WebToPDF.save(WebAddress.read(site.base + "/"), as: .pages, in: f.folder), long = try await WebToPDF.save(WebAddress.read(site.base + "/"), as: .long, in: f.folder)
        #expect(pages.lastPathComponent == "Harbour- news-today.pdf" && long.lastPathComponent == "Harbour- news-today 2.pdf")
        let many = try #require(PDFDocument(url: pages)), one = try #require(PDFDocument(url: long))
        for d in [many, one] { #expect(d.string?.contains("Åse's page") == true && d.string?.contains("Written by a script") == true && d.string?.contains("Line 120 of") == true) }
        #expect(many.pageCount > 1 && one.pageCount == 1, "\(many.pageCount) \(one.pageCount)")
        let away = try await WebToPDF.save(WebAddress.read(site.base + "/away"), as: .pages, in: f.folder); #expect(PDFDocument(url: away)?.string?.contains("localhost") == false)
        for (path, why) in [("/file.zip", "file, not a page"), ("/missing", "404")] { do { _ = try await WebToPDF.save(WebAddress.read(site.base + path), as: .pages, in: f.folder); Issue.record("\(path) was saved") } catch { #expect(error.localizedDescription.contains(why), "\(error.localizedDescription)") } }
        for bad in ["", "file:///etc/hosts", "two words.com", "javascript:alert(1)", "nothing"] { #expect(throws: Problem.self) { try WebAddress.read(bad) } }
        #expect(try WebAddress.read(" example.com/a ").absoluteString == "https://example.com/a")
    }

    @Test func videosAreDownloaded() async throws {
        let f = try Fixture(), clip = try Data(contentsOf: await film(f)), site = try await LocalSite(["/Trip.mp4": ("video/mp4", clip), "/page": ("text/html", Data("<p>No video</p>".utf8))]), out = f.folder.appendingPathComponent("Out")
        let link = try WebAddress.read(site.base + "/Trip.mp4"), page = try WebAddress.read(site.base + "/page")
        let direct = try await Download.save(link, soundOnly: false, in: out, helper: nil); #expect(try Data(contentsOf: direct) == clip && direct.lastPathComponent == "Trip.mp4")
        let sound = try await Download.save(link, soundOnly: true, in: out, helper: nil), media = try await Media.read(sound); #expect(media.video == nil && media.audio == "aac")
        do { _ = try await Download.save(page, soundOnly: false, in: out, helper: nil); Issue.record("a page was saved") } catch { #expect(error.localizedDescription.contains("yt-dlp")) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).count == 2)
        let asked = Download.arguments(link, soundOnly: false, into: out); #expect(asked.suffix(2) == ["--", link.absoluteString] && asked.contains("--ignore-config"))
        #expect(Download.why("WARNING: x\nERROR: [generic] Unsupported URL: http://a")?.contains("No video") == true); #expect(Download.why("ERROR: [youtube] abc: Private video. Sign in")?.contains("signed in") == true)
        #expect(Download.why("ERROR: [youtube] abc: This video is DRM protected")?.contains("copy-protected") == true)
        let stale = "WARNING: x\nERROR: [youtube] abc: The page needs to be reloaded."; #expect(Download.why(stale) == nil && Download.said(stale) == "abc: The page needs to be reloaded.")
        #expect(Download.why("ERROR: [youtube] abc: Sign in to confirm you’re not a bot.") == nil)
        #expect(Downloader.month("2025.09.05") == "September 2025" && Downloader.month("9.1") == nil && Downloader.month("2025.13.05") == nil)
        guard let helper = Downloader.installed.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else { return }
        let other = try await Download.save(link, soundOnly: false, in: out, helper: helper); #expect(other.pathExtension == "mp4"); #expect(try await Media.read(other).width == 320)
        do { _ = try await Download.save(page, soundOnly: false, in: out, helper: helper); Issue.record("a page was saved") } catch { print("LIVE yt-dlp:", error.localizedDescription) }
    }

    /// A pretend program in a zip, the way its maker's page would hand it over.
    private func packed(_ name: String, _ script: String, _ f: Fixture) async throws -> Data {
        let folder = f.folder.appendingPathComponent("make-\(UUID().uuidString)"), zip = folder.appendingPathExtension("zip"), file = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("#!/bin/bash\n\(script)\n".utf8).write(to: file); chmod(file.path, 0o755)
        try await Helper.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-ck", folder.path, zip.path])
        return try Data(contentsOf: zip)
    }
    private func hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    @Test func aNewerDownloaderIsFetchedAndChecked() async throws {
        let f = try Fixture(), clip = try await film(f), out = f.folder.appendingPathComponent("Out"), theirs = f.folder.appendingPathComponent("theirs/yt-dlp"), before = (Downloader.ytdlp, Downloader.deno, Downloader.place, Downloader.installed)
        defer { (Downloader.ytdlp, Downloader.deno, Downloader.place, Downloader.installed) = before }
        let old = "[ \"$1\" = --version ] && echo 2025.09.05 && exit; echo 'ERROR: [youtube] abc: The page needs to be reloaded.' >&2; exit 1"
        try FileManager.default.createDirectory(at: theirs.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/bash\n\(old)\n".utf8).write(to: theirs); chmod(theirs.path, 0o755)
        let kept = try Data(contentsOf: theirs)
        Downloader.place = f.folder.appendingPathComponent("Downloader"); Downloader.installed = [theirs]
        // This one saves the film only if it was told where Deno is.
        let new = { (version: String) in "[ \"$1\" = --version ] && echo \(version) && exit; case \"$*\" in *deno:*/deno/v2.9.10/deno*) ;; *) exit 1;; esac; while [ $# -gt 0 ]; do [ \"$1\" = -P ] && cp '\(clip.path)' \"$2/Harbour.mp4\"; shift; done" }
        let deno = try await packed("deno", "echo 'deno 2.9.10 (stable)'", f), first = try await packed("yt-dlp", new("2026.12.12"), f), second = try await packed("yt-dlp", new("2027.01.02"), f), liar = try await packed("yt-dlp", "echo 1.0", f)
        let page = ("text/html", Data("x".utf8)), kind = "application/zip"
        func site(_ version: String, _ zip: Data, sum: String?) async throws -> LocalSite {
            let site = try await LocalSite(["/deno/v2.9.10": page, "/deno/v2.9.10/deno.zip": (kind, deno), "/deno/v2.9.10/SUMS": ("text/plain", Data("\(hex(deno))  deno.zip\n".utf8)),
                "/yt-dlp/\(version)": page, "/yt-dlp/\(version)/yt-dlp.zip": (kind, zip), "/yt-dlp/\(version)/SUMS": ("text/plain", Data("\(hex(deno))  other.zip\n\(sum.map { $0 + "  yt-dlp.zip" } ?? "")\n".utf8))])
            Downloader.deno = Downloader.standIn("deno", at: URL(string: site.base)!, version: "v2.9.10"); Downloader.ytdlp = Downloader.standIn("yt-dlp", at: URL(string: site.base)!, version: version)
            return site
        }
        let link = try WebAddress.read("https://example.com/watch")
        #expect(Download.helper() == theirs)
        do { _ = try await Download.save(link, soundOnly: false, in: out); Issue.record("saved") } catch let want as Download.Want { #expect(want == .init(hasOne: true, from: "September 2025", said: "abc: The page needs to be reloaded.")); #expect(want.localizedDescription.contains("is from September 2025.")) }

        // Nothing that doesn't match its checksum, has none, or isn't what it says is ever kept or used.
        for (zip, sum) in [(first, String(repeating: "0", count: 64)), (first, nil), (liar, hex(liar))] as [(Data, String?)] {
            let here = try await site("2026.12.12", zip, sum: sum)
            await #expect(throws: Problem.self) { try await Downloader.update() }
            #expect(Downloader.own(Downloader.ytdlp) == nil && Download.helper() == theirs); _ = here
        }
        let one = try await site("2026.12.12", first, sum: hex(first)); #expect(try await Downloader.update()); #expect(try await Downloader.update() == false); _ = one
        #expect(Downloader.own(Downloader.ytdlp)?.version == "2026.12.12" && Downloader.own(Downloader.deno)?.version == "v2.9.10")
        let made = try await Download.save(link, soundOnly: false, in: out); #expect(made.lastPathComponent == "Harbour.mp4" && FileManager.default.contentsEqual(atPath: made.path, andPath: clip.path))
        // The next one takes the old one's place. The copy the person installed is as it was.
        let two = try await site("2027.01.02", second, sum: hex(second).uppercased()); #expect(try await Downloader.update()); _ = two
        #expect(try FileManager.default.contentsOfDirectory(atPath: Downloader.place.appendingPathComponent("yt-dlp").path) == ["2027.01.02"])
        #expect(try Data(contentsOf: theirs) == kept)
    }

    /// Goes out to GitHub and YouTube, so it only runs when asked: PK_LIVE_VIDEO=1. The film is Blender's "Caminandes 3", which is Creative Commons.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PK_LIVE_VIDEO"] != nil)) func aFreeFilmIsSavedForReal() async throws {
        let f = try Fixture(), out = f.folder.appendingPathComponent("Out"), before = Downloader.place, link = try WebAddress.read("https://www.youtube.com/watch?v=SkVqJ1SGeL0"); defer { Downloader.place = before }
        Downloader.place = f.folder.appendingPathComponent("Downloader")
        if Download.helper() != nil { do { _ = try await Download.save(link, soundOnly: true, in: out); print("LIVE: the installed copy still works") } catch { print("LIVE before:", error.localizedDescription) } }
        let start = Date(); #expect(try await Downloader.update()); print("LIVE fetched in", Date().timeIntervalSince(start), Downloader.own(Downloader.ytdlp)?.version ?? "", Downloader.own(Downloader.deno)?.version ?? "")
        let sound = try await Download.save(link, soundOnly: true, in: out), video = try await Download.save(link, soundOnly: false, in: out)
        let heard = try await Media.read(sound), seen = try await Media.read(video)
        #expect(heard.video == nil && heard.audio == "aac" && seen.video != nil && seen.audio != nil && seen.width >= 1280); print("LIVE saved:", sound.lastPathComponent, video.lastPathComponent, seen.width, seen.video ?? "")
    }
}
