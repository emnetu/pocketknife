import AppKit
import Registry
import SwiftUI

/// The tray: neutral foam everywhere, and colour only where a tool has been cut out of it.
enum Theme {
    static let foam = pair(0xEEF0F0, 0x202427)
    static let raised = pair(0xFBFCFC, 0x2B3034)
    /// The floor of a recess, always darker than the foam around it.
    static let sunk = pair(0xE0E4E5, 0x181B1D)
    static let sunkDeep = pair(0xCFD5D7, 0x101213)
    static let ink = pair(0x1C2225, 0xF2F4F4)
    static let quiet = pair(0x566267, 0xA3AEB2)
    static let edge = pair(0xDCE1E2, 0x3A4145)
    static let alert = pair(0xB3322B, 0xFF8A7F)

    static func color(_ category: ToolCategory) -> Color {
        switch category {
        case .video: pair(0xFF6A3D, 0xFF7347)
        case .audio: pair(0xE8488A, 0xEE5C99)
        case .images: pair(0x13A88A, 0x1DB596)
        case .docs: pair(0xFFB81F, 0xFFC13A)
        case .text: pair(0x8B63F2, 0x9C78FA)
        case .files: pair(0x3D7BFF, 0x5189FF)
        case .mac: pair(0x14A5C7, 0x25B4D6)
        case .developer: pair(0x6AAA2A, 0x7CBC3B)
        }
    }

    enum Space { static let xs = 4.0, s = 8.0, m = 12.0, l = 18.0, xl = 28.0 }
    enum Radius { static let control = 9.0, card = 14.0, panel = 18.0 }
    enum Text {
        static let title = Font.system(size: 26, weight: .bold)
        static let heading = Font.system(size: 17, weight: .bold)
        static let body = Font.system(size: 13)
        static let strong = Font.system(size: 13, weight: .semibold)
        static let small = Font.system(size: 11.5)
    }
    static let quick = Animation.spring(response: 0.28, dampingFraction: 0.86)

    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? ns(dark) : ns(light) })
    }
    private static func ns(_ h: UInt32) -> NSColor {
        NSColor(srgbRed: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255, alpha: 1)
    }
}

struct Card: ViewModifier {
    var radius = Theme.Radius.card
    func body(content: Content) -> some View {
        content.background(Theme.raised, in: .rect(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.edge))
    }
}

/// A shallow recess in the foam: somewhere to put something.
struct Recess: ViewModifier {
    var active = false
    var radius = Theme.Radius.card
    func body(content: Content) -> some View {
        content.background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill((active ? Theme.sunkDeep : Theme.sunk).shadow(.inner(color: .black.opacity(active ? 0.45 : 0.22), radius: active ? 5 : 3, y: 2)))
        }
    }
}

struct MainButton: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Theme.Text.strong)
            .foregroundStyle(!enabled ? Theme.quiet : primary ? Theme.foam : Theme.ink)
            .padding(.horizontal, 14).frame(height: 30)
            .background(primary && enabled ? Theme.ink : Theme.ink.opacity(0.09), in: .rect(cornerRadius: Theme.Radius.control, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(.rect)
    }
}

extension View {
    func card(_ radius: Double = Theme.Radius.card) -> some View { modifier(Card(radius: radius)) }
    func recess(active: Bool = false, radius: Double = Theme.Radius.card) -> some View { modifier(Recess(active: active, radius: radius)) }
}
