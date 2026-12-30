import AppKit
import Registry
import SwiftUI

/// The look is macOS's own: system type, materials, controls and the person's accent colour.
/// What's ours is small and deliberate: one colour per kind of work, the tool icons, and the scenes on Home.
enum Theme {
    static let ink = Color.primary
    static let quiet = Color.secondary
    static let faint = Color(nsColor: .tertiaryLabelColor)
    static let page = pair(0xEDEDF1, 0x161618)
    /// A grouped surface, one step up from the page in light and dark.
    static let raised = pair(0xFFFFFF, 0x2A2A2F)
    /// The same surface under the pointer.
    static let lifted = pair(0xFFFFFF, 0x35353B)
    static let well = pair(0x000000, 0xFFFFFF, lightAlpha: 0.045, darkAlpha: 0.07)
    /// Where you type.
    static let field = pair(0xFFFFFF, 0x3A3A40)
    static let edge = pair(0x000000, 0xFFFFFF, lightAlpha: 0.07, darkAlpha: 0.13)
    static let alert = Color(nsColor: .systemRed)

    static func color(_ category: ToolCategory) -> Color {
        switch category {
        case .video: pair(0x5B5BE8, 0x6E6CF5)
        case .audio: pair(0xF0436E, 0xFF5A80)
        case .images: pair(0x12A594, 0x1FB8A6)
        case .docs: pair(0xF2801D, 0xFF9234)
        case .text: pair(0xA24BDB, 0xB565EC)
        case .files: pair(0x1E88F0, 0x3A9BFF)
        case .mac: pair(0x1292B4, 0x35B4D6)
        case .developer: pair(0x3E9B47, 0x4FB259)
        }
    }

    enum Space { static let xs = 4.0, s = 8.0, m = 12.0, l = 20.0, xl = 32.0 }
    enum Radius { static let control = 8.0, card = 14.0, panel = 20.0 }
    enum Text {
        static let page = Font.system(size: 28, weight: .bold)
        static let title = Font.system(size: 24, weight: .bold)
        /// The number someone came for.
        static let outcome = Font.system(size: 42, weight: .bold, design: .rounded)
        static let heading = Font.system(size: 15, weight: .semibold)
        static let body = Font.system(size: 13)
        static let strong = Font.system(size: 13, weight: .semibold)
        static let small = Font.system(size: 11)
    }
    static let quick = Animation.spring(response: 0.32, dampingFraction: 0.82)

    static func pair(_ light: UInt32, _ dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? ns(dark, darkAlpha) : ns(light, lightAlpha) })
    }
    private static func ns(_ h: UInt32, _ a: Double) -> NSColor {
        NSColor(srgbRed: Double((h >> 16) & 255) / 255, green: Double((h >> 8) & 255) / 255, blue: Double(h & 255) / 255, alpha: a)
    }
}

struct Card: ViewModifier {
    var radius = Theme.Radius.card
    var over = false
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background { shape.fill(over ? Theme.lifted : Theme.raised).shadow(color: .black.opacity(over ? 0.13 : 0.07), radius: over ? 12 : 5, y: over ? 5 : 1.5) }
            .overlay { shape.strokeBorder(Theme.edge, lineWidth: 0.5) }
    }
}

/// Somewhere to put something. It lights up in the accent colour while files are held over it.
struct Well: ViewModifier {
    var active = false
    var radius = Theme.Radius.card
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background { shape.fill(active ? AnyShapeStyle(Color.accentColor.opacity(0.1)) : AnyShapeStyle(Theme.well)) }
            .overlay { shape.strokeBorder(active ? Color.accentColor : .clear, lineWidth: 2) }
    }
}

extension View {
    func card(_ radius: Double = Theme.Radius.card, over: Bool = false) -> some View { modifier(Card(radius: radius, over: over)) }
    func recess(active: Bool = false, radius: Double = Theme.Radius.card) -> some View { modifier(Well(active: active, radius: radius)) }
    /// The one main action on a screen, or an ordinary button beside it.
    func main(_ primary: Bool = true) -> some View { Group { if primary { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) } }.containerValue(\.rowKind, .action) }
}
