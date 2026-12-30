import AppKit
import Core
import Registry
import SwiftUI

/// Draws every screen in light and dark without showing a window, for design review.
@MainActor enum Snapshots {
    static func run(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = AppModel.shared
        let photo = NSImage(size: .init(width: 40, height: 30), flipped: false) { NSColor.systemTeal.setFill(); $0.fill(); return true }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Beach day.png")
        try? photo.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }?.write(to: file)
        for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            func shoot(_ screen: String, _ size: NSSize?, _ view: some View) { save(view.environmentObject(model), size, look, folder.appendingPathComponent("\(screen)-\(name).png")) }
            model.finderEnabled = false; model.tools = Tools.ready
            shoot("home-now", .init(width: 900, height: 620), WindowView())
            model.finderEnabled = true; model.tools = Tools.all
            shoot("home-planned", .init(width: 900, height: 900), WindowView())
            shoot("panel", nil, PanelView(queue: model.queue) { _ in })
            model.attached = [file]
            shoot("panel-files", nil, PanelView(queue: model.queue) { _ in })
            model.attached = []
            for id in ["convert-images", "merge-pdfs"] {
                guard let tool = Tools.find(id) else { continue }
                shoot("tool-\(id)", .init(width: 900, height: 560), ToolView(tool: tool, queue: model.queue).background(Theme.foam))
            }
            shoot("tool-files", .init(width: 900, height: 560), ToolView(tool: Tools.find("convert-images")!, queue: model.queue, files: [file]).background(Theme.foam))
            shoot("settings", nil, SettingsView())
        }
        AppIcon.write(to: folder.appendingPathComponent("icon.png"))
        model.tools = Tools.ready
        try? FileManager.default.removeItem(at: file)
    }

    private static func save(_ view: some View, _ size: NSSize?, _ look: NSAppearance.Name, _ url: URL) {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: look)
        host.frame.size = size ?? host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = host.appearance; window.backgroundColor = .clear; window.isOpaque = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * 2), pixelsHigh: Int(host.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        bitmap.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// The app's mark in colour: one tool for each kind of work.
struct Knife: View {
    var size: Double
    var surface = Theme.raised
    var body: some View {
        ZStack {
            CutoutView(id: "knife-1", color: Theme.color(.video), size: size, surface: surface)
            CutoutView(id: "knife-2", color: Theme.color(.docs), size: size, surface: surface)
            CutoutView(id: "knife-3", color: Theme.color(.images), size: size, surface: surface)
            CutoutView(id: "knife-handle", color: Theme.color(.files), size: size, surface: surface)
        }
    }
}

struct AppIcon: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 92, style: .continuous)
            .fill(LinearGradient(colors: [Color(white: 0.99), Color(white: 0.9)], startPoint: .top, endPoint: .bottom).shadow(.drop(color: .black.opacity(0.3), radius: 10, y: 5)))
            .overlay(Knife(size: 330, surface: Color(white: 0.95)))
            .frame(width: 412, height: 412).frame(width: 512, height: 512)
            .environment(\.colorScheme, .light)
    }

    @MainActor static func write(to url: URL) {
        let renderer = ImageRenderer(content: AppIcon())
        renderer.scale = 2
        guard let image = renderer.cgImage else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }
}
