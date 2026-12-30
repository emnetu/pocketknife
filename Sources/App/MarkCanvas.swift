import AppKit
import Core
import SwiftUI

/// A picture or page you can draw on. The same code draws the marks here and in the saved file.
struct MarkCanvas: View {
    let image: CGImage
    let page: Int
    @Binding var marks: [Mark]
    @Binding var selected: Mark.ID?
    /// What the next drag draws. Nil means dragging moves things.
    var tool: Mark.Kind?
    var color: UInt32 = 0xE5372C
    var size = 1.0
    var words = ""
    var signature: [[Mark.Point]] = []
    /// Called after a mark lands, so the screen can go back to moving things.
    var placed: (Mark) -> Void = { _ in }
    @State private var drawing: Mark?
    @State private var grabbed: Mark?

    private var ratio: Double { Double(image.width) / Double(max(1, image.height)) }

    var body: some View {
        GeometryReader { box in
            let area = Self.fit(ratio, in: box.size)
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
                Drawn(marks: marks.filter { $0.page == page } + (drawing.map { [$0] } ?? []), dim: tool == .cover)
                if let mark = marks.first(where: { $0.id == selected && $0.page == page }) {
                    let r = Self.bounds(mark, area).insetBy(dx: -4, dy: -4)
                    RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, style: .init(lineWidth: 1.5, dash: [5, 3])).frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).allowsHitTesting(false)
                }
            }
            .frame(width: area.width, height: area.height).contentShape(.rect).gesture(drag(area))
            .position(x: box.size.width / 2, y: box.size.height / 2)
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Page \(page + 1), \(marks.filter { $0.page == page }.count) marks")
    }

    static func fit(_ ratio: Double, in room: CGSize) -> CGSize {
        let width = max(1, min(room.width, room.height * ratio))
        return CGSize(width: width, height: width / ratio)
    }

    static func bounds(_ mark: Mark, _ area: CGSize) -> CGRect {
        var r = mark.kind == .text ? mark.textBox(in: area) : mark.frame
        if mark.kind == .number { let round = Mark.textSize(mark.size, in: area) * 0.85; r = r.insetBy(dx: -round / area.width, dy: -round / area.height) }
        return CGRect(x: r.minX * area.width, y: r.minY * area.height, width: r.width * area.width, height: r.height * area.height)
    }

    /// The topmost mark near a point.
    static func hit(_ marks: [Mark], page: Int, _ at: CGPoint, _ area: CGSize) -> Mark? {
        marks.last { $0.page == page && bounds($0, area).insetBy(dx: -6, dy: -6).contains(at) }
    }

    private func drag(_ area: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0).onChanged { drag in
            let clamp = { (v: Double) in min(1, max(0, v)) }
            let from = Mark.Point(clamp(drag.startLocation.x / area.width), clamp(drag.startLocation.y / area.height)), to = Mark.Point(clamp(drag.location.x / area.width), clamp(drag.location.y / area.height))
            guard let tool else {
                if grabbed == nil { grabbed = Self.hit(marks, page: page, drag.startLocation, area); selected = grabbed?.id }
                if let grabbed, let i = marks.firstIndex(where: { $0.id == grabbed.id }) { var moved = grabbed; moved.move(drag.translation.width / area.width, drag.translation.height / area.height); marks[i] = moved }
                return
            }
            var mark = drawing ?? Mark(tool, [from], page: page)
            mark.color = tool == .cover ? 0 : color; mark.size = size
            switch tool {
            case .pen: mark.points.append(to)
            case .text, .number: mark.points = [to]; mark.text = words
            default: mark.points = [from, to]; mark.strokes = tool == .signature ? signature : []
            }
            drawing = mark
        }.onEnded { drag in
            grabbed = nil
            guard var mark = drawing else { return }
            drawing = nil
            let moved = hypot(drag.translation.width, drag.translation.height)
            // A click puts down a signature or tick at a sensible size. A click with a shape does nothing.
            if moved < 6, let p = mark.points.first {
                if mark.kind == .signature { mark.points = [p, .init(p.x + 0.26, p.y + 0.26 * 0.3 * area.width / area.height)] }
                else if mark.kind == .tick { mark.points = [p, .init(p.x + 0.025, p.y + 0.025 * area.width / area.height)] }
                else if ![.text, .number].contains(mark.kind) { return }
            }
            marks.append(mark); selected = mark.id; placed(mark)
        }
    }

    /// The marks alone, drawn exactly as they'll be saved.
    private struct Drawn: View {
        let marks: [Mark], dim: Bool
        var body: some View {
            Canvas { context, size in
                context.withCGContext { c in
                    c.translateBy(x: 0, y: size.height); c.scaleBy(x: 1, y: -1)
                    for mark in marks { mark.draw(in: c, size: size) }
                }
            }.allowsHitTesting(false)
        }
    }
}

/// A place to sign with the mouse or trackpad. The strokes are kept on this Mac, and only there.
struct SignaturePad: View {
    @Binding var strokes: [[Mark.Point]]
    @State private var current: [Mark.Point] = []

    var body: some View {
        GeometryReader { box in
            Canvas { context, size in
                context.withCGContext { c in
                    c.translateBy(x: 0, y: size.height); c.scaleBy(x: 1, y: -1)
                    var mark = Mark(.signature, [.init(0, 0), .init(1, 1)]); mark.color = 0x14213D; mark.strokes = strokes + (current.isEmpty ? [] : [current])
                    mark.draw(in: c, size: size)
                }
            }
            .background(.white, in: .rect(cornerRadius: 8)).contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { current.append(.init($0.location.x / box.size.width, $0.location.y / box.size.height)) }.onEnded { _ in strokes.append(current); current = [] })
        }.accessibilityLabel("Sign here")
    }

    /// Cut to the ink, so a small signature in a big box still lands at the right size.
    static func trimmed(_ strokes: [[Mark.Point]]) -> [[Mark.Point]] {
        let all = strokes.joined(), xs = all.map(\.x), ys = all.map(\.y)
        guard let x = xs.min(), let right = xs.max(), let y = ys.min(), let bottom = ys.max(), right > x, bottom > y else { return strokes }
        return strokes.map { $0.map { .init(($0.x - x) / (right - x), ($0.y - y) / (bottom - y)) } }
    }

    static let key = "signature"
    static func saved() -> [[Mark.Point]] { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([[Mark.Point]].self, from: $0) } ?? [] }
    static func save(_ strokes: [[Mark.Point]]) { if strokes.isEmpty { UserDefaults.standard.removeObject(forKey: key) } else { UserDefaults.standard.set(try? JSONEncoder().encode(strokes), forKey: key) } }
}
