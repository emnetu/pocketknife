#if DEBUG
import AppKit
import Core
import Registry
import SwiftUI

/// Uses the app's real screens as a person would: finds what's there by its spoken label, then sends a mouse click or key press to that spot.
/// It all happens in windows off screen, so it can run while someone works. Opening the panel from the menu bar still needs a person.
/// PK_FIXTURE=folder Pocketknife --click-through PICTURES
@MainActor enum ClickThrough {
    private static var failures = 0, pictures: URL?, shots = 0
    private static func check(_ ok: Bool, _ what: String) { print(ok ? "PASS" : "FAIL", what); fflush(stdout); if !ok { failures += 1 } }
    private static func settle(_ ms: Int = 250) async { try? await Task.sleep(for: .milliseconds(ms)) }
    private static func wait(_ seconds: Double = 12, _ done: () -> Bool) async -> Bool { let end = Date.now + seconds; while !done(), .now < end { await settle(40) }; return done() }

    // MARK: Seeing

    private struct Thing { let label: String, role: String, frame: CGRect, enabled: Bool }
    /// Some controls answer with something other than text, so this looks before it believes them.
    private static func read(_ thing: AnyObject, _ what: String) -> String? {
        guard let thing = thing as? NSObject, thing.responds(to: NSSelectorFromString(what)) else { return nil }
        let value = thing.value(forKey: what)
        return value as? String ?? (value as? NSAttributedString)?.string
    }
    private static func things(_ window: NSWindow) -> [Thing] {
        var found: [Thing] = [], left: [AnyObject] = [window], seen = 0
        while let next = left.popLast(), seen < 6_000 {
            seen += 1
            if next is NSSecureTextField || (next.accessibilitySubrole?() as NSAccessibility.Subrole??)??.rawValue == "AXSecureTextField" { continue }
            let label = ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap { read(next, $0) }.first { !$0.isEmpty } ?? ""
            let role = (next.accessibilityRole?() as NSAccessibility.Role??)??.rawValue ?? ""
            if !label.isEmpty || role == "AXTextField" { found.append(Thing(label: label, role: role, frame: next.accessibilityFrame?() ?? .zero, enabled: next.isAccessibilityEnabled?() ?? true)) }
            // A list names its rows only through the rows themselves.
            if let list = next as? NSTableView { left += (0..<list.numberOfRows).compactMap { list.view(atColumn: 0, row: $0, makeIfNecessary: false) }; continue }
            left += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return found
    }
    private static func sees(_ window: NSWindow, _ text: String) -> Bool { things(window).contains { $0.label.contains(text) } }

    // MARK: Doing

    /// Finds a control by its name, scrolling to it if it has to, and clicks it once.
    static func click(_ window: NSWindow, _ label: String, last: Bool = false) async -> Bool {
        var target: Thing?
        // Long pages only make what's near the screen, so it scrolls down to look for more.
        for page in 0..<4 where target == nil {
          if page > 0 { await scroll(window, by: -window.frame.height * 0.6) }
          _ = await wait(page == 0 ? 1.5 : 0.4) {
            let fit = things(window).filter { ($0.label == label || $0.role == "AXButton" && $0.label.hasPrefix(label + ",")) && $0.frame.width > 0 && $0.enabled }
            // Prefer the control itself to the text inside it.
            let ranked = fit.filter { ["AXButton", "AXCheckBox", "AXRadioButton", "AXTextField"].contains($0.role) } + fit
            target = last ? ranked.last : ranked.first
            return target != nil
          }
        }
        if let found = target, !window.frame.insetBy(dx: 0, dy: 24).contains(.init(x: found.frame.midX, y: found.frame.midY)) {
            await scroll(window, by: window.frame.midY - found.frame.midY)
            let now = things(window).filter { $0.label == found.label && $0.role == found.role }
            target = last ? now.last : now.first
        }
        guard let target else { check(false, "“\(label)” isn’t on screen. There is: \(things(window).map(\.label).prefix(30))"); return false }
        await press(window, target.frame)
        return true
    }
    private static var lastPress = 0.0
    private static func press(_ window: NSWindow, _ frame: CGRect) async {
        let spot = window.convertPoint(fromScreen: .init(x: frame.midX, y: frame.midY))
        // A sidebar row follows the real mouse while it's pressed, so it's chosen instead.
        var view = window.contentView?.superview?.hitTest(spot)
        while let here = view, !(here is NSTableView) { view = here.superview }
        if let list = view as? NSTableView, list.convert(list.bounds, to: nil).minX < 30, list.bounds.width < 300 { list.selectRowIndexes([list.row(at: list.convert(spot, from: nil))], byExtendingSelection: false); await settle(150); return }
        // The pointer moves onto it first, as a hand does. SwiftUI drops some presses sent within a fifth of a second of a page appearing with no pointer near, on a bare button of its own as often as on ours.
        for step in 0..<6 {
            if let move = NSEvent.mouseEvent(with: .mouseMoved, location: .init(x: spot.x - 40 + Double(step) * 8, y: spot.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) { window.sendEvent(move) }
            await settle(16)
        }
        await settle(60)
        // And not right after the last one. SwiftUI drops about 1 made-up press in 14 that comes within half a second of another, in a bare window with none of our code too. See DECISIONS.md.
        await settle(max(0, Int((lastPress + 1.2 - ProcessInfo.processInfo.systemUptime) * 1000)))
        // Held for a moment, as a hand does. Letting go is sent from elsewhere, because some controls wait for it before they return.
        let number = window.windowNumber
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.07) { if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 0) { NSApplication.shared.postEvent(up, atStart: false) } }
        if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(down) }
        lastPress = ProcessInfo.processInfo.systemUptime
        await settle(150)
    }
    static func scroll(_ window: NSWindow, by distance: Double) async {
        var left = window.contentView.map { [$0] } ?? [], widest: NSScrollView?
        // Never the sidebar: on a page with nothing to scroll it would be the largest, and nobody scrolls that to find a button.
        while let view = left.popLast() { if let s = view as? NSScrollView, !(s.documentView is NSTableView && s.frame.width < 300), s.frame.width * s.frame.height > (widest.map { $0.frame.width * $0.frame.height } ?? 0) { widest = s }; left += view.subviews }
        guard let clip = widest?.contentView, let page = widest?.documentView else { return }
        let way = page.isFlipped ? 1.0 : -1.0, top = -(widest?.contentInsets.top ?? 0), limit = max(top, page.frame.height - clip.bounds.height)
        clip.scroll(to: .init(x: 0, y: min(limit, max(top, clip.bounds.minY + distance * way)))); widest?.reflectScrolledClipView(clip)
        await settle(80)
    }
    private static func type(_ window: NSWindow, _ text: String) async {
        for c in text { for kind in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: String(c), charactersIgnoringModifiers: String(c), isARepeat: false, keyCode: c == "\r" ? 36 : c == "\u{1b}" ? 53 : 0) { window.sendEvent(e) } } }
        await settle()
    }
    private static func photo(_ window: NSWindow, _ name: String) {
        guard let pictures else { return }
        shots += 1; Shots.shoot(window, "click-\(String(format: "%02d", shots))-\(name)", pictures)
    }

    /// The window is never in front here, so without this its first click would only be spent on bringing it forward.
    private final class Host<Content: View>: NSHostingView<Content> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

    static func ready() { for name in ["AXManualAccessibility", "AXEnhancedUserInterface"] { (NSApp as NSObject).perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: name) } }
    static func probe(_ w: NSWindow, _ how: String) async {
        if how.contains("set") { for name in ["AXManualAccessibility", "AXEnhancedUserInterface"] where !how.contains("only") || how.contains(name.dropFirst(2).prefix(6)) { (NSApp as NSObject).perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: name) } }
        if how.contains("walk") { _ = things(w) }
        if how.contains("back") { let ok = await click(w, "Back"); print("back", ok) }
        if how.contains("side") { let ok = await click(w, "Video"); print("side", ok) }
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
        func offScreen(_ size: NSSize, _ style: NSWindow.StyleMask, _ view: some View) -> NSWindow {
            let made = Shots.Aside(contentRect: .init(origin: .init(x: -4000, y: 200), size: size), styleMask: style, backing: .buffered, defer: false), host = Host(rootView: view.environmentObject(model).environment(\.controlActiveState, .key))
            made.isReleasedWhenClosed = false; made.toolbarStyle = .unified; made.titlebarAppearsTransparent = true; host.sizingOptions = []; host.sceneBridgingOptions = [.toolbars, .title]
            made.contentView = host; made.setFrameOrigin(.init(x: -4000, y: 200)); made.orderFrontRegardless()
            return made
        }
        let window = offScreen(.init(width: 1060, height: 720), [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], WindowView())
        app.aside = window
        await settle(600)
        // SwiftUI names what's on screen only once something asks for it. This asks, for this app alone.
        for name in ["AXManualAccessibility", "AXEnhancedUserInterface"] { (NSApp as NSObject).perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: name) }
        photo(window, "home")
        guard await wait(3, { !things(window).isEmpty }) else { check(false, "Nothing on screen has a name"); return 1 }

        // Every tool is in its category, opens, and Back returns.
        for tool in Tools.working {
            if tool.id == "ask" { continue }
            guard await click(window, tool.category.title) else { continue }
            check(model.place == .category(tool.category), "Window: the sidebar shows \(tool.category.title)")
            if let only = ProcessInfo.processInfo.environment["PK_ONLY"], !only.split(separator: ",").contains(where: { $0 == tool.id }) { continue }
            guard await click(window, tool.name, last: true) else { continue }
            let opened = await wait(2) { model.openTool?.id == tool.id }; check(opened, "Window: clicking \(tool.name) opens it")
            photo(window, tool.id)
            // The Developer panel opens straight from the sidebar, so there is no page behind it to go back to.
            if tool.panel != nil || tool.id == "developer" { check(!things(window).contains { $0.label == "Back" && $0.role == "AXButton" }, "Window: \(tool.name) has no Back"); model.openTool = nil }
            else if await click(window, "Back") { let left = await wait(3) { model.openTool == nil }; check(left, "Window: Back from \(tool.name)") } else { model.openTool = nil }
        }

        // Change a setting, convert, and take it back.
        model.attached = [photo1]; model.presets = ["format": .text("heic")]; app.showWindow(Tools.find("convert-images")); await settle(400)
        _ = await click(window, "Convert")
        let made = { (try? FileManager.default.contentsOfDirectory(atPath: out.path)) ?? [] }
        check(await wait { made() == ["Harbour.heic"] }, "Window: Convert Images makes a HEIC. \(made())")
        photo(window, "converted")
        _ = await click(window, "Undo")
        check(await wait(4) { made().isEmpty }, "Window: Undo takes it back. \(made())")

        // Screenshots: look, keep one, remove the rest, undo.
        app.showWindow(Tools.find("screenshot-sweep")); await settle()
        let desk = root.appendingPathComponent("Desktop"), before = (try? FileManager.default.contentsOfDirectory(atPath: desk.path).sorted()) ?? []
        check(await wait { sees(window, "Move to Trash") }, "Screenshot Sweep shows what it found"); await settle(500); photo(window, "sweep")
        let sweep = CleanUp.shared.sweep; check(!sweep.review.visible.isEmpty && sweep.review.picked.isEmpty, "Screenshot Sweep starts with nothing picked")
        _ = await click(window, "Pick Old Ones")
        await remove(window, desk, before, "Screenshot Sweep")

        // Clean Up opens with what it found, and a tick changes the total.
        if await click(window, "Clean Up"), await click(window, "Suggested") {
            check(await wait { CleanUp.shared.tab == "free-up-space" && sees(window, "Move to Trash") }, "Clean Up opens with what it found"); photo(window, "clean-up")
            if case .ready(let review, _) = CleanUp.shared.free.state, let first = review.picked.first {
                let total = review.total
                _ = await click(window, "Remove \(first.url.lastPathComponent)"); let less = await wait(2) { review.total == total - first.size }; check(less, "Clean Up: unticking a file takes it off the total. \(total) less \(first.size) is \(review.total)")
                _ = await click(window, "Remove \(first.url.lastPathComponent)"); let back = await wait(2) { review.total == total }; check(back, "Clean Up: ticking it puts it back. \(review.total)")
            } else { check(false, "Clean Up: nothing was found") }
        }

        // Duplicates, started the way Finder starts them.
        let twin = root.appendingPathComponent("Downloads/App one copy.dmg"); try? FileManager.default.copyItem(at: root.appendingPathComponent("Downloads/App one.dmg"), to: twin)
        let downloads = twin.deletingLastPathComponent(), listed = (try? FileManager.default.contentsOfDirectory(atPath: downloads.path).sorted()) ?? []
        model.perform("tool:find-duplicates", on: [downloads.path]); await settle()
        check(await wait { sees(window, "Keep One of Each") }, "Find Duplicates finds the copy"); photo(window, "duplicates")
        _ = await click(window, "Keep One of Each")
        await confirm(window, downloads, listed, "Find Duplicates")

        // Search opens over the page, understands plain words, and Return opens what it found.
        app.showWindow(nil); model.go(.home); await settle()
        if await click(window, "Search or ask") {
            check(await wait(3) { things(window).contains { $0.role == "AXTextField" } }, "Search: the field opens")
            if let field = things(window).first(where: { $0.role == "AXTextField" }) { await press(window, field.frame) }
            await type(window, "heic to jpg")
            check(await wait(3) { sees(window, "to JPEG") }, "Search: “heic to jpg” finds Convert Images"); photo(window, "search")
            await type(window, "\r")
            check(await wait(3) { model.openTool?.id == "convert-images" && !model.searching }, "Search: Return opens it. \(model.openTool?.id ?? "nothing")")
        }

        // The panel from the menu bar.
        model.openTool = nil; model.attached = []
        let panel = offScreen(.init(width: 348, height: 560), .borderless, PanelView(queue: model.queue) { app.showWindow($0) }); await settle(500)
        photo(panel, "panel")
        if await click(panel, "Compress Video") { let opened = await wait(2) { model.openTool?.id == "compress-video" }; check(opened, "Panel: clicking a tool opens it in the window") }
        model.attached = [photo1]; await settle(400); photo(panel, "panel-file")
        _ = await click(panel, "JPEG")
        let beside = photo1.deletingPathExtension().appendingPathExtension("jpg")
        check(await wait { FileManager.default.fileExists(atPath: beside.path) }, "Panel: a dropped picture converts beside the original")
        await rules(root)
        return failures == 0 ? 0 : 1
    }

    /// A rule running as it does in the real app: macOS's own file events, the app's own wiring, and the notice under the real menu bar icon.
    private static func rules(_ root: URL) async {
        let rules = RulesModel.shared, notice = RuleNotice.shared, disk = FileManager.default, down = root.appendingPathComponent("Rule Downloads", isDirectory: true), papers = root.appendingPathComponent("Rule Papers", isDirectory: true)
        for folder in [down, papers] { try? disk.createDirectory(at: folder, withIntermediateDirectories: true) }
        await rules.use(root, place: root.appendingPathComponent("Rules", isDirectory: true)) { _ in throw CocoaError(.featureUnsupported) }; rules.start(); await settle(500)
        rules.draft = .init(rule: Rule(words: "put new PDFs in Rule Papers", name: "Papers", folders: [down], match: .init(kinds: [.pdf]), action: .move(to: papers, makes: false)), words: "put new PDFs in Rule Papers")
        rules.turnOn(); check(await wait(4) { rules.state.rules.count == 1 && rules.draft == nil }, "Rules: a rule turns on. \(rules.note ?? "")")
        let was = NSWorkspace.shared.frontmostApplication?.processIdentifier
        try? Data("made up".utf8).write(to: down.appendingPathComponent("lease.pdf"))
        let moved = await wait(15) { disk.fileExists(atPath: papers.appendingPathComponent("lease.pdf").path) && notice.pane?.isVisible == true }; check(moved, "Rules: a new file is moved, and the notice appears"); await settle(400)
        if let pane = notice.pane, let (icon, screen) = notice.anchor() {
            let gap = icon.minY - pane.frame.maxY; photo(pane, "rule-notice")
            check(gap >= 0 && gap < 20 && screen.frame.contains(pane.frame) && abs(pane.frame.midX - icon.midX) < pane.frame.width, "Rules: the notice sits right under the menu bar icon. Gap \(Int(gap)), \(Int(pane.frame.midX - icon.midX)) to the side")
            check(!pane.isKeyWindow && NSWorkspace.shared.frontmostApplication?.processIdentifier == was, "Rules: the notice takes neither the keyboard nor the front")
            if await click(pane, "Undo") { let back = await wait(6) { disk.fileExists(atPath: down.appendingPathComponent("lease.pdf").path) && !disk.fileExists(atPath: papers.appendingPathComponent("lease.pdf").path) }; check(back, "Rules: one click on Undo in the notice puts it back") }
        } else { check(false, "Rules: no notice, or no menu bar icon to put it under") }
        // Naming, with Apple's own model, all the way from a file landing to Undo.
        if rules.namingProblem == nil {
            let downloads = root.appendingPathComponent("Downloads", isDirectory: true), file = downloads.appendingPathComponent("document(3).txt"); try? disk.createDirectory(at: downloads, withIntermediateDirectories: true)
            notice.hide(); rules.nameDownloads(true); check(await wait(4) { rules.naming?.isPaused == false }, "Naming: one switch turns it on. \(rules.note ?? "")")
            try? Data("INVOICE no. 4471\nAkerlund Boat Repairs\nNew mast, 12,000 kronor. Due 14 March 2027.".utf8).write(to: file)
            let named = await wait(30) { !disk.fileExists(atPath: file.path) && notice.pane?.isVisible == true && rules.deeds.first?.text.contains("Akerlund") == true }; check(named, "Naming: a new file gets a name from its words. \(rules.deeds.first?.text ?? "nothing")"); await settle(400)
            if let pane = notice.pane { photo(pane, "naming-notice"); if await click(pane, "Undo") { let back = await wait(6) { disk.fileExists(atPath: file.path) }; check(back, "Naming: one click on Undo gives the old name back") } }
        }
        await rules.stop(); notice.hide()
    }

    private static func remove(_ window: NSWindow, _ folder: URL, _ before: [String], _ name: String) async {
        _ = await click(window, "Move to Trash")
        await confirm(window, folder, before, name)
    }
    private static func confirm(_ window: NSWindow, _ folder: URL, _ before: [String], _ name: String) async {
        let now = { (try? FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()) ?? [] }
        _ = await wait(3) { window.attachedSheet != nil }; await settle(400)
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
