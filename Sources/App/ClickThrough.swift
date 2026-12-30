#if DEBUG
import AppKit
import Core
import Registry

/// Uses the app's real window and panel as a person would: finds what's on screen by its spoken label, then sends a mouse click or key press to that spot.
/// PK_FIXTURE=folder Pocketknife --click-through PICTURES
@MainActor enum ClickThrough {
    private static var failures = 0, pictures: URL?, shots = 0
    private static func check(_ ok: Bool, _ what: String) { print(ok ? "PASS" : "FAIL", what); fflush(stdout); if !ok { failures += 1 } }
    private static func settle(_ ms: Int = 250) async { try? await Task.sleep(for: .milliseconds(ms)) }
    private static func wait(_ seconds: Double = 12, _ done: () -> Bool) async -> Bool { let end = Date.now + seconds; while !done(), .now < end { await settle(40) }; return done() }

    // MARK: Seeing

    private struct Thing { let label: String, role: String, frame: CGRect, enabled: Bool }
    private static func things(_ window: NSWindow) -> [Thing] {
        var found: [Thing] = [], left: [AnyObject] = window.contentView.map { [$0] } ?? [], seen = 0
        while let next = left.popLast(), seen < 6_000 {
            seen += 1
            let label = [next.accessibilityLabel?(), next.accessibilityTitle?(), (next as? NSObject).flatMap { $0.responds(to: NSSelectorFromString("accessibilityValue")) ? $0.value(forKey: "accessibilityValue") as? String : nil }].compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
            let role = (next.accessibilityRole?() as NSAccessibility.Role??)??.rawValue ?? ""
            if !label.isEmpty || role == "AXTextField" { found.append(Thing(label: label, role: role, frame: next.accessibilityFrame?() ?? .zero, enabled: next.isAccessibilityEnabled?() ?? true)) }
            left += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return found
    }
    private static func sees(_ window: NSWindow, _ text: String) -> Bool { things(window).contains { $0.label.contains(text) } }

    // MARK: Doing

    private static func click(_ window: NSWindow, _ label: String, last: Bool = false) async -> Bool {
        var target: Thing?
        _ = await wait(2.5) {
            let fit = things(window).filter { ($0.label == label || $0.role == "AXButton" && $0.label.hasPrefix(label + ",")) && $0.frame.width > 0 && $0.enabled }
            // Prefer the control itself to the text inside it.
            let ranked = fit.filter { ["AXButton", "AXCheckBox", "AXRadioButton", "AXTextField"].contains($0.role) } + fit
            target = last ? ranked.last : ranked.first
            return target != nil
        }
        if let found = target, !window.frame.insetBy(dx: 0, dy: 24).contains(.init(x: found.frame.midX, y: found.frame.midY)) {
            await scroll(window, by: window.frame.midY - found.frame.midY)
            let now = things(window).filter { $0.label == found.label && $0.role == found.role }
            target = last ? now.last : now.first
        }
        guard let target else { check(false, "“\(label)” isn’t on screen. There is: \(things(window).map(\.label).prefix(30))"); return false }
        let spot = window.convertPoint(fromScreen: .init(x: target.frame.midX, y: target.frame.midY))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) { NSApp.postEvent(event, atStart: false) }
            await settle(20)
        }
        await settle(120)
        return true
    }
    private static func scroll(_ window: NSWindow, by distance: Double) async {
        var left = window.contentView.map { [$0] } ?? [], widest: NSScrollView?
        while let view = left.popLast() { if let s = view as? NSScrollView, s.frame.height > widest?.frame.height ?? 0 { widest = s }; left += view.subviews }
        guard let clip = widest?.contentView, let page = widest?.documentView else { return }
        let way = page.isFlipped ? 1.0 : -1.0, limit = max(0, page.frame.height - clip.bounds.height)
        clip.scroll(to: .init(x: 0, y: min(limit, max(0, clip.bounds.minY + distance * way)))); widest?.reflectScrolledClipView(clip)
        await settle(80)
    }
    private static func type(_ window: NSWindow, _ text: String) async {
        for c in text { for kind in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: String(c), charactersIgnoringModifiers: String(c), isARepeat: false, keyCode: c == "\r" ? 36 : c == "\u{1b}" ? 53 : 0) { window.sendEvent(e) } } }
        await settle()
    }
    private static func photo(_ window: NSWindow, _ name: String) {
        guard let pictures, let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap); shots += 1
        try? bitmap.representation(using: .png, properties: [:])?.write(to: pictures.appendingPathComponent("click-\(String(format: "%02d", shots))-\(name).png"))
    }

    // MARK: The walk

    static func run(_ app: AppDelegate, to folder: String?) async -> Int32 {
        guard let root = Finders.fixture, !FileManager.default.fileExists(atPath: root.path) else { print("FAIL set PK_FIXTURE to a folder that doesn’t exist yet"); return 1 }
        pictures = folder.map { URL(fileURLWithPath: $0) }
        let model = AppModel.shared
        defer { try? FileManager.default.removeItem(at: root) }
        SelfCheck.make(root)
        let out = root.appendingPathComponent("Results")
        let photo1 = root.appendingPathComponent("Pictures/Harbour.png")
        app.showWindow(nil)
        guard let window = app.mainWindow else { check(false, "The window opens"); return 1 }
        await settle(600)
        // SwiftUI names what's on screen only once something asks for it. This asks, for this app alone.
        for name in ["AXManualAccessibility", "AXEnhancedUserInterface"] { (NSApp as NSObject).perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: name) }
        photo(window, "home")
        guard await wait(3, { !things(window).isEmpty }) else { check(false, "Nothing on screen has a name"); return 1 }

        // Every tile opens its tool, and Back returns.
        for tool in Tools.ready {
            guard await click(window, tool.name) else { continue }
            check(model.openTool?.id == tool.id, "Window: clicking \(tool.name) opens it")
            photo(window, tool.id)
            if await click(window, "All tools") { check(model.openTool == nil, "Window: Back from \(tool.name)") } else { model.openTool = nil }
        }

        // Change a setting, convert, and take it back.
        model.attached = [photo1]; app.showWindow(Tools.find("convert-images")); await settle(400)
        _ = await click(window, "HEIC"); _ = await click(window, "Convert")
        let made = { (try? FileManager.default.contentsOfDirectory(atPath: out.path)) ?? [] }
        check(await wait { made() == ["Harbour.heic"] }, "Window: Convert Images makes a HEIC. \(made())")
        photo(window, "converted")
        _ = await click(window, "Undo. Moves the new file to the Trash")
        check(await wait(4) { made().isEmpty }, "Window: Undo takes it back. \(made())")

        // Screenshots: look, keep one, remove the rest, undo.
        app.showWindow(Tools.find("screenshot-sweep")); await settle()
        let desk = root.appendingPathComponent("Desktop"), before = (try? FileManager.default.contentsOfDirectory(atPath: desk.path).sorted()) ?? []
        _ = await click(window, "Find screenshots")
        check(await wait { sees(window, "Move to Trash") }, "Screenshot Sweep shows what it found"); await settle(500); photo(window, "sweep")
        await remove(window, desk, before, "Screenshot Sweep")

        // Duplicates, started the way Finder starts them.
        let twin = root.appendingPathComponent("Downloads/App one copy.dmg"); try? FileManager.default.copyItem(at: root.appendingPathComponent("Downloads/App one.dmg"), to: twin)
        let downloads = twin.deletingLastPathComponent(), listed = (try? FileManager.default.contentsOfDirectory(atPath: downloads.path).sorted()) ?? []
        model.perform("tool:find-duplicates", on: [downloads.path]); await settle()
        check(await wait { sees(window, "Keep one of each") }, "Find Duplicates finds the copy"); photo(window, "duplicates")
        _ = await click(window, "Keep one of each")
        await confirm(window, downloads, listed, "Find Duplicates")

        // Search, by typing.
        app.showWindow(nil); await settle()
        if let field = things(window).first(where: { $0.role == "AXTextField" }) {
            let spot = window.convertPoint(fromScreen: .init(x: field.frame.midX, y: field.frame.midY))
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { if let e = NSEvent.mouseEvent(with: type, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) } }
            await settle()
            await type(window, "gif")
            check(sees(window, "Video to GIF") && !sees(window, "Merge PDFs"), "Window: typing “gif” narrows the tools"); photo(window, "search")
        } else { check(false, "Window: the search field is on screen") }

        // The panel under the menu bar icon.
        app.togglePanel(); await settle(500)
        if let panel = app.menuPanel, panel.isVisible {
            photo(panel, "panel")
            if await click(panel, "Compress Video") { check(model.openTool?.id == "compress-video" && !panel.isVisible, "Panel: clicking a tool opens it in the window") }
            app.showPanel(); await settle(); model.attached = [photo1]; await settle(400); photo(panel, "panel-file")
            _ = await click(panel, "JPEG")
            let beside = photo1.deletingPathExtension().appendingPathExtension("jpg")
            check(await wait { FileManager.default.fileExists(atPath: beside.path) }, "Panel: a dropped picture converts beside the original")
        } else { check(false, "Panel: opens from the menu bar icon") }
        return failures == 0 ? 0 : 1
    }

    private static func remove(_ window: NSWindow, _ folder: URL, _ before: [String], _ name: String) async {
        _ = await click(window, "Move to Trash")
        await confirm(window, folder, before, name)
    }
    private static func confirm(_ window: NSWindow, _ folder: URL, _ before: [String], _ name: String) async {
        let now = { (try? FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()) ?? [] }
        await settle(400)
        check(now() == before, "\(name): nothing moves before the second click")
        let sheet = window.attachedSheet ?? window
        photo(sheet, "confirm")
        _ = await click(sheet, "Move to Trash", last: true)
        check(await wait { now().count < before.count }, "\(name): files move after it"); await settle(400); photo(window, "trashed")
        _ = await click(window, "Undo")
        check(await wait { now() == before }, "\(name): Undo brings them back")
    }
}
#endif
