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
    #if DEBUG
    static var quick: Animation { Film.slowed(.spring(response: 0.32, dampingFraction: 0.82)) }
    #else
    static let quick = Animation.spring(response: 0.32, dampingFraction: 0.82)
    #endif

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
    func main(_ primary: Bool = true) -> some View { modifier(MainButton(primary: primary)).containerValue(\.rowKind, .action) }
}

/// macOS all but erases a blue button that can't be pressed yet. Here it turns into an ordinary grey one, which can still be read.
private struct MainButton: ViewModifier {
    let primary: Bool
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View { if primary, enabled { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) } }
}

/// A colour of its own for every tool, the same on its tile, its icon and its page, so it can be found without reading.
enum Hue {
    case teal, aqua, sky, lilac, rose, coral, tangerine, butter, leaf, sand, ink
    /// What the picture sits on.
    var back: Color {
        switch self {
        case .teal: Theme.pair(0xB5E6D8, 0x1B4A42)
        case .aqua: Theme.pair(0xA6E3F0, 0x154759)
        case .sky: Theme.pair(0xBBDCFB, 0x1D3F61)
        case .lilac: Theme.pair(0xD8CAFA, 0x3A2E62)
        case .rose: Theme.pair(0xFFC6D9, 0x592A3D)
        case .coral: Theme.pair(0xFFC4B3, 0x5B2E26)
        case .tangerine: Theme.pair(0xFFC58A, 0x62391A)
        case .butter: Theme.pair(0xFFE394, 0x55441A)
        case .leaf: Theme.pair(0xCBEAAC, 0x2F491D)
        case .sand: Theme.pair(0xE9DAC4, 0x453A2C)
        case .ink: Theme.pair(0x2C3757, 0x1D2542)
        }
    }
    /// The strong one, for the parts that do the work.
    var deep: Color {
        switch self {
        case .teal: Theme.pair(0x0E9481, 0x2CC4AC)
        case .aqua: Theme.pair(0x0B86A4, 0x35B4D6)
        case .sky: Theme.pair(0x1C78D6, 0x4AA5F7)
        case .lilac: Theme.pair(0x7048DA, 0x9C7DF5)
        case .rose: Theme.pair(0xD9346B, 0xFF6B98)
        case .coral: Theme.pair(0xE04E33, 0xFF7A5E)
        case .tangerine: Theme.pair(0xD25A06, 0xFF9A4A)
        case .butter: Theme.pair(0xB97C00, 0xF2B62E)
        case .leaf: Theme.pair(0x3F8F1B, 0x7CCB4C)
        case .sand: Theme.pair(0x91622F, 0xC99763)
        case .ink: Theme.pair(0x6F8BF2, 0x86A0FA)
        }
    }
    static func of(_ id: String, _ category: ToolCategory) -> Hue {
        if let own = all[id] { return own }
        return switch category { case .video: .lilac; case .audio: .rose; case .images: .teal; case .docs: .tangerine; case .text: .lilac; case .files: .sky; case .mac: .aqua; case .developer: .leaf }
    }
    private static let all: [String: Hue] = [
        "convert-images": .teal, "remove-background": .rose, "mark-up": .butter, "compress-images": .coral, "resize-images": .sky, "upscale-image": .leaf, "rotate-images": .lilac, "remove-metadata": .leaf, "blur-faces": .sky, "beautify-screenshot": .tangerine, "watermark": .ink, "screenshot": .aqua, "color-picker": .sand,
        "record-screen": .lilac, "compress-video": .coral, "trim-video": .butter, "convert-video": .teal, "video-to-gif": .rose, "mute-video": .ink, "change-speed": .tangerine, "resize-video": .sky, "merge-videos": .leaf, "replace-audio": .rose, "extract-frames": .sand, "burn-subtitles": .ink, "download-video": .aqua, "media-info": .lilac,
        "clean-audio": .rose, "compress-audio": .teal, "extract-audio": .ink, "trim-audio": .butter, "convert-audio": .tangerine, "record-audio": .coral,
        "merge-pdfs": .tangerine, "compress-pdf": .sand, "redact": .ink, "organize-pdf": .sky, "fill-sign": .butter, "images-to-pdf": .teal, "pdf-to-images": .rose, "split-pdf": .leaf, "searchable-pdf": .lilac, "pdf-to-word": .sky, "word-to-pdf": .tangerine, "office-to-pdf": .leaf, "crop-pdf": .aqua, "lock-pdf": .ink, "unlock-pdf": .butter, "convert-documents": .lilac, "web-to-pdf": .aqua, "extract-text": .sand, "scan-document": .rose,
        "capture-text": .coral, "transcribe": .rose, "summarize": .butter, "ask-document": .lilac, "translate": .teal, "text-to-speech": .sky, "word-counter": .ink, "case-converter": .leaf,
        "zip": .sky, "unzip": .sand, "archive-projects": .lilac, "qr-code": .butter, "storage-explorer": .ink, "find-duplicates": .leaf, "batch-rename": .lilac, "organize-downloads": .teal, "organize-mac": .aqua, "rules": .butter, "free-up-space": .rose, "screenshot-sweep": .coral, "ask": .lilac,
        "slow-mac": .tangerine, "keep-awake": .sand, "uninstall-app": .rose, "clipboard-history": .butter, "eject-disks": .sky, "wifi-qr": .teal, "battery-health": .leaf, "network-speed": .lilac, "disk-speed": .ink, "startup-items": .sky, "presentation-mode": .coral, "clean-keyboard": .aqua, "dead-pixels": .ink, "display-control": .sky, "mouse-fixes": .leaf, "damaged-app": .rose, "hidden-settings": .lilac, "reset-permissions": .butter,
        "json-formatter": .butter, "csv-json": .teal, "base64": .tangerine, "hash-generator": .rose, "uuid-generator": .ink, "password-generator": .lilac, "timestamp-converter": .sky, "jwt-decoder": .coral, "diff-checker": .sand, "regex-tester": .aqua, "coordinate-picker": .tangerine, "clean-links": .leaf, "unicode-inspector": .lilac, "lorem-ipsum": .butter,
    ]
}
