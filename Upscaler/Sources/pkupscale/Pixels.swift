import Foundation
import MLX

/// Resizing, tiling and colour, shared by every model. Arrays are 1 x height x width x channels, from 0 to 1.
enum Pixels {
    /// Cubic resizing along one axis. `out` picks which of the `full` output pixels to make, and `at` says where `x` starts in the whole input.
    static func resize(_ x: MLXArray, axis: Int, full: Int, from size: Int, out: Range<Int>? = nil, at: Int = 0, a: Double) -> MLXArray {
        let scale = Double(size) / Double(full), wide = max(1, scale), out = out ?? 0..<full, here = x.dim(axis)
        if size == full, at == 0, out == 0..<full { return x }
        func cubic(_ t: Double) -> Double {
            let t = abs(t)
            return t < 1 ? ((a + 2) * t - (a + 3)) * t * t + 1 : t < 2 ? a * (((t - 5) * t + 8) * t - 4) : 0
        }
        let taps = Int((4 * wide).rounded(.up)) + 1
        var places = [[Int32]](repeating: [], count: taps), weights = [[Float]](repeating: [], count: taps)
        for o in out {
            let centre = (Double(o) + 0.5) * scale - 0.5, first = Int((centre - 2 * wide).rounded(.up))
            let w = (0..<taps).map { cubic((Double(first + $0) - centre) / wide) }, sum = w.reduce(0, +)
            for k in 0..<taps { places[k].append(Int32(min(max(first + k - at, 0), here - 1))); weights[k].append(Float(w[k] / sum)) }
        }
        var shape = [1, 1, 1, 1]; shape[axis] = out.count
        var sum: MLXArray?
        for k in 0..<taps where weights[k].contains(where: { $0 != 0 }) {
            let part = take(x, MLXArray(places[k]), axis: axis) * MLXArray(weights[k]).reshaped(shape).asType(x.dtype)
            sum = sum.map { $0 + part } ?? part
        }
        return sum!
    }
    static func resize(_ x: MLXArray, width: Int, height: Int, a: Double) -> MLXArray {
        let y = resize(x.asType(.float32), axis: 1, full: height, from: x.dim(1), a: a)
        return clip(resize(y, axis: 2, full: width, from: x.dim(2), a: a), min: 0, max: 1)
    }

    /// Where tiles go along one side: equal lengths, no longer than `side`, at least `overlap` shared, all on multiples of `step`.
    static func grid(_ length: Int, side: Int, overlap: Int, step: Int) -> (starts: [Int], length: Int) {
        guard length > side else { return ([0], length) }
        let count = Int((Double(length - overlap) / Double(side - overlap)).rounded(.up))
        let tile = min(side, (Int((Double(length + (count - 1) * overlap) / Double(count)).rounded(.up)) + step - 1) / step * step)
        return ((0..<count).map { $0 == count - 1 ? length - tile : Int((Double($0 * (length - tile)) / Double(count - 1) / Double(step)).rounded()) * step }, tile)
    }

    /// How much each pixel of a tile counts: fading across the overlap with its neighbours, full at the picture's own edges.
    static func fade(_ starts: [Int], _ i: Int, _ tile: Int) -> [Float] {
        func ramp(_ n: Int) -> [Float] { (0..<n).map { Float(0.5 - 0.5 * cos(Double.pi * (Double($0) + 0.5) / Double(n))) } }
        var w = [Float](repeating: 1, count: tile)
        if i > 0 { let r = ramp(starts[i - 1] + tile - starts[i]); for k in r.indices { w[k] = r[k] } }
        if i < starts.count - 1 { let r = ramp(starts[i] + tile - starts[i + 1]); for k in r.indices { w[tile - 1 - k] *= r[k] } }
        return w
    }

    /// Runs `work` on overlapping tiles and blends the results. Each side of the output is `num / den` of the input's.
    static func tiled(_ x: MLXArray, side: Int, overlap: Int, step: Int, num: Int = 1, den: Int = 1, channels: Int, each: (Double) -> Void = { _ in }, work: (MLXArray) -> MLXArray) -> MLXArray {
        let (ys, th) = grid(x.dim(1), side: side, overlap: overlap, step: step), (xs, tw) = grid(x.dim(2), side: side, overlap: overlap, step: step)
        let total = Double(ys.count * xs.count)
        if total == 1 { let y = work(x); eval(y); each(1); return y }
        func scaled(_ n: Int) -> Int { n * num / den }
        var canvas = MLXArray.zeros([1, scaled(x.dim(1)), scaled(x.dim(2)), channels]), weight = MLXArray.zeros([1, scaled(x.dim(1)), scaled(x.dim(2)), 1])
        for (i, y) in ys.enumerated() {
            for (j, left) in xs.enumerated() {
                let rows = scaled(y)..<scaled(y + th), columns = scaled(left)..<scaled(left + tw)
                let w = MLXArray(fade(ys.map(scaled), i, rows.count)).reshaped(1, -1, 1, 1) * MLXArray(fade(xs.map(scaled), j, columns.count)).reshaped(1, 1, -1, 1)
                let tile = work(x[0..., y..<(y + th), left..<(left + tw)]).asType(.float32) * w
                canvas[0..., rows, columns] = canvas[0..., rows, columns] + tile
                weight[0..., rows, columns] = weight[0..., rows, columns] + w
                eval(canvas, weight)
                each(1 / total)
            }
        }
        return canvas / maximum(weight, 1e-6)
    }

    /// Corrects a slight drift in colour, measured at the small picture's own size.
    static func steadyColour(_ x: MLXArray, to small: MLXArray) -> MLXArray {
        let shrunk = resize(resize(x, axis: 1, full: small.dim(1), from: x.dim(1), a: -0.5), axis: 2, full: small.dim(2), from: x.dim(2), a: -0.5)
        var delta = blur((small - shrunk).asType(.float32), [1, 2, 4]).asType(x.dtype)
        delta = resize(resize(delta, axis: 1, full: x.dim(1), from: small.dim(1), a: -0.5), axis: 2, full: x.dim(2), from: small.dim(2), a: -0.5)
        return clip(x + delta, min: 0, max: 1)
    }

    /// Gives `x` the broad colours of `reference` and keeps its own detail: five rounds of a small blur, each twice as wide as the last.
    static func matchColour(_ x: MLXArray, to reference: MLXArray) -> MLXArray {
        clip(x.asType(.float32) + blur((reference - x).asType(.float32), [1, 2, 4, 8, 16]), min: 0, max: 1)
    }
    private static func blur(_ x: MLXArray, _ steps: [Int]) -> MLXArray {
        var delta = x
        for d in steps {
            for axis in [1, 2] {
                let n = delta.dim(axis), i = (0..<n).map(Int32.init)
                let before = take(delta, MLXArray(i.map { max($0 - Int32(d), 0) }), axis: axis), after = take(delta, MLXArray(i.map { min($0 + Int32(d), Int32(n - 1)) }), axis: axis)
                delta = delta * 0.5 + (before + after) * 0.25
            }
            eval(delta)
        }
        return delta
    }
}
