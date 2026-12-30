import Foundation
import Registry

/// How small one file has to become.
struct Aim: Sendable {
    let name: String, target: Double
    /// The largest size that still counts, in bytes. One byte under what was asked for.
    let limit: Int64
    /// Nobody chose a number, so this is a direction and not a promise. Such a file keeps its full size in pixels, and stops where it still looks good.
    let automatic: Bool
    func tooFar(_ least: Int64) -> CantReach { CantReach(name: name, wanted: target, least: TargetSize.reachable(least)) }
}

/// The size asked for would spoil the file, so nothing was made. It says how far down it can go.
public struct CantReach: LocalizedError, Equatable, Sendable {
    public let name: String, wanted: Double, least: Double
    public var errorDescription: String? { "“\(name)” can’t get under \(TargetSize.words(wanted)) without spoiling it. It can go down to about \(TargetSize.words(least))." }
}

/// A smaller file, and what had to change besides its size, such as "Now 1280 × 720 to fit."
struct Smaller: Sendable {
    let file: URL
    var note: String?
}

extension URL {
    var weight: Int64 { ((try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? NSNumber)?.int64Value ?? 0 }
}

extension Work {
    /// Makes each file smaller than the target. Whatever the engine hands back is measured here, so nothing over the limit is ever saved.
    func toSize(_ make: @Sendable (_ input: URL, _ aim: Aim, _ progress: @escaping @Sendable (Double) -> Void) async throws -> Smaller) async throws -> [Made] {
        let chosen = settings["target"]?.number ?? TargetSize.automatic
        var made: [Made] = []
        for (i, input) in inputs.enumerated() {
            try Task.checkCancellation()
            let name = input.lastPathComponent, was = input.weight, automatic = chosen == TargetSize.automatic, target = automatic ? TargetSize.suggested(for: was) : chosen
            guard automatic || was >= TargetSize.bytes(target) else { throw Problem("“\(name)” is already under \(TargetSize.words(target)).") }
            let aim = Aim(name: name, target: target, limit: TargetSize.bytes(target) - 1, automatic: automatic), count = Double(inputs.count), report = progress
            let result = try await make(input, aim) { report((Double(i) + min(1, $0)) / count) }
            if automatic { try mustBeSmaller(result.file, than: input) }
            else if result.file.weight > aim.limit { throw aim.tooFar(result.file.weight) }
            made.append(Made(result.file, name: "\(input.stem) smaller", from: input, note: result.note))
            progress(Double(i + 1) / count)
        }
        return made
    }
}

/// Homes in on the best setting that still fits, from 0 (smallest) to 1 (best). `floor` is known to fit.
func closest(under limit: Int64, from floor: (at: Double, file: URL), to top: Double = 1, tries: Int = 7, step: (Int) -> Void = { _ in }, _ make: (Double) async throws -> URL) async throws -> URL {
    var best = floor.file, low = floor.at, high = top
    for i in 0..<tries where Double(best.weight) < Double(limit) * 0.97 {
        try Task.checkCancellation()
        let at = i == 0 ? high : (low + high) / 2, file = try await make(at)
        if file.weight <= limit { low = at; if file.weight > best.weight { best = file }; if at == top { break } } else { high = at }
        step(i)
    }
    return best
}
