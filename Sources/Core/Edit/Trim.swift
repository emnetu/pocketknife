import Foundation
import Registry

/// Keeps the parts someone chose, in order, and drops the rest.
struct Trim: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let wanted = try work.edits().keep, quick = work.settings["quick"]?.flag ?? false
        return try await work.each { input, progress in
            let media = try await Media.read(input), parts = Self.tidy(wanted, length: media.duration), length = parts.reduce(0) { $0 + $1.length }
            guard !parts.isEmpty else { throw Problem("Choose a part to keep first.") }
            guard length < media.duration - 0.02 else { throw Problem("Everything is still being kept. Move an end, or cut out a part.") }
            let hasPicture = media.video != nil
            guard hasPicture || media.audio != nil else { throw Problem("“\(input.lastPathComponent)” has nothing to trim.") }

            if quick, parts.count == 1, let ext = hasPicture ? Media.keeps(input) : input.pathExtension.lowercased(), !ext.isEmpty {
                // Copied exactly as it was, so a video can only start on one of its full frames.
                let out = work.scratch(ext)
                let tag = media.video == "hevc" && ext != "mkv" ? ["-tag:v", "hvc1"] : []
                try await FFmpeg.run(["-ss", "\(parts[0].start)", "-i", FFmpeg.file(input), "-t", "\(length)", "-map", "0:V:0?", "-map", "0:a:0?", "-map_metadata", "0", "-c", "copy", "-avoid_negative_ts", "make_zero"] + tag + (["mp4", "mov", "m4v", "m4a"].contains(ext) ? Media.quickStart : []) + [FFmpeg.file(out)], length: length, progress: progress)
                return out
            }

            var graph = "", joints = ""
            for (i, p) in parts.enumerated() {
                if hasPicture { graph += "[0:V:0]trim=start=\(p.start):end=\(p.end),setpts=PTS-STARTPTS[v\(i)];"; joints += "[v\(i)]" }
                if media.audio != nil { graph += "[0:a:0]atrim=start=\(p.start):end=\(p.end),asetpts=PTS-STARTPTS[a\(i)];"; joints += "[a\(i)]" }
            }
            graph += "\(joints)concat=n=\(parts.count):v=\(hasPicture ? 1 : 0):a=\(media.audio == nil ? 0 : 1)" + (hasPicture ? "[joined]" : "") + (media.audio == nil ? "" : "[sound]")
            if hasPicture {
                graph += ";[joined]\(Media.even)[picture]"
                let out = work.scratch("mp4")
                try await FFmpeg.run(["-i", FFmpeg.file(input), "-filter_complex", graph, "-map", "[picture]"] + (media.audio == nil ? [] : ["-map", "[sound]"] + Media.sound) + ["-map_metadata", "0"] + media.picture + Media.quickStart + [FFmpeg.file(out)], length: length, progress: progress)
                return out
            }
            let format = Format.audio(input), out = work.scratch(format.fileExtension)
            var plain = media; plain.audio = "changed"; plain.hasCover = false
            let how = try plain.sound(for: format).filter { $0 != "-vn" }
            // The first two words choose the original's sound, and this uses the joined one.
            try await FFmpeg.run(["-i", FFmpeg.file(input), "-filter_complex", graph, "-map", "[sound]"] + how.dropFirst(2) + [FFmpeg.file(out)], length: length, progress: progress)
            return out
        }.map { $0.named("trimmed") }
    }

    /// In order, inside the file, with overlaps joined.
    static func tidy(_ spans: [Edits.Span], length: Double) -> [Edits.Span] {
        var result: [Edits.Span] = []
        for span in spans.map({ Edits.Span(max(0, $0.start), min(length, $0.end)) }).filter({ $0.length > 0.02 }).sorted(by: { $0.start < $1.start }) {
            if let last = result.last, span.start <= last.end { result[result.count - 1].end = max(last.end, span.end) } else { result.append(span) }
        }
        return result
    }
}
