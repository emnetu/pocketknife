import AVFoundation
import CoreImage
import CoreText
import Foundation
import Registry

extension Media {
    /// Re-encodes the picture well, keeping HDR as HDR.
    var picture: [String] {
        isHDR ? ["-c:v", "hevc_videotoolbox", "-profile:v", "main10", "-pix_fmt", "p010le", "-q:v", "65", "-tag:v", "hvc1"]
            : ["-c:v", "h264_videotoolbox", "-pix_fmt", "yuv420p", "-q:v", "65"]
    }
    /// Every frame left as it is where an MP4 or MOV can hold it, and encoded again otherwise.
    var samePicture: [String] {
        if video == "hevc" { return ["-c:v", "copy", "-tag:v", "hvc1"] }
        if video == "h264", isEightBit420 { return ["-c:v", "copy"] }
        return ["-vf", Media.even] + picture
    }
    static let sound = ["-c:a", "aac_at", "-b:a", "192k"]
    static let quickStart = ["-movflags", "+faststart"]

    /// Containers whose streams can be copied straight across.
    static func keeps(_ url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        return ["mp4", "mov", "m4v", "mkv", "webm"].contains(ext) ? ext : nil
    }
    func needPicture(_ url: URL) throws { if video == nil { throw Problem("“\(url.lastPathComponent)” has no picture.") } }
}

struct MuteVideo: Engine {
    func run(_ work: Work) async throws -> [Made] {
        try await work.each { input, progress in
            let media = try await Media.read(input)
            try media.needPicture(input)
            guard media.audio != nil else { throw Problem("“\(input.lastPathComponent)” has no sound to remove.") }
            let ext = Media.keeps(input), out = work.scratch(ext ?? "mp4")
            // The picture is copied as it is, so nothing is lost.
            let how = ext == nil ? ["-vf", Media.even] + media.picture : ["-c:v", "copy"] + (media.video == "hevc" && ext != "mkv" ? ["-tag:v", "hvc1"] : [])
            try await FFmpeg.run(["-i", FFmpeg.file(input), "-map", "0:V:0", "-an", "-map_metadata", "0"] + how + (["mkv", "webm"].contains(ext) ? [] : Media.quickStart) + [FFmpeg.file(out)], length: media.duration, progress: progress)
            return out
        }.map { $0.named("silent") }
    }
}

struct ChangeSpeed: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let label = work.settings["speed"]?.text ?? "1.5"
        guard let speed = Double(label), speed > 0 else { throw Problem("Choose a speed first.") }
        // The filter goes down to half speed, so slower than that takes two passes.
        let tempo = speed < 0.5 ? "atempo=0.5,atempo=\(speed / 0.5)" : "atempo=\(speed)"
        return try await work.each { input, progress in
            let media = try await Media.read(input), length = media.duration / speed
            if media.video == nil {
                guard media.audio != nil else { throw Problem("“\(input.lastPathComponent)” has no sound.") }
                let format = Format.audio(input), out = work.scratch(format.fileExtension)
                try await FFmpeg.run(["-i", FFmpeg.file(input)] + media.encoded(format, filter: tempo) + [FFmpeg.file(out)], length: length, progress: progress)
                return out
            }
            let out = work.scratch("mp4")
            var how = ["-map", "0:V:0", "-map", "0:a:0?", "-map_metadata", "0", "-vf", "setpts=PTS/\(speed),fps=\(media.rate),\(Media.even)"] + media.picture
            if media.audio != nil { how += ["-af", tempo] + Media.sound }
            try await FFmpeg.run(["-i", FFmpeg.file(input)] + how + Media.quickStart + [FFmpeg.file(out)], length: length, progress: progress)
            return out
        }.map { $0.named("\(label)x") }
    }
}

extension Format {
    /// The same sound format as the original where this app can write it, and M4A otherwise.
    static func audio(_ url: URL) -> Format {
        switch url.pathExtension.lowercased() {
        case "mp3": .mp3
        case "wav", "aif", "aiff": .wav
        case "flac": .flac
        default: .m4a
        }
    }
}

extension Media {
    /// Changed sound always has to be encoded again, unlike a plain conversion.
    func encoded(_ format: Format, filter: String) throws -> [String] {
        var copy = self
        copy.audio = "changed"
        return try copy.sound(for: format) + ["-af", filter]
    }
}

struct ReshapeVideo: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let size = work.settings["size"]?.text ?? "keep", shape = work.settings["shape"]?.text ?? "keep", turn = work.settings["turn"]?.text ?? "none"
        guard size != "keep" || shape != "keep" || turn != "none" else { throw Problem("Choose a size, a shape or a turn first.") }
        var steps: [String] = []
        switch turn {
        case "left": steps.append("transpose=cclock")
        case "right": steps.append("transpose=clock")
        case "half": steps.append("hflip,vflip")
        case "mirror": steps.append("hflip")
        default: break
        }
        let shapes = ["wide": "16/9", "square": "1", "tall": "9/16", "post": "4/5"]
        if let r = shapes[shape] { steps.append("crop='min(iw,ih*\(r))':'min(ih,iw/(\(r)))'") }
        // Never enlarged, because that only makes a bigger file.
        if let n = Int(size) { steps.append("scale='if(gte(iw,ih),-2,min(\(n),iw))':'if(gte(iw,ih),min(\(n),ih),-2)':flags=lanczos") }
        steps.append(Media.even)
        let filter = steps.joined(separator: ",")
        return try await work.each { input, progress in
            let media = try await Media.read(input), out = work.scratch("mp4")
            try media.needPicture(input)
            let sound = ["aac", "mp3"].contains(media.audio ?? "") ? ["-c:a", "copy"] : Media.sound
            var how: [String] = ["-i", FFmpeg.file(input), "-map", "0:V:0", "-map", "0:a:0?", "-map_metadata", "0", "-vf", filter]
            how += media.picture; how += sound; how += Media.quickStart
            try await FFmpeg.run(how + [FFmpeg.file(out)], length: media.duration, progress: progress)
            return out
        }.map { $0.named("reshaped") }
    }
}

public struct MergeVideos: Engine {
    /// The clip that sets the shape and the frames a second, and the size of the finished video. The largest clip sets it, or the first of several that large.
    /// A chosen size is the shorter side. Nothing is enlarged past the largest clip, because that only makes a bigger file.
    static func frame(_ clips: [Media], size: String?) -> (clip: Media, width: Int, height: Int) {
        let clip = clips.dropFirst().reduce(clips[0]) { $1.width * $1.height > $0.width * $0.height ? $1 : $0 }, side = min(clip.width, clip.height)
        let part = size.flatMap(Int.init).map { min(1, Double($0) / Double(max(side, 1))) } ?? 1
        return (clip, Int((Double(clip.width) * part).rounded()) / 2 * 2, Int((Double(clip.height) * part).rounded()) / 2 * 2)
    }
    /// The size these would come out in, such as "3840 × 2160". Nil if one of them can't be read.
    public static func outcome(_ files: [URL], _ settings: SettingValues) async -> String? {
        var clips: [Media] = []
        for file in files { guard let media = try? await Media.read(file), media.video != nil else { return nil }; clips.append(media) }
        guard clips.count > 1 else { return nil }
        let frame = frame(clips, size: settings["size"]?.text)
        return "\(frame.width) × \(frame.height)"
    }

    public func run(_ work: Work) async throws -> [Made] {
        guard let first = work.inputs.first, work.inputs.count > 1 else { throw Problem("Choose at least two videos to join.") }
        var clips: [Media] = []
        for input in work.inputs { let m = try await Media.read(input); try m.needPicture(input); clips.append(m) }
        let (lead, w, h) = Self.frame(clips, size: work.settings["size"]?.text), rate = lead.rate
        guard w > 0, h > 0 else { throw Problem("“\(first.lastPathComponent)” can't be read.") }
        // HDR stays only if every clip has it. Mixing them would leave some washed out.
        let hdr = clips.allSatisfy { $0.isHDR && $0.transfer == clips[0].transfer }, sound = clips.contains { $0.audio != nil }
        var graph = "", ends = ""
        for (i, clip) in clips.enumerated() {
            let colour = !hdr && clip.isHDR ? "scale=out_transfer=bt709:out_primaries=bt709:out_color_matrix=bt709:out_range=tv," : ""
            // Clips of another shape fit inside the frame, on black.
            graph += "[\(i):V:0]\(colour)scale=\(w):\(h):force_original_aspect_ratio=decrease:flags=lanczos,pad=\(w):\(h):(ow-iw)/2:(oh-ih)/2,setsar=1,fps=\(rate),format=\(hdr ? "p010le" : "yuv420p"),settb=AVTB[v\(i)];"
            if sound {
                graph += (clip.audio == nil ? "anullsrc=r=48000:cl=stereo,atrim=duration=\(clip.duration)" : "[\(i):a:0]aresample=48000,aformat=channel_layouts=stereo,apad,atrim=duration=\(clip.duration)") + "[a\(i)];"
            }
            ends += "[v\(i)]" + (sound ? "[a\(i)]" : "")
        }
        graph += ends + "concat=n=\(clips.count):v=1:a=\(sound ? 1 : 0)[v]" + (sound ? "[a]" : "")
        var how = lead
        how.isHDR = hdr
        let out = work.scratch("mp4")
        var arguments = work.inputs.flatMap { ["-i", FFmpeg.file($0)] }
        arguments += ["-filter_complex", graph, "-map", "[v]"]
        if sound { arguments += ["-map", "[a]"]; arguments += Media.sound }
        // The older format stops at 4K.
        arguments += max(w, h) > 4096 && !hdr ? ["-c:v", "hevc_videotoolbox", "-pix_fmt", "yuv420p", "-q:v", "65", "-tag:v", "hvc1"] : how.picture
        arguments += Media.quickStart; arguments.append(FFmpeg.file(out))
        try await FFmpeg.run(arguments, length: clips.map(\.duration).reduce(0, +), progress: work.progress)
        return [Made(out, name: "\(first.stem) merged", from: first, note: "The video is \(w) × \(h).")]
    }
}

struct ReplaceAudio: Engine {
    func run(_ work: Work) async throws -> [Made] {
        guard let video = work.inputs.first(where: { FileKind(url: $0) == .video }), let sound = work.inputs.first(where: { FileKind(url: $0) == .audio }) else { throw Problem("Choose one video and one sound file.") }
        let media = try await Media.read(video), track = try await Media.read(sound)
        try media.needPicture(video)
        guard track.audio != nil else { throw Problem("“\(sound.lastPathComponent)” has no sound.") }
        let under = work.settings["keep"]?.flag == true && media.audio != nil
        let ext = ["mp4", "mov", "m4v"].contains(video.pathExtension.lowercased()) ? video.pathExtension.lowercased() : "mp4", out = work.scratch(ext)
        let picture = media.samePicture
        let mix = under ? "[0:a:0]volume=0.35[old];[1:a:0]anull[new];[old][new]amix=inputs=2:duration=longest:normalize=0,alimiter=limit=0.95,apad[a]" : "[1:a:0]apad[a]"
        // The video decides the length: longer sound is cut, shorter sound ends in silence.
        var how: [String] = ["-i", FFmpeg.file(video), "-i", FFmpeg.file(sound), "-filter_complex", mix, "-map", "0:V:0", "-map", "[a]", "-map_metadata", "0", "-t", "\(media.duration)"]
        how += picture; how += Media.sound; how += Media.quickStart
        try await FFmpeg.run(how + [FFmpeg.file(out)], length: media.duration, progress: work.progress)
        return [Made(out, name: "\(video.stem) new sound", from: video)]
    }
}

struct ExtractFrames: Engine {
    func run(_ work: Work) async throws -> [Made] {
        guard let every = work.settings["every"]?.text.flatMap(Double.init), every > 0 else { throw Problem("Choose how often to take a picture.") }
        return try await work.each { input, progress in
            let media = try await Media.read(input)
            try media.needPicture(input)
            guard media.duration / every <= 5_000 else { throw Problem("That would save more than 5,000 pictures. Choose a longer gap.") }
            let folder = work.workspace.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let colour = media.isHDR ? "scale=out_transfer=bt709:out_primaries=bt709:out_color_matrix=bt709," : ""
            // Numbers in the pattern would be read as a counter, so the real name goes on afterwards.
            try await FFmpeg.run(["-i", FFmpeg.file(input), "-map", "0:V:0", "-vf", "select='isnan(prev_selected_t)+gt(floor(t/\(every)+0.001),floor(prev_selected_t/\(every)+0.001))',\(colour)scale=out_range=pc,format=yuvj420p", "-fps_mode", "passthrough", "-c:v", "mjpeg", "-q:v", "2", FFmpeg.file(folder.appendingPathComponent("%05d.jpg"))], length: media.duration, progress: progress)
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).sorted { $0.lastPathComponent < $1.lastPathComponent }
            guard !files.isEmpty else { throw Problem("No pictures could be read from “\(input.lastPathComponent)”.") }
            for (i, file) in files.enumerated() { try FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("\(input.stem) \(numbered(i + 1, of: files.count)).jpg")) }
            return folder
        }.map { $0.named("frames") }
    }
}

/// 7 of 120 is "007", so names sort in order.
func numbered(_ n: Int, of count: Int) -> String { String(repeating: "0", count: max(0, String(count).count - String(n).count)) + String(n) }

struct CleanAudio: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let amount = ["light": 8, "medium": 14, "strong": 24][work.settings["strength"]?.text ?? "medium"] ?? 14
        return try await work.each { input, progress in
            let media = try await Media.read(input)
            guard media.audio != nil else { throw Problem("“\(input.lastPathComponent)” has no sound to clean up.") }
            // Rumble out, steady noise down, then an even speaking level.
            let floor = try await Self.noise(in: input)
            let filter = "highpass=f=70,afftdn=nr=\(amount):nf=\(floor),loudnorm=I=-16:TP=-1.5:LRA=11,aresample=48000"
            guard media.video != nil else {
                let format = Format.audio(input), out = work.scratch(format.fileExtension)
                try await FFmpeg.run(["-i", FFmpeg.file(input)] + media.encoded(format, filter: filter) + [FFmpeg.file(out)], length: media.duration, progress: progress)
                return out
            }
            let ext = ["mp4", "mov", "m4v"].contains(input.pathExtension.lowercased()) ? input.pathExtension.lowercased() : "mp4", out = work.scratch(ext)
            let picture = media.samePicture
            var how: [String] = ["-i", FFmpeg.file(input), "-map", "0:V:0", "-map", "0:a:0", "-map_metadata", "0", "-af", filter]
            how += picture; how += Media.sound; how += Media.quickStart
            try await FFmpeg.run(how + [FFmpeg.file(out)], length: media.duration, progress: progress)
            return out
        }.map { $0.named("clean") }
    }
}

extension CleanAudio {
    /// How loud the quietest stretches are, which is the noise left when nobody is talking.
    static func noise(in file: URL) async throws -> Int {
        let lines = Lines()
        do {
            try await Helper.run(Helper.url("ffmpeg"), ["-nostdin", "-v", "error", "-i", FFmpeg.file(file), "-map", "0:a:0", "-t", "600", "-af", "aresample=16000,highpass=f=70,asetnsamples=4000,astats=metadata=1:reset=1,ametadata=print:key=lavfi.astats.Overall.RMS_level:file=-", "-f", "null", "-"]) { if $0.contains("RMS_level=") { lines.add($0) } }
        } catch is HelperFailed { throw Problem("The sound in “\(file.lastPathComponent)” can't be read.") }
        let levels = lines.all.split(separator: "\n").compactMap { $0.split(separator: "=").last.flatMap { Double($0) } }.filter { $0.isFinite && $0 > -90 }.sorted()
        guard !levels.isEmpty else { return -50 }
        // A little above the measured level, or the louder moments of the noise slip through.
        return min(-20, max(-80, Int(levels[levels.count / 20].rounded()) + 5))
    }
}

// MARK: Subtitles

/// One caption and when it shows.
struct Caption: Equatable, Sendable {
    var start: Double, end: Double, text: String

    /// Reads SRT and WebVTT, which differ mostly in their headers and decimal marks.
    static func read(_ text: String) -> [Caption] {
        let clean = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{FEFF}", with: "")
        return clean.components(separatedBy: "\n\n").compactMap { block in
            let lines = block.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let sides = lines[i].components(separatedBy: "-->")
            guard sides.count == 2, let start = seconds(sides[0]), let end = seconds(sides[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ")[0]), end > start else { return nil }
            let words = lines[(i + 1)...].joined(separator: "\n").replacingOccurrences(of: "<[^>]*>|\\{\\\\[^}]*\\}", with: "", options: .regularExpression)
                .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&nbsp;", with: " ")
            return words.isEmpty ? nil : Caption(start: start, end: end, text: words)
        }.sorted { $0.start < $1.start }
    }
    static func seconds(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":").map { Double($0) }
        guard (2...3).contains(parts.count), !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }
}

struct BurnSubtitles: Engine {
    func run(_ work: Work) async throws -> [Made] {
        guard let video = work.inputs.first(where: { FileKind(url: $0) == .video }), let words = work.inputs.first(where: { FileKind(url: $0) == .subtitle }) else { throw Problem("Choose one video and one subtitle file.") }
        let captions = Caption.read(try Documents.text(words))
        guard !captions.isEmpty else { throw Problem("No subtitles were found in “\(words.lastPathComponent)”.") }
        let media = try await Media.read(video)
        try media.needPicture(video)
        guard captions[0].start < media.duration else { throw Problem("These subtitles start after the video ends, so they may belong to another one.") }
        var source = video
        if !["mp4", "mov", "m4v"].contains(video.pathExtension.lowercased()) || !["h264", "hevc", "prores"].contains(media.video ?? "") {
            source = work.scratch("mp4")
            try await FFmpeg.run(["-i", FFmpeg.file(video)] + media.arguments(for: .mp4) + [FFmpeg.file(source)], length: media.duration) { work.progress($0 * 0.4) }
        }
        let base = source == video ? 0.0 : 0.4
        let size = ["small": 0.038, "medium": 0.05, "large": 0.068][work.settings["size"]?.text ?? "medium"] ?? 0.05
        let asset = AVURLAsset(url: source), painter = CaptionPainter(captions: captions, size: size)
        let composition = try await AVVideoComposition.videoComposition(with: asset) { frame in
            let picture = frame.sourceImage
            frame.finish(with: painter.image(at: frame.compositionTime.seconds, in: picture.extent)?.composited(over: picture) ?? picture, context: nil)
        }
        guard let export = AVAssetExportSession(asset: asset, presetName: media.isHDR ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality) else { throw Problem("This video can't be saved with subtitles.") }
        let out = work.scratch("mp4")
        export.videoComposition = composition
        export.shouldOptimizeForNetworkUse = true
        let watch = Task { for await state in export.states(updateInterval: 0.3) { if case .exporting(let p) = state { work.progress(base + p.fractionCompleted * (1 - base)) } } }
        defer { watch.cancel() }
        do { try await export.export(to: out, as: .mp4) } catch { try Task.checkCancellation(); throw Problem("The video couldn't be saved with subtitles: \(error.localizedDescription)") }
        return [Made(out, name: "\(video.stem) subtitled", from: video)]
    }
}

/// Draws each caption once and reuses it for as long as it shows.
final class CaptionPainter: @unchecked Sendable {
    private let captions: [Caption], size: Double, lock = NSLock()
    private var last: (key: String, image: CIImage)?
    init(captions: [Caption], size: Double) { self.captions = captions; self.size = size }

    func text(at time: Double) -> String { captions.filter { $0.start <= time && time < $0.end }.map(\.text).joined(separator: "\n") }

    func image(at time: Double, in frame: CGRect) -> CIImage? {
        let words = text(at: time)
        guard !words.isEmpty else { return nil }
        return lock.withLock {
            let key = "\(Int(frame.width))x\(Int(frame.height)) \(words)"
            if let last, last.key == key { return last.image }
            guard let image = draw(words, in: frame) else { return nil }
            last = (key, image)
            return image
        }
    }

    private func draw(_ words: String, in frame: CGRect) -> CIImage? {
        // Sized to the shorter side, so tall videos don't get giant words.
        let point = max(12, min(frame.width, frame.height) * size), pad = point * 0.45
        let style = [CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: withUnsafePointer(to: CTTextAlignment.center) { UnsafeRawPointer($0) })]
        let text = NSAttributedString(string: words, attributes: [
            .init(kCTFontAttributeName as String): CTFontCreateUIFontForLanguage(.emphasizedSystem, point, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, point, nil),
            .init(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 1),
            .init(kCTParagraphStyleAttributeName as String): CTParagraphStyleCreate(style, style.count),
        ])
        let setter = CTFramesetterCreateWithAttributedString(text), room = CGSize(width: frame.width * 0.86, height: frame.height * 0.6)
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, room, nil)
        let box = CGRect(x: 0, y: 0, width: (fit.width + pad * 2).rounded(.up), height: (fit.height + pad * 1.2).rounded(.up))
        guard let context = CGContext(data: nil, width: Int(box.width), height: Int(box.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.62))
        context.addPath(CGPath(roundedRect: box, cornerWidth: pad * 0.7, cornerHeight: pad * 0.7, transform: nil)); context.fillPath()
        CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: CGRect(x: pad, y: pad * 0.6, width: fit.width.rounded(.up), height: fit.height.rounded(.up)), transform: nil), nil), context)
        guard let made = context.makeImage() else { return nil }
        return CIImage(cgImage: made).transformed(by: .init(translationX: (frame.midX - box.width / 2).rounded(), y: (frame.minY + frame.height * 0.06).rounded()))
    }
}
