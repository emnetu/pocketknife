import Foundation
import MLX
import MLXFast

struct Trouble: Error, CustomStringConvertible { let description: String; init(_ why: String) { description = why } }

/// A model's numbers, by name, and the few layers every model here is made of. Pictures are laid out height, width, channel.
struct Weights {
    private(set) var all: [String: MLXArray]

    /// Reads safetensors files only: they hold numbers and names, never code.
    init(_ files: [URL], as type: DType? = nil) throws {
        all = [:]
        for file in files {
            guard file.pathExtension == "safetensors" else { throw Trouble("\(file.lastPathComponent) isn’t a safetensors file.") }
            for (name, array) in try loadArrays(url: file) { all[name] = type.map { array.dtype == .uint32 ? array : array.asType($0) } ?? array }
        }
    }

    func has(_ name: String) -> Bool { all[name] != nil }
    subscript(_ name: String) -> MLXArray {
        guard let array = all[name] else { fail("The model file has no \(name).") }
        return array
    }
    mutating func set(_ name: String, _ array: MLXArray?) { all[name] = array }

    func linear(_ name: String, _ x: MLXArray) -> MLXArray {
        let w = self["\(name).weight"], bias = all["\(name).bias"]
        guard let scales = all["\(name).scales"] else {
            return bias.map { addMM($0, x, w.T) } ?? matmul(x, w.T)
        }
        let group = 64, bits = w.dim(-1) * 32 / (scales.dim(-1) * group)
        let y = quantizedMM(x, w, scales: scales, biases: all["\(name).biases"], transpose: true, groupSize: group, bits: bits)
        return bias.map { y + $0 } ?? y
    }

    /// Padded so the size stays the same, unless `padding` says otherwise.
    func conv(_ name: String, _ x: MLXArray, stride: Int = 1, padding: Int? = nil) -> MLXArray {
        let weight = self["\(name).weight"], y = conv2d(x, weight, stride: .init(stride), padding: .init(padding ?? weight.dim(1) / 2))
        return all["\(name).bias"].map { y + $0 } ?? y
    }

    /// Group normalisation the way PyTorch does it, worked out in full precision. `bend` applies silu in the same pass.
    func groupNorm(_ name: String, _ x: MLXArray, groups: Int, eps: Float, bend: Bool = false) -> MLXArray {
        let (h, w, c) = (x.dim(1), x.dim(2), x.dim(3)), each = c / groups
        let sums = Self.sums([x.reshaped(h, w, c)], template: [("T", x.dtype), ("G", groups)], grid: (groups, h, 1), threadGroup: (groups, 1, 1), outputShapes: [[h, groups, 2]], outputDTypes: [.float32])[0]
        let average = (sums / Float(w * each)).mean(axis: 0), mean = average[0..., 0], spread = rsqrt(average[0..., 1] - mean * mean + eps)
        let scale = self["\(name).weight"].asType(.float32) * repeated(spread, count: each), shift = self["\(name).bias"].asType(.float32) - repeated(mean, count: each) * scale
        return bend ? Self.applyBent(x, scale, shift) : Self.apply(x, scale, shift)
    }
    private static let apply = compile(shapeless: true) { (x: MLXArray, scale: MLXArray, shift: MLXArray) in (x.asType(.float32) * scale + shift).asType(x.dtype) }
    private static let applyBent = compile(shapeless: true) { (x: MLXArray, scale: MLXArray, shift: MLXArray) in silu(x.asType(.float32) * scale + shift).asType(x.dtype) }
    /// The sum and the sum of squares of each group in each row. Three to eight times faster than doing it with whole-array steps.
    private static let sums = MLXFast.metalKernel(name: "pk_group_sums", inputNames: ["x"], outputNames: ["out"], source: """
        uint row = thread_position_in_grid.y, group = thread_position_in_grid.x, wide = x_shape[1], all = x_shape[2], each = all / G;
        const device T* p = x + size_t(row) * wide * all + group * each;
        float sum = 0, squares = 0;
        for (uint i = 0; i < wide; i++, p += all) {
            float a = 0, b = 0;
            for (uint k = 0; k < each; k++) { float v = float(p[k]); a += v; b += v * v; }
            sum += a; squares += b;
        }
        size_t at = (size_t(row) * G + group) * 2;
        out[at] = sum; out[at + 1] = squares;
    """)
}

/// Steps that run many times on large arrays, each done in one pass over the memory instead of one for each sum.
enum Fused {
    static let gelu = compile(shapeless: true) { (x: MLXArray) in x * (1 + erf(x * Float(0.5).squareRoot())) * 0.5 }
    static let gated = compile(shapeless: true) { (gate: MLXArray, x: MLXArray) in silu(gate) * x }
    /// x * (scale + 1) + shift, and x * scale + shift.
    static let modulateMore = compile(shapeless: true) { (x: MLXArray, scale: MLXArray, shift: MLXArray) in (x * (scale + 1) + shift).asType(.bfloat16) }
    static let modulate = compile(shapeless: true) { (x: MLXArray, scale: MLXArray, shift: MLXArray) in x * scale + shift }
    /// x + gate * y
    static let add = compile(shapeless: true) { (x: MLXArray, y: MLXArray, gate: MLXArray) in x + gate * y.asType(x.dtype) }

    /// Turns each pair of numbers in `x`, rows x heads x size, by its row's angles, after scaling to unit length if there are `weights`.
    static func turn(_ x: MLXArray, cos: MLXArray, sin: MLXArray, weights: MLXArray? = nil) -> MLXArray {
        let size = x.dim(-1), heads = x.dim(-2), rows = x.size / size / heads
        return turned([x.reshaped(rows, heads, size), cos.reshaped(-1, size / 2), sin.reshaped(-1, size / 2), weights?.asType(.float32) ?? MLXArray.zeros([1])],
                      template: [("T", x.dtype), ("N", weights != nil)], grid: (heads, rows, 1), threadGroup: (min(heads, 32), 8, 1), outputShapes: [x.shape], outputDTypes: [x.dtype])[0]
    }
    private static let turned = MLXFast.metalKernel(name: "pk_turn", inputNames: ["x", "c", "s", "w"], outputNames: ["out"], source: """
        uint head = thread_position_in_grid.x, row = thread_position_in_grid.y, size = x_shape[2], half_size = size / 2;
        size_t at = (size_t(row) * x_shape[1] + head) * size, angle = size_t(row % c_shape[0]) * half_size;
        float length = 1;
        if (N) { float sum = 0; for (uint i = 0; i < size; i++) { float v = float(x[at + i]); sum += v * v; } length = metal::rsqrt(sum / size + 1.1920929e-7f); }
        for (uint i = 0; i < half_size; i++) {
            float a = float(x[at + 2 * i]) * length, b = float(x[at + 2 * i + 1]) * length;
            if (N) { a *= w[2 * i]; b *= w[2 * i + 1]; }
            out[at + 2 * i] = T(a * c[angle + i] - b * s[angle + i]);
            out[at + 2 * i + 1] = T(b * c[angle + i] + a * s[angle + i]);
        }
    """)
}

func silu(_ x: MLXArray) -> MLXArray { x * sigmoid(x) }

/// Says why and stops. The app shows the message.
func fail(_ why: String) -> Never {
    FileHandle.standardError.write(Data((why + "\n").utf8)); exit(1)
}
