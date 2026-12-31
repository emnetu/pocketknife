import AVFoundation
import Foundation
import Registry
import VideoToolbox

extension Download {
    /// The largest size on offer. Few screens show more, and the files get enormous.
    public static let most = 2160

    /// One size a video comes in.
    public struct Size: Equatable, Sendable {
        /// What it takes to watch it on this Mac.
        public enum Way: Int, Sendable { case elsewhere, converted, asItIs }
        /// 1080 for 1080p, whichever way up the picture is.
        public let lines: Int
        /// How big the download is, if the site says.
        public let bytes: Int64?
        public let way: Way
        /// What the site calls this version of the video.
        let id: String, hasSound: Bool
        public var name: String { Download.name(lines) }
    }

    /// What was saved.
    public struct Saved: Equatable, Sendable {
        public let url: URL
        /// Nil for sound, and for a direct link, which only ever has one size.
        public var lines: Int?
        /// The size that was asked for, if this isn't it.
        public var missed: Int?
        /// False if apps like QuickTime Player can't open it on this Mac.
        public var opens = true
        public var note: String? {
            guard let lines else { return nil }
            return [missed.map { "This video doesn’t come in \(Download.name($0)), so it’s saved in \(Download.name(lines))." } ?? "Saved in \(Download.name(lines)).", opens ? nil : "QuickTime Player can’t play it on this Mac, but some other players can."].compactMap { $0 }.joined(separator: " ")
        }
    }

    public static func name(_ lines: Int) -> String { switch lines { case 2160: "4K"; case 4320: "8K"; default: "\(lines)p" } }

    /// A link to a file rather than a page. There's nothing to choose.
    public static func isFile(_ address: URL) -> Bool { [.video, .audio].contains(FileKind(url: address)) }

    /// Asks the site which sizes this video comes in, largest first. Nothing is downloaded. Empty if they can't be told apart.
    public static func sizes(_ address: URL, helper: URL? = helper()) async throws -> [Size] {
        guard let helper, !isFile(address) else { return [] }
        let text = Lines(), space = FileManager.default.temporaryDirectory.appendingPathComponent("sizes-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: space, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: space) }
        try await Helper.run(helper, always + js(helper) + ["-J", "--", address.absoluteString], environment: surroundings, folder: space, limit: 30) { text.add($0) }
        return sizes(in: Data(text.all.utf8), hasAV1: hasAV1)
    }

    /// The largest size that isn't above `limit`, or the smallest there is.
    public static func pick(_ limit: Int, from sizes: [Size]) -> Size? { sizes.first { $0.lines <= limit } ?? sizes.last }

    /// Newer chips play AV1, which is what YouTube mostly uses above 1080p. Older ones can't.
    static let hasAV1 = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)

    /// The size people know a picture by. A wide film of 3840 by 1608 is still 4K, and a phone video of 1080 by 1920 is 1080p.
    static func lines(_ width: Int, _ height: Int) -> Int {
        let exact = max(Double(min(width, height)), Double(max(width, height)) * 9 / 16)
        let known = [144, 240, 360, 480, 720, 1080, 1440, 2160, 4320].min { abs(Double($0) - exact) < abs(Double($1) - exact) } ?? 0
        return abs(Double(known) - exact) <= exact * 0.08 ? known : Int(exact.rounded())
    }

    static func sizes(in reply: Data, hasAV1: Bool) -> [Size] {
        guard var video = try? JSONSerialization.jsonObject(with: reply) as? [String: Any] else { return [] }
        // A link to a list. Only its first video is saved.
        if let list = video["entries"] as? [Any] { video = list.lazy.compactMap { $0 as? [String: Any] }.first ?? [:] }
        let formats = (video["formats"] as? [[String: Any]] ?? []).filter { $0["has_drm"] as? Bool != true }
        func number(_ format: [String: Any], _ key: String) -> Double? { (format[key] as? NSNumber)?.doubleValue }
        func bytes(_ format: [String: Any]) -> Int64? { (number(format, "filesize") ?? number(format, "filesize_approx")).flatMap { $0 > 0 && $0 < 1e15 ? Int64($0) : nil } }
        func has(_ format: [String: Any], _ key: String) -> Bool { (format[key] as? String ?? "none") != "none" }
        let sound = formats.filter { !has($0, "vcodec") && ($0["acodec"] as? String)?.hasPrefix("mp4a") == true }.max { number($0, "abr") ?? 0 < number($1, "abr") ?? 0 }.flatMap(bytes) ?? 0

        var best: [Int: (rank: [Double], size: Size)] = [:]
        for format in formats where format["vcodec"] as? String != "none" {
            // The site chose this name, and it ends up in what yt-dlp is asked for.
            guard let id = format["format_id"] as? String, id.wholeMatch(of: #/[A-Za-z0-9_][A-Za-z0-9_.\-]*/#) != nil,
                  let width = number(format, "width"), let height = number(format, "height"), (16...20_000).contains(width), (16...20_000).contains(height) else { continue }
            let codec = (format["vcodec"] as? String ?? "").lowercased(), isAV1 = codec.hasPrefix("av01") || codec.hasPrefix("av1")
            let taste = codec.hasPrefix("avc") || codec.hasPrefix("h264") ? 3.0 : codec.hasPrefix("hev") || codec.hasPrefix("hvc") || codec.hasPrefix("h265") ? 2 : isAV1 ? 1 : 0
            let way: Size.Way = isAV1 ? (hasAV1 ? .asItIs : .elsewhere) : codec.hasPrefix("vp") ? .converted : .asItIs
            let hasSound = has(format, "acodec"), isPlain = (format["dynamic_range"] as? String ?? "SDR") == "SDR", isWhole = (format["protocol"] as? String)?.hasPrefix("http") == true
            // What plays here comes first, then smooth motion, then what plays on the most other devices.
            let rank = [Double(way.rawValue), isPlain ? 1 : 0, (number(format, "fps") ?? 0).rounded(), taste, isWhole ? 1 : 0, number(format, "tbr") ?? 0]
            let size = Size(lines: lines(Int(width), Int(height)), bytes: bytes(format).map { $0 + (hasSound ? 0 : sound) }, way: way, id: id, hasSound: hasSound)
            if let had = best[size.lines], !had.rank.lexicographicallyPrecedes(rank) { continue }
            best[size.lines] = (rank, size)
        }
        let all = best.values.map(\.size).sorted { $0.lines > $1.lines }, fit = all.filter { $0.lines <= most }, useful = fit.filter { $0.lines >= 360 }
        return useful.isEmpty ? (fit.isEmpty ? all.suffix(1) : fit) : useful
    }

    /// Whether QuickTime Player, Preview and the like can play it on this Mac.
    static func opens(_ file: URL) async -> Bool {
        let film = AVURLAsset(url: file)
        guard (try? await film.load(.isPlayable)) == true, let picture = try? await film.loadTracks(withMediaType: .video).first else { return false }
        return (try? await picture.load(.isDecodable)) == true
    }

    /// The same film in a form this Mac plays. What already is fine stays as it is, so often only the wrapping changes. Nil if it can't be done.
    static func playable(_ file: URL, _ media: Media, in space: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        let out = space.appendingPathComponent("plays.mp4")
        let keeps = media.video == "hevc" || media.video == "h264" && media.isEightBit420 || media.video == "av1" && hasAV1
        let isLarge = media.width * media.height > 1920 * 1200
        let picture = keeps ? ["-c:v", "copy"] + (media.video == "hevc" ? ["-tag:v", "hvc1"] : [])
            : ["-vf", Media.even] + (media.isHDR || isLarge ? ["-c:v", "hevc_videotoolbox"] + (media.isHDR ? ["-profile:v", "main10", "-pix_fmt", "p010le"] : ["-pix_fmt", "yuv420p"]) + ["-tag:v", "hvc1"] : ["-c:v", "h264_videotoolbox", "-pix_fmt", "yuv420p"]) + ["-q:v", "65"]
        let sound = ["aac", "mp3"].contains(media.audio ?? "") ? ["-c:a", "copy"] : ["-c:a", "aac", "-b:a", "192k"]
        do { try await FFmpeg.run(["-i", FFmpeg.file(file), "-map", "0:V:0", "-map", "0:a:0?", "-map_metadata", "0"] + picture + sound + ["-movflags", "+faststart", FFmpeg.file(out)], length: media.duration, progress: progress) } catch is Problem { return nil }
        return await opens(out) ? out : nil
    }
}
