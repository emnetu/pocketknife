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
    var isHDR = false, isEightBit420 = true

    static func read(_ url: URL) async throws -> Media {
        struct Reply: Decodable {
            struct Stream: Decodable { var codec_type: String?, codec_name: String?, color_transfer: String?, pix_fmt: String?; var disposition: [String: Int]? }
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
        return Media(duration: Double(reply.format?.duration ?? "") ?? 0, video: picture?.codec_name,
                     audio: reply.streams?.first { $0.codec_type == "audio" }?.codec_name,
                     isHDR: ["smpte2084", "arib-std-b67"].contains(picture?.color_transfer ?? ""),
                     isEightBit420: ["yuv420p", "yuvj420p", "nv12"].contains(picture?.pix_fmt ?? ""))
    }

    func arguments(for format: Format) throws -> [String] {
        guard video != nil || format == .mp3 else { throw Problem("This file has no picture to convert.") }
        let streams = ["-map", "0:V:0?", "-map", "0:a:0?", "-map_metadata", "0"]
        switch format {
        case .mp4, .mov:
            // Already the right codecs: change the container and leave every frame as it is.
            let keepsPicture = video == "hevc" || (video == "h264" && isEightBit420)
            let picture: [String] = if keepsPicture { ["-c:v", "copy"] + (video == "hevc" ? ["-tag:v", "hvc1"] : []) }
                else if isHDR { ["-c:v", "hevc_videotoolbox", "-profile:v", "main10", "-pix_fmt", "p010le", "-q:v", "65", "-tag:v", "hvc1"] }
                else { ["-c:v", "h264_videotoolbox", "-pix_fmt", "yuv420p", "-q:v", "65"] }
            let sound = ["aac", "mp3"].contains(audio ?? "") ? ["-c:a", "copy"] : ["-c:a", "aac", "-b:a", "192k"]
            return streams + picture + sound + ["-movflags", "+faststart"]
        case .webm:
            return streams + ["-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0", "-row-mt", "1", "-cpu-used", "4", "-pix_fmt", "yuv420p", "-c:a", "libopus", "-b:a", "128k"]
        case .gif:
            return ["-an", "-filter_complex", "[0:V:0]fps=15,scale='min(720,iw)':-2:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4", "-loop", "0"]
        case .mp3:
            guard audio != nil else { throw Problem("This video has no sound.") }
            return ["-vn", "-map", "0:a:0", "-c:a", "libmp3lame", "-q:a", "2"]
        default: throw Problem("Videos can't be converted to \(format.title).")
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
