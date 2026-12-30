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

    /// Group normalisation the way PyTorch does it, worked out in full precision.
    func groupNorm(_ name: String, _ x: MLXArray, groups: Int, eps: Float) -> MLXArray {
        let (b, h, w, c) = x.shape4
        var y = x.asType(.float32).reshaped(b, h * w, groups, c / groups).transposed(0, 2, 1, 3).reshaped(b, groups, -1)
        y = MLXFast.layerNorm(y, eps: eps).reshaped(b, groups, h * w, c / groups).transposed(0, 2, 1, 3).reshaped(b, h, w, c)
        return (y * self["\(name).weight"] + self["\(name).bias"]).asType(x.dtype)
    }
}

func silu(_ x: MLXArray) -> MLXArray { x * sigmoid(x) }

/// Says why and stops. The app shows the message.
func fail(_ why: String) -> Never {
    FileHandle.standardError.write(Data((why + "\n").utf8)); exit(1)
}
