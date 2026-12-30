import Foundation
import MLX
import MLXFast

/// Kandinsky ImageSR 2.0 Flash: one step of a transformer that looks at the whole picture, each patch seeing 31 x 31 around it.
/// Ported from mflux (MIT).
struct Kandinsky: Upscaler {
    /// How strongly to repaint: the published middle setting for 1x, 2x and 4x.
    static let strength: [(upTo: Double, value: Float)] = [(1.3, 0.05), (2.5, 0.15), (.infinity, 0.244)]
    static let strengths: [Float] = [0.005, 0.01, 0.015, 0.02, 0.025, 0.035, 0.05, 0.07, 0.086, 0.1, 0.118, 0.134, 0.15, 0.17, 0.18, 0.1885, 0.207, 0.21, 0.2255, 0.244, 0.27, 0.278, 0.3, 0.312, 0.346, 0.38]
    static let head = 128, bridge = 35
    private let w: Weights, vae: VAE, blocks: Int

    init(transformer: [URL], vae: [URL]) throws {
        w = try Weights(transformer); self.vae = VAE(try Weights(vae), scaling: 0.3611)
        blocks = w.all.keys.filter { $0.hasSuffix(".self_attention.qkv.weight") }.count
        guard blocks > Self.bridge, w.has("bridge.weight"), w["time_embed_table"].dim(0) == Self.strengths.count else { throw Trouble("This isn’t a Kandinsky ImageSR 2.0 Flash model.") }
    }

    /// Latents in, the change to make out. `each` is told after every block.
    func predict(_ latents: MLXArray, strength: Float, each: () -> Void = {}) -> MLXArray {
        let (_, lh, lw, c) = latents.shape4, h = lh / 2, wide = lw / 2, n = h * wide, t = Self.strengths.firstIndex(of: strength)!
        let patches = latents.reshaped(1, h, 2, wide, 2, c).transposed(0, 1, 3, 2, 4, 5).reshaped(1, n, 4 * c)
        var x = w.linear("visual_embeddings.in_layer", patches.asType(.bfloat16)).asType(.float32)

        func turns(_ count: Int, _ dim: Int) -> MLXArray {
            let f = exp(MLXArray(0..<dim).asType(.float32) * (-log(Float(10000)) / Float(dim)))
            return MLXArray(0..<count).asType(.float32).reshaped(-1, 1) * f
        }
        let angles = concatenated([MLXArray.zeros([h, wide, 16]), broadcast(turns(h, 24).reshaped(h, 1, 24), to: [h, wide, 24]), broadcast(turns(wide, 24).reshaped(1, wide, 24), to: [h, wide, 24])], axis: -1).reshaped(1, n, 1, 64)
        let turn = (cos(angles), sin(angles)), near = Neighbourhood(h, wide)
        eval(turn.0, turn.1)

        for i in 0..<blocks {
            if i == Self.bridge { x = x + w.linear("bridge", x.asType(.bfloat16)).asType(.float32) + w["bridge_bias"] }
            let b = "visual_transformer_blocks.\(i)", m = w["\(b).visual_modulation_table"][t].asType(.float32).reshaped(6, 1, 1, -1)
            var y = (MLXFast.layerNorm(x, eps: 1e-5) * (m[1] + 1) + m[0]).asType(.bfloat16)
            x = x + m[2] * attend("\(b).self_attention", y, turn, near).asType(.float32) + w["\(b).xattn_bias_table"][t]
            y = (MLXFast.layerNorm(x, eps: 1e-5) * (m[4] + 1) + m[3]).asType(.bfloat16)
            x = x + m[5] * w.linear("\(b).feed_forward.out_layer", gelu(w.linear("\(b).feed_forward.in_layer", y))).asType(.float32)
            eval(x); each()
        }
        let s = w.linear("out_layer.modulation.out_layer", silu(w["time_embed_table"][t].asType(.float32))).reshaped(2, 1, 1, -1)
        let y = w.linear("out_layer.out_layer", (MLXFast.layerNorm(x, eps: 1e-5) * (s[1] + 1) + s[0]).asType(.bfloat16))
        return y.reshaped(1, h, wide, c, 2, 2).transposed(0, 1, 4, 2, 5, 3).reshaped(1, lh, lw, c).asType(.float32)
    }
    private func gelu(_ x: MLXArray) -> MLXArray { x * (1 + erf(x * Float(0.5).squareRoot())) * 0.5 }

    private func attend(_ n: String, _ x: MLXArray, _ turn: (MLXArray, MLXArray), _ near: Neighbourhood) -> MLXArray {
        let count = x.dim(1), qkv = w.linear("\(n).qkv", x).split(parts: 3, axis: -1).map { $0.reshaped(1, count, -1, Self.head) }
        func ready(_ a: MLXArray, _ norm: String) -> MLXArray {
            let a = MLXFast.rmsNorm(a.asType(.float32), weight: w["\(n).\(norm).weight"].asType(.float32), eps: .ulpOfOne)
            let pairs = a.reshaped(1, count, -1, Self.head / 2, 2), even = pairs[.ellipsis, 0], odd = pairs[.ellipsis, 1]
            return stacked([even * turn.0 - odd * turn.1, even * turn.1 + odd * turn.0], axis: -1).reshaped(1, count, -1, Self.head).asType(.bfloat16)
        }
        return w.linear("\(n).out_layer", near.attend(ready(qkv[0], "query_norm"), ready(qkv[1], "key_norm"), qkv[2]))
    }

    func upscale(_ picture: MLXArray, width: Int, height: Int, progress: (Double) -> Void) -> MLXArray {
        let factor = Double(max(width, height)) / Double(max(picture.dim(1), picture.dim(2))), strength = Self.strength.first { factor <= $0.upTo }!.value
        let ref = Pixels.resize(picture, width: width, height: height, a: -0.75)
        let down = max(496 - height, (16 - height % 16) % 16), right = max(496 - width, (16 - width % 16) % 16)
        let whole = padded(ref, widths: [0, [0, down], [0, right], 0], mode: .edge)
        // Encoding, the transformer and decoding take about 13, 63 and 24 percent of the time.
        var done = 0.0; func step(_ by: Double) { done += by; progress(done) }
        let latents = Pixels.tiled(whole, side: Self.tile, overlap: 64, step: 16, den: 8, channels: 16, each: { step($0 * 0.13) }) { vae.encode($0 * 2 - 1) }
        let better = latents - strength * predict(latents, strength: strength) { step(0.63 / Double(blocks)) }
        eval(better); Memory.clearCache()
        let made = Pixels.tiled(better, side: Self.tile / 8, overlap: 8, step: 2, num: 8, channels: 3, each: { step($0 * 0.24) }) { clip(vae.decode($0) * 0.5 + 0.5, min: 0, max: 1) }
        return Pixels.matchColour(made[0..., 0..<height, 0..<width], to: ref)
    }
    static var tile = 768
}

/// Attention where each patch sees the 31 x 31 patches around it, worked out 16 x 16 patches at a time.
struct Neighbourhood {
    private struct Group { let queries: MLXArray, keys: MLXArray, mask: MLXArray, size: (Int, Int) }
    private let groups: [Group], back: MLXArray

    init(_ h: Int, _ w: Int) {
        var window = min(31, h, w); window -= 1 - window % 2
        struct Span { let start: Int, count: Int, first: Int, seen: Int, mask: [Bool] }
        func spans(_ size: Int) -> [Span] {
            stride(from: 0, to: size, by: 16).map { start in
                let end = min(start + 16, size), left = max(0, min(start - window / 2, size - window)), right = max(window, min(end + window / 2, size))
                let mask = (start..<end).flatMap { q in let a = min(max(q - window / 2, 0), size - window); return (left..<right).map { $0 >= a && $0 < a + window } }
                return Span(start: start, count: end - start, first: left, seen: right - left, mask: mask)
            }
        }
        // Tiles with the same shape and the same mask run together.
        var sets: [[Int]: [(Span, Span)]] = [:], order: [[Int]] = []
        for (i, r) in spans(h).enumerated() {
            for (j, c) in spans(w).enumerated() {
                let key = [r.count, r.seen, c.count, c.seen, r.mask.hashValue, c.mask.hashValue]
                if sets[key] == nil { order.append(key) }
                sets[key, default: []].append((r, c)); _ = (i, j)
            }
        }
        var groups: [Group] = [], all: [Int32] = []
        for key in order {
            // At most eight tiles at once, so memory stays flat.
            let tiles = sets[key]!
            for from in stride(from: 0, to: tiles.count, by: 8) {
                let some = tiles[from..<min(from + 8, tiles.count)], (r, c) = some.first!
                func places(_ rows: (Span) -> Range<Int>) -> [Int32] { some.flatMap { t in rows(t.0).flatMap { y in rows(t.1).map { x in Int32(y * w + x) } } } }
                let q = places { $0.start..<($0.start + $0.count) }, k = places { $0.first..<($0.first + $0.seen) }
                all += q
                let mask = logicalAnd(MLXArray(r.mask).reshaped(r.count, 1, r.seen, 1), MLXArray(c.mask).reshaped(1, c.count, 1, c.seen))
                groups.append(Group(queries: MLXArray(q).reshaped(some.count, -1), keys: MLXArray(k).reshaped(some.count, -1), mask: mask.reshaped(1, 1, r.count * c.count, r.seen * c.seen), size: (r.count * c.count, r.seen * c.seen)))
            }
        }
        var back = [Int32](repeating: 0, count: all.count)
        for (i, place) in all.enumerated() { back[Int(place)] = Int32(i) }
        self.groups = groups; self.back = MLXArray(back)
        eval(groups.flatMap { [$0.queries, $0.keys, $0.mask] } + [self.back])
    }

    /// 1 x patches x heads x size each.
    func attend(_ q: MLXArray, _ k: MLXArray, _ v: MLXArray) -> MLXArray {
        let heads = q.dim(2), size = q.dim(3), q = q[0], k = k[0], v = v[0]
        let parts = groups.map { g in
            MLXFast.scaledDotProductAttention(queries: take(q, g.queries, axis: 0).transposed(0, 2, 1, 3), keys: take(k, g.keys, axis: 0).transposed(0, 2, 1, 3), values: take(v, g.keys, axis: 0).transposed(0, 2, 1, 3), scale: pow(Float(size), -0.5), mask: .array(g.mask))
                .transposed(0, 2, 1, 3).reshaped(-1, heads * size)
        }
        return take(concatenated(parts, axis: 0), back, axis: 0).expandedDimensions(axis: 0)
    }
}
