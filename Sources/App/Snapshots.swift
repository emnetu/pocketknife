import AppKit
import Core
import Registry
import SwiftUI

/// Draws every screen in light and dark without showing a window, for design review.
@MainActor enum Snapshots {
    static func run(to folder: URL, only: String = "") {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = AppModel.shared
        let photo = NSImage(size: .init(width: 40, height: 30), flipped: false) { NSColor.systemTeal.setFill(); $0.fill(); return true }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Beach day.png")
        try? photo.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }?.write(to: file)
        let disk = only.isEmpty ? DiskSnapshots() : nil
        #if DEBUG
        let take = only.isEmpty || only.hasPrefix("rec") ? RecorderSnapshots.make(screen: folder.appendingPathComponent("home-now-light.png")) : nil
        defer { if let take { try? FileManager.default.removeItem(at: take.editor.recording.folder) } }
        #endif
        for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            func shoot(_ screen: String, _ size: NSSize?, _ view: some View) { if screen.hasPrefix(only) { save(view.environmentObject(model), size, look, folder.appendingPathComponent("\(screen)-\(name).png")) } }
            model.finderEnabled = false; model.tools = Tools.ready
            shoot("home-now", .init(width: 900, height: 620), WindowView())
            model.finderEnabled = true; model.tools = Tools.all
            shoot("home-planned", .init(width: 900, height: 900), WindowView())
            shoot("panel", nil, PanelView(queue: model.queue) { _ in })
            model.attached = [file]
            shoot("panel-files", nil, PanelView(queue: model.queue) { _ in })
            model.attached = []
            for id in ["convert-images", "merge-pdfs", "compress-video", "video-to-gif", "extract-audio", "convert-audio", "compress-images", "remove-background", "images-to-pdf", "pdf-to-images", "convert-documents", "word-to-pdf", "extract-text"] {
                guard let tool = Tools.find(id) else { continue }
                shoot("tool-\(id)", .init(width: 900, height: 560), ToolView(tool: tool, queue: model.queue).background(Theme.foam))
            }
            shoot("tool-files", .init(width: 900, height: 560), ToolView(tool: Tools.find("convert-images")!, queue: model.queue, files: [file]).background(Theme.foam))
            if let disk { for (id, view) in [("storage-explorer", AnyView(disk.storage)), ("find-duplicates", AnyView(disk.duplicates)), ("confirm", AnyView(disk.confirm)), ("trashed", AnyView(disk.trashed))] {
                shoot(id, .init(width: id == "confirm" ? 480 : 900, height: id == "confirm" ? 440 : id == "trashed" ? 160 : 620), view.background(Theme.foam))
            } }
            shoot("settings", nil, SettingsView())
            #if DEBUG
            if let take {
                let recorder = RecorderModel.shared
                recorder.state = .ready
                shoot("rec-setup", .init(width: 900, height: 600), RecorderView(tool: Tools.find("record-screen")!).background(Theme.foam))
                take.editor.recording.edit.backdrop = name == "light" ? .green : .orange
                take.editor.selected = take.editor.recording.edit.zooms.first?.id; take.editor.time = 2.6
                recorder.state = .editing(take.editor)
                shoot("rec-editor", .init(width: 1040, height: 680), EditorView(editor: take.editor, queue: model.queue, tool: Tools.find("record-screen")!, still: take.still(2.6)).padding().background(Theme.foam))
                recorder.state = .countdown(3)
                shoot("rec-countdown", nil, CountdownView(recorder: recorder))
                recorder.state = .ready
                for t in [0.5, 2.5, 6.9] { shoot("rec-frame-\(t)", .init(width: 960, height: 600), Image(nsImage: take.still(t)).resizable()) }
            }
            #endif
            for (id, size, view) in AISnapshots.screens() { shoot(id, size, view.background(Theme.foam)) }
            AskModel.shared.stop(); AIModel.shared.stand = nil
        }
        AppIcon.write(to: folder.appendingPathComponent("icon.png"))
        model.tools = Tools.ready
        try? FileManager.default.removeItem(at: file)
    }

    private static func save(_ view: some View, _ size: NSSize?, _ look: NSAppearance.Name, _ url: URL) {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: look)
        if size != nil { host.sizingOptions = [] }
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

/// Every AI card in each of its states, filled with made-up files and a stand-in provider.
@MainActor private enum AISnapshots {
    static func screens() -> [(String, NSSize?, AnyView)] {
        let ai = AIModel.shared, ask = AskModel.shared
        ai.stand = MockProvider { _ in "" }
        ai.statuses = ["claude": .signedIn(as: nil), "chatgpt": .signedOut, "copilot": .missing]
        func file(_ path: String, _ megabytes: Int64, _ days: Double) -> FoundFile {
            let date = Date.now.addingTimeInterval(-days * 86_400)
            return FoundFile(path: NSHomeDirectory() + "/" + path, size: megabytes * 1_000_000, disk: megabytes * 1_000_000, modified: date, opened: date, hardLinks: 1, inCloud: false, frees: nil)
        }
        let picked = [("Downloads/Xcode_16.dmg", 8_400, 240, "An installer you can download again."), ("Downloads/footage-export.zip", 6_100, 190, "A download not opened in 6 months."), ("Movies/Old exports/Draft 2.mov", 5_200, 400, "An export with a newer version beside it.")]
            .map { Proposal(file: file($0.0, Int64($0.1), Double($0.2)), reason: $0.3, sure: true) }
        let others = [("Movies/Wedding.mov", 12_000, 800, "A home video. Only you can say."), ("Documents/Archive 2023.zip", 2_300, 700, "Not opened in 2 years.")]
            .map { Proposal(file: file($0.0, Int64($0.1), Double($0.2)), reason: $0.3, sure: false) }
        let plan = FreeUpPlan(target: 18_000_000_000, picked: picked, others: others, by: "Claude")
        let free = FreeUpModel(), review = FreeUpModel.review(plan)
        free.state = .ready(review, FreeUpModel.note(plan))
        let found = [("Downloads/Lease 2026.pdf", 2, 31), ("Documents/Home/Lease signed.pdf", 1, 40)].map { file($0.0, Int64($0.1), Double($0.2)) }.map { IndexedFile(path: $0.path, size: $0.size, added: $0.modified, modified: $0.modified, lastUsed: $0.opened) }
        let photos = ["Beach.png", "Harbour.png"].map { URL(fileURLWithPath: NSHomeDirectory() + "/Desktop/" + $0) }
        let cards: [(String, String, AskModel.State)] = [
            ("found", "Find the lease I downloaded last month", .answer(.found("Your lease", found, byName: false))),
            ("plan", "Clear out old installers", .answer(.plan("Old installers", "These can all be downloaded again.", Review([.init(title: "Old installers", items: picked)], removing: Set(picked.map(\.id)))))),
            ("action", "Make these small enough to email", .answer(.action(Tools.find("convert-images")!, photos, ["format": .text("jpeg"), "quality": .number(0.6)], "JPEG at a lower quality is small enough to email."))),
            ("question", "Make this smaller", .answer(.question("Smaller how?", ["Smaller file", "Fewer pixels", "Shorter clip"]))),
            ("unsure", "Book me a flight", .answer(.unsure("I can find files, clear them out, or set up a tool."))),
            ("nothing", "Find my llama photos", .answer(.nothing("No files match that."))),
            ("working", "Find the lease", .working("Asking Claude")),
            ("failed", "Find the lease", .failed("Claude says: You’ve hit your limit, which resets at 5 PM.", signIn: false)),
        ]
        /// Each card holds its own state, because the pictures are taken later.
        func model(_ asked: String, _ state: AskModel.State) -> AskModel { let m = AskModel(); m.asked = asked; m.state = state; return m }
        let sheet = LazyVGrid(columns: [GridItem(.fixed(312)), GridItem(.fixed(312)), GridItem(.fixed(312))], alignment: .leading, spacing: 14) {
            ForEach(cards, id: \.0) { card in AnswerView(ask: model(card.1, card.2), compact: true).frame(maxHeight: .infinity, alignment: .top) }
        }.padding()
        ask.stop()
        return [
            ("ai-cards", .init(width: 990, height: 760), AnyView(sheet)),
            ("ai-panel", nil, AnyView(PanelView(queue: AppModel.shared.queue, ask: model(cards[0].1, cards[0].2)) { _ in })),
            ("ai-ask", .init(width: 900, height: 560), AnyView(AskView())),
            ("ai-ask-answer", .init(width: 900, height: 560), AnyView(AskView(ask: model(cards[2].1, cards[2].2)))),
            ("ai-free-up", .init(width: 900, height: 560), AnyView(FreeUpView(tool: Tools.find("free-up-space")!))),
            ("ai-free-up-review", .init(width: 900, height: 560), AnyView(FreeUpView(tool: Tools.find("free-up-space")!, free: free))),
            ("ai-settings", nil, AnyView(AISettings())),
        ]
    }
}

#if DEBUG
import AVFoundation
import CoreImage

/// The editor on a made-up recording of this app's own window.
@MainActor private struct RecorderSnapshots {
    let editor: EditorModel, screen: CIImage, camera: CIImage?
    static func make(screen: URL) -> RecorderSnapshots? {
        guard let data = try? Data(contentsOf: screen), let picture = CIImage(data: data) else { return nil }
        var made: RecorderSnapshots?, done = false
        Task {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID().uuidString)")
            if let recording = try? await FakeTake.make(in: folder, picture: data), let editor = try? await EditorModel(recording) {
                let face = try? await AVAssetImageGenerator(asset: AVURLAsset(url: Recording.camera(folder))).image(at: .zero).image
                made = .init(editor: editor, screen: picture, camera: face.map { CIImage(cgImage: $0) })
            }
            done = true
        }
        let limit = Date().addingTimeInterval(20)
        while !done, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return made
    }
    func still(_ t: Double) -> NSImage {
        let stage = Stage(info: editor.recording.info, log: editor.recording.log, edit: editor.recording.edit)
        let image = stage.draw(screen: screen, camera: camera, at: t)
        return CIContext().createCGImage(image, from: CGRect(origin: .zero, size: stage.canvas)).map { NSImage(cgImage: $0, size: stage.canvas) } ?? NSImage()
    }
}
#endif
