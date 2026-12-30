import Foundation
import MLX
import MLXFast

/// The picture encoder and decoder both larger models use, eight pixels to one step each way. Same shape, different numbers.
/// Ported from mflux (MIT).
struct VAE {
    var w: Weights
    let scaling: Float
    /// SeedVR2's was made for video. For one frame its 3D filters add up to 2D ones, which is worked out once here.
    private let video: Bool

    init(_ weights: Weights, scaling: Float) {
        var w = weights
        video = w["decoder.conv_in\(w.has("decoder.conv_in.conv2d.weight") ? ".conv2d" : "").weight"].ndim == 5
        for (name, a) in w.all where a.ndim == 5 { w.set(name, a.asType(.float32).sum(axis: 1).asType(a.dtype)) }
        if video {
            for i in 0..<2 {
                // Two frames out for one in: only the first is wanted.
                let name = "decoder.up_blocks.\(i).upsamplers.0.upscale_conv", a = w["\(name).weight"], c = a.dim(-1)
                w.set("\(name).weight", a.reshaped(2, 2, 2, c, 1, 1, c)[0..., 0..., 0].reshaped(4 * c, 1, 1, c))
                w.set("\(name).bias", w["\(name).bias"].reshaped(2, 2, 2, c)[0..., 0..., 0].reshaped(4 * c))
            }
        }
        self.w = w; self.scaling = scaling
    }
    private func at(_ name: String, _ inner: String) -> String { w.has("\(name).\(inner).weight") ? "\(name).\(inner)" : name }

    private func resnet(_ n: String, _ x: MLXArray) -> MLXArray {
        var y = w.conv("\(n).conv1", w.groupNorm("\(n).norm1", x, groups: 32, eps: 1e-6, bend: true))
        y = w.conv("\(n).conv2", w.groupNorm("\(n).norm2", y, groups: 32, eps: 1e-6, bend: true))
        return y + (w.has("\(n).conv_shortcut.weight") ? w.conv("\(n).conv_shortcut", x) : x)
    }
    private func middle(_ n: String, _ x: MLXArray) -> MLXArray {
        let y = resnet("\(n).resnets.0", x), a = "\(n).attentions.0", (b, h, wide, c) = y.shape4
        let z = w.groupNorm("\(a).group_norm", y, groups: 32, eps: video ? 1e-6 : 1e-5).reshaped(b, 1, h * wide, c)
        let seen = MLXFast.scaledDotProductAttention(queries: w.linear("\(a).to_q", z), keys: w.linear("\(a).to_k", z), values: w.linear("\(a).to_v", z), scale: pow(Float(c), -0.5), mask: .none)
        return resnet("\(n).resnets.1", y + w.linear("\(a).to_out.0", seen.reshaped(b, h, wide, c)))
    }

    /// Pixels from -1 to 1 in, scaled latents out.
    func encode(_ picture: MLXArray) -> MLXArray {
        var x = w.conv(at("encoder.conv_in", "conv2d"), picture.asType(w[at("encoder.conv_in", "conv2d") + ".bias"].dtype))
        for i in 0..<4 {
            for j in 0..<2 { x = resnet("encoder.down_blocks.\(i).resnets.\(j)", x) }
            if i < 3 { x = w.conv("encoder.down_blocks.\(i).downsamplers.0.conv", padded(x, widths: [0, [0, 1], [0, 1], 0]), stride: 2, padding: 0) }
        }
        x = w.groupNorm(at("encoder.conv_norm_out", "norm"), middle("encoder.mid_block", x), groups: 32, eps: 1e-6, bend: true)
        return w.conv(at("encoder.conv_out", "conv2d"), x)[.ellipsis, 0..<16].asType(.float32) * scaling
    }

    func decode(_ latents: MLXArray) -> MLXArray {
        var x = w.conv(at("decoder.conv_in", "conv2d"), (latents / scaling).asType(w[at("decoder.conv_in", "conv2d") + ".bias"].dtype))
        x = middle("decoder.mid_block", x)
        for i in 0..<4 {
            for j in 0..<3 { x = resnet("decoder.up_blocks.\(i).resnets.\(j)", x) }
            guard i < 3 else { break }
            let n = "decoder.up_blocks.\(i).upsamplers.0", (b, h, wide, c) = x.shape4
            if video { x = w.conv("\(n).upscale_conv", x).reshaped(b, h, wide, 2, 2, c).transposed(0, 1, 3, 2, 4, 5).reshaped(b, h * 2, wide * 2, c) }
            else { x = repeated(repeated(x, count: 2, axis: 1), count: 2, axis: 2) }
            x = w.conv("\(n).conv", x)
        }
        x = w.groupNorm(at("decoder.conv_norm_out", "norm"), x, groups: 32, eps: 1e-6, bend: true)
        return w.conv(at("decoder.conv_out", "conv2d"), x).asType(.float32)
    }
}
