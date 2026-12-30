import AppKit
import Core
import Registry
import SwiftUI

/// The logos of the providers, as each company supplies them.
///
/// A provider's logo means one thing: this goes to that provider, or came back from it, so something leaves this Mac.
/// Work that stays on this Mac, by the app's own rules or by Apple's model, gets no logo, no sparkle and no label.
/// Take a file out of Resources/Logos and that provider gets the sparkle and its name instead.
@MainActor enum Logo {
    private static var kept: [String: NSImage?] = [:]
    /// Checks turn them off to see that everything still reads.
    static var off = false
    static func image(_ provider: String, dark: Bool) -> NSImage? {
        let file = switch provider { case "Claude": "claude"; case "ChatGPT": dark ? "chatgpt-dark" : "chatgpt"; case "GitHub Copilot": dark ? "copilot-dark" : "copilot"; default: "" }
        guard !off, !file.isEmpty else { return nil }
        if let known = kept[file] { return known }
        let image = Bundle.main.url(forResource: file, withExtension: "svg", subdirectory: "Logos").flatMap(NSImage.init(contentsOf:))
        kept[file] = .some(image); return image
    }
    /// How much of its file each logo fills. OpenAI's file has the clear space it asks for built in, and that stays.
    static func fills(_ provider: String) -> CGFloat { provider == "ChatGPT" ? 0.49 : 1 }
}

/// A provider's logo at the size of the words beside it. Before one is connected, or without a logo, it's the sparkle.
struct ProviderMark: View {
    let name: String?
    var size = 14.0
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if let name, let logo = Logo.image(name, dark: scheme == .dark) {
            let whole = size / Logo.fills(name)
            Image(nsImage: logo).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: whole, height: whole).frame(width: size + (whole - size) * 0.4, height: size).accessibilityHidden(true)
        } else { Spark(size: size * 0.94).accessibilityHidden(true) }
    }
}

/// The words on a button that uses AI. The logo of the connected provider says where the work goes before it's pressed.
/// On a filled button it's a white sparkle, since a logo may not be recoloured.
struct AILabel: View {
    let title: String
    let provider: AIProvider?
    var filled = false, size = 14.0
    init(_ title: String, _ provider: AIProvider?, filled: Bool = false, size: Double = 14) { self.title = title; self.provider = provider; self.filled = filled; self.size = size }
    var body: some View {
        HStack(spacing: 6) {
            if filled { Image(systemName: "sparkles").font(.system(size: size - 1, weight: .semibold)).foregroundStyle(.white).accessibilityHidden(true) } else { ProviderMark(name: provider?.name, size: size) }
            Text(title)
        }
    }
}

/// One line on what a provider sent back, such as “Picked by Claude”.
struct MadeBy: View {
    let name: String, what: String
    var size = 12.0, strong = false
    init(_ name: String, _ what: String, size: Double = 12, strong: Bool = false) { self.name = name; self.what = what; self.size = size; self.strong = strong }
    var body: some View {
        HStack(spacing: size * 0.45) {
            ProviderMark(name: name, size: size * 1.12)
            Text("\(what) by \(name)").font(.system(size: size, weight: strong ? .semibold : .medium)).foregroundStyle(strong ? .primary : .secondary)
        }.fixedSize().help("Made by AI, which can be wrong").accessibilityElement(children: .combine)
    }
}
