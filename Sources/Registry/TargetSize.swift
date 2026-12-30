import Foundation

/// A file size someone types or picks, in megabytes. A megabyte is 1,000,000 bytes, as in Finder. That's also the safe way to read an upload limit.
public enum TargetSize {
    public static let range = 0.01...10_000.0
    /// What a tool starts with: the app picks a size to suit the file.
    public static let automatic = 0.0
    /// Mail services stop at 20 to 25 MB, and sending adds about a third to a file on the way.
    public static let email = 14.0

    public static func bytes(_ megabytes: Double) -> Int64 { Int64((megabytes * 1_000_000).rounded()) }

    /// "2.5 MB", "2,5mb", "800 KB" or plain "10", which means megabytes. Nil when it isn't a size, or isn't one a file could have.
    public static func parse(_ text: String) -> Double? {
        let said = text.lowercased().filter { !$0.isWhitespace && $0 != "\u{00A0}" }
        guard let found = said.wholeMatch(of: #/([0-9]*[.,]?[0-9]+|[0-9]+[.,])([a-z]*)/#), let unit = units[String(found.2)] else { return nil }
        return value(String(found.1), unit)
    }

    /// As people write it: "800 KB", "2.5 MB", "1.2 GB".
    public static func words(_ megabytes: Double) -> String {
        let (number, unit) = megabytes < 1 ? (megabytes * 1_000, "KB") : megabytes < 1_000 ? (megabytes, "MB") : (megabytes / 1_000, "GB")
        return "\(number.formatted(.number.grouping(.never).precision(.significantDigits(1...4)))) \(unit)"
    }

    /// The size a sentence asks for, such as "under 5 MB". With several, the one after a word like "under" counts, and otherwise the last.
    public static func mentioned(in text: String) -> Double? {
        let all = text.lowercased().matches(of: #/(?:\b(under|below|than|to|within|most|max|maximum|around|about)\s+)?\b([0-9]+(?:[.,][0-9]+)?)\s?(kb|mb|gb|kilobytes?|megabytes?|megs?|gigabytes?|gigs?)\b/#)
            .compactMap { m in units[String(m.3)].flatMap { value(String(m.2), $0) }.map { (led: m.1 != nil, size: $0) } }
        return (all.last(where: \.led) ?? all.last)?.size
    }

    private static let units: [String: Double] = ["": 1, "k": 0.001, "kb": 0.001, "kilobyte": 0.001, "kilobytes": 0.001, "m": 1, "mb": 1, "meg": 1, "megs": 1, "megabyte": 1, "megabytes": 1, "g": 1_000, "gb": 1_000, "gig": 1_000, "gigs": 1_000, "gigabyte": 1_000, "gigabytes": 1_000]
    private static func value(_ digits: String, _ unit: Double) -> Double? {
        // "1,500 KB" is fifteen hundred. "2,5 MB" is two and a half.
        let grouped = unit < 1 && digits.wholeMatch(of: #/[0-9]{1,3},[0-9]{3}/#) != nil
        guard let number = Double(digits.replacingOccurrences(of: ",", with: grouped ? "" : ".")) else { return nil }
        let size = number * unit
        return range.contains(size) ? size : nil
    }

    /// A round size at most two thirds of the file, for when nobody has said how small.
    public static func suggested(for bytes: Int64) -> Double {
        let most = Double(bytes) / 1_000_000 * 2 / 3
        return [10_000, 5_000, 2_500, 1_000, 500, 250, 100, 50, 25, 10, 5, 2, 1, 0.5, 0.25, 0.1, 0.05, 0.025].first { $0 <= most } ?? range.lowerBound
    }

    /// The size to keep each file under so that all of them together fit in `total`. Files that are already small leave more room for the rest.
    /// Nil when they fit as they are.
    public static func share(_ total: Double, among files: [Int64]) -> Double? {
        var left = Double(bytes(total)), sizes = files.map(Double.init).sorted()
        guard sizes.reduce(0, +) > left else { return nil }
        while let smallest = sizes.first, smallest <= left / Double(sizes.count) { left -= smallest; sizes.removeFirst() }
        let each = left / Double(max(1, sizes.count)) / 1_000_000, step = pow(10, floor(log10(each)) - 1)
        return max(range.lowerBound, (each / step + 1e-9).rounded(.down) * step)
    }

    /// The next size up that's easy to say, for "it can go down to about 3.2 MB".
    public static func reachable(_ bytes: Int64) -> Double {
        let size = Double(bytes) / 1_000_000 * 1.03, step = pow(10, floor(log10(max(size, 0.001))) - 1)
        return min(range.upperBound, max(range.lowerBound, (size / step).rounded(.up) * step))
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
