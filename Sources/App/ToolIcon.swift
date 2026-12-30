import Registry
import SwiftUI

/// Every tool's icon: its symbol on a tile in the colour of its kind of work.
struct ToolIcon: View {
    let id: String, category: ToolCategory
    var size = 32.0
    init(_ tool: Tool, size: Double = 32) { id = tool.id; category = tool.category; self.size = size }
    init(id: String, category: ToolCategory, size: Double = 32) { self.id = id; self.category = category; self.size = size }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.235, style: .continuous), color = Hue.of(id, category) == .ink ? Theme.pair(0x3B4870, 0x55659A) : Hue.of(id, category).deep
        shape.fill(color.gradient)
            .overlay { shape.fill(LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .center)) }
            .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: max(0.5, size / 64)) }
            .overlay { Image(systemName: Self.symbol(id, category)).font(.system(size: size * 0.48, weight: .medium)).symbolRenderingMode(.hierarchical).foregroundStyle(.white).shadow(color: .black.opacity(0.14), radius: size / 40, y: size / 48) }
            .frame(width: size, height: size)
            .shadow(color: color.opacity(size > 26 ? 0.28 : 0), radius: size / 12, y: size / 22)
            .accessibilityHidden(true)
    }

    static func symbol(_ category: ToolCategory) -> String {
        switch category {
        case .video: "film"
        case .audio: "waveform"
        case .images: "photo.on.rectangle.angled"
        case .docs: "doc.text"
        case .text: "text.quote"
        case .files: "folder"
        case .mac: "laptopcomputer"
        case .developer: "chevron.left.forwardslash.chevron.right"
        }
    }
    static func symbol(_ id: String, _ category: ToolCategory) -> String { Tools.find(id)?.symbol ?? symbol(category) }
}

struct AppMark: View {
    var size = 40.0
    var body: some View { Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: size, height: size).accessibilityHidden(true) }
}
