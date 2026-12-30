import Foundation

/// Pages one under another, all as wide as each other. Knows where each one is without drawing any of them.
public struct Pile: Sendable, Equatable {
    /// Width over height, for each page.
    public let ratios: [Double]
    /// Between pages. It stays the same size however far in someone zooms.
    public let gap: Double
    /// How tall everything above a page is, for a width of one.
    private let above: [Double]

    public init(_ sizes: [CGSize], gap: Double = 12) {
        ratios = sizes.map { $0.width > 0 && $0.height > 0 ? $0.width / $0.height : 1 }; self.gap = gap
        above = ratios.reduce(into: [0]) { $0.append($0.last! + 1 / $1) }
    }

    public var count: Int { ratios.count }
    public func height(_ page: Int, _ width: Double) -> Double { width / ratios[page] }
    public func top(_ page: Int, _ width: Double) -> Double { above[page] * width + gap * Double(page) }
    public func total(_ width: Double) -> Double { above[count] * width + gap * Double(max(0, count - 1)) }

    /// The page at a height, or the one just above when it falls between two.
    public func page(at y: Double, _ width: Double) -> Int {
        var low = 0, high = max(0, count - 1)
        while low < high { let middle = (low + high + 1) / 2; if top(middle, width) <= y { low = middle } else { high = middle - 1 } }
        return low
    }
    public func pages(from: Double, to: Double, _ width: Double) -> ClosedRange<Int> { let first = page(at: from, width); return first...max(first, page(at: to, width)) }

    /// Where the same spot is once the pages are another width.
    public func moved(_ y: Double, from old: Double, to new: Double) -> Double {
        let i = page(at: y, old), into = y - top(i, old), tall = height(i, old)
        return top(i, new) + min(into, tall) / tall * height(i, new) + max(0, into - tall)
    }
}
