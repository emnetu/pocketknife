import Foundation
import Registry

/// How a recording is made to fit. MP3 stays MP3. Everything else becomes M4A, because formats such as WAV and FLAC can't be made smaller without becoming something else.
struct SoundPlan: Sendable {
    let media: Media, isMP3: Bool, cover: Bool, note: String?
    let rate: Double, most: Double
    private var one: Bool { media.channels == 1 }

    init(_ media: Media, aim: Aim, ext: String) throws {
        guard media.audio != nil else { throw Problem("This file has no sound.") }
        guard media.duration > 0.05 else { throw Problem("The length of “\(aim.name)” can't be read, so it can't be made to fit a size.") }
        self.media = media; isMP3 = media.audio == "mp3"
        // A large cover can weigh more than a short song, so it's made smaller, and left out of the very smallest files.
        cover = media.hasCover && aim.limit > 400_000
        let mono = media.channels == 1, least = isMP3 ? 32_000.0 : 24_000
        most = isMP3 ? (mono ? 160_000 : 320_000) : (mono ? 128_000 : 256_000)
        let share = (Double(aim.limit) * 0.985 - (cover ? 60_000 : 6_000)) * 8 / media.duration
        // With no size chosen it stops where most people can't hear a difference.
        rate = min(most, aim.automatic ? max(share, isMP3 ? (mono ? 80_000 : 144_000) : (mono ? 64_000 : 112_000)) : share)
        guard rate >= least else { throw aim.tooFar(Int64(least * 1.06 * media.duration / 8) + (cover ? 70_000 : 10_000)) }
        note = Self.words([!mono && rate < (isMP3 ? 80_000 : 64_000) ? "mono" : nil, isMP3 || ["m4a", "aac", "mp4", "m4b"].contains(ext) ? nil : "M4A"], ext)
    }
    private static func words(_ changes: [String?], _ ext: String) -> String? {
        switch (changes[0] != nil, changes[1] != nil) {
        case (true, true): "Now a mono M4A to fit."
        case (true, false): "Now mono to fit."
        case (false, true): "Saved as M4A, because \(ext.uppercased()) can’t go this small."
        default: nil
        }
    }
    var ending: String { isMP3 ? "mp3" : "m4a" }
    func arguments(_ rate: Double) -> [String] {
        let picture = cover ? ["-map", "0:v:0", "-c:v", "mjpeg", "-q:v", "4", "-vf", "scale='min(600,iw)':-2", "-disposition:v:0", "attached_pic"] : ["-vn"]
        // Few bits go further on one voice than on two thin ones. This follows the plan, so correcting the rate never flips it.
        let voice = self.rate < (isMP3 ? 80_000 : 64_000) ? ["-ac", "1"] : media.channels > 2 ? ["-ac", "2"] : []
        let detail = self.rate < 40_000 ? ["-ar", "24000"] : self.rate < 64_000 ? ["-ar", "32000"] : media.soundRate > 48_000 ? ["-ar", "48000"] : []
        return ["-map", "0:a:0"] + picture + ["-map_metadata", "0"] + voice + detail + (isMP3 ? ["-c:a", "libmp3lame", "-abr", "1", "-b:a", "\(Int(rate))", "-id3v2_version", "3"] : ["-c:a", "aac_at", "-b:a", "\(Int(rate))", "-movflags", "+faststart", "-f", "ipod"])
    }
}

struct CompressAudio: Engine {
    func run(_ work: Work) async throws -> [Made] {
        try await work.toSize { input, aim, progress in
            let media = try await Media.read(input), plan = try SoundPlan(media, aim: aim, ext: input.pathExtension.lowercased())
            var best: URL?, rate = plan.rate, under = 0.0, over = Double.infinity, least: Int64 = 0
            for turn in 0..<6 {
                let out = work.scratch(plan.ending), from = 1 - pow(0.4, Double(turn)), to = 1 - pow(0.4, Double(turn + 1)), asked = rate
                try await FFmpeg.run(["-i", FFmpeg.file(input)] + plan.arguments(asked) + [FFmpeg.file(out)], length: media.duration) { progress(from + (to - from) * $0) }
                if aim.automatic { return Smaller(file: out, note: plan.note) }
                let size = out.weight, right = Double(aim.limit) * 0.985 / Double(max(1, size))
                if size <= aim.limit {
                    if size > best?.weight ?? 0 { best = out }
                    under = max(under, asked)
                    if Double(size) > Double(aim.limit) * 0.95 || asked >= plan.most { break }
                    rate = min(plan.most, over.isFinite ? (under + over) / 2 : asked * right)
                } else {
                    least = size; over = min(over, asked)
                    rate = under > 0 ? (under + over) / 2 : asked * min(0.97, right)
                }
                // The encoder only knows certain rates, so a change this small would give the same file again.
                if best != nil, abs(rate - asked) < 1_500 { break }
            }
            guard let best else { throw aim.tooFar(least) }
            return Smaller(file: best, note: plan.note)
        }
    }
}
