import Foundation
import Registry

struct ConvertVideo: Engine {
    func run(_ work: Work) async throws -> [Made] {
        guard let format = work.format else { throw Problem("Choose a format first.") }
        var made: [Made] = []
        for (i, input) in work.inputs.enumerated() {
            let media = try await Media.read(input)
            let out = work.scratch(format.fileExtension)
            let arguments = try media.arguments(for: format)
            let count = Double(work.inputs.count)
            try await FFmpeg.run(["-i", FFmpeg.file(input)] + arguments + [FFmpeg.file(out)], length: media.duration) { work.progress((Double(i) + $0) / count) }
            made.append(Made(out, name: input.stem, from: input))
        }
        return made
    }
}

struct Media: Equatable, Sendable {
    var duration = 0.0
    var video: String?, audio: String?
    var isHDR = false, isEightBit420 = true, hasCover = false, isDeepSound = false
    /// Size as people see it, after any rotation. `rate` is written the way FFmpeg wants it, such as 30000/1001.
    var width = 0, height = 0, rate = "30", transfer: String?

    static func read(_ url: URL) async throws -> Media {
        struct Reply: Decodable {
            struct Stream: Decodable { var codec_type: String?, codec_name: String?, color_transfer: String?, pix_fmt: String?, bits_per_raw_sample: String?, width: Int?, height: Int?, avg_frame_rate: String?; var disposition: [String: Int]?, side_data_list: [Side]? }
            struct Side: Decodable { var rotation: Double? }
            struct Container: Decodable { var duration: String? }
            var streams: [Stream]?, format: Container?
        }
        let text = Lines()
        do {
            try await Helper.run(Helper.url("ffprobe"), ["-v", "error", "-show_streams", "-show_format", "-of", "json", FFmpeg.file(url)]) { text.add($0) }
        } catch is HelperFailed { throw Problem("“\(url.lastPathComponent)” can't be opened. It may be damaged or in a format this app doesn't read.") }
        let reply = try JSONDecoder().decode(Reply.self, from: Data(text.all.utf8))
        // Cover art in an audio file is listed as a video stream.
        let picture = reply.streams?.first { $0.codec_type == "video" && $0.disposition?["attached_pic"] != 1 }
        var media = Media(duration: Double(reply.format?.duration ?? "") ?? 0, video: picture?.codec_name,
                     audio: reply.streams?.first { $0.codec_type == "audio" }?.codec_name,
                     isHDR: ["smpte2084", "arib-std-b67"].contains(picture?.color_transfer ?? ""),
                     isEightBit420: ["yuv420p", "yuvj420p", "nv12"].contains(picture?.pix_fmt ?? ""),
                     hasCover: picture == nil && reply.streams?.contains { $0.codec_type == "video" } == true,
                     isDeepSound: (reply.streams?.first { $0.codec_type == "audio" }?.bits_per_raw_sample.flatMap(Int.init) ?? 16) > 16)
        let turned = abs(picture?.side_data_list?.compactMap(\.rotation).first ?? 0).truncatingRemainder(dividingBy: 180) == 90
        media.width = (turned ? picture?.height : picture?.width) ?? 0; media.height = (turned ? picture?.width : picture?.height) ?? 0
        media.transfer = picture?.color_transfer
        let rate = (picture?.avg_frame_rate ?? "").split(separator: "/").compactMap { Double($0) }
        if rate.count == 2, rate[1] > 0, (1...240).contains(rate[0] / rate[1]) { media.rate = picture?.avg_frame_rate ?? "30" }
        return media
    }

    func arguments(for format: Format) throws -> [String] {
        guard video != nil || format == .mp3 else { throw Problem("This file has no picture to convert.") }
        let streams = ["-map", "0:V:0?", "-map", "0:a:0?", "-map_metadata", "0"]
        switch format {
        case .mp4, .mov:
            // Already the right codecs: change the container and leave every frame as it is.
            let keepsPicture = video == "hevc" || (video == "h264" && isEightBit420)
            let picture: [String] = if keepsPicture { ["-c:v", "copy"] + (video == "hevc" ? ["-tag:v", "hvc1"] : []) }
                else if isHDR { ["-vf", Self.even, "-c:v", "hevc_videotoolbox", "-profile:v", "main10", "-pix_fmt", "p010le", "-q:v", "65", "-tag:v", "hvc1"] }
                else { ["-vf", Self.even, "-c:v", "h264_videotoolbox", "-pix_fmt", "yuv420p", "-q:v", "65"] }
            let sound = ["aac", "mp3"].contains(audio ?? "") ? ["-c:a", "copy"] : ["-c:a", "aac", "-b:a", "192k"]
            return streams + picture + sound + ["-movflags", "+faststart"]
        case .webm:
            return streams + ["-vf", Self.even, "-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0", "-row-mt", "1", "-cpu-used", "4", "-pix_fmt", "yuv420p", "-c:a", "libopus", "-b:a", "128k"]
        case .gif:
            return gif(width: 720, fps: 15)
        case .mp3:
            return try sound(for: .mp3)
        default: throw Problem("Videos can't be converted to \(format.title).")
        }
    }
}

extension Media {
    /// Video encoders need even sizes. This trims at most one row or column.
    static let even = "crop=trunc(iw/2)*2:trunc(ih/2)*2"

    func gif(width: Int, fps: Int) -> [String] {
        ["-an", "-filter_complex", "[0:V:0]fps=\(fps),scale='min(\(width),iw)':-2:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4", "-loop", "0"]
    }

    func sound(for format: Format) throws -> [String] {
        guard let audio else { throw Problem("This file has no sound.") }
        // Cover art and the song's details come along where the format can hold them.
        let cover = hasCover && format != .wav ? ["-map", "0:v:0", "-c:v", "copy", "-disposition:v:0", "attached_pic"] : ["-vn"]
        let base = ["-map", "0:a:0"] + cover + ["-map_metadata", "0"]
        switch format {
        case .mp3: return base + (audio == "mp3" ? ["-c:a", "copy"] : ["-c:a", "libmp3lame", "-q:a", "2"]) + ["-id3v2_version", "3"]
        case .m4a: return base + (["aac", "alac"].contains(audio) ? ["-c:a", "copy"] : ["-c:a", "aac_at", "-b:a", "256k"]) + ["-movflags", "+faststart", "-f", "ipod"]
        case .wav: return base + ["-c:a", isDeepSound ? "pcm_s24le" : "pcm_s16le"]
        case .flac: return base + ["-c:a", "flac"]
        default: throw Problem("Sound can't be saved as \(format.title).")
        }
    }

    func smaller(_ size: String, compatible: Bool) throws -> [String] {
        guard video != nil else { throw Problem("This file has no picture to compress.") }
        // HDR only survives in the newer format, so it wins over playing everywhere.
        let old = compatible && !isHDR
        let short = ["small": 1080, "tiny": 720][size]
        let scale = short.map { "scale='if(gte(iw,ih),-2,min(\($0),iw))':'if(gte(iw,ih),min(\($0),ih),-2)':flags=lanczos,\(Self.even)" } ?? Self.even
        let picture = old ? ["-c:v", "h264_videotoolbox", "-pix_fmt", "yuv420p", "-q:v", "50"]
            : isHDR ? ["-c:v", "hevc_videotoolbox", "-profile:v", "main10", "-pix_fmt", "p010le", "-q:v", "48", "-tag:v", "hvc1"]
            : ["-c:v", "hevc_videotoolbox", "-pix_fmt", "yuv420p", "-q:v", "48", "-tag:v", "hvc1"]
        return ["-map", "0:V:0", "-map", "0:a:0?", "-map_metadata", "0", "-vf", scale] + picture + ["-c:a", "aac_at", "-b:a", "128k", "-movflags", "+faststart"]
    }
}

struct CompressVideo: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let size = work.settings["size"]?.text ?? "same", compatible = work.settings["compatible"]?.flag ?? false
        return try await work.each { input, progress in
            let media = try await Media.read(input), out = work.scratch("mp4")
            try await FFmpeg.run(["-i", FFmpeg.file(input)] + media.smaller(size, compatible: compatible) + [FFmpeg.file(out)], length: media.duration, progress: progress)
            try mustBeSmaller(out, than: input)
            return out
        }.map { Made($0.file, name: "\($0.name) smaller", from: $0.original) }
    }
}

struct VideoToGIF: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let width = work.settings["width"]?.text.flatMap(Int.init) ?? 720, fps = work.settings["fps"]?.text.flatMap(Int.init) ?? 15
        return try await work.each { input, progress in
            let media = try await Media.read(input), out = work.scratch("gif")
            guard media.video != nil else { throw Problem("This file has no picture to turn into a GIF.") }
            try await FFmpeg.run(["-i", FFmpeg.file(input)] + media.gif(width: width, fps: fps) + [FFmpeg.file(out)], length: media.duration, progress: progress)
            return out
        }
    }
}

/// Sound from a video or from another sound file.
struct SaveAudio: Engine {
    func run(_ work: Work) async throws -> [Made] {
        guard let format = work.format else { throw Problem("Choose a format first.") }
        return try await work.each { input, progress in
            let media = try await Media.read(input), out = work.scratch(format.fileExtension)
            try await FFmpeg.run(["-i", FFmpeg.file(input)] + media.sound(for: format) + [FFmpeg.file(out)], length: media.duration, progress: progress)
            return out
        }
    }
}

enum FFmpeg {
    /// Marks a path as a plain file, so a name like "concat:a" or "-i" can't mean something else.
    static func file(_ url: URL) -> String { "file:" + url.path }

    static func run(_ arguments: [String], length: Double = 0, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        do {
            try await Helper.run(Helper.url("ffmpeg"), ["-nostdin", "-v", "error", "-y", "-progress", "pipe:1"] + arguments) { line in
                guard length > 0, line.hasPrefix("out_time_us="), let time = Double(line.dropFirst(12)) else { return }
                progress(min(1, max(0, time / 1_000_000 / length)))
            }
        } catch let failure as HelperFailed {
            let reason = failure.message.split(separator: "\n").last.map(String.init) ?? "no reason given"
            throw Problem(reason.contains("No space left") ? "There isn't enough space on the disk." : "This file couldn't be converted (\(reason)).")
        }
    }
}

final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ line: String) { lock.withLock { lines.append(line) } }
    var all: String { lock.withLock { lines.joined(separator: "\n") } }
}
