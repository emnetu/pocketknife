import AppKit
import CoreText
import Foundation
import Registry

/// Something drawn on a picture or a page. Places run from 0 to 1, measured from the top left, so the same mark
/// fits a small preview and the full-size file.
public struct Mark: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case box, oval, arrow, line, pen, highlight, text, number, cover, signature, tick }
    public struct Point: Codable, Equatable, Sendable {
        public var x: Double, y: Double
        public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    }

    public var id = UUID()
    public var page = 0
    public var kind: Kind
    /// Two corners for a shape, both ends of a line, every point of a pen stroke, or the top left of some text.
    public var points: [Point]
    public var color: UInt32 = 0xE5372C
    /// 1 is an ordinary line, about a five hundredth of the longer side.
    public var size = 1.0
    public var text = ""
    /// A signature: its strokes, inside the box the points describe.
    public var strokes: [[Point]] = []

    public init(_ kind: Kind, _ points: [Point], page: Int = 0) { self.kind = kind; self.points = points; self.page = page }

    /// The box around the points, from the top left.
    public var frame: CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let x = xs.min(), let y = ys.min(), let right = xs.max(), let bottom = ys.max() else { return .zero }
        return CGRect(x: x, y: y, width: right - x, height: bottom - y)
    }

    public mutating func move(_ dx: Double, _ dy: Double) { points = points.map { Point($0.x + dx, $0.y + dy) } }

    static func ink(_ rgb: UInt32, _ alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255, alpha: alpha)
    }

    /// Whether dark or light words read better on a colour.
    static func isLight(_ rgb: UInt32) -> Bool {
        0.299 * Double(rgb >> 16 & 255) + 0.587 * Double(rgb >> 8 & 255) + 0.114 * Double(rgb & 255) > 150
    }

    public static func textSize(_ size: Double, in area: CGSize) -> Double { max(area.width, area.height) / 40 * size }

    static func line(_ words: String, _ points: Double, _ color: CGColor, bold: Bool = true) -> CTLine {
        let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, points, nil) ?? CTFontCreateWithName("Helvetica" as CFString, points, nil)
        return CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [.init(kCTFontAttributeName as String): font, .init(kCTForegroundColorAttributeName as String): color]))
    }

    /// How much room some text takes, as a share of the picture.
    public func textBox(in area: CGSize) -> CGRect {
        guard let start = points.first, area.width > 0, area.height > 0 else { return .zero }
        let size = Self.textSize(self.size, in: area), lines = text.components(separatedBy: "\n")
        let width = lines.map { CTLineGetTypographicBounds(Self.line($0, size, Self.ink(0)), nil, nil, nil) }.max() ?? 0
        return CGRect(x: start.x, y: start.y, width: width / area.width, height: size * 1.25 * Double(lines.count) / area.height)
    }

    /// Draws into a context that starts at the bottom left, which is how pictures and PDFs count.
    public func draw(in c: CGContext, size area: CGSize) {
        guard let first = points.first, let last = points.last else { return }
        let at = { (p: Point) in CGPoint(x: p.x * area.width, y: (1 - p.y) * area.height) }
        let unit = max(area.width, area.height) / 500 * size, ink = Self.ink(color)
        let f = frame, box = CGRect(x: f.minX * area.width, y: (1 - f.maxY) * area.height, width: f.width * area.width, height: f.height * area.height)
        c.saveGState(); defer { c.restoreGState() }
        // Drawing a PDF page can leave letters turned over, and saving the state doesn't cover that.
        c.textMatrix = .identity; c.setTextDrawingMode(.fill)
        c.setStrokeColor(ink); c.setFillColor(ink); c.setLineWidth(unit); c.setLineCap(.round); c.setLineJoin(.round)
        switch kind {
        case .box:
            let round = min(unit * 2, box.width / 2, box.height / 2)
            c.addPath(CGPath(roundedRect: box, cornerWidth: max(0, round), cornerHeight: max(0, round), transform: nil)); c.strokePath()
        case .oval: c.strokeEllipse(in: box)
        case .cover: c.setFillColor(Self.ink(0x000000)); c.setShouldAntialias(false); c.fill(box.integral)
        case .highlight: c.setBlendMode(.multiply); c.setFillColor(Self.ink(color, 0.45)); c.fill(box)
        case .line: c.move(to: at(first)); c.addLine(to: at(last)); c.strokePath()
        case .arrow:
            let from = at(first), to = at(last), angle = atan2(to.y - from.y, to.x - from.x), length = hypot(to.x - from.x, to.y - from.y)
            guard length > 0 else { return }
            let head = min(unit * 5, length * 0.6), spread = CGFloat.pi / 7
            let neck = CGPoint(x: to.x - cos(angle) * head * 0.8, y: to.y - sin(angle) * head * 0.8)
            c.move(to: from); c.addLine(to: neck); c.strokePath()
            c.move(to: to)
            c.addLine(to: CGPoint(x: to.x - cos(angle - spread) * head, y: to.y - sin(angle - spread) * head))
            c.addLine(to: CGPoint(x: to.x - cos(angle + spread) * head, y: to.y - sin(angle + spread) * head))
            c.closePath(); c.drawPath(using: .fillStroke)
        case .pen: Self.stroke(points.map(at), in: c)
        case .tick:
            c.setLineWidth(max(unit, box.height / 9))
            c.move(to: CGPoint(x: box.minX, y: box.minY + box.height * 0.45)); c.addLine(to: CGPoint(x: box.minX + box.width * 0.36, y: box.minY)); c.addLine(to: CGPoint(x: box.maxX, y: box.maxY)); c.strokePath()
        case .text:
            let points = Self.textSize(size, in: area)
            for (i, words) in text.components(separatedBy: "\n").enumerated() {
                c.textPosition = CGPoint(x: at(first).x, y: at(first).y - points * (0.95 + 1.25 * Double(i)))
                CTLineDraw(Self.line(words, points, ink), c)
            }
        case .number:
            let round = Self.textSize(size, in: area) * 0.85, middle = at(first)
            c.fillEllipse(in: CGRect(x: middle.x - round, y: middle.y - round, width: round * 2, height: round * 2))
            let words = Self.line(text, round * 1.15, Self.ink(Self.isLight(color) ? 0x111111 : 0xFFFFFF)), bounds = CTLineGetBoundsWithOptions(words, .useGlyphPathBounds)
            c.textPosition = CGPoint(x: middle.x - bounds.midX, y: middle.y - bounds.midY); CTLineDraw(words, c)
        case .signature:
            c.setLineWidth(max(0.5, box.height / 28))
            for stroke in strokes { Self.stroke(stroke.map { CGPoint(x: box.minX + $0.x * box.width, y: box.maxY - $0.y * box.height) }, in: c) }
        }
    }

    /// A line that curves through the middle of each pair of points, so handwriting looks written.
    private static func stroke(_ points: [CGPoint], in c: CGContext) {
        guard let first = points.first else { return }
        c.move(to: first)
        if points.count < 3 { c.addLine(to: points.last ?? first) } else {
            for (a, b) in zip(points.dropFirst(), points.dropFirst(2)) { c.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a) }
            c.addLine(to: points[points.count - 1])
        }
        c.strokePath()
    }
}

/// What each editor hands to its engine, carried in one hidden setting.
public struct Edits: Codable, Equatable, Sendable {
    public struct Span: Codable, Equatable, Sendable {
        public var start: Double, end: Double
        public init(_ start: Double, _ end: Double) { self.start = start; self.end = end }
        public var length: Double { max(0, end - start) }
    }
    public struct Page: Codable, Equatable, Hashable, Sendable {
        /// The page in the original, counted from 0, and quarter turns to the right.
        public var source: Int, turns: Int
        public init(_ source: Int, turns: Int = 0) { self.source = source; self.turns = turns }
    }
    public struct Field: Codable, Equatable, Sendable {
        public var id: String, value: String
        public init(_ id: String, _ value: String) { self.id = id; self.value = value }
    }
    public var marks: [Mark] = [], keep: [Span] = [], pages: [Page] = [], fields: [Field] = []

    public init(marks: [Mark] = [], keep: [Span] = [], pages: [Page] = [], fields: [Field] = []) { self.marks = marks; self.keep = keep; self.pages = pages; self.fields = fields }

    public var setting: SettingValue { .text((try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "") }
}

extension Work {
    func edits() throws -> Edits {
        guard let text = settings["edits"]?.text, !text.isEmpty, let edits = try? JSONDecoder().decode(Edits.self, from: Data(text.utf8)) else { throw Problem("Open this in the window and make a change first.") }
        return edits
    }
}
