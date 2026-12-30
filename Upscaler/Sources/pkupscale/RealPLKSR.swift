import Foundation
import MLX

/// RealPLKSR: a small network that always enlarges four times. Written from the architecture in spandrel and neosr.
/// Kim et al., "Partial Large Kernel CNNs for Efficient Super-Resolution", 2024.
struct RealPLKSR: Upscaler {
    static let scale = 4
    private let w: Weights
    private let blocks: Int

    init(_ files: [URL]) throws {
        var w = try Weights(files, as: .float16)
        // The published file keeps PyTorch's order: out, in, height, width.
        for (name, a) in w.all where a.ndim == 4 && name.hasSuffix("weight") { w.set(name, a.transposed(0, 2, 3, 1)) }
        blocks = w.all.keys.filter { $0.hasSuffix(".lk.conv.weight") }.count
        guard blocks > 0, w.has("feats.0.weight"), w.has("feats.\(blocks + 2).weight"), w["feats.\(blocks + 2).weight"].dim(0) == 3 * Self.scale * Self.scale else { throw Trouble("This isn’t a 4x RealPLKSR model this app can run.") }
        eval(Array(w.all.values)); self.w = w
    }

    /// 1 x h x w x 3 in, 1 x 4h x 4w x 3 out.
    func enlarge(_ picture: MLXArray) -> MLXArray {
        let input = picture.asType(.float16)
        var x = w.conv("feats.0", input)
        for i in 1...blocks {
            let n = "feats.\(i)", skip = x
            x = w.conv("\(n).channel_mixer.0", x)
            x = x * tanh(logAddExp(x, 0))
            x = w.conv("\(n).channel_mixer.2", x)
            let large = w["\(n).lk.conv.weight"], part = large.dim(0)
            x = concatenated([w.conv("\(n).lk.conv", x[.ellipsis, 0..<part]), x[.ellipsis, part...]], axis: -1)
            if w.has("\(n).attn.f.0.weight") { x = x * sigmoid(w.conv("\(n).attn.f.0", x)) }
            x = w.conv("\(n).refine", x)
            x = w.groupNorm("\(n).norm", x, groups: 4, eps: 1e-5) + skip
        }
        x = w.conv("feats.\(blocks + 2)", x) + repeated(input, count: Self.scale * Self.scale, axis: -1)
        let (b, h, wide, _) = x.shape4, s = Self.scale
        return x.reshaped(b, h, wide, 3, s, s).transposed(0, 1, 4, 2, 5, 3).reshaped(b, h * s, wide * s, 3)
    }

    func upscale(_ picture: MLXArray, width: Int, height: Int, progress: (Double) -> Void) -> MLXArray {
        let small = picture
        var picture = picture
        // More than four times takes a second pass, unless only a little is left for plain resizing.
        let factor = Double(max(width, height)) / Double(max(picture.dim(1), picture.dim(2))), twice = factor > Double(Self.scale) * 1.5
        if twice {
            picture = pass(picture, width: picture.dim(2) * Self.scale, height: picture.dim(1) * Self.scale) { progress($0 / 8) }
        }
        let made = pass(picture, width: width, height: height) { progress(twice ? 0.125 + $0 * 0.875 : $0) }
        return Pixels.steadyColour(made, to: small.asType(made.dtype))
    }

    /// Enlarges tile by tile, bringing each one straight to its final size so the whole 4x picture never sits in memory.
    private func pass(_ x: MLXArray, width: Int, height: Int, progress: (Double) -> Void) -> MLXArray {
        let (h, w) = (x.dim(1), x.dim(2)), overlap = 32, s = Self.scale
        let (ys, th) = Pixels.grid(h, side: 384, overlap: overlap, step: 8), (xs, tw) = Pixels.grid(w, side: 384, overlap: overlap, step: 8)
        var canvas = MLXArray.zeros([1, height, width, 3], dtype: .float16), weight = MLXArray.zeros([1, height, width, 1], dtype: .float16), done = 0.0
        /// The output pixels whose centres fall inside this tile, and how much each counts.
        func share(_ starts: [Int], _ i: Int, _ tile: Int, _ size: Int, _ full: Int) -> (Range<Int>, MLXArray) {
            let ratio = Double(full) / Double(size), fade = Pixels.fade(starts, i, tile)
            let out = Int((Double(starts[i]) * ratio).rounded(.up))..<min(full, Int((Double(starts[i] + tile) * ratio).rounded(.up)))
            return (out, MLXArray(out.map { fade[min(max(Int((Double($0) + 0.5) / ratio) - starts[i], 0), tile - 1)] }).asType(.float16))
        }
        for i in ys.indices {
            for j in xs.indices {
                let (rows, down) = share(ys, i, th, h, height), (columns, across) = share(xs, j, tw, w, width)
                var tile = enlarge(x[0..., ys[i]..<(ys[i] + th), xs[j]..<(xs[j] + tw)])
                tile = Pixels.resize(tile, axis: 1, full: height, from: h * s, out: rows, at: ys[i] * s, a: -0.5)
                tile = Pixels.resize(tile, axis: 2, full: width, from: w * s, out: columns, at: xs[j] * s, a: -0.5)
                let part = down.reshaped(1, -1, 1, 1) * across.reshaped(1, 1, -1, 1)
                canvas[0..., rows, columns] = canvas[0..., rows, columns] + tile * part
                weight[0..., rows, columns] = weight[0..., rows, columns] + part
                eval(canvas, weight)
                done += 1; progress(done / Double(ys.count * xs.count))
            }
        }
        return clip(canvas / maximum(weight, 1e-3), min: 0, max: 1)
    }
}
