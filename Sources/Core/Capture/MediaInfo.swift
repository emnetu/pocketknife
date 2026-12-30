import Foundation
import ImageIO
import Registry

/// What a video, sound or picture is made of, in words people use.
public enum MediaInfo {
    public static func read(_ file: URL) async throws -> [TextResult] {
        let kind = FileKind(url: file)
        var rows = kind == .image ? try picture(file) : try await media(file)
        let values = try? file.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
        if let size = values?.fileSize { rows.insert(TextResult("Size on disk", Int64(size).formatted(.byteCount(style: .file))), at: min(1, rows.count)) }
        if let made = values?.creationDate { rows.append(TextResult("File made", made.formatted(date: .long, time: .shortened))) }
        return rows
    }

    private static func media(_ file: URL) async throws -> [TextResult] {
        let text = Lines()
        do { try await Helper.run(Helper.url("ffprobe"), ["-v", "error", "-show_streams", "-show_format", "-of", "json", FFmpeg.file(file)]) { text.add($0) } }
        catch is HelperFailed { throw Problem("“\(file.lastPathComponent)” can't be opened. It may be damaged or in a format this app doesn't read.") }
        guard let all = try JSONSerialization.jsonObject(with: Data(text.all.utf8)) as? [String: Any], let streams = all["streams"] as? [[String: Any]], !streams.isEmpty else { throw Problem("“\(file.lastPathComponent)” has no picture or sound in it.") }
        let box = all["format"] as? [String: Any] ?? [:], tags = (box["tags"] as? [String: Any] ?? [:]).reduce(into: [String: String]()) { $0[$1.key.lowercased()] = "\($1.value)" }
        func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init) }
        func rate(_ value: Any?) -> String? { number(value).flatMap { $0 > 0 ? $0 >= 1_000_000 ? String(format: "%.1f Mbps", $0 / 1_000_000) : "\(Int(($0 / 1000).rounded())) kbps" : nil } }
        var rows = [TextResult("Kind", (box["format_long_name"] as? String) ?? file.pathExtension.uppercased())]
        if let length = number(box["duration"]) { rows.append(TextResult("Length", clock(length))) }
        if let whole = rate(box["bit_rate"]) { rows.append(TextResult("Data rate", whole)) }
        var counts: [String: Int] = [:]
        for stream in streams {
            let type = stream["codec_type"] as? String ?? "", cover = (stream["disposition"] as? [String: Any])?["attached_pic"] as? Int == 1
            let title = cover ? "Cover picture" : ["video": "Picture", "audio": "Sound", "subtitle": "Subtitles"][type]
            guard let title else { continue }
            counts[title, default: 0] += 1
            var parts = [names[stream["codec_name"] as? String ?? ""] ?? (stream["codec_name"] as? String ?? "unknown").uppercased()]
            if type == "video", let w = stream["width"] as? Int, let h = stream["height"] as? Int {
                let turn = (stream["side_data_list"] as? [[String: Any]])?.compactMap { number($0["rotation"]) }.first ?? 0, onSide = abs(turn).truncatingRemainder(dividingBy: 180) == 90
                parts.append("\(onSide ? h : w) × \(onSide ? w : h)")
                let speed = (stream["avg_frame_rate"] as? String ?? "").split(separator: "/").compactMap { Double($0) }
                if !cover, speed.count == 2, speed[1] > 0, speed[0] > 0 { parts.append("\((speed[0] / speed[1]).formatted(.number.precision(.fractionLength(0...2)))) frames a second") }
                if ["smpte2084", "arib-std-b67"].contains(stream["color_transfer"] as? String ?? "") { parts.append("HDR") }
            }
            if type == "audio" {
                if let hz = number(stream["sample_rate"]) { parts.append("\((hz / 1000).formatted(.number.precision(.fractionLength(0...1)))) kHz") }
                if let n = stream["channels"] as? Int { parts.append(n == 1 ? "mono" : n == 2 ? "stereo" : "\(n) channels") }
            }
            if !cover, let data = rate(stream["bit_rate"]) { parts.append(data) }
            if let language = (stream["tags"] as? [String: Any])?["language"] as? String, language != "und" { parts.append(Locale.current.localizedString(forLanguageCode: language) ?? language) }
            rows.append(TextResult(counts[title]! == 1 ? title : "\(title) \(counts[title]!)", parts.joined(separator: ", ")))
        }
        for (key, title) in [("title", "Title"), ("artist", "Artist"), ("album", "Album"), ("date", "Date"), ("com.apple.quicktime.make", "Camera maker"), ("com.apple.quicktime.model", "Camera"), ("encoder", "Made with")] { if let value = tags[key], !value.isEmpty { rows.append(TextResult(title, String(value.prefix(300)))) } }
        if tags.keys.contains(where: { $0.contains("location") }) { rows.append(TextResult("Place", "Says where it was filmed. Remove Metadata takes that out.")) }
        return rows
    }

    private static func picture(_ file: URL) throws -> [TextResult] {
        let source = try Pictures.open(file), info = Pictures.properties(source), exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:], camera = info[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let turned = (info[kCGImagePropertyOrientation] as? Int ?? 1) > 4, w = info[kCGImagePropertyPixelWidth] as? Int ?? 0, h = info[kCGImagePropertyPixelHeight] as? Int ?? 0
        var rows = [TextResult("Kind", file.pathExtension.lowercased() == "jpg" ? "JPEG" : file.pathExtension.uppercased()), TextResult("Dimensions", "\(turned ? h : w) × \(turned ? w : h), \((Double(w * h) / 1_000_000).formatted(.number.precision(.fractionLength(0...1)))) megapixels")]
        if CGImageSourceGetCount(source) > 1 { rows.append(TextResult("Pictures inside", "\(CGImageSourceGetCount(source))")) }
        if let dpi = info[kCGImagePropertyDPIWidth] as? Double { rows.append(TextResult("Resolution", "\(Int(dpi.rounded())) dots per inch")) }
        if let color = info[kCGImagePropertyProfileName] as? String { rows.append(TextResult("Colours", color)) }
        if let clear = info[kCGImagePropertyHasAlpha] as? Bool, clear { rows.append(TextResult("See-through", "Yes")) }
        let maker = camera[kCGImagePropertyTIFFMake] as? String, model = camera[kCGImagePropertyTIFFModel] as? String
        if let model { rows.append(TextResult("Camera", maker.map { model.hasPrefix($0) ? model : "\($0) \(model)" } ?? model)) }
        var shot: [String] = []
        if let f = exif[kCGImagePropertyExifFNumber] as? Double { shot.append("ƒ/\(f.formatted())") }
        if let t = exif[kCGImagePropertyExifExposureTime] as? Double, t > 0 { shot.append(t < 1 ? "1/\(Int((1 / t).rounded())) s" : "\(t.formatted()) s") }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first { shot.append("ISO \(iso)") }
        if !shot.isEmpty { rows.append(TextResult("Exposure", shot.joined(separator: ", "))) }
        if exif[kCGImagePropertyExifDateTimeOriginal] != nil, let taken = NameRule.date(file) { rows.append(TextResult("Taken", taken.formatted(date: .long, time: .shortened))) }
        if info[kCGImagePropertyGPSDictionary] != nil { rows.append(TextResult("Place", "Says where it was taken. Remove Metadata takes that out.")) }
        return rows
    }

    static func clock(_ seconds: Double) -> String {
        if seconds < 10 { return "\(seconds.formatted(.number.precision(.fractionLength(0...1)))) seconds" }
        let s = Int(seconds.rounded()); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    private static let names = ["h264": "H.264", "hevc": "HEVC (H.265)", "av1": "AV1", "vp9": "VP9", "vp8": "VP8", "prores": "ProRes", "mpeg4": "MPEG-4", "aac": "AAC", "mp3": "MP3", "opus": "Opus", "vorbis": "Vorbis", "flac": "FLAC", "alac": "Apple Lossless", "ac3": "Dolby Digital", "eac3": "Dolby Digital Plus", "pcm_s16le": "Uncompressed, 16-bit", "pcm_s24le": "Uncompressed, 24-bit", "mjpeg": "JPEG", "png": "PNG", "mov_text": "Text", "subrip": "SRT"]
}
