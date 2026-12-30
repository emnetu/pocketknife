import Foundation

/// Reads a file size the way people type one: "2.5 MB", "800kb", "25", "1,2 GB". A bare number is megabytes, and a megabyte is a million bytes, as in Finder.
public enum SizeWords {
    public static func bytes(_ text: String, comma: Bool = Locale.current.decimalSeparator == ",") -> Int64? {
        let said = text.lowercased().filter { !$0.isWhitespace }
        let number = said.prefix { $0.isNumber || $0 == "." || $0 == "," }, unit = said.dropFirst(number.count)
        let scale: Double
        switch unit {
        case "", "m", "mb", "mo", "meg", "megs", "megabyte", "megabytes": scale = 1_000_000
        case "k", "kb", "ko", "kilobyte", "kilobytes": scale = 1_000
        case "g", "gb", "go", "gig", "gigs", "gigabyte", "gigabytes": scale = 1_000_000_000
        default: return nil
        }
        guard let value = Double(plain(String(number), comma: comma)), value > 0, value * scale >= 1_000, value * scale < 1e13 else { return nil }
        return Int64((value * scale).rounded())
    }
    /// "1,000" is a thousand to some and one to others, so where they live decides. "2,5" is only ever two and a half.
    private static func plain(_ number: String, comma: Bool) -> String {
        let points = number.filter { $0 == "." }.count, commas = number.filter { $0 == "," }.count
        if points > 0, commas > 0 { let last = number.last { $0 == "." || $0 == "," }!; return number.filter { $0.isNumber || $0 == last }.replacingOccurrences(of: ",", with: ".") }
        if commas == 1, let tail = number.split(separator: ",", omittingEmptySubsequences: false).last { return number.replacingOccurrences(of: ",", with: tail.count == 3 && !comma ? "" : ".") }
        if points == 1, comma, number.split(separator: ".", omittingEmptySubsequences: false).last?.count == 3 { return number.filter(\.isNumber) }
        return commas > 1 || points > 1 ? number.filter(\.isNumber) : number
    }
    /// The way it's written back: "2.5 MB", never "2.50 MB".
    public static func say(_ bytes: Int64) -> String {
        let (value, unit) = bytes >= 1_000_000_000 ? (Double(bytes) / 1e9, "GB") : bytes >= 1_000_000 ? (Double(bytes) / 1e6, "MB") : (Double(bytes) / 1e3, "KB")
        return "\(value.formatted(.number.precision(.fractionLength(0...2)))) \(unit)"
    }
}
