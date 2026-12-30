import Foundation
import MLX
import MLXFast

/// SeedVR2 3B: a video restoration transformer used on a single frame, in one step.
/// Ported from mflux (MIT).
struct SeedVR2: Upscaler {
    static let head = 128, heads = 20
    static var tile = 512
    private let w: Weights, vae: VAE, text: MLXArray, layers: Int
    /// Shift, scale and gate for attention, then for the feed-forward part. Always the same step, so worked out once.
    private let moment: [MLXArray]

    init(transformer: [URL], vae: [URL], prompt: [URL]) throws {
        let w = try Weights(transformer, as: .bfloat16)
        self.w = w; self.vae = VAE(try Weights(vae, as: .bfloat16), scaling: 0.9152)
        guard w.has("vid_in.proj.weight"), w.has("txt_in.weight"), let prompt = try Weights(prompt).all["embedding"] else { throw Trouble("This isn’t a SeedVR2 model.") }
        layers = w.all.keys.filter { $0.hasSuffix(".attn.proj_qkv_vid.weight") }.count
        text = w.linear("txt_in", prompt.asType(.bfloat16))
        let f = exp(MLXArray(0..<128).asType(.float32) * (-log(Float(10000)) / 128)) * 1000
        let time = w.linear("emb_in.proj_in", concatenated([sin(f), cos(f)]).reshaped(1, -1).asType(.bfloat16))
        let e = w.linear("emb_in.proj_out", silu(w.linear("emb_in.proj_hid", silu(time)))).reshaped(-1, 2, 3)
        moment = [e[0..., 0, 0], e[0..., 0, 1], e[0..., 0, 2], e[0..., 1, 0], e[0..., 1, 1], e[0..., 1, 2]]
        eval(moment + [text])
    }

    /// The windows of one kind of layer: which patches go in each, grouped by window size.
    private struct Windows {
        struct Group { let places: MLXArray, cos: MLXArray, sin: MLXArray, count: Int }
        let groups: [Group], back: MLXArray, total: Int

        init(_ h: Int, _ w: Int, shift: Bool, words: Int) {
            let scale = (3600 / Double(h * w)).squareRoot()
            func cuts(_ n: Int) -> [Range<Int>] {
                let size = Int(((Double(n) * scale).rounded(.toNearestOrEven) / 3).rounded(.up)), s = shift && size < n ? 0.5 : 0
                let count = s > 0 ? Int(((Double(n) - s) / Double(size)).rounded(.up)) + 1 : shift ? 1 : Int((Double(n) / Double(size)).rounded(.up))
                return (0..<count).compactMap { i in
                    let a = max(Int((Double(i) - s) * Double(size)), 0), b = min(Int((Double(i) - s + 1) * Double(size)), n)
                    return b > a ? a..<b : nil
                }
            }
            var sets: [[Int]: [(Range<Int>, Range<Int>)]] = [:], order: [[Int]] = [], all: [Int32] = []
            for c in cuts(w) { for r in cuts(h) { let k = [r.count, c.count]; if sets[k] == nil { order.append(k) }; sets[k, default: []].append((r, c)) } }
            func angles(_ t: [Int], _ y: [Int], _ x: [Int]) -> [Float] {
                let f = (0..<21).map { pow(Float(10000), -Float($0 * 2) / 42) }
                return t.indices.flatMap { i in [t[i], y[i], x[i]].flatMap { p in f.map { Float(p) * $0 } } + [0] }
            }
            groups = order.map { k in
                let some = sets[k]!, places = some.flatMap { r, c in r.flatMap { y in c.map { Int32(y * w + $0) } } }
                all += places
                let n = k[0] * k[1], said = Array(0..<words)
                let turn = MLXArray(angles((0..<n).map { _ in words } + said, (0..<n).map { $0 / k[1] } + said, (0..<n).map { $0 % k[1] } + said)).reshaped(1, n + words, 1, 64)
                return Group(places: MLXArray(places).reshaped(some.count, n), cos: MLX.cos(turn), sin: MLX.sin(turn), count: some.count)
            }
            var back = [Int32](repeating: 0, count: all.count)
            for (i, place) in all.enumerated() { back[Int(place)] = Int32(i) }
            self.back = MLXArray(back); total = sets.values.reduce(0) { $0 + $1.count }
        }
    }

    /// Noise and picture in, clean latents' difference from the noise out.
    func predict(_ latents: MLXArray, each: () -> Void = {}) -> MLXArray {
        let (_, lh, lw, c) = latents.shape4, h = lh / 2, wide = lw / 2, n = h * wide, words = text.dim(0)
        var x = w.linear("vid_in.proj", latents.reshaped(h, 2, wide, 2, c).transposed(0, 2, 1, 3, 4).reshaped(n, 4 * c).asType(.bfloat16)), t = text
        let windows = [Windows(h, wide, shift: false, words: words), Windows(h, wide, shift: true, words: words)]
        for i in 0..<layers {
            let b = "blocks.\(i)", last = i == layers - 1
            func params(_ who: String) -> [MLXArray] {
                let p = w.has("\(b).ada.params_all.attn_shift") ? "all" : who
                return ["attn_shift", "attn_scale", "attn_gate", "mlp_shift", "mlp_scale", "mlp_gate"].enumerated().map { moment[$0] + w["\(b).ada.params_\(p).\($1)"] }
            }
            func feed(_ who: String, _ x: MLXArray) -> MLXArray {
                let m = w.has("\(b).mlp.all.proj_in.weight") ? "\(b).mlp.all" : "\(b).mlp.\(who)"
                return w.linear("\(m).proj_out", silu(w.linear("\(m).proj_in_gate", x)) * w.linear("\(m).proj_in", x))
            }
            func norm(_ x: MLXArray) -> MLXArray { MLXFast.rmsNorm(x, eps: 1e-5) }
            let v = params("vid"), s = last ? nil : params("txt")
            let (dx, dt) = attend("\(b).attn", norm(x) * v[1] + v[0], s.map { norm(t) * $0[1] + $0[0] } ?? norm(t), windows[i % 2])
            x = x + dx * v[2]
            if let s { t = t + dt * s[2] }
            x = x + feed("vid", norm(x) * v[4] + v[3]) * v[5]
            if let s { t = t + feed("txt", norm(t) * s[4] + s[3]) * s[5] }
            eval(x, t); each()
        }
        x = MLXFast.rmsNorm(x, weight: w["vid_out_norm.weight"], eps: 1e-5) * (moment[1] + w["out_scale"]) + (moment[0] + w["out_shift"])
        return w.linear("vid_out.proj", x).reshaped(h, wide, 2, 2, 16).transposed(0, 2, 1, 3, 4).reshaped(1, lh, lw, 16).asType(.float32)
    }

    private func attend(_ n: String, _ vid: MLXArray, _ txt: MLXArray, _ windows: Windows) -> (MLXArray, MLXArray) {
        let words = txt.dim(0)
        func parts(_ x: MLXArray, _ who: String) -> [MLXArray] {
            let qkv = w.linear("\(n).proj_qkv_\(who)", x).reshaped(-1, 3, Self.heads, Self.head)
            return [MLXFast.rmsNorm(qkv[0..., 0], weight: w["\(n).norm_q_\(who).weight"], eps: 1e-5), MLXFast.rmsNorm(qkv[0..., 1], weight: w["\(n).norm_k_\(who).weight"], eps: 1e-5), qkv[0..., 2]]
        }
        let v = parts(vid, "vid"), t = parts(txt, "txt")
        var seen: [MLXArray] = [], said = MLXArray.zeros([words, Self.heads * Self.head])
        for g in windows.groups {
            // A few windows at a time, so memory stays flat.
            for from in stride(from: 0, to: g.count, by: 27) {
                let some = from..<min(from + 27, g.count), places = g.places[some], count = places.dim(1)
                func joined(_ i: Int) -> MLXArray { concatenated([take(v[i], places, axis: 0), broadcast(t[i], to: [some.count, words, Self.heads, Self.head])], axis: 1) }
                func turned(_ x: MLXArray) -> MLXArray {
                    let p = x.asType(.float32).reshaped(some.count, count + words, Self.heads, 64, 2), a = p[.ellipsis, 0], b = p[.ellipsis, 1]
                    return stacked([a * g.cos - b * g.sin, b * g.cos + a * g.sin], axis: -1).reshaped(x.shape).asType(x.dtype)
                }
                let y = MLXFast.scaledDotProductAttention(queries: turned(joined(0)).transposed(0, 2, 1, 3), keys: turned(joined(1)).transposed(0, 2, 1, 3), values: joined(2).transposed(0, 2, 1, 3), scale: pow(Float(Self.head), -0.5), mask: .none)
                    .transposed(0, 2, 1, 3).reshaped(some.count, count + words, -1)
                seen.append(y[0..., 0..<count].reshaped(some.count * count, -1))
                said = said + y[0..., count...].asType(.float32).sum(axis: 0)
            }
        }
        return (w.linear("\(n).proj_out_vid", take(concatenated(seen, axis: 0), windows.back, axis: 0)), w.linear("\(n).proj_out_txt", (said / Float(windows.total)).asType(txt.dtype)))
    }

    func upscale(_ picture: MLXArray, width: Int, height: Int, progress: (Double) -> Void) -> MLXArray {
        let ref = Pixels.resize(picture, width: width, height: height, a: -0.5)
        let whole = padded(ref, widths: [0, [0, (16 - height % 16) % 16], [0, (16 - width % 16) % 16], 0], mode: .edge)
        // Encoding, the transformer and decoding take about 10, 70 and 20 percent of the time.
        var done = 0.0; func step(_ by: Double) { done += by; progress(done) }
        let seen = Pixels.tiled(whole, side: Self.tile, overlap: 64, step: 16, den: 8, channels: 16, each: { step($0 * 0.1) }) { vae.encode($0 * 2 - 1) }
        let noise = MLXRandom.normal([1, 16, 1, seen.dim(1), seen.dim(2)], key: MLXRandom.key(0)).squeezed(axis: 2).transposed(0, 2, 3, 1)
        let better = noise - predict(concatenated([noise, seen, MLXArray.ones([1, seen.dim(1), seen.dim(2), 1])], axis: -1)) { step(0.7 / Double(layers)) }
        eval(better); Memory.clearCache()
        let made = Pixels.tiled(better, side: Self.tile / 8, overlap: 8, step: 2, num: 8, channels: 3, each: { step($0 * 0.2) }) { vae.decode($0) * 0.5 + 0.5 }
        return Lab.match(Pixels.matchColour(made[0..., 0..<height, 0..<width], to: ref), to: ref)
    }
}

/// SeedVR2's own colour step: the spread of colours, and a fifth of the lightness, follow the original.
enum Lab {
    private static let forward = MLXArray([0.4124564, 0.3575761, 0.1804375, 0.2126729, 0.7151522, 0.0721750, 0.0193339, 0.1191920, 0.9503041] as [Float]).reshaped(3, 3)
    private static let inverse = MLXArray([3.2404542, -1.5371385, -0.4985314, -0.9692660, 1.8760108, 0.0415560, 0.0556434, -0.2040259, 1.0572252] as [Float]).reshaped(3, 3)
    private static let white = MLXArray([0.95047, 1, 1.08883] as [Float]), kappa = Float(24389.0 / 27.0)

    /// Lightness, green to red, blue to yellow, as three flat lists.
    static func split(_ rgb: MLXArray) -> [MLXArray] {
        let linear = which(rgb .> 0.04045, pow((rgb + 0.055) / 1.055, 2.4), rgb / 12.92)
        let xyz = matmul(linear.reshaped(-1, 3), forward.T) / white
        let f = which(xyz .> Float(216.0 / 24389.0), pow(maximum(xyz, 0), Float(1.0 / 3)), (kappa * xyz + 16) / 116)
        return [116 * f[0..., 1] - 16, 500 * (f[0..., 0] - f[0..., 1]), 200 * (f[0..., 1] - f[0..., 2])]
    }
    static func join(_ lab: [MLXArray], _ shape: [Int]) -> MLXArray {
        let y = (lab[0] + 16) / 116, f = stacked([lab[1] / 500 + y, y, y - lab[2] / 200], axis: -1)
        let xyz = which(f .> Float(6.0 / 29), f * f * f, (116 * f - 16) / kappa) * white, rgb = matmul(xyz, inverse.T)
        return clip(which(rgb .> 0.0031308, 1.055 * pow(maximum(rgb, 1e-6), Float(1 / 2.4)) - 0.055, 12.92 * rgb), min: 0, max: 1).reshaped(shape)
    }
    private static func follow(_ x: MLXArray, _ reference: MLXArray) -> MLXArray {
        let y = take(sorted(reference), argSort(argSort(x))); eval(y); return y
    }
    static func match(_ x: MLXArray, to reference: MLXArray) -> MLXArray {
        let a = split(x), b = split(reference.asType(.float32)); eval(a + b)
        return join([0.8 * a[0] + 0.2 * follow(a[0], b[0]), follow(a[1], b[1]), follow(a[2], b[2])], x.shape)
    }
}
