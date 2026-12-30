import Foundation
import Registry

/// How a film is made to fit: its picture size, frames a second, and how the bytes are shared between picture and sound.
struct FilmPlan: Sendable {
    struct Level: Equatable, Sendable {
        /// The shorter side in pixels. Nil leaves the picture as it is.
        var short: Int?
        /// Keeps one frame in this many.
        var every = 1
    }
    let media: Media, limit: Int64, old: Bool
    let levels: [Level]
    /// Bits a second for the sound.
    let sound: Double
    var at = 0
    /// Whether any of the levels could hold up at this size.
    private(set) var fits = false
    /// A size this film should manage at its smallest.
    var least: Int64 { Int64((wants(levels.last!) + (media.audio == nil ? 0 : 40_000)) * media.duration / 8) + wrapping }

    /// Bits for each pixel of each frame below which a picture starts falling apart. The older format needs about half as many again.
    private var need: Double { (media.isHDR ? 0.042 : 0.035) * (old ? 1.5 : 1) }

    init(_ media: Media, aim: Aim, compatible: Bool) throws {
        guard media.video != nil else { throw Problem("This file has no picture to compress.") }
        guard media.duration > 0.05, media.width > 0 else { throw Problem("The length of “\(aim.name)” can't be read, so it can't be made to fit a size.") }
        self.media = media; limit = aim.limit
        // HDR only survives in the newer format, so it wins over playing everywhere.
        old = compatible && !media.isHDR
        let side = min(media.width, media.height), slower = max(1, Int((media.framesASecond / 30.5).rounded(.up)))
        levels = [Level()] + (slower > 1 ? [Level(every: slower)] : []) + [2160, 1440, 1080, 720, 540, 480, 360].filter { Double($0) < Double(side) * 0.95 }.map { Level(short: $0, every: slower) }
        let all = Double(aim.limit) * 8 / media.duration
        sound = media.audio == nil ? 0 : all > 1_300_000 ? 128_000 : all > 600_000 ? 96_000 : all > 330_000 ? 64_000 : 40_000
        // Nobody chose a size, so the picture keeps every pixel and every frame.
        if aim.automatic { fits = true; return }
        let fit = levels.indices.first { budget >= wants(levels[$0]) }
        fits = fit != nil || budget >= wants(levels.last!) * 0.6
        at = fit ?? levels.count - 1
    }

    /// What the container itself takes up: a little for each frame and each piece of sound.
    private var wrapping: Int64 { Int64(media.duration * (media.framesASecond * 14 + (media.audio == nil ? 0 : 500))) + 2_000 }
    /// Everything in the file that isn't picture.
    var rest: Int64 { Int64(sound * media.duration / 8) + wrapping }
    /// A rate at which the picture still looks right as it is now.
    var good: Double { wants(levels[at]) }
    /// Bits a second left for the picture.
    var budget: Double { max(0, Double(limit) * 0.98 - Double(rest)) * 8 / media.duration }
    private func wants(_ level: Level) -> Double { let size = shown(level); return Double(size.0 * size.1) * media.framesASecond / Double(level.every) * need }
    private func shown(_ level: Level) -> (Int, Int) {
        guard let short = level.short else { return (media.width, media.height) }
        let k = Double(short) / Double(min(media.width, media.height))
        return (Int((Double(media.width) * k / 2).rounded()) * 2, Int((Double(media.height) * k / 2).rounded()) * 2)
    }
    var note: String? {
        let level = levels[at], size = shown(level)
        guard level != Level() else { return nil }
        let frames = level.every > 1 ? "\(Int((media.framesASecond / Double(level.every)).rounded())) frames a second" : nil
        return "Now " + [level.short == nil ? nil : "\(size.0) × \(size.1)", frames].compactMap { $0 }.joined(separator: " at ") + " to fit."
    }

    func picture(_ rate: Double) -> [String] {
        let level = levels[at], codec = old ? ["-c:v", "h264_videotoolbox", "-pix_fmt", "yuv420p"] : ["-c:v", "hevc_videotoolbox"] + (media.isHDR ? ["-profile:v", "main10", "-pix_fmt", "p010le"] : ["-pix_fmt", "yuv420p"]) + ["-tag:v", "hvc1"]
        let filters = [level.every > 1 ? "fps=source_fps/\(level.every)" : nil, level.short.map { "scale='if(gte(iw,ih),-2,\($0))':'if(gte(iw,ih),\($0),-2)':flags=lanczos" }, Media.even].compactMap { $0 }
        return ["-vf", filters.joined(separator: ",")] + codec + ["-b:v", "\(Int(rate))"]
    }
    var soundArguments: [String] {
        guard media.audio != nil else { return ["-an"] }
        return ["-c:a", "aac_at", "-b:a", "\(Int(sound))"] + (sound < 64_000 ? ["-ac", "1", "-ar", "32000"] : media.channels > 2 ? ["-ac", "2"] : [])
    }
}

struct CompressVideo: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let compatible = work.settings["compatible"]?.flag ?? false
        return try await work.toSize { input, aim, progress in
            let media = try await Media.read(input)
            var plan = try FilmPlan(media, aim: aim, compatible: compatible), rate = plan.budget
            @Sendable func film(_ plan: FilmPlan, _ rate: Double, _ part: @escaping @Sendable (Double) -> Void) async throws -> URL {
                let out = work.scratch("mp4")
                try await FFmpeg.run(["-i", FFmpeg.file(input), "-map", "0:V:0", "-map", "0:a:0?", "-map_metadata", "0"] + plan.picture(rate) + plan.soundArguments + ["-movflags", "+faststart", FFmpeg.file(out)], length: media.duration, progress: part)
                return out
            }
            if aim.automatic { return Smaller(file: try await film(plan, max(rate, plan.good), progress)) }
            // Too small for any version of this film. Trying the smallest one makes the size it offers instead an honest one.
            guard plan.fits else { throw aim.tooFar(max(plan.least, plan.rest + Int64(try await sample(input, plan, plan.good * 0.6, work) * media.duration / 8))) }
            // Some films can't be squeezed as far as asked at their full size. Three short pieces show that far sooner than the whole film.
            if media.duration > 24 { while plan.at < plan.levels.count - 1, try await sample(input, plan, plan.budget, work) > plan.budget * 1.25 { plan.at += 1 } }
            let start = media.duration > 24 ? 0.05 : 0
            progress(start)
            var best: (file: URL, note: String?)?, under = 0.0, over = Double.infinity, before: Int64 = 0
            // Apple's encoder treats a rate as a wish, so the result is weighed and the rate corrected until it lands just under.
            for turn in 0..<8 {
                let from = 1 - (1 - start) * pow(0.4, Double(turn)), to = 1 - (1 - start) * pow(0.4, Double(turn + 1))
                let out = try await film(plan, rate) { progress(from + (to - from) * $0) }
                let size = out.weight, picture = Double(max(1, size - plan.rest)), right = (Double(aim.limit) * 0.975 - Double(plan.rest)) / picture
                if size <= aim.limit {
                    if size > best?.file.weight ?? 0 { if let old = best?.file { try? FileManager.default.removeItem(at: old) }; best = (out, plan.note) }
                    under = max(under, rate)
                    // Close enough, or a film so plain that more bytes wouldn't show.
                    let near = Double(size) > Double(aim.limit) * (media.duration > 300 ? 0.86 : 0.93), full = before > 0 && before <= aim.limit && Double(size) < Double(before) * 1.02
                    if near || full || turn >= 3 { break }
                    rate = over.isFinite ? (under + over) / 2 : rate * min(2, right)
                } else {
                    try? FileManager.default.removeItem(at: out)
                    if best != nil, turn >= 3 { break }
                    // Asked for less and got nearly the same: this is as far as this picture size goes.
                    let stuck = picture * 8 / media.duration > rate * 1.35
                    if best == nil, stuck, turn > 0 || picture * 8 / media.duration > plan.budget * 1.6 {
                        guard plan.at < plan.levels.count - 1 else { throw aim.tooFar(size) }
                        plan.at += 1; rate = plan.budget; under = 0; over = .infinity
                    } else {
                        over = min(over, rate)
                        rate = under > 0 ? (under + over) / 2 : rate * min(0.95, right)
                    }
                    if turn == 7, best == nil { throw aim.tooFar(size) }
                }
                before = size
            }
            guard let best else { throw Problem("“\(aim.name)” couldn't be compressed.") }
            return Smaller(file: best.file, note: best.note)
        }
    }

    /// The rate three short pieces really come out at. A short film is tried whole.
    private func sample(_ input: URL, _ plan: FilmPlan, _ rate: Double, _ work: Work) async throws -> Double {
        let long = plan.media.duration > 24
        var total: Int64 = 0
        for part in long ? [0.1, 0.45, 0.8] : [0] {
            let out = work.scratch("mp4"); defer { try? FileManager.default.removeItem(at: out) }
            try await FFmpeg.run((long ? ["-ss", "\(plan.media.duration * part)", "-t", "4"] : []) + ["-i", FFmpeg.file(input), "-map", "0:V:0", "-an"] + plan.picture(rate) + [FFmpeg.file(out)])
            total += out.weight
        }
        return Double(total) * 8 / (long ? 12 : plan.media.duration)
    }
}
