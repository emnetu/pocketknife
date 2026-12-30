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
        let disk = DiskSnapshots()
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
            for (id, view) in [("storage-explorer", AnyView(disk.storage)), ("find-duplicates", AnyView(disk.duplicates)), ("confirm", AnyView(disk.confirm)), ("trashed", AnyView(disk.trashed))] {
                shoot(id, .init(width: id == "confirm" ? 480 : 900, height: id == "confirm" ? 440 : id == "trashed" ? 160 : 620), view.background(Theme.foam))
            }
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

/// Runs the real disk screens on a small folder made for the picture.
@MainActor private struct DiskSnapshots {
    let storage: AnyView, duplicates: AnyView, confirm: AnyView, trashed: AnyView
    init() {
        // Beside the built app, since the disk tools rightly refuse files outside the home folder.
        let root = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Sample")
        func put(_ path: String, _ megabytes: Double, _ seed: UInt8) {
            let url = root.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data((0..<Int(megabytes * 1_048_576)).map { UInt8(truncatingIfNeeded: $0 >> 7) ^ seed }).write(to: url)
        }
        for (path, size, seed) in [("Movies/Beach day.mov", 9.0, 1), ("Movies/Interview.mov", 5, 2), ("Movies/Exports/Cut 3.mp4", 4, 3), ("Pictures/Trip/IMG_2041.heic", 2, 4), ("Pictures/Trip/IMG_2042.heic", 2, 5), ("Pictures/Poster.png", 3, 6),
            ("Music/Demo.wav", 4, 7), ("Documents/Lease.pdf", 2, 8), ("Downloads/Lease.pdf", 2, 8), ("Downloads/Lease copy.pdf", 2, 8), ("Downloads/Beach day.mov", 9, 1), ("Downloads/Installer.dmg", 6, 9), ("Archive.zip", 5, 10)] as [(String, Double, UInt8)] { put(path, size, seed) }
        let measured = StorageModel(), found = DuplicatesModel()
        measured.scan(root); found.scan(root)
        let limit = Date().addingTimeInterval(20)
        while Date() < limit, measured.state == .scanning || found.state != .ready { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let asking = Cleanup(), done = Cleanup()
        asking.ask(found.extras)
        done.step = .restored(3, failed: 0)
        storage = AnyView(StorageView(tool: Tools.find("storage-explorer")!, storage: measured))
        duplicates = AnyView(DuplicatesView(tool: Tools.find("find-duplicates")!, duplicates: found))
        confirm = AnyView(ConfirmRemoval(cleanup: asking))
        trashed = AnyView(CleanupResult(cleanup: done).padding())
        try? FileManager.default.removeItem(at: root)
    }
}
