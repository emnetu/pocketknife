import Foundation

/// A file size someone types or picks, in megabytes. A megabyte is 1,000,000 bytes, as in Finder. That's also the safe way to read an upload limit.
public enum TargetSize {
    public static let range = 0.001...10_000_000.0
    /// What a tool starts with: the app picks a size to suit the file.
    public static let automatic = 0.0
    /// Mail services stop at 20 to 25 MB, and sending adds about a third to a file on the way.
    public static let email = 14.0

    public static func bytes(_ megabytes: Double) -> Int64 { Int64((megabytes * 1_000_000).rounded()) }

    /// Nil when it isn't a size, or isn't one a file could have. `SizeWords` does the reading and the writing.
    public static func parse(_ text: String) -> Double? { SizeWords.bytes(text).flatMap(size) }
    /// As people write it: "800 KB", "2.5 MB", "1.2 GB".
    public static func words(_ megabytes: Double) -> String { SizeWords.say(bytes(megabytes)) }
    private static func size(_ bytes: Int64) -> Double? { let size = Double(bytes) / 1_000_000; return range.contains(size) ? size : nil }

    /// The size a sentence asks for, such as "under 5 MB". With several, the one after a word like "under" counts, and otherwise the last.
    public static func mentioned(in text: String) -> Double? { mention(in: text)?.size }
    /// `asked` is false for a size that could as well describe the file, as in "this 50 MB video".
    public static func mention(in text: String) -> (size: Double, asked: Bool)? {
        let all = text.lowercased().matches(of: #/(?:\b(under|below|than|to|within|most|max|maximum|around|about)\s+)?\b([0-9]+(?:[.,][0-9]+)?)\s?(kb|mb|gb|kilobytes?|megabytes?|megs?|gigabytes?|gigs?)\b/#)
            .compactMap { m in parse("\(m.2)\(m.3)").map { (led: m.1 != nil, size: $0) } }
        return (all.last(where: \.led) ?? all.last).map { ($0.size, $0.led) }
    }

    private static let ladder = [0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2, 5, 10, 25, 50, 100, 250, 500, 1_000, 2_500, 5_000, 10_000]
    /// The quick choices that would make this file smaller. A file too small for the usual ones gets round sizes of its own.
    public static func picks(_ usual: [Double], for bytes: Int64) -> [Double] {
        let size = Double(bytes) / 1_000_000, useful = usual.filter { $0 < size }
        return useful.count >= 3 ? useful : size > ladder[0] ? ladder.filter { $0 < size }.suffix(3) : usual
    }

    /// A round size at most two thirds of the file, for when nobody has said how small.
    public static func suggested(for bytes: Int64) -> Double {
        let most = Double(bytes) / 1_000_000 * 2 / 3
        return ladder.last { $0 <= most } ?? ladder[0]
    }

    /// The size to keep each file under so that all of them together fit in `total`. Files that are already small leave more room for the rest.
    /// Nil when they fit as they are.
    public static func share(_ total: Double, among files: [Int64]) -> Double? {
        var left = Double(bytes(total)), sizes = files.map(Double.init).sorted()
        guard sizes.reduce(0, +) > left else { return nil }
        while let smallest = sizes.first, smallest <= left / Double(sizes.count) { left -= smallest; sizes.removeFirst() }
        let each = left / Double(max(1, sizes.count)) / 1_000_000, step = pow(10, floor(log10(each)) - 1)
        return max(ladder[0], (each / step + 1e-9).rounded(.down) * step)
    }

    /// The next size up that's easy to say, for "it can go down to about 3.2 MB".
    public static func reachable(_ bytes: Int64) -> Double {
        let size = Double(bytes) / 1_000_000 * 1.03, step = pow(10, floor(log10(max(size, 0.001))) - 1)
        return min(range.upperBound, max(ladder[0], (size / step).rounded(.up) * step))
    }
}

extension Tool {
    /// The tool's target size setting, if it makes files smaller.
    public var sizeSetting: Setting? { settings.first { if case .size = $0.control { true } else { false } } }

    /// The size each file has to end up under, once someone or something has chosen one.
    public func target(in values: SettingValues) -> Double? {
        guard let setting = sizeSetting, let size = values[setting.id]?.number, size != TargetSize.automatic else { return nil }
        return size
    }

    /// Turns "whatever suits" into a real size for these files, so people see a number before they start.
    public func settled(_ values: SettingValues, for files: [Int64]) -> SettingValues {
        guard let setting = sizeSetting, target(in: values) == nil, let largest = files.max(), largest > 0 else { return values }
        return values.merging([setting.id: .number(TargetSize.suggested(for: largest))]) { $1 }
    }
}
