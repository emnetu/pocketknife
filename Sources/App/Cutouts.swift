import Registry
import SwiftUI

/// Tile drawings on a 100 by 100 grid. `cut` goes through the foam, `ridge` is foam left standing inside it.
struct Cutout {
    var cut = Path(), ridge = Path()

    static func of(_ id: String) -> Cutout {
        switch id {
        case "record-screen":
            return .init(cut: box(10, 18, 80, 54, 9) + box(37, 77, 26, 6, 3), ridge: dot(50, 45, 11))
        case "compress-video":
            return .init(cut: box(12, 24, 76, 52, 9), ridge: sprockets(24) + play(50, 50, 9))
        case "convert-video":
            return .init(cut: box(12, 24, 76, 52, 9), ridge: sprockets(24) + stroke([(33, 50), (64, 50)]) + stroke([(55, 42), (64, 50), (55, 58)]))
        case "video-to-gif":
            var loop = Path(); loop.addArc(center: .init(x: 50, y: 50), radius: 17, startAngle: .degrees(-50), endAngle: .degrees(230), clockwise: false)
            return .init(cut: box(17, 17, 66, 66, 16), ridge: thick(loop) + polygon([(56, 26), (72, 34), (58, 46)]))
        case "extract-audio":
            return .init(cut: bars([18, 36, 58, 30, 64, 44, 24]))
        case "convert-audio":
            return .init(cut: dot(33, 70, 14) + dot(72, 62, 14) + polygon([(39, 24), (86, 14), (86, 62), (78, 62), (78, 32), (47, 39), (47, 70), (39, 70)]))
        case "convert-images":
            return pair(back: box(12, 32, 48, 46, 8), front: box(40, 20, 48, 46, 8), ridge: stroke([(48, 56), (59, 44), (67, 52), (73, 46), (80, 54)]) + dot(54, 33, 4.5))
        case "compress-images":
            return .init(cut: box(16, 16, 68, 68, 10), ridge: stroke([(28, 28), (42, 42)]) + stroke([(43, 31), (43, 43), (31, 43)]) + stroke([(72, 72), (58, 58)]) + stroke([(57, 69), (57, 57), (69, 57)]))
        case "remove-background":
            var body = Path(); body.move(to: .init(x: 18, y: 84)); body.addCurve(to: .init(x: 82, y: 84), control1: .init(x: 22, y: 48), control2: .init(x: 78, y: 48)); body.closeSubpath()
            return .init(cut: dot(50, 34, 17) + body)
        case "merge-pdfs":
            return pair(back: page(17, 12, 44, 58, 13), front: page(39, 30, 44, 58, 13), ridge: stroke([(61, 50), (61, 72)]) + stroke([(50, 61), (72, 61)]))
        case "images-to-pdf":
            return .init(cut: page(24, 12, 52, 76, 16), ridge: stroke([(33, 66), (44, 54), (52, 62), (58, 56), (67, 66)]) + dot(42, 42, 5))
        case "pdf-to-images":
            return pair(back: page(14, 12, 44, 60, 13), front: box(42, 44, 44, 42, 8), ridge: stroke([(50, 76), (60, 65), (67, 72), (72, 67), (78, 74)]) + dot(56, 55, 4) + stroke([(24, 34), (40, 34)]))
        case "convert-documents":
            return pair(back: page(14, 12, 44, 58, 13), front: page(42, 30, 44, 58, 13), ridge: stroke([(52, 58), (76, 58)]) + stroke([(52, 70), (70, 70)]) + stroke([(24, 32), (36, 32)]))
        case "word-to-pdf":
            return .init(cut: page(24, 12, 52, 76, 16), ridge: stroke([(34, 42), (40, 64), (50, 46), (60, 64), (66, 42)]))
        case "extract-text":
            return .init(cut: page(24, 12, 52, 76, 16), ridge: stroke([(35, 42), (65, 42)]) + stroke([(35, 55), (65, 55)]) + stroke([(35, 68), (53, 68)]))
        case "storage-explorer":
            return .init(cut: dot(50, 50, 38), ridge: stroke([(50, 50), (50, 15)]) + stroke([(50, 50), (80, 67)]) + stroke([(50, 50), (20, 67)]) + dot(50, 50, 9))
        case "find-duplicates":
            return pair(back: page(17, 12, 44, 58, 13), front: page(39, 30, 44, 58, 13), ridge: stroke([(49, 60), (57, 68), (73, 51)]))
        case "free-up-space":
            return .init(cut: box(14, 30, 72, 52, 9) + box(34, 16, 32, 7, 3.5), ridge: stroke([(50, 70), (50, 44)]) + stroke([(39, 54), (50, 43), (61, 54)]))
        case "screenshot-sweep":
            return .init(cut: box(14, 22, 72, 56, 9), ridge: stroke([(26, 44), (26, 34), (36, 34)]) + stroke([(64, 34), (74, 34), (74, 44)]) + stroke([(26, 56), (26, 66), (36, 66)]) + stroke([(64, 66), (74, 66), (74, 56)]))
        case "ask":
            return .init(cut: box(12, 18, 76, 52, 14) + polygon([(28, 66), (50, 66), (28, 88)]), ridge: stroke([(30, 38), (70, 38)]) + stroke([(30, 51), (54, 51)]))
        case "knife":
            // The app itself: tools fanned out from one handle.
            return .init(cut: blade(96) + blade(66) + blade(36) + handle, ridge: pin)
        case "knife-handle": return .init(cut: handle, ridge: pin)
        case "knife-1": return .init(cut: blade(96))
        case "knife-2": return .init(cut: blade(66))
        case "knife-3": return .init(cut: blade(36))
        default: return .init(cut: box(18, 18, 64, 64, 12))
        }
    }

    // MARK: Drawing kit

    private static let handle = box(8, 58, 84, 28, 14)
    private static let pin = dot(24, 72, 6)
    private static func blade(_ degrees: Double) -> Path {
        let flat = Path { p in
            p.addArc(center: .init(x: 34, y: 0), radius: 6, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
            p.addLine(to: .init(x: 48, y: -6))
            p.addQuadCurve(to: .init(x: 63, y: 6), control: .init(x: 60, y: -6))
            p.closeSubpath()
        }
        return flat.applying(CGAffineTransform(translationX: 24, y: 72).rotated(by: -degrees * .pi / 180))
    }

    private static func pair(back: Path, front: Path, ridge: Path) -> Cutout {
        // Foam stays standing between two overlapping shapes, or they'd merge into one blob.
        let moat = front.union(front.strokedPath(.init(lineWidth: 9, lineJoin: .round)))
        return .init(cut: back.subtracting(moat) + front, ridge: ridge)
    }
    private static func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> Path { Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r, style: .continuous) }
    private static func dot(_ x: Double, _ y: Double, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
    private static func thick(_ path: Path) -> Path { path.strokedPath(.init(lineWidth: 5.5, lineCap: .round, lineJoin: .round)) }
    private static func stroke(_ points: [(Double, Double)]) -> Path { thick(line(points)) }
    private static func line(_ points: [(Double, Double)]) -> Path { Path { p in p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) }) } }
    private static func polygon(_ points: [(Double, Double)]) -> Path { var p = line(points); p.closeSubpath(); return p.union(p.strokedPath(.init(lineWidth: 3, lineJoin: .round))) }
    private static func play(_ x: Double, _ y: Double, _ r: Double) -> Path { polygon([(x - r * 0.7, y - r), (x + r, y), (x - r * 0.7, y + r)]) }
    private static func bars(_ heights: [Double]) -> Path { heights.enumerated().reduce(Path()) { $0 + box(13 + Double($1.offset) * 11, 50 - $1.element / 2, 8, $1.element, 4) } }
    private static func sprockets(_ top: Double) -> Path { (0..<4).reduce(Path()) { $0 + box(20.5 + Double($1) * 17, top + 6, 8, 6, 1.5) + box(20.5 + Double($1) * 17, top + 40, 8, 6, 1.5) } }
    private static func page(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ fold: Double) -> Path {
        Path { p in
            p.move(to: .init(x: x + w - fold, y: y)); p.addLine(to: .init(x: x + w, y: y + fold))
            p.addArc(tangent1End: .init(x: x + w, y: y + h), tangent2End: .init(x: x, y: y + h), radius: 6)
            p.addArc(tangent1End: .init(x: x, y: y + h), tangent2End: .init(x: x, y: y), radius: 6)
            p.addArc(tangent1End: .init(x: x, y: y), tangent2End: .init(x: x + w, y: y), radius: 6)
            p.closeSubpath()
        }
    }
}

/// Joined into one outline, so overlapping parts leave no seam.
private func + (a: Path, b: Path) -> Path { a.isEmpty ? b : a.union(b) }

private struct Scaled: Shape {
    let path: Path
    func path(in rect: CGRect) -> Path { path.applying(.init(scaleX: rect.width / 100, y: rect.height / 100)) }
}

struct CutoutView: View {
    let id: String
    let color: Color
    var size = 82.0
    var surface = Theme.raised
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = Cutout.of(id), dark = scheme == .dark
        ZStack {
            Scaled(path: shape.cut).fill(color.shadow(.inner(color: .black.opacity(dark ? 0.5 : 0.34), radius: size * 0.03, y: size * 0.028)))
            Scaled(path: shape.cut).stroke(LinearGradient(colors: [.black.opacity(0.2), .white.opacity(dark ? 0.16 : 0.9)], startPoint: .top, endPoint: .bottom), lineWidth: size > 40 ? 1 : 0.5)
            Scaled(path: shape.ridge).fill(surface.shadow(.drop(color: .black.opacity(0.35), radius: size * 0.012, y: size * 0.014)))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
