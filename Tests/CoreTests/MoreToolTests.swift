import AppKit
import AVFoundation
import Foundation
import PDFKit
import Registry
import Testing
@testable import Core

extension Fixture {
    func clip(_ name: String, seconds: Double = 2, size: String = "640x360", sound: Bool = true, colour: String? = nil, extra: [String] = []) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        var how = ["-f", "lavfi", "-i", (colour.map { "color=c=\($0):" } ?? "testsrc2=") + "s=\(size):d=\(seconds):r=30"]
        if sound { how += ["-f", "lavfi", "-i", "sine=f=440:d=\(seconds)"] }
        try await FFmpeg.run(how + ["-c:v", "h264_videotoolbox", "-pix_fmt", "yuv420p"] + (sound ? ["-c:a", "aac"] : []) + extra + [FFmpeg.file(url)])
        return url
    }
    func tone(_ name: String, seconds: Double, hz: Int = 880) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        try await FFmpeg.run(["-f", "lavfi", "-i", "sine=f=\(hz):d=\(seconds)", FFmpeg.file(url)])
        return url
    }
    /// Left half red, right half blue, with a white square in the top left corner.
    func flag(_ name: String, _ type: UTType, width: Int = 400, height: Int = 200) throws -> URL {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); c.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: height - height / 4, width: height / 4, height: height / 4))
        let url = folder.appendingPathComponent(name); try Pictures.write(c.makeImage()!, type: type, quality: 0.95, dpi: 144, to: url); return url
    }
}
/// Red, green and blue at a point counted from the top left, from 0 to 1.
func color(_ url: URL, _ x: Double, _ y: Double) throws -> [Double] {
    let image = try Pictures.upright(Pictures.open(url), name: ""), c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let p = c.data!.assumingMemoryBound(to: UInt8.self), i = (min(image.height - 1, Int(y * Double(image.height))) * image.width + min(image.width - 1, Int(x * Double(image.width)))) * 4
    return (0..<4).map { Double(p[i + $0]) / 255 }
}
func close(_ a: [Double], _ b: [Double], _ by: Double = 0.12) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) < by } }
func loudness(_ url: URL, from: Double, for length: Double) async throws -> Double {
    let program = try Helper.url("ffmpeg"), note = try await Helper.run(program, ["-nostdin", "-hide_banner", "-ss", "\(from)", "-t", "\(length)", "-i", FFmpeg.file(url), "-vn", "-af", "volumedetect", "-f", "null", "-"])
    return note.components(separatedBy: "mean_volume: ").last.flatMap { Double($0.prefix { $0 != " " }) } ?? -91
}
@MainActor func why(_ job: Job) -> String { if case .failed(let why) = job.state { why } else { "it was \(job.state)" } }

@Suite(.serialized) @MainActor struct ClipToolTests {
    @Test func silenceKeepsEveryFrame() async throws {
        let f = try Fixture(), clip = try await f.clip("Clip.mp4"), job = try await finish("mute-video", [clip]), file = try made(job), media = try await Media.read(file)
        #expect(media.audio == nil && media.video == "h264"); #expect(abs(media.duration - 2) < 0.1); #expect(file.lastPathComponent == "Clip silent.mp4")
        #expect(why(try await finish("mute-video", [file])).contains("no sound to remove"))
    }

    @Test func speedChangesLengthOfPictureAndSound() async throws {
        let f = try Fixture(), clip = try await f.clip("Clip.mp4"), song = try await f.tone("Song.mp3", seconds: 2)
        for (speed, length) in [("0.25", 8.0), ("2", 1), ("4", 0.5)] {
            let media = try await Media.read(made(try await finish("change-speed", [clip], ["speed": .text(speed)])))
            #expect(abs(media.duration - length) < 0.15, "\(speed): \(media.duration)"); #expect(media.audio == "aac" && media.width == 640)
        }
        let sound = try made(try await finish("change-speed", [song], ["speed": .text("0.5")])), media = try await Media.read(sound)
        #expect(sound.lastPathComponent == "Song 0.5x.mp3"); #expect(abs(media.duration - 4) < 0.15)
    }

    @Test func shapesTurnsAndSizes() async throws {
        let f = try Fixture(), clip = try await f.clip("Clip.mp4", seconds: 1, size: "1920x1080")
        for (settings, w, h) in [(["size": .text("720")], 1280, 720), (["size": .text("keep"), "shape": .text("square")], 1080, 1080), (["shape": .text("tall"), "size": .text("480")], 480, 854), (["size": .text("keep"), "turn": .text("left")], 1080, 1920), (["size": .text("2160")], 1920, 1080), (["size": .text("keep"), "shape": .text("post"), "turn": .text("right")], 1080, 1350)] as [(SettingValues, Int, Int)] {
            let job = try await finish("resize-video", [clip], settings); #expect(job.state == .done, "\(job.state)")
            let media = try await Media.read(made(job)); #expect(abs(media.width - w) <= 2 && abs(media.height - h) <= 2, "\(settings): \(media.width)x\(media.height)")
        }
        #expect(why(try await finish("resize-video", [clip], ["size": .text("keep")])).contains("Choose a size"))
        // A phone video that is only marked as turned still counts as tall.
        let phone = f.folder.appendingPathComponent("Phone.mov")
        try await FFmpeg.run(["-display_rotation", "90", "-i", FFmpeg.file(clip), "-c", "copy", FFmpeg.file(phone)])
        let turned = try await Media.read(phone); #expect(turned.width == 1080 && turned.height == 1920)
        let small = try await Media.read(made(try await finish("resize-video", [phone], ["size": .text("720")]))); #expect(small.width == 720 && small.height == 1280, "\(small.width)x\(small.height)")
    }

    @Test func clipsOfAnyShapeJoinInOrder() async throws {
        let f = try Fixture(), a = try await f.clip("A.mp4", seconds: 1, colour: "red"), b = try await f.clip("B.mov", seconds: 1.5, size: "300x500", sound: false, colour: "blue"), c = try await f.clip("C.mp4", seconds: 1, size: "1280x720", colour: "lime")
        let job = try await finish("merge-videos", [a, b, c]); #expect(job.state == .done, "\(job.state)"); guard job.state == .done else { return }
        let file = try made(job), media = try await Media.read(file)
        #expect(file.lastPathComponent == "A merged.mp4"); #expect(abs(media.duration - 3.5) < 0.15, "\(media.duration)"); // The largest clip sets the size, wherever it is in the list.
        #expect(media.width == 1280 && media.height == 720 && media.audio == "aac" && job.notes == ["The video is 1280 × 720."]); #expect(await MergeVideos.outcome([a, b, c], [:]) == "1280 × 720")
        for (time, expected) in [(0.5, [1, 0, 0]), (1.7, [0, 0, 1]), (3.0, [0, 1, 0])] as [(Double, [Double])] {
            let still = f.folder.appendingPathComponent("at\(time).png"); try await FFmpeg.run(["-ss", "\(time)", "-i", FFmpeg.file(file), "-frames:v", "1", FFmpeg.file(still)])
            let seen = try color(still, 0.5, 0.5); #expect(close(seen, expected, 0.15), "\(time): \(seen)")
        }
        // The clip without sound is silent, and the next one's sound starts on time.
        let (first, quiet, last) = (try await loudness(file, from: 0.1, for: 0.7), try await loudness(file, from: 1.3, for: 0.9), try await loudness(file, from: 2.7, for: 0.6))
        #expect(first > -30 && quiet < -60 && last > -30, "\(first) \(quiet) \(last)")
    }

    @Test func joinedVideosComeInTheSizeChosen() async throws {
        func clip(_ w: Int, _ h: Int, _ rate: String = "30") -> Media { var m = Media(); m.video = "h264"; m.width = w; m.height = h; m.rate = rate; return m }
        func size(_ clips: [Media], _ choice: String?) -> [Int] { let f = MergeVideos.frame(clips, size: choice); return [f.width, f.height] }
        let small = clip(1280, 720, "24"), large = clip(3840, 2160, "60"), tall = clip(1080, 1920), wide = clip(1920, 1080), odd = clip(853, 481)
        #expect(size([small, large], "largest") == [3840, 2160] && size([small, large], nil) == [3840, 2160] && MergeVideos.frame([small, large], size: nil).clip.rate == "60")
        #expect(size([small, large], "1080") == [1920, 1080] && size([small, large], "720") == [1280, 720] && size([small, wide], "2160") == [1920, 1080])
        // The first of two equals decides which way up it is.
        #expect(size([tall, wide], nil) == [1080, 1920] && size([wide, tall], nil) == [1920, 1080] && size([tall, small], "720") == [720, 1280] && size([odd, odd], nil) == [852, 480])

        let f = try Fixture(), a = try await f.clip("A.mp4", seconds: 1), b = try await f.clip("B.mp4", seconds: 1, size: "1920x1080"), job = try await finish("merge-videos", [a, b], ["size": .text("720")])
        #expect(job.state == .done && job.notes == ["The video is 1280 × 720."], "\(job.state)"); let media = try await Media.read(made(job)); #expect(media.width == 1280 && media.height == 720)
        // Larger than H.264 goes.
        let huge = try await f.clip("Huge.mp4", seconds: 0.2, size: "7680x4320", extra: ["-c:v", "hevc_videotoolbox"]), whole = try await finish("merge-videos", [a, huge]); #expect(whole.state == .done, "\(whole.state)")
        if whole.state == .done { let m = try await Media.read(made(whole)); #expect(m.width == 7680 && m.video == "hevc") }
        #expect(await MergeVideos.outcome([a], [:]) == nil)
    }

    @Test func aGIFFromConvertVideoHasAWidth() async throws {
        let f = try Fixture(), clip = try await f.clip("Clip.mp4", seconds: 1, size: "1280x720")
        for (settings, width) in [(["format": .text("gif")], 720), (["format": .text("gif"), "width": .text("480")], 480)] as [(SettingValues, Int)] { let m = try await Media.read(made(try await finish("convert-video", [clip], settings))); #expect(m.width == width && m.video == "gif") }
        let tool = try #require(Tools.find("convert-video")); #expect(tool.shown(tool.defaults).map(\.id) == ["format"] && tool.shown(["format": .text("gif")]).map(\.id) == ["format", "width"])
    }

    @Test func hdrAndOrdinaryClipsCanBeJoined() async throws {
        let f = try Fixture(), hdr = f.folder.appendingPathComponent("H.mov"), plain = try await f.clip("P.mp4", seconds: 1)
        try await FFmpeg.run(["-f", "lavfi", "-i", "testsrc2=s=640x360:d=1:r=30", "-vf", "format=p010le,setparams=color_primaries=bt2020:color_trc=arib-std-b67:colorspace=bt2020nc", "-c:v", "hevc_videotoolbox", "-profile:v", "main10", "-tag:v", "hvc1", FFmpeg.file(hdr)])
        #expect(try await Media.read(hdr).isHDR)
        let mixed = try await finish("merge-videos", [plain, hdr]); #expect(mixed.state == .done, "\(mixed.state)"); if mixed.state == .done { let m = try await Media.read(made(mixed)); #expect(!m.isHDR && m.video == "h264") }
        let both = try await finish("merge-videos", [hdr, hdr.deletingLastPathComponent().appendingPathComponent("H.mov")]); #expect(both.state == .done, "\(both.state)"); if both.state == .done { #expect(try await Media.read(made(both)).isHDR) }
    }

    @Test func newSoundFitsTheVideo() async throws {
        let f = try Fixture(), clip = try await f.clip("Clip.mp4", seconds: 3, sound: false), short = try await f.tone("Short.wav", seconds: 1), long = try await f.tone("Long.mp3", seconds: 9)
        let a = try made(try await finish("replace-audio", [clip, short])), b = try made(try await finish("replace-audio", [long, clip]))
        let (la, lb) = (try await Media.read(a).duration, try await Media.read(b).duration); #expect(abs(la - 3) < 0.1 && abs(lb - 3) < 0.1); #expect(a.lastPathComponent == "Clip new sound.mp4")
        #expect(try await loudness(a, from: 0.1, for: 0.7) > -30); #expect(try await loudness(a, from: 1.5, for: 1) < -60)
        let loud = try await f.clip("Loud.mp4", seconds: 3), kept = try await finish("replace-audio", [loud, short], ["keep": .flag(true)])
        #expect(kept.state == .done, "\(kept.state)"); if kept.state == .done { #expect(try await loudness(made(kept), from: 1.5, for: 1) > -50) }
        #expect(throws: Problem.self) { try JobQueue().add(try #require(Tools.find("replace-audio")), inputs: [clip, loud], destination: .besideOriginal) }
    }

    @Test func framesAreEvenlySpacedAndNumbered() async throws {
        let f = try Fixture(), clip = try await f.clip("50% %d Clip.mp4", seconds: 12), job = try await finish("extract-frames", [clip]), folder = try made(job)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(names.count == 12 && names.first == "50% %d Clip 01.jpg", "\(names)"); #expect(try size(folder.appendingPathComponent(names[0])) == [640, 360])
    }

    @Test func noiseGoesAndLevelRises() async throws {
        let f = try Fixture(), noisy = f.folder.appendingPathComponent("Talk.m4a")
        // A quiet tone that comes and goes over steady hiss, like speech in a bad room.
        try await FFmpeg.run(["-f", "lavfi", "-i", "sine=f=300:d=8,volume='0.25*lt(mod(t,2),1)':eval=frame", "-f", "lavfi", "-i", "anoisesrc=a=0.006:d=8", "-filter_complex", "amix=2:normalize=0", "-c:a", "aac", FFmpeg.file(noisy)])
        let job = try await finish("clean-audio", [noisy], ["strength": .text("strong")]); #expect(job.state == .done, "\(job.state)")
        let clean = try made(job)
        let before = try await loudness(noisy, from: 4.2, for: 0.6) - loudness(noisy, from: 5.3, for: 0.6), after = try await loudness(clean, from: 4.2, for: 0.6) - loudness(clean, from: 5.3, for: 0.6)
        #expect(after > before + 4, "the gap between voice and hiss went from \(before) to \(after)"); let length = try await Media.read(clean).duration; #expect(abs(length - 8) < 0.2)
        let video = try await finish("clean-audio", [try await f.clip("Film.mov")]); #expect(video.state == .done, "\(video.state)"); #expect(try made(video).lastPathComponent == "Film clean.mov")
    }

    @Test func captionsAreReadFromBothFormats() {
        let srt = "\u{FEFF}1\r\n00:00:01,500 --> 00:00:03,000\r\n<i>Hello</i> there\r\nSecond line\r\n\r\n2\r\n00:01:00,000 --> 00:01:02,250\r\n{\\an8}Bye &amp; thanks\r\n"
        #expect(Caption.read(srt) == [.init(start: 1.5, end: 3, text: "Hello there\nSecond line"), .init(start: 60, end: 62.25, text: "Bye & thanks")])
        let vtt = "WEBVTT\n\nNOTE a comment\n\nintro\n00:02.000 --> 00:04.000 align:start\n<v Ann>Hi\n\n01:00:00.000 --> 01:00:01.000\nLate"
        #expect(Caption.read(vtt) == [.init(start: 2, end: 4, text: "Hi"), .init(start: 3600, end: 3601, text: "Late")])
        #expect(Caption.read("not subtitles --> at all").isEmpty)
    }

    @Test func captionsAreDrawnOnlyWhenTheyShould() async throws {
        let f = try Fixture(), clip = try await f.clip("Film.mp4", seconds: 3, size: "1280x720", colour: "gray"), words = try f.text("Film.srt", "1\n00:00:01,000 --> 00:00:02,000\nThe harbour opens at nine\n")
        let job = try await finish("burn-subtitles", [clip, words]); #expect(job.state == .done, "\(job.state)"); guard job.state == .done else { return }
        let file = try made(job), media = try await Media.read(file); #expect(abs(media.duration - 3) < 0.1 && media.audio == "aac" && media.width == 1280)
        var read: [String] = []
        for time in [0.5, 1.5, 2.5] {
            let still = f.folder.appendingPathComponent("s\(time).png"); try await FFmpeg.run(["-ss", "\(time)", "-i", FFmpeg.file(file), "-frames:v", "1", FFmpeg.file(still)])
            read.append(try Reader.text(in: Pictures.upright(Pictures.open(still), name: "")))
            if let keep = ProcessInfo.processInfo.environment["PK_KEEP"], time == 1.5 { try? FileManager.default.copyItem(at: still, to: URL(fileURLWithPath: keep).appendingPathComponent("caption.png")) }
        }
        #expect(read[0].isEmpty && read[1].contains("harbour opens at nine") && read[2].isEmpty, "\(read)")
    }
}

@Suite(.serialized) @MainActor struct PhotoToolTests {
    @Test func resizingKeepsShapeDetailsAndFormat() async throws {
        let f = try Fixture(), photo = try f.photo("Photo.jpg", .jpeg), small = try made(try await finish("resize-images", [photo], ["size": .text("400")]))
        #expect(try size(small) == [400, 267]); #expect(small.lastPathComponent == "Photo 400px.jpg"); #expect((Pictures.properties(try Pictures.open(small))[kCGImagePropertyProfileName] as? String)?.contains("P3") == true)
        #expect(why(try await finish("resize-images", [photo], ["size": .text("1920")])).contains("already 900 pixels"))
        let logo = try f.image("Logo.png", .png, width: 600, height: 600, alpha: true), half = try made(try await finish("resize-images", [logo], ["size": .text("half")]))
        #expect(try size(half) == [300, 300]); #expect(Pictures.hasAlpha(try Pictures.upright(Pictures.open(half), name: "")))
        // Taken with the phone on its side: comes out upright, and isn't turned a second time.
        let side = try f.image("Side.jpg", .jpeg, width: 600, height: 400, orientation: 6), turned = try made(try await finish("resize-images", [side], ["size": .text("half")]))
        #expect(try size(turned) == [200, 300]); #expect((Pictures.properties(try Pictures.open(turned))[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
    }

    @Test func turnsGoTheRightWay() async throws {
        let f = try Fixture(), flag = try f.flag("Flag.png", .png), red = [1.0, 0, 0], blue = [0.0, 0, 1], white = [1.0, 1, 1]
        // Where the white corner, the red half and the blue half end up.
        for (turn, corner, r, b) in [("right", (0.97, 0.03), (0.2, 0.3), (0.5, 0.8)), ("left", (0.03, 0.97), (0.5, 0.7), (0.5, 0.2)), ("half", (0.98, 0.97), (0.7, 0.3), (0.2, 0.5)), ("mirror", (0.98, 0.03), (0.7, 0.7), (0.2, 0.5)), ("flip", (0.02, 0.97), (0.3, 0.3), (0.8, 0.5))] {
            let file = try made(try await finish("rotate-images", [flag], ["turn": .text(turn)]))
            let seen = [try color(file, corner.0, corner.1), try color(file, r.0, r.1), try color(file, b.0, b.1)]
            #expect(close(seen[0], white) && close(seen[1], red) && close(seen[2], blue), "\(turn): \(seen)")
            #expect(try size(file) == (["left", "right"].contains(turn) ? [200, 400] : [400, 200]))
        }
    }

    static let secrets = ["SecretCam", "Jane Photographer", "2021:05:06"]
    @Test func nothingHiddenIsLeft() async throws {
        let f = try Fixture()
        for (name, type) in [("Photo.jpg", UTType.jpeg), ("Photo.heic", .heic), ("Shot.png", .png), ("Side.jpg", .jpeg)] {
            let plain = try Pictures.upright(Pictures.open(f.flag("base.png", .png)), name: ""), url = f.folder.appendingPathComponent(name)
            let target = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(target, plain, [kCGImagePropertyOrientation: name == "Side.jpg" ? 6 : 1, kCGImageDestinationEmbedThumbnail: true, kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: Self.secrets[0], kCGImagePropertyTIFFArtist: Self.secrets[1]], kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2021:05:06 07:08:09"], kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 51.5, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 0.12, kCGImagePropertyGPSLongitudeRef: "W"], kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCaptionAbstract: "SecretCam caption"]] as CFDictionary)
            #expect(CGImageDestinationFinalize(target))
            // Phones tuck a second picture after the first, with a place of its own.
            if type == .jpeg { let handle = try FileHandle(forWritingTo: url); try handle.seekToEnd(); try handle.write(contentsOf: try Data(contentsOf: url)); try handle.close() }
            let before = try Data(contentsOf: url); #expect(Self.secrets.contains { before.range(of: Data($0.utf8)) != nil }, "the test file really has details: \(name)")
            let job = try await finish("remove-metadata", [url]); #expect(job.state == .done, "\(name) \(job.state)"); guard job.state == .done else { continue }
            let file = try made(job), after = try Data(contentsOf: file), info = Pictures.properties(try Pictures.open(file))
            for secret in Self.secrets { #expect(after.range(of: Data(secret.utf8)) == nil, "\(secret) is still in \(name)") }
            #expect(info[kCGImagePropertyGPSDictionary] == nil && info[kCGImagePropertyIPTCDictionary] == nil, "\(name)")
            #expect((info[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] == nil)
            #expect(try size(file) == (name == "Side.jpg" ? [200, 400] : [400, 200])); if name == "Shot.png" { #expect(try PNG.difference(url, file) == 0) }
        }
    }

    @Test func videosLoseTheirDetailsToo() async throws {
        let f = try Fixture(), clip = try await f.clip("Clip.mov", extra: ["-metadata", "title=SecretCam", "-metadata", "location=+51.5-000.1/", "-metadata", "creation_time=2021-05-06T07:08:09Z", "-metadata:s:v:0", "handler_name=SecretCam", "-movflags", "use_metadata_tags"])
        #expect(try Data(contentsOf: clip).range(of: Data("SecretCam".utf8)) != nil)
        let file = try made(try await finish("remove-metadata", [clip])), after = try Data(contentsOf: file), text = Lines()
        #expect(after.range(of: Data("SecretCam".utf8)) == nil && after.range(of: Data("+51.5".utf8)) == nil)
        try await Helper.run(Helper.url("ffprobe"), ["-v", "error", "-show_format", "-show_streams", FFmpeg.file(file)]) { text.add($0) }
        #expect(!text.all.contains("2021-05-06")); #expect(try await Media.read(file).audio == "aac")
    }

    @Test func coveredFacesAreGoneNotHidden() throws {
        let f = try Fixture(), image = try Pictures.upright(Pictures.open(f.photo("Group.png", .png, grain: 60)), name: ""), face = CGRect(x: 300, y: 200, width: 120, height: 150)
        for solid in [false, true] {
            let covered = try Faces.cover([face], in: image, solid: solid), out = f.folder.appendingPathComponent("c\(solid).png"); try Pictures.write(covered, type: .png, to: out)
            // Neighbouring pixels in the face now barely differ, where the grain made them jump about.
            let row = try (0..<40).map { try color(out, (330 + Double($0)) / 900, 1 - 275 / 600) }, jumps = zip(row, row.dropFirst()).map { abs($0[0] - $1[0]) }.max() ?? 1
            #expect(jumps < 0.03, "\(jumps)"); #expect(try !close(color(out, 0.05, 0.05), [0, 0, 0], 0.02))
        }
    }
    @Test func bothFacesAreFoundAndCannotBeFoundAgain() async throws {
        let f = try Fixture(), photo = f.folder.appendingPathComponent("Pair.jpg"); try Pictures.write(try #require(Samples.faces()), type: .jpeg, quality: 0.95, to: photo)
        for style in ["blur", "solid"] {
            let job = try await finish("blur-faces", [photo], ["style": .text(style)]); #expect(job.state == .done, "\(job.state)"); guard job.state == .done else { continue }
            let file = try made(job), image = try Pictures.upright(Pictures.open(file), name: ""); #expect(try Faces.find(in: image).isEmpty, "\(style)")
            for place in Samples.places {
                // The eye whites are gone, and the wall between the two is as it was.
                let eye = try color(file, (place.minX + 0.27 * place.width) / 1200, 1 - (place.minY + 0.53 * place.height) / 800); #expect(eye[2] < 0.75, "\(eye)")
            }
            let wall = try (color(file, 0.5, 0.5), color(photo, 0.5, 0.5)); #expect(close(wall.0, wall.1, 0.03), "\(wall)")
            if let keep = ProcessInfo.processInfo.environment["PK_KEEP"] { try? FileManager.default.copyItem(at: file, to: URL(fileURLWithPath: keep).appendingPathComponent("faces-\(style).jpg")) }
        }
    }
    @Test func noFacesMeansNoFile() async throws {
        let f = try Fixture(), job = try await finish("blur-faces", [try f.photo("Wall.jpg", .jpeg)]); #expect(why(job).contains("No faces")); #expect(f.names == ["Wall.jpg"])
    }

    @Test func framedShotHasColourAroundIt() async throws {
        let f = try Fixture(), shot = try f.flag("Shot.png", .png), file = try made(try await finish("beautify-screenshot", [shot], ["backdrop": .text("blue"), "space": .number(0.1)]))
        #expect(try size(file) == [480, 280]); let edge = try color(file, 0.01, 0.01); #expect(close(edge, [0x6E / 255.0, 0x9C / 255.0, 1], 0.06), "\(edge)"); #expect(try close(color(file, 0.4, 0.6), [1, 0, 0]))
        if let keep = ProcessInfo.processInfo.environment["PK_KEEP"] { try? FileManager.default.copyItem(at: file, to: URL(fileURLWithPath: keep).appendingPathComponent("framed.png")) }
    }

    @Test func watermarkCanBeRead() async throws {
        let f = try Fixture(), photo = try f.photo("Photo.jpg", .jpeg, width: 1600, height: 1000, grain: 0)
        for place in ["corner", "middle", "tiled"] {
            let job = try await finish("watermark", [photo], ["words": .text("Harbour Studio"), "place": .text(place), "strength": .number(1)]); #expect(job.state == .done, "\(job.state)")
            let file = try made(job); if place != "tiled" { #expect(try Reader.text(in: Pictures.upright(Pictures.open(file), name: "")).contains("Harbour Studio"), "\(place)") }
            if let keep = ProcessInfo.processInfo.environment["PK_KEEP"] { try? FileManager.default.copyItem(at: file, to: URL(fileURLWithPath: keep).appendingPathComponent("mark-\(place).jpg")) }
        }
        #expect(why(try await finish("watermark", [photo], ["words": .text("  ")])).contains("Type the text"))
    }
}

@Suite(.serialized) @MainActor struct PaperToolTests {
    func pdf(_ f: Fixture, _ name: String, pages: [[String]]) throws -> URL {
        let url = f.folder.appendingPathComponent(name); var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let c = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        for lines in pages {
            c.beginPDFPage(nil); NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            for (i, line) in lines.enumerated() { (line as NSString).draw(at: CGPoint(x: 90, y: 640 - i * 17), withAttributes: [.font: NSFont(name: "Helvetica", size: 13)!]) }
            NSGraphicsContext.restoreGraphicsState(); c.endPDFPage()
        }
        c.closePDF(); return url
    }

    @Test func heavyPicturesInAPDFGetLighter() async throws {
        let f = try Fixture(), pages = try (0..<2).map { try f.photo("p\($0).png", .png, width: 2400, height: 1600, grain: 8) }, heavy = try made(try await finish("images-to-pdf", pages, ["page": .text("a4")]))
        let job = try await finish("compress-pdf", [heavy]); #expect(job.state == .done, "\(job.state)"); guard job.state == .done else { return }
        let small = try bytes(made(job)); #expect(small < bytes(heavy) / 3, "\(small) from \(bytes(heavy))"); #expect(try PDFDocument(url: made(job))?.pageCount == 2)
        let light = try pdf(f, "Light.pdf", pages: [["Just words"]]); #expect(why(try await finish("compress-pdf", [light])).contains("already about as small"))
    }

    @Test func splittingGivesEveryPageOnce() async throws {
        let f = try Fixture(), book = try pdf(f, "Book.pdf", pages: (1...11).map { ["Page number \($0) here"] }), folder = try made(try await finish("split-pdf", [book], ["every": .text("5")]))
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(); #expect(names == ["Book page 11.pdf", "Book pages 01-05.pdf", "Book pages 06-10.pdf"], "\(names)")
        #expect(PDFDocument(url: folder.appendingPathComponent(names[2]))?.string?.contains("Page number 8 here") == true)
        #expect(why(try await finish("split-pdf", [book], ["every": .text("half")])) == "it was done"); #expect(why(try await finish("split-pdf", [try pdf(f, "One.pdf", pages: [["a"]])])).contains("only one page"))
    }

    @Test func scansBecomeSearchableInPlace() async throws {
        let f = try Fixture(), shot = try f.words("Sign.png", ["The harbour opens at nine", "Tickets cost twelve pounds"]), scan = try made(try await finish("images-to-pdf", [shot]))
        #expect((PDFDocument(url: scan)?.string ?? "").isEmpty)
        let job = try await finish("searchable-pdf", [scan]); #expect(job.state == .done, "\(job.state)"); guard job.state == .done else { return }
        let document = try #require(PDFDocument(url: made(job))), page = try #require(document.page(at: 0)), hit = try #require(document.findString("Tickets cost twelve pounds", withOptions: .caseInsensitive).first).bounds(for: page)
        // Drawn 60 across and 130 down on a picture 1000 wide and 280 high, which some screens save at double size.
        let sheet = page.bounds(for: .mediaBox), across = hit.minX / sheet.width, end = hit.maxX / sheet.width, down = 1 - hit.midY / sheet.height
        #expect(abs(across - 0.06) < 0.012 && abs(end - 0.57) < 0.06 && abs(down - 0.57) < 0.05, "\(hit) on \(sheet)")
        #expect(why(try await finish("searchable-pdf", [try pdf(f, "Text.pdf", pages: [["Already has plenty of words"]])])).contains("already has text"))
    }

    @Test func wordFileFlowsInParagraphs() async throws {
        let f = try Fixture(), lines = ["This is a long line of text that runs right across the whole page and", "carries on here until the thought is done.", "", "Second paragraph starts here and stands on its own."]
        let job = try await finish("pdf-to-word", [try pdf(f, "Letter.pdf", pages: [lines, ["A new page"]])]); #expect(job.state == .done, "\(job.state)"); guard job.state == .done else { return }
        let text = try NSAttributedString(url: made(job), options: [:], documentAttributes: nil).string
        #expect(text.contains("across the whole page and carries on here until"), "\(text)"); #expect(text.contains("done.\n") && text.contains("Second paragraph") && text.contains("A new page"))
    }

    @Test func cropTrimsEveryPageAlike() async throws {
        let f = try Fixture(), job = try await finish("crop-pdf", [try pdf(f, "Wide.pdf", pages: [["Short"], ["A considerably longer line of words"]])]); #expect(job.state == .done, "\(job.state)"); guard job.state == .done else { return }
        let document = try #require(PDFDocument(url: made(job))), a = try #require(document.page(at: 0)).bounds(for: .cropBox), b = try #require(document.page(at: 1)).bounds(for: .cropBox)
        #expect(a == b && a.width < 300 && a.height < 60 && abs(a.minX - 76) < 4, "\(a) \(b)")
    }

    @Test func passwordsLockAndUnlock() async throws {
        let f = try Fixture(), file = try pdf(f, "Pay.pdf", pages: [["Salary is confidential"]])
        #expect(why(try await finish("lock-pdf", [file], ["password": .text("abc")])).contains("at least 4"))
        let locked = try made(try await finish("lock-pdf", [file], ["password": .text("correct horse")]))
        #expect(PDFDocument(url: locked)?.isLocked == true); #expect(try Data(contentsOf: locked).range(of: Data("Salary".utf8)) == nil)
        #expect(why(try await finish("unlock-pdf", [locked], ["password": .text("wrong")])).contains("doesn't open")); #expect(why(try await finish("unlock-pdf", [file], ["password": .text("x")])).contains("has no password"))
        let open = try PDFDocument(url: made(try await finish("unlock-pdf", [locked], ["password": .text("correct horse")]))); #expect(open?.isEncrypted == false && open?.string?.contains("Salary") == true)
    }

    @Test func photoOfPaperIsFlattened() async throws {
        let f = try Fixture(), url = f.folder.appendingPathComponent("Desk.jpg")
        let image = NSImage(size: .init(width: 1600, height: 1200), flipped: false) { r in
            NSColor(white: 0.18, alpha: 1).setFill(); r.fill()
            let sheet = NSBezierPath(); sheet.move(to: .init(x: 420, y: 90)); sheet.line(to: .init(x: 1190, y: 130)); sheet.line(to: .init(x: 1110, y: 1110)); sheet.line(to: .init(x: 500, y: 1090)); sheet.close(); NSColor(white: 0.93, alpha: 1).setFill(); sheet.fill()
            for (i, line) in ["Harbour notice", "Opens at nine", "Closes at five"].enumerated() { (line as NSString).draw(at: .init(x: 570, y: 880 - i * 130), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 58), .foregroundColor: NSColor.black]) }
            return true
        }
        try Pictures.write(try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil)), type: .jpeg, quality: 0.9, to: url)
        let job = try await finish("scan-document", [url]); #expect(job.state == .done, "\(job.state)"); guard job.state == .done else { return }
        let document = try #require(PDFDocument(url: made(job))), page = try #require(document.page(at: 0)), box = page.bounds(for: .mediaBox)
        #expect(box.height > box.width && abs(max(box.width, box.height) - 792) < 3, "\(box)"); #expect(document.string?.contains("Opens at nine") == true, "\(document.string ?? "")")
        let still = f.folder.appendingPathComponent("page.png"); try Pictures.write(PDFs.picture(of: page, dpi: 72), type: .png, to: still)
        #expect(try color(still, 0.04, 0.04)[0] > 0.7, "the desk is gone from the corner")
        if let keep = ProcessInfo.processInfo.environment["PK_KEEP"] { try? FileManager.default.copyItem(at: still, to: URL(fileURLWithPath: keep).appendingPathComponent("scan.png")) }
    }

    @Test func zipAndBack() async throws {
        let f = try Fixture(), folder = f.folder.appendingPathComponent("Reise über"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("one".utf8).write(to: folder.appendingPathComponent("naïve – plan.txt")); try Data().write(to: folder.appendingPathComponent(".DS_Store"))
        
        let note = try f.text("Note.txt", "two"), single = try made(try await finish("zip", [folder])); #expect(single.lastPathComponent == "Reise über.zip");
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(".DS_Store").path), "the original folder is untouched")
        let back = try made(try await finish("unzip", [single])); #expect(back.lastPathComponent == "Reise über 2"); #expect(try FileManager.default.contentsOfDirectory(atPath: back.path) == ["naïve – plan.txt"])
        let both = try made(try await finish("zip", [folder, note])); #expect(both.lastPathComponent == "Archive.zip"); #expect(FileKind(url: single) == .archive)
        #expect(try FileManager.default.contentsOfDirectory(atPath: made(try await finish("unzip", [both])).path).count == 2)
    }

    @Test func hostileArchivesStayInTheirFolder() async throws {
        let f = try Fixture(), home = f.folder.appendingPathComponent("in", isDirectory: true); try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let script = "import zipfile,sys\nz=zipfile.ZipFile(sys.argv[1],'w')\nz.writestr('../escaped.txt','x')\nz.writestr('/tmp/pk-escaped.txt','x')\nz.writestr('fine.txt','ok')\ni=zipfile.ZipInfo('link');i.external_attr=0o120777<<16;z.writestr(i,'..')\nz.writestr('link/through.txt','x')\nz.close()"
        let bad = home.appendingPathComponent("Bad.zip"); try await Helper.run(URL(fileURLWithPath: "/usr/bin/python3"), ["-c", script, bad.path])
        _ = try await finish("unzip", [bad])
        #expect(f.names == ["in"], "\(f.names)"); #expect(!FileManager.default.fileExists(atPath: "/tmp/pk-escaped.txt")); #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("through.txt").path))
    }

    @Test func downloadsKeepTheirSafetyMark() async throws {
        let f = try Fixture(), zip = try made(try await finish("zip", [try f.text("App.txt", "x"), try f.text("B.txt", "y")])), mark = "0081;00000000;Safari;"
        #expect(setxattr(zip.path, "com.apple.quarantine", mark, mark.utf8.count, 0, 0) == 0)
        let folder = try made(try await finish("unzip", [zip])); for name in ["App.txt", "B.txt"] { #expect(getxattr(folder.appendingPathComponent(name).path, "com.apple.quarantine", nil, 0, 0, 0) > 0, "\(name)") }
    }

    @Test func otherArchivesOpenAndBrokenOnesSayWhy() async throws {
        let f = try Fixture(), a = try f.text("Log.txt", "line"), tar = f.folder.appendingPathComponent("Pack.tar.gz")
        try await Helper.run(URL(fileURLWithPath: "/usr/bin/tar"), ["-czf", tar.path, "-C", f.folder.path, a.lastPathComponent]); try await Helper.run(URL(fileURLWithPath: "/usr/bin/gzip"), ["-k", a.path])
        #expect(try made(try await finish("unzip", [tar])).lastPathComponent == "Log 2.txt"); #expect(try String(contentsOf: made(try await finish("unzip", [f.folder.appendingPathComponent("Log.txt.gz")])), encoding: .utf8) == "line")
        #expect(why(try await finish("unzip", [try f.text("Broken.zip", "nope")])).contains("can't be opened"))
        try await Helper.run(URL(fileURLWithPath: "/usr/bin/zip"), ["-q", "-j", "-P", "pw", f.folder.appendingPathComponent("Locked.zip").path, a.path])
        #expect(why(try await finish("unzip", [f.folder.appendingPathComponent("Locked.zip")])).contains("locked with a password"))
    }
}
