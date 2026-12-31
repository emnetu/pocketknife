#if DEBUG
import AppKit
import AVFoundation
import Core
import CryptoKit
import PDFKit
import Registry
import SwiftUI

/// Says it's the active window, so drags reach it without the app coming to the front of the real screen.
private final class CheckWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}

/// Takes a first drag while the app is in the background, which a window normally leaves for the active app.
private final class CheckHost: NSHostingView<AnyView> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

/// Opens the screens of tools that don't go through the queue, fills them in, and reads back what they show.
/// PK_FIXTURE=folder Pocketknife --self-check --screens [PICTURES]
@MainActor enum ScreenCheck {
    private static var failures = 0
    private static func check(_ ok: Bool, _ what: String) { print(ok ? "PASS" : "FAIL", what); fflush(stdout); if !ok { failures += 1 } }

    /// Some controls answer with something other than text, so this looks before it believes them.
    private static func read(_ thing: AnyObject, _ what: String) -> String? {
        guard let thing = thing as? NSObject, thing.responds(to: NSSelectorFromString(what)) else { return nil }
        let value = thing.value(forKey: what)
        return value as? String ?? (value as? NSAttributedString)?.string
    }
    /// Everything the screen says, as VoiceOver would read it.
    static func words(_ window: NSWindow) -> [String] {
        var said: [String] = [], left: [AnyObject] = window.contentView.map { [$0] } ?? [], seen = 0
        while let next = left.popLast(), seen < 4_000 {
            seen += 1
            // macOS refuses to read a password field aloud by throwing, which would end the check without a word.
            if next is NSSecureTextField || (next.accessibilitySubrole?() as NSAccessibility.Subrole??)??.rawValue == "AXSecureTextField" { said.append("Password field"); continue }
            for text in ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap({ read(next, $0) }) where !text.isEmpty { said.append(text) }
            left += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            // A list hands its rows over only to something really listening, so they're read from the table itself.
            if let list = next as? NSTableView { list.enumerateAvailableRowViews { row, _ in left.append(row) } }
            if let row = next as? NSTableRowView { left += row.subviews }
        }
        return said
    }
    private static func editors(_ window: NSWindow) -> [NSTextView] {
        var found: [NSTextView] = [], left = window.contentView.map { [$0] } ?? []
        while !left.isEmpty { let view = left.removeFirst(); if let t = view as? NSTextView, t.isEditable { found.append(t) }; left += view.subviews }
        return found.sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
    }
    private static func sees(_ window: NSWindow, _ text: String, seconds: Double = 6) async -> Bool {
        let end = Date.now + seconds
        while .now < end { if words(window).contains(where: { $0.contains(text) }) { return true }; try? await Task.sleep(for: .milliseconds(50)) }
        return false
    }
    /// Presses a control the way VoiceOver does.
    @discardableResult private static func press(_ window: NSWindow, _ label: String) async -> Bool {
        let end = Date.now + 4, isDialog = window.sheetParent != nil
        while .now < end {
            var left: [AnyObject] = window.contentView.map { [$0] } ?? [], seen = 0
            while let next = left.popLast(), seen < 4_000 {
                seen += 1
                // A list names its rows only through the rows themselves.
                if let list = next as? NSTableView { left += (0..<list.numberOfRows).compactMap { list.view(atColumn: 0, row: $0, makeIfNecessary: false) }; continue }
                let role = (next.accessibilityRole?() as NSAccessibility.Role??)??.rawValue ?? ""
                if ["AXButton", "AXCheckBox", "AXLink"].contains(role), [read(next, "accessibilityLabel"), read(next, "accessibilityTitle")].contains(label), next.isAccessibilityEnabled?() ?? true, let done = next.accessibilityPerformPress?() {
                    // A dialog's button closes the dialog and can say no even though it worked.
                    if done || isDialog { return true }
                }
                left += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            try? await Task.sleep(for: .milliseconds(60))
        }
        check(false, "No “\(label)” to press. There is: \(words(window).suffix(25))"); return false
    }
    private static func open(_ window: NSWindow, _ id: String, _ files: [URL] = []) async {
        let model = AppModel.shared
        model.openTool = nil; model.attached = files; model.openTool = Tools.find(id)
        window.contentView = CheckHost(rootView: AnyView(WindowView().environmentObject(model))); window.orderBack(nil)
        try? await Task.sleep(for: .milliseconds(150))
    }
    private static func photo(_ window: NSWindow, _ name: String, _ folder: URL?) {
        guard let folder, let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
    }

    private static func mac(_ window: NSWindow, _ root: URL, _ pictures: URL?) async {
        // Each screen opens and says what it should. Nothing here changes a setting of this Mac.
        let shows = ["slow-mac": "Processor, ", "battery-health": "Charge cycles", "network-speed": "Apple's servers", "disk-speed": "1 GB file", "keep-awake": "Keep the screen on too", "eject-disks": "ejected", "wifi-qr": "Get the Saved One", "clipboard-history": "Remember what I copy", "uninstall-app": "Choose an app", "presentation-mode": "Presenting", "clean-keyboard": "Turn the Keyboard Off",
                     "dead-pixels": "Fills the screen", "startup-items": "from your next login", "damaged-app": "marks apps from the internet", "reset-permissions": "ask again about an app", "hidden-settings": "Show hidden files", "display-control": "Every size", "mouse-fixes": "The trackpad keeps"]
        let only = ProcessInfo.processInfo.environment["PK_ONLY"]
        for tool in Tools.ready where tool.engine == .mac && (only == nil || tool.id == only) {
            guard let text = shows[tool.id] else { check(false, "\(tool.name) has no screen check"); continue }
            await open(window, tool.id)
            let ok = await sees(window, text, seconds: 10)
            check(ok, "Screen, \(tool.name)" + (ok ? "" : ": \(words(window).suffix(20))")); photo(window, tool.id, pictures)
        }
        if only == nil || only == "slow-mac" { await slow(window, pictures) }
        if only == nil || only == "startup-items" { await startup(window, pictures) }
        guard only == nil else { return }
        let mac = MacModel.shared
        await open(window, "keep-awake"); await press(window, "Keep Awake")
        let awake = await sees(window, "Awake until"); check(awake && mac.isAwake, "Keep Awake starts"); await press(window, "Turn Off"); check(!mac.isAwake, "Keep Awake ends")
        await open(window, "disk-speed"); await press(window, "Start")
        let measured = await sees(window, "MB/s", seconds: 40); check(measured, "Disk Speed Test finishes: \(words(window).filter { $0.contains("MB/s") })"); photo(window, "disk-speed-done", pictures)
        // Over in an instant: this Mac's real screen is covered while it runs.
        mac.present(true); let covered = NSApp.windows.filter { $0.isVisible && $0.level.rawValue == Int(CGWindowLevelForKey(.desktopIconWindow)) + 1 }.count; mac.present(false)
        check(covered == NSScreen.screens.count && !mac.isPresenting, "Presentation Mode covers \(covered) desktops, then uncovers them")
        PixelTest.shared.start(); let screens = PixelTest.shared.windows.count; for _ in PixelTest.colors { PixelTest.shared.next() }
        check(screens == NSScreen.screens.count && PixelTest.shared.windows.isEmpty, "Dead Pixel Test shows each colour, then closes")

        // A made-up app: held back, let through, then uninstalled and brought back.
        let app = root.appendingPathComponent("Applications/Harbour.app"), settings = root.appendingPathComponent("Library/Preferences/com.example.harbour.plist"), files = FileManager.default
        try? files.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true); try? files.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "com.example.harbour", "CFBundleExecutable": "run", "CFBundlePackageType": "APPL"]
        try? PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist")); try? Data("#!/bin/sh\n".utf8).write(to: app.appendingPathComponent("Contents/MacOS/run")); try? Data(count: 9_000).write(to: settings)
        _ = "0083;00000000;Safari;".withCString { setxattr(app.path, "com.apple.quarantine", $0, 21, 0, 0) }
        await open(window, "damaged-app", [app])
        let told = await sees(window, "Nobody has signed this app"); check(told, "Fix “App Is Damaged” explains"); photo(window, "damaged-app-held", pictures)
        await press(window, "Let “Harbour” through")
        let asked = await waitFor { window.attachedSheet != nil }; check(asked && getxattr(app.path, "com.apple.quarantine", nil, 0, 0, 0) > 0, "It asks before changing anything")
        if let sheet = window.attachedSheet { await press(sheet, "Let It Through") }
        let through = await waitFor { getxattr(app.path, "com.apple.quarantine", nil, 0, 0, 0) < 0 }; check(through, "Then lets this one app through")
        await open(window, "uninstall-app", [app])
        let listed = await sees(window, "com.example.harbour.plist"); check(listed, "Uninstall App lists the app and its files"); photo(window, "uninstall-app-list", pictures)
        await press(window, "Move to Trash")
        let confirming = await waitFor { window.attachedSheet != nil }; check(confirming && files.fileExists(atPath: app.path), "It asks before moving anything")
        if let sheet = window.attachedSheet { photo(sheet, "uninstall-app-confirm", pictures); await press(sheet, "Move to Trash") }
        let gone = await waitFor { !files.fileExists(atPath: app.path) && !files.fileExists(atPath: settings.path) }; check(gone, "Uninstall App moves them to the Trash")
        await press(window, "Undo")
        let back = await waitFor { files.fileExists(atPath: app.path) && files.fileExists(atPath: settings.path) }; check(back, "Undo brings them back")
    }
    /// Login Items, with made-up items. Nothing of this Mac's own is read or switched.
    private static func startup(_ window: NSWindow, _ pictures: URL?) async {
        let model = StartupModel.shared; defer { model.stage([]) }
        func state(_ name: String) -> StartupUse.State? { model.report?.all.first { $0.name == name }?.state }
        func order() -> [String] { StartupReport.sort(model.report?.kept ?? [], by: model.order).map(\.name) }
        let kept = model.order; defer { model.order = kept }; model.order = .memory
        Fixtures.startup(); await open(window, "startup-items")
        let told = await sees(window, "3 you don’t seem to use"); check(told, "Login Items: what nobody uses comes first"); photo(window, "startup-items-made-up", pictures)
        let why = await sees(window, "You last opened Harbour 5 months ago."); check(why, "Login Items: each one says why")
        check(order().first == "Music" && order().last == "Slate Updater", "Login Items: the most memory first, what isn’t running last: \(order())")
        model.order = .processor; check(order().first == "Meadow", "Login Items: or the most processor first")
        check(state("Harbour Helper") == .on, "Login Items: nothing is turned off before a click")
        await press(window, "Turn off Harbour Helper"); let off = await waitFor { state("Harbour Helper") == .off }; check(off && state("Chess") == .on && state("Lantern Updater") == .on, "Login Items: Turn Off switches that one only")
        let said = await sees(window, "won’t start at your next login"); check(said, "Login Items: says when it counts"); photo(window, "startup-items-off", pictures)
        await press(window, "Undo"); let back = await waitFor { state("Harbour Helper") == .on }; check(back, "Login Items: Undo turns it back on")
        await press(window, "macOS didn’t start 2 others"); let rest = await sees(window, "Pebble Agent"); check(rest, "Login Items: what macOS didn’t start is listed apart")
        Fixtures.startup(unused: false); let calm = await sees(window, "Do you need these at startup?"); check(calm, "Login Items: with no clear case it leads with the heaviest, as a choice"); photo(window, "startup-items-choice", pictures)
        let soon = await sees(window, "two weeks of use"); check(soon, "Login Items: says when suggestions get better")
        await press(window, "Turn off Meadow"); let chosen = await waitFor { state("Meadow") == .off }; check(chosen && state("Music") == .on, "Login Items: a choice switches that one only")
        await press(window, "Undo"); let returned = await waitFor { state("Meadow") == .on }; check(returned, "Login Items: and can be undone")
    }
    /// What's Slowing My Mac, with real programs that are all started here, seen as if three hours had gone by. It can't see or quit anything else.
    private static func slow(_ window: NSWindow, _ pictures: URL?) async {
        let slow = SlowModel.shared, files = FileManager.default, folder = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("slow-\(UUID().uuidString)")
        var pids: [String: Int32] = [:]
        defer { for pid in pids.values { kill(pid, SIGKILL) }; try? files.removeItem(at: folder); slow.rehearsal = .init(); slow.unstage() }
        guard let python = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"].first(where: { files.isExecutableFile(atPath: $0) }) else { check(false, "Slow Mac: no Python to pretend with"); return }
        let wait = "time.sleep(300)", listen = "s=socket.socket();s.bind(('127.0.0.1',0));s.listen()\ntime.sleep(300)"
        for (script, project, code) in [("vite.py", "old-shop", listen), ("webpack.py", "old-shop", "signal.signal(signal.SIGTERM, signal.SIG_IGN)\n" + wait), ("notes-mcp.py", "old-notes", wait), ("webhook_listener.py", "hooks", listen), ("next.py", "shop", listen)] {
            let root = folder.appendingPathComponent(project), file = root.appendingPathComponent(script), note = root.appendingPathComponent("\(script).pid"), old = Date.now - 30 * 86_400
            try? files.createDirectory(at: root, withIntermediateDirectories: true); try? Data("{}".utf8).write(to: root.appendingPathComponent("package.json"))
            // It says it's there once it's fully set up, just before its last line.
            var lines = code.split(separator: "\n").map(String.init); let last = lines.removeLast()
            try? Data("import os,signal,socket,time\n\(lines.joined(separator: "\n"))\nopen(\(String(reflecting: note.path)),'w').write(str(os.getpid()))\n\(last)\n".utf8).write(to: file)
            // Its starter goes away at once, as when an agent or an editor quits.
            let shell = Process(); shell.executableURL = URL(fileURLWithPath: "/bin/sh"); shell.currentDirectoryURL = root; shell.arguments = ["-c", "\(python) '\(file.path)' </dev/null >/dev/null 2>&1 &"]; shell.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(), "XPC_SERVICE_NAME": "0"]
            do { try shell.run() } catch { check(false, "Slow Mac: \(error)"); return }; shell.waitUntilExit()
            _ = await waitFor(30) { pids[script] = (try? String(contentsOf: note, encoding: .utf8)).flatMap(Int32.init); return pids[script] != nil }
            try? files.removeItem(at: note); for path in [file, root.appendingPathComponent("package.json")] { try? files.setAttributes([.modificationDate: old], ofItemAtPath: path.path) }
        }
        check(pids.count == 5, "Slow Mac: five made-up programs run"); func alive(_ s: String) -> Bool { pids[s].map { kill($0, 0) == 0 } ?? false }
        slow.unstage(); slow.rehearsal = .init(pids: Set(pids.values), later: 3 * 3600, open: [folder.appendingPathComponent("shop").path])
        window.contentView = CheckHost(rootView: AnyView(EmptyView())); await open(window, "slow-mac")
        let found = await sees(window, "3 leftovers you can quit", seconds: 12); check(found, "Slow Mac: the three left over are ticked. \(slow.list.map { "\($0.name): \($0.group), \($0.reason)" })"); photo(window, "slow-mac-summary", pictures)
        await press(window, "See All 5 Programs"); let listed = await sees(window, "Running on purpose"); check(listed, "Slow Mac: Review shows everything in its groups"); photo(window, "slow-mac-list", pictures)
        // Untick one, and it stays.
        let keep = slow.list.first { $0.root.pid == pids["notes-mcp.py"] }?.name ?? "?"; await press(window, "Quit \(keep)"); let two = await waitFor { slow.chosen.count == 2 }; check(two, "Slow Mac: unticking \(keep) keeps it")
        await press(window, "Free Up"); let done = await sees(window, "Quit 2 programs", seconds: 15); check(done, "Slow Mac: says what was quit"); let forced = await sees(window, "had stopped answering"); check(forced, "Slow Mac: says what had to be forced"); photo(window, "slow-mac-done", pictures)
        check(!alive("vite.py") && !alive("webpack.py"), "Slow Mac: both ticked leftovers are gone")
        check(alive("notes-mcp.py") && alive("webhook_listener.py") && alive("next.py"), "Slow Mac: the one kept, the webhook listener and the open project’s server still run")
        // What runs on purpose asks first, and only that one goes.
        let hook = slow.list.first { $0.root.pid == pids["webhook_listener.py"] }?.name ?? "?"; await press(window, "Quit \(hook)…"); let asked = await waitFor { window.attachedSheet != nil }; check(asked && alive("webhook_listener.py"), "Slow Mac: \(hook) is asked about first")
        if let sheet = window.attachedSheet { await press(sheet, "Quit \(hook)") }; let gone = await waitFor(10) { !alive("webhook_listener.py") }; check(gone && alive("next.py") && alive("notes-mcp.py"), "Slow Mac: then only it goes")
        _ = await waitFor(10) { slow.step != .quitting }
        // The card shows only while memory is tight.
        for (state, shown) in [(Fixtures.Slow.calm, false), (.memory, true)] {
            Fixtures.slow(state); window.contentView = CheckHost(rootView: AnyView(PanelView(queue: AppModel.shared.queue, open: { _ in }).environmentObject(AppModel.shared))); let there = await sees(window, "Memory is running low", seconds: shown ? 6 : 1)
            check(there == shown, "Slow Mac: the menu bar card is \(shown ? "there when memory is low" : "away when it isn’t")")
        }
        AppModel.shared.openTool = nil
    }
    private static func waitFor(_ seconds: Double = 6, _ done: () -> Bool) async -> Bool { let end = Date.now + seconds; while !done(), .now < end { try? await Task.sleep(for: .milliseconds(40)) }; return done() }

    // MARK: Editors

    /// Finds something by the start of its name, in the window's own coordinates.
    static func place(_ window: NSWindow, _ label: String) async -> CGRect? {
        let end = Date.now + 8
        while .now < end {
            var left: [AnyObject] = window.contentView.map { [$0] } ?? [], seen = 0
            while let next = left.popLast(), seen < 4_000 {
                seen += 1
                if read(next, "accessibilityLabel")?.hasPrefix(label) == true, let frame = next.accessibilityFrame?(), frame.width > 0 { return window.convertFromScreen(frame) }
                left += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            try? await Task.sleep(for: .milliseconds(60))
        }
        check(false, "No “\(label)” on screen. There is: \(words(window).suffix(25))"); return nil
    }
    /// A real press, drag and release, given to this window alone.
    static func drag(_ window: NSWindow, _ from: CGPoint, _ to: CGPoint) async {
        func send(_ type: NSEvent.EventType, _ at: CGPoint) { if let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(e) } }
        // The split view holds a view of its own that refuses a first press while the app is behind others, as this one always is.
        if let hit = window.contentView?.superview?.hitTest(from) {
            let yes: @convention(block) (AnyObject, NSEvent?) -> Bool = { _, _ in true }
            class_replaceMethod(Swift.type(of: hit), #selector(NSView.acceptsFirstMouse(for:)), imp_implementationWithBlock(yes), "c@:@")
        }
        send(.leftMouseDown, from); try? await Task.sleep(for: .milliseconds(30))
        for i in 1...6 { let t = Double(i) / 6; send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)); try? await Task.sleep(for: .milliseconds(16)) }
        send(.leftMouseUp, to); try? await Task.sleep(for: .milliseconds(80))
    }
    /// Presses Save and waits for the file.
    private static func saved(_ window: NSWindow, _ id: String, _ button: String = "Save a Copy") async -> URL? {
        let before = Set(AppModel.shared.queue.jobs.map(\.id))
        await press(window, button)
        var job: Job? { AppModel.shared.queue.jobs.first { $0.tool.id == id && !before.contains($0.id) } }
        _ = await waitFor(40) { job.map { !$0.isActive } ?? false }
        check(job?.state == .done, "\(Tools.find(id)?.name ?? id): \(job?.detail ?? "nothing started. \(AppModel.shared.notice ?? "")")")
        return job?.outputs.first?.url
    }
    private static func shade(_ url: URL, _ x: Double, _ y: Double) -> Double {
        guard let data = try? Data(contentsOf: url), let bits = NSBitmapImageRep(data: data) else { return -1 }
        let color = bits.colorAt(x: Int(x * Double(bits.pixelsWide)), y: Int(y * Double(bits.pixelsHigh)))
        return Double(color?.usingColorSpace(.sRGB)?.brightnessComponent ?? -1)
    }

    private static func editing(_ window: NSWindow, _ root: URL, _ pictures: URL?) async {
        window.setContentSize(.init(width: 1080, height: 720))
        // Three pages: a cover, one with something to hide and a form to fill in, and an end.
        let paper = root.appendingPathComponent("Lease.pdf"), picture = root.appendingPathComponent("Shot.png"), clip = root.appendingPathComponent("Clip.mp4"), song = root.appendingPathComponent("Song.m4a")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        if let c = CGContext(paper as CFURL, mediaBox: &box, nil) {
            for lines in [["Lease"], ["Name", "Door code Seagull99"], ["The end"]] {
                c.beginPDFPage(nil); NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = .init(cgContext: c, flipped: false)
                for (i, line) in lines.enumerated() { (line as NSString).draw(at: .init(x: 72, y: 700 - i * 60), withAttributes: [.font: NSFont.systemFont(ofSize: 20)]) }
                NSGraphicsContext.restoreGraphicsState(); c.endPDFPage()
            }
            c.closePDF()
        }
        if let d = PDFDocument(url: paper) {
            let field = PDFAnnotation(bounds: .init(x: 160, y: 695, width: 260, height: 30), forType: .widget, withProperties: nil); field.widgetFieldType = .text; field.fieldName = "tenant"; field.font = .systemFont(ofSize: 16)
            d.page(at: 1)?.addAnnotation(field)
            // Built in full before it's saved, because it's read from the very file it replaces.
            try? d.dataRepresentation()?.write(to: paper)
        }
        let drawn = NSImage(size: .init(width: 800, height: 500), flipped: false) { r in NSColor(white: 0.95, alpha: 1).setFill(); r.fill(); ("A screenshot" as NSString).draw(at: .init(x: 60, y: 400), withAttributes: [.font: NSFont.systemFont(ofSize: 40)]); return true }
        try? drawn.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])?.write(to: picture)
        do {
            try await Helper.run(Helper.url("ffmpeg"), ["-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc2=s=640x360:d=4:r=30", "-f", "lavfi", "-i", "sine=d=4,volume='abs(sin(t*3))':eval=frame", "-c:v", "h264_videotoolbox", "-c:a", "aac", clip.path])
            try await Helper.run(Helper.url("ffmpeg"), ["-nostdin", "-v", "error", "-i", clip.path, "-vn", song.path])
        } catch { check(false, "Making a clip: \(error)") }
        let before = [paper, picture, clip, song].map { try? Data(contentsOf: $0) }

        let only = ProcessInfo.processInfo.environment["PK_ONLY"], wants = { (id: String) in only == nil || only == "editors" || only == id }
        if wants("mark-up") { await open(window, "mark-up", [picture]) }
        if wants("mark-up"), let r = await place(window, "Page 1") {
            await drag(window, .init(x: r.minX + r.width * 0.2, y: r.midY), .init(x: r.minX + r.width * 0.5, y: r.minY + r.height * 0.3))
            let marked = await sees(window, "1 marks"); check(marked, "Mark Up: an arrow is drawn"); photo(window, "mark-up", pictures)
            if let out = await saved(window, "mark-up") { check(shade(out, 0.5, 0.7) > 0 && (try? Data(contentsOf: out)) != before[1], "Mark Up: the copy has it") }
        }
        if wants("redact") { await open(window, "redact", [paper]) }
        if wants("redact"), await place(window, "Page 1") != nil {
            await press(window, "Find Emails, Phones and Cards"); let none = await sees(window, "Nothing like that"); check(none, "Redact: says when nothing was found")
            let start = await place(window, "Page 1") ?? .zero
            await press(window, "Next Page"); try? await Task.sleep(for: .milliseconds(400))
            let gone = await place(window, "Page 1") ?? .zero, next = await place(window, "Page 2") ?? .zero
            check(abs(gone.minY - next.maxY - 12) < 2 && gone.minY > start.minY + 200, "Redact: pages follow each other in one scroll. \(Int(gone.minY)) above \(Int(next.maxY))")
            // Reading on by scrolling, the page number keeps up.
            await ClickThrough.scroll(window, by: -300); let first = await sees(window, "Page 1 of 3", seconds: 2); photo(window, "redact-between", pictures)
            await ClickThrough.scroll(window, by: 300); let second = await sees(window, "Page 2 of 3", seconds: 2); check(first && second, "Redact: the page number follows the scroll")
            if let r = await place(window, "Page 2") {
                // Over the second line, by hand.
                await drag(window, .init(x: r.minX + r.width * 0.1, y: r.minY + r.height * 0.85), .init(x: r.minX + r.width * 0.6, y: r.minY + r.height * 0.79)); photo(window, "redact", pictures)
                if let out = await saved(window, "redact") { let words = PDFDocument(url: out)?.string ?? "Seagull99"; check(!words.contains("Seagull") && words.contains("The end"), "Redact: the words are gone from the copy") }
                for _ in 0..<3 { await press(window, "Zoom In") }; try? await Task.sleep(for: .milliseconds(400))
                let far = await place(window, "Page 2") ?? r; check(far.width > r.width * 1.8, "Redact: zooms in. \(Int(r.width)) to \(Int(far.width))")
                // Its place in the list brings it into view, however far in.
                await press(window, "Box on page 2"); try? await Task.sleep(for: .milliseconds(400)); photo(window, "redact-near", pictures)
                if let now = await place(window, "Page 2") {
                    let middle = CGPoint(x: now.minX + now.width * 0.35, y: now.minY + now.height * 0.82), area = CGRect(origin: .zero, size: window.frame.size)
                    check(area.insetBy(dx: 240, dy: 120).contains(middle), "Redact: the list brings a box into view. \(middle)")
                    // Drawn while zoomed in, it still lands where the mouse was.
                    await drag(window, .init(x: middle.x - 40, y: middle.y - 90), .init(x: middle.x + 60, y: middle.y - 130)); let two = await sees(window, "2 covered"); check(two, "Redact: a box drawn while zoomed in counts"); photo(window, "redact-near-two", pictures)
                }
                await press(window, "Whole Page"); try? await Task.sleep(for: .milliseconds(400))
                let all = await place(window, "Page 2") ?? .infinite; check(all.height < window.frame.height && all.height > 300, "Redact: shows the whole page. \(Int(all.height))"); photo(window, "redact-whole", pictures)
            }
        }
        let broken = paper.deletingLastPathComponent().appendingPathComponent("Broken.pdf"); try? Data("Not a PDF at all".utf8).write(to: broken)
        for id in ["redact", "fill-sign", "organize-pdf"] where wants(id) {
            await open(window, id, [broken]); let said = await sees(window, "can't be opened as a PDF"), again = await sees(window, "Choose Another File", seconds: 2), words = self.words(window)
            check(said && again && words.filter { $0.contains("can't be opened") }.count == 1 && !words.contains { ["Save a Copy", "Nothing covered yet"].contains($0) }, "\(Tools.find(id)?.name ?? id): a file that can't be opened says so once"); photo(window, "broken-\(id)", pictures)
        }
        if wants("organize-pdf") { await open(window, "organize-pdf", [paper]) }
        if wants("organize-pdf"), let r = await place(window, "Page 2, was page 2") {
            await drag(window, .init(x: r.midX, y: r.midY), .init(x: r.midX, y: r.midY)); let chosen = await sees(window, "1 of 3 chosen"); check(chosen, "Organize PDF: a click chooses a page")
            await press(window, "Turn Right"); await press(window, "Move Earlier"); photo(window, "organize-pdf", pictures)
            if let out = await saved(window, "organize-pdf"), let d = PDFDocument(url: out) { check(d.pageCount == 3 && d.page(at: 0)?.string?.contains("Seagull99") == true && d.page(at: 0)?.rotation == 90, "Organize PDF: the page moved and turned") }
            if let out = await saved(window, "organize-pdf", "Save Chosen as a New PDF") { check(PDFDocument(url: out)?.pageCount == 1, "Organize PDF: one page on its own") }
        }
        if wants("fill-sign") { await open(window, "fill-sign", [paper]) }
        if wants("fill-sign"), await place(window, "Page 1") != nil {
            await press(window, "Next Page"); try? await Task.sleep(for: .milliseconds(400))
            if let r = await place(window, "tenant") {
                // A click in a text field waits for a real mouse to let go, so this puts the cursor there directly.
                var left = window.contentView.map { [$0] } ?? [], field: NSTextField?
                while let view = left.popLast() { if let f = view as? NSTextField, f.isEditable, f.convert(f.bounds, to: nil).intersects(r.insetBy(dx: 4, dy: 4)) { field = f }; left += view.subviews }
                if let field, window.makeFirstResponder(field), let text = window.firstResponder as? NSTextView { text.insertText("Åse Reed", replacementRange: text.selectedRange()) } else { check(false, "Fill & Sign: the field can't be typed in") }
                photo(window, "fill-sign", pictures)
                if let out = await saved(window, "fill-sign") { let d = PDFDocument(url: out); check(d?.string?.contains("Reed") == true && d?.page(at: 1)?.annotations.isEmpty == true, "Fill & Sign: the answer is part of the page") }
            }
        }
        for (id, file) in [("trim-video", clip), ("trim-audio", song)] where wants(id) {
            await open(window, id, [file])
            let name = Tools.find(id)?.name ?? id
            guard let r = await place(window, "Start of part 1"), let e = await place(window, "End of part 1") else { continue }
            await drag(window, .init(x: r.midX, y: r.midY), .init(x: r.midX + (e.midX - r.midX) / 2, y: r.midY)); photo(window, id, pictures)
            if let out = await saved(window, id), let long = try? await AVURLAsset(url: out).load(.duration).seconds { check(abs(long - 2) < 0.25, "\(name): half is left, \(long) s") }
        }
        check(zip([paper, picture, clip, song], before).allSatisfy { (try? Data(contentsOf: $0)) == $1 }, "Editors: no original changed")
    }

    /// An out-of-date downloader, and the button that gets a new one. Both are pretend, and come from this Mac.
    private static func staleDownloader(_ window: NSWindow, _ root: URL, _ clip: URL, _ site: URL, _ port: Int, _ pictures: URL?) async {
        let files = FileManager.default, before = (Downloader.ytdlp, Downloader.deno, Downloader.place, Downloader.installed), old = root.appendingPathComponent("old-yt-dlp"), home = URL(string: "http://localhost:\(port)")!
        defer { (Downloader.ytdlp, Downloader.deno, Downloader.place, Downloader.installed) = before }
        func script(_ text: String, _ place: URL) { try? files.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true); try? Data("#!/bin/bash\n\(text)\n".utf8).write(to: place); chmod(place.path, 0o755) }
        // A film in three sizes, the way yt-dlp describes one.
        let sizes = "{\"formats\":[" + [("401", 3840, 2160, 701_544_095), ("299", 1920, 1080, 282_209_171), ("298", 1280, 720, 159_981_757)].map { "{\"format_id\":\"\($0.0)\",\"width\":\($0.1),\"height\":\($0.2),\"vcodec\":\"avc1\",\"acodec\":\"none\",\"filesize\":\($0.3)}" }.joined(separator: ",") + "]}"
        let stuck = "echo 'ERROR: [youtube] abc: The page needs to be reloaded.' >&2; exit 1"
        script("[ \"$1\" = --version ] && echo 2025.09.05 && exit; \(stuck)", old)
        for (id, version, text) in [("deno", "v2.9.10", "echo 'deno 2.9.10'"), ("yt-dlp", "2026.12.12", "[ \"$1\" = --version ] && echo 2026.12.12 && exit; case \"$*\" in *' -J '*sizes*) echo '\(sizes)'; exit;; *' -J '*) exit 1;; esac; case \"$*\" in *watch*) ;; *) \(stuck);; esac; while [ $# -gt 0 ]; do [ \"$1\" = -P ] && cp '\(clip.path)' \"$2/Harbour film.mp4\"; shift; done")] {
            let place = site.appendingPathComponent("\(id)/\(version)"), box = root.appendingPathComponent("box-\(id)"), zip = place.appendingPathComponent("\(id).zip")
            try? files.createDirectory(at: place, withIntermediateDirectories: true); script(text, box.appendingPathComponent(id))
            _ = try? await Helper.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-ck", box.path, zip.path])
            let sum = SHA256.hash(data: (try? Data(contentsOf: zip)) ?? Data()).map { String(format: "%02x", $0) }.joined(); try? Data("\(sum)  \(id).zip\n".utf8).write(to: place.appendingPathComponent("SUMS"))
        }
        Downloader.place = root.appendingPathComponent("Downloader"); Downloader.installed = []
        Downloader.ytdlp = Downloader.standIn("yt-dlp", at: home, version: "2026.12.12"); Downloader.deno = Downloader.standIn("deno", at: home, version: "v2.9.10")
        await open(window, "download-video"); type(window, "\(home)/"); await press(window, "Download"); let none = await sees(window, "Get It and Try Again", seconds: 15)
        check(none, "Download Video: without a downloader, it offers one\(none ? "" : ": \(words(window).prefix(12))")"); photo(window, "download-video-none", pictures)
        Downloader.installed = [old]
        await open(window, "download-video"); type(window, "https://example.com/watch"); await press(window, "Download"); let asks = await sees(window, "Update and Try Again", seconds: 15), all = words(window).joined(separator: " ")
        check(asks && all.contains("from September 2025") && !all.contains("reloaded"), "Download Video: an old downloader is explained in plain words\(asks ? "" : ": \(words(window).prefix(12))")"); photo(window, "download-video-old", pictures)
        await press(window, "Update and Try Again"); let saved = await sees(window, "Harbour film.mp4", seconds: 25)
        check(saved && Downloader.own(Downloader.ytdlp)?.version == "2026.12.12", "Download Video: one press updates it and saves the video\(saved ? "" : ": \(words(window).prefix(12))")"); photo(window, "download-video-updated", pictures)
        // The sizes this video really has take the place of the general ones, and what was picked last time still counts.
        Kept.store.set(1080, forKey: "download.quality"); defer { Kept.store.removeObject(forKey: "download.quality") }
        await open(window, "download-video"); let general = await sees(window, "Up to 1080p"); type(window, "https://example.com/watch?sizes"); let real = await sees(window, "1080p, 282", seconds: 15)
        check(general && real, "Download Video: the sizes this video has are offered\(general && real ? "" : ": \(words(window).prefix(12))")"); photo(window, "download-video-sizes", pictures)
        await press(window, "Download"); let told = await sees(window, "so it’s saved in", seconds: 25); check(told, "Download Video: it says which size was saved\(told ? "" : ": \(words(window).prefix(12))")"); photo(window, "download-video-saved", pictures)
        // One that's already the newest doesn't send people round in circles.
        await open(window, "download-video"); type(window, "https://example.com/other"); await press(window, "Download"); _ = await sees(window, "Update and Try Again", seconds: 15); await press(window, "Update and Try Again"); let ends = await sees(window, "even with the newest downloader", seconds: 15)
        check(ends && !words(window).contains("Update and Try Again"), "Download Video: when the newest can't either, it says so"); photo(window, "download-video-stuck", pictures)
    }

    private static func type(_ window: NSWindow, _ words: String) {
        var left = window.contentView.map { [$0] } ?? [], field: NSTextField?
        while let view = left.popLast() { if let f = view as? NSTextField, f.isEditable { field = f }; left += view.subviews }
        if let field, window.makeFirstResponder(field), let typed = window.firstResponder as? NSTextView { typed.insertText(words, replacementRange: NSRange(location: 0, length: typed.string.utf16.count)) } else { check(false, "No box to type in") }
    }

    /// Everything that starts from the screen or the web. The screen is stood in for by a picture, and the web by a server on this Mac.
    /// The microphone and the colour loupe need a person, so only their screens are opened.
    private static func capture(_ window: NSWindow, _ root: URL, _ pictures: URL?) async {
        let only = ProcessInfo.processInfo.environment["PK_ONLY"], tools = Tools.working.filter { $0.engine == .own && (only == nil || only == $0.id) }
        guard !tools.isEmpty else { return }
        let site = root.appendingPathComponent("Site", isDirectory: true), words = site.appendingPathComponent("words.png"), clip = site.appendingPathComponent("Trip.mp4"), stand = root.appendingPathComponent("stand-in")
        try? FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        let image = NSImage(size: .init(width: 700, height: 160), flipped: false) { box in NSColor.white.setFill(); box.fill(); NSAttributedString(string: "Harbour opens at nine", attributes: [.font: NSFont.systemFont(ofSize: 48)]).draw(at: .init(x: 30, y: 50)); return true }
        try? image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }?.write(to: words)
        try? Data("<title>Harbour news</title><h1>Open at nine</h1><img src=words.png>".utf8).write(to: site.appendingPathComponent("index.html"))
        try? Data("#!/bin/bash\ncp '\(words.path)' \"${@: -1}\"\n".utf8).write(to: stand); chmod(stand.path, 0o755)
        _ = try? await Helper.run(Helper.url("ffmpeg"), ["-v", "error", "-f", "lavfi", "-i", "testsrc2=s=320x180:r=25:d=2", "-c:v", "h264_videotoolbox", "-b:v", "500k", "-pix_fmt", "yuv420p", clip.path])
        Shot.program = stand; SpotPicker.shared.isQuiet = true
        let port = Int.random(in: 42_000...58_000), server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3"); server.arguments = ["-m", "http.server", "\(port)", "--bind", "127.0.0.1", "--directory", site.path]; server.standardError = FileHandle.nullDevice; server.standardOutput = FileHandle.nullDevice
        if tools.contains(where: { ["web-to-pdf", "download-video"].contains($0.id) }) { try? server.run(); for _ in 0..<60 { if (try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/words.png")!)) != nil { break }; try? await Task.sleep(for: .milliseconds(100)) } }
        let board = NSPasteboard.withUniqueName()
        Board.current = board
        defer { Shot.program = URL(fileURLWithPath: "/usr/sbin/screencapture"); SpotPicker.shared.isQuiet = false; if server.isRunning { server.terminate() }; Board.current = .general; board.releaseGlobally() }
        func made(_ part: String) -> URL? { (try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Results"), includingPropertiesForKeys: nil))?.first { $0.lastPathComponent.contains(part) } }
        for tool in tools {
            await open(window, tool.id, tool.id == "media-info" ? [clip] : [])
            switch tool.id {
            case "screenshot":
                await press(window, "Take Screenshot"); let ok = await sees(window, "Show in Finder"); check(ok && made("Screenshot 20") != nil && board.data(forType: .png) != nil, "Screenshot: saved and copied")
                await press(window, "Mark Up"); let next = await sees(window, "Save a Copy"); check(next, "Screenshot: opens in Mark Up"); await open(window, tool.id)
            case "capture-text": await press(window, "Choose Part of the Screen"); let ok = await sees(window, "Harbour opens at nine", seconds: 15); check(ok && board.string(forType: .string) == "Harbour opens at nine", "Capture Text: read and copied")
            case "coordinate-picker":
                await press(window, "Point at the Screen")
                if let glass = SpotPicker.shared.first, let view = glass.contentView {
                    func mouse(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent { NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: glass.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
                    let top = view.bounds.height
                    view.mouseDown(with: mouse(.leftMouseDown, .init(x: 100, y: top - 50))); view.mouseDragged(with: mouse(.leftMouseDragged, .init(x: 200, y: top - 90))); view.mouseUp(with: mouse(.leftMouseUp, .init(x: 300, y: top - 130)))
                    let ok = await sees(window, "100, 50, 200, 80"); check(ok && !SpotPicker.shared.isOpen, "Coordinate Picker: a drag gives its size\(ok ? "" : ": \(self.words(window).prefix(8))")")
                } else { check(false, "Coordinate Picker: nothing opened") }
            case "web-to-pdf":
                type(window, "http://localhost:\(port)/"); await press(window, "Save as PDF"); let ok = await sees(window, "Harbour news.pdf", seconds: 20); check(ok && made("Harbour news").flatMap { PDFDocument(url: $0)?.string }?.contains("Open at nine") == true, "Web Page to PDF: saved\(ok ? "" : ": \(self.words(window).prefix(8))")")
            case "download-video":
                type(window, "http://localhost:\(port)/Trip.mp4"); await press(window, "Download"); let ok = await sees(window, "Show in Finder", seconds: 25); check(ok && made("Trip") != nil, "Download Video: \(ok ? "saved" : "\(self.words(window).prefix(10))")")
                await staleDownloader(window, root, clip, site, port, pictures)
            case "media-info": let ok = await sees(window, "H.264, 320 × 180"); check(ok, "Media Info: says what's inside")
            default: let ok = await sees(window, tool.id == "record-audio" ? "Start Recording" : "Pick a Color"); check(ok, "\(tool.name): opens. Using it needs a person")
            }
            photo(window, tool.id, pictures)
        }
    }

    /// Renames and sorts files made for this, then puts them back.
    private static func moves(_ window: NSWindow, _ root: URL, _ pictures: URL?) async {
        let only = ProcessInfo.processInfo.environment["PK_ONLY"], folder = root.appendingPathComponent("Loose", isDirectory: true)
        guard only == nil || ["batch-rename", "organize-downloads"].contains(only) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let names = ["b.txt", "a.txt", "Song.mp3", "Half.crdownload"], files = names.map { folder.appendingPathComponent($0) }
        for file in files { try? Data(file.lastPathComponent.utf8).write(to: file) }
        func there() -> [String] { ((try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? []).sorted() }
        let before = there()
        if only != "organize-downloads" {
            await open(window, "batch-rename", Array(files.prefix(2)))
            await press(window, "Add number"); let shown = await sees(window, "b 01.txt"); check(shown && there() == before, "Batch Rename: new names are shown and nothing has changed yet")
            photo(window, "batch-rename", pictures); await press(window, "Rename 2 files"); let done = await sees(window, "2 files renamed")
            check(done && there() == ["Half.crdownload", "Song.mp3", "a 02.txt", "b 01.txt"], "Batch Rename: \(there())")
            await press(window, "Undo"); let back = await sees(window, "put back"); check(back && there() == before, "Batch Rename: Undo puts the names back")
            if Writer.macProblem == nil {
                let scan = root.appendingPathComponent("Scan 14.txt"); try? Data("Lease agreement between Åse Reed and Harbour Homes, starting June 2027. The rent is 9,400 kronor a month.".utf8).write(to: scan)
                await open(window, "batch-rename", [scan]); await press(window, "Suggest Names"); let ok = await sees(window, "Names from what’s in them", seconds: 25)
                let new = await sees(window, ", Lease ")
                // The list is worked out again after the names arrive, so it's waited for on its own.
                let said = words(window), right = ok && new && said.contains { $0.contains("Lease") && $0.contains(".txt") }; check(right, "Batch Rename: a name from inside. \(said.first { $0.contains("Scan 14.txt") } ?? "")" + (right ? "" : ". On screen: \(said.prefix(40))")); photo(window, "batch-rename-ideas", pictures)
            }
        }
        if only != "batch-rename" {
            await open(window, "organize-downloads", [folder]); let shown = await sees(window, "Documents"); check(shown && there() == before, "Organize Downloads: the plan is shown and nothing has moved yet")
            photo(window, "organize-downloads", pictures); await press(window, "Move 3 files"); let done = await sees(window, "3 files moved")
            check(done && there() == ["Audio", "Audio/Song.mp3", "Documents", "Documents/a.txt", "Documents/b.txt", "Half.crdownload"], "Organize Downloads: \(there())")
            await press(window, "Undo"); let back = await sees(window, "put back"); check(back && there() == before, "Organize Downloads: Undo puts everything back and leaves no folders")
        }
        check(files.allSatisfy { (try? String(contentsOf: $0, encoding: .utf8)) == $0.lastPathComponent }, "Moves: every file still holds its own words")
    }

    /// Organize My Mac on a made-up home folder, with a stand-in for the AI: see it, change it, say yes, take it back.
    private static func organize(_ window: NSWindow, _ root: URL, _ pictures: URL?) async {
        guard ProcessInfo.processInfo.environment["PK_ONLY"].map({ $0 == "organize-mac" }) ?? true else { return }
        let ai = AIModel.shared, organize = OrganizeModel.shared, stand = ai.stand, heard = Heard()
        guard let home = try? PretendHome.use(root.appendingPathComponent("Organize", isDirectory: true)) else { check(false, "Organize My Mac: no pretend home folder"); return }
        defer { ai.stand = stand; ai.alone = false; PretendHome.putBack() }
        let before = PretendHome.everything(in: home); func there(_ path: String) -> Bool { FileManager.default.fileExists(atPath: home.appendingPathComponent(path).path) }
        ai.stand = PretendHome.provider { heard.add($0) }; window.setContentSize(.init(width: 860, height: 560)); defer { window.setContentSize(.init(width: 1060, height: 720)) }
        await open(window, "organize-mac"); let opens = await sees(window, "Never what’s inside"); check(opens && heard.all.isEmpty && organize.map == nil, "Organize My Mac: opens without reading or sending anything, and says what it would send"); photo(window, "organize-mac", pictures)
        await press(window, "Suggest with Claude"); let shown = await sees(window, "Suggested by Claude", seconds: 15), count = organize.settled?.count ?? 0
        check(shown && count > 8 && PretendHome.everything(in: home) == before, "Organize My Mac: the plan is shown, \(count) moves, and nothing has moved yet"); photo(window, "organize-mac-plan", pictures)
        check(heard.all.first.map { !$0.data.contains(home.path) && !$0.data.contains("left-pad") && !$0.data.contains("com.example") } == true, "Organize My Mac: only names went out")
        window.setContentSize(.init(width: 1060, height: 1500)); try? await Task.sleep(for: .milliseconds(300))
        await press(window, "website, moved"); let why = await sees(window, "Three folders held your code"); check(why && organize.selected != nil, "Organize My Mac: picking something says why")
        organize.ask("What’s in here?", about: organize.selected ?? 0, with: ai.provider); let said = await sees(window, "small website"); check(said, "Organize My Mac: a question gets a short answer"); photo(window, "organize-mac-ask", pictures)
        await press(window, "Change budget.xlsx"); let fewer = await sees(window, "Move \(count - 1) Items"); check(fewer, "Organize My Mac: unticking leaves it out")
        organize.again(with: ai.provider, wish: "fewer folders"); let again = await sees(window, "Drop “fewer folders”", seconds: 10); check(again && !words(window).contains("Lisbon, new") && heard.all.last?.instructions.contains("fewer folders") == true, "Organize My Mac: a note makes a new plan"); let now = organize.settled?.count ?? 0
        await press(window, "Move \(now) Items…"); try? await Task.sleep(for: .milliseconds(500))
        if let sheet = window.attachedSheet { let asks = await sees(sheet, "on your disk?"), warns = await sees(sheet, ".zshrc"); check(asks && warns && PretendHome.everything(in: home) == before, "Organize My Mac: asks first, with the count and what still points at old places"); photo(sheet, "organize-mac-confirm", pictures); await press(sheet, "Move \(now) Items") } else { check(false, "Organize My Mac: no confirmation") }
        window.setContentSize(.init(width: 860, height: 560)); let done = await sees(window, "items moved", seconds: 15); check(done && there("Projects/website/.git/HEAD") && there("Projects/old-site") && !there("dev-projects") && there("Documents/Taxes 2023/w2.pdf") && there("Library/Preferences/com.example.plist"), "Organize My Mac: \(now) items moved"); photo(window, "organize-mac-done", pictures)
        await press(window, "Undo"); let back = await sees(window, "Everything is back where it was", seconds: 15); check(back && PretendHome.everything(in: home) == before, "Organize My Mac: Undo restores the original exactly")
        // With nothing connected.
        ai.stand = nil; ai.alone = true; let sent = heard.all.count
        await open(window, "organize-mac"); organize.startOver(); await press(window, "Suggest a Structure"); let rules = await sees(window, "Suggested structure", seconds: 15)
        check(rules && (organize.settled?.count ?? 0) > 4 && heard.all.count == sent && PretendHome.everything(in: home) == before, "Organize My Mac: works with nothing connected, and sends nothing"); photo(window, "organize-mac-rules", pictures)
    }

    /// Rules on a made-up home folder: a sentence, the card, a new file, the notice, Undo, a question, pause and delete.
    private static func rules(_ window: NSWindow, _ root: URL, _ pictures: URL?) async {
        guard ProcessInfo.processInfo.environment["PK_ONLY"].map({ $0 == "rules" }) ?? true else { return }
        let ai = AIModel.shared, rules = RulesModel.shared, notice = RuleNotice.shared, stand = ai.stand, heard = Heard()
        guard let (home, bin) = try? await PretendRules.use(root.appendingPathComponent("Rules", isDirectory: true)) else { check(false, "Rules: no pretend home folder"); return }
        rules.tell = { notice.show($0) }; notice.lasts = 4; window.setContentSize(.init(width: 1060, height: 1100))
        defer { ai.stand = stand; ai.alone = false; rules.tell = nil; notice.lasts = 6; notice.hide(); window.setContentSize(.init(width: 1060, height: 720)) }
        let before = PretendHome.everything(in: home), downloads = home.appendingPathComponent("Downloads"); func there(_ path: String) -> Bool { FileManager.default.fileExists(atPath: home.appendingPathComponent(path).path) }

        ai.stand = PretendRules.provider { heard.add($0) }
        await open(window, "rules"); let opens = await sees(window, "never what’s in your files"); check(opens && heard.all.isEmpty, "Rules: opens without sending anything, and says what it would send"); photo(window, "rules", pictures)
        rules.sentence = "Keep my Downloads tidy"; await press(window, "Make Rule with Claude"); let card = await sees(window, "Things right inside"), would = await sees(window, "Your other lease is there") || words(window).contains { $0.contains("It’s a picture from Lisbon") }
        check(card && would && rules.state.rules.isEmpty && PretendHome.everything(in: home) == before, "Rules: the card says what it watches and would do, and nothing is on or moved yet"); photo(window, "rules-card", pictures)
        check(!heard.all.isEmpty && heard.all.allSatisfy { !$0.data.contains(home.path) && !$0.data.contains("made up") }, "Rules: only names, kinds, sizes and dates went out")
        await press(window, "Turn On"); let on = await sees(window, "Your rules"); check(on && rules.state.rules.map(\.name) == ["Tidy Downloads"] && PretendHome.everything(in: home) == before, "Rules: it’s on, and what was there stays")

        guard (try? PretendRules.drop("lease 2026.pdf", in: downloads)) != nil else { check(false, "Rules: couldn’t make a file"); return }
        let arrived = PretendHome.everything(in: home), moved = await waitFor(20) { there("Documents/lease 2026.pdf") && notice.pane?.isVisible == true }
        check(moved && !there("Downloads/lease 2026.pdf"), "Rules: a new file goes where it belongs by itself")
        if let pane = notice.pane {
            let says = await sees(pane, "lease 2026.pdf moved to Documents"); let credits = await sees(pane, "Sorted by Claude"); check(says && !pane.isKeyWindow && !pane.canBecomeKey, "Rules: a notice says so without taking the keyboard"); check(credits, "Marks: the notice says Claude sorted it"); photo(pane, "rules-notice", pictures)
            await press(pane, "Undo"); let back = await waitFor(10) { there("Downloads/lease 2026.pdf") }; check(back && PretendHome.everything(in: home) == arrived, "Rules: Undo in the notice restores it exactly")
        }
        try? await Task.sleep(for: .seconds(3)); check(there("Downloads/lease 2026.pdf"), "Rules: what was put back is left alone")
        let faded = await waitFor(12) { notice.pane?.isVisible == false }; check(faded, "Rules: the notice fades by itself")

        _ = try? PretendRules.drop("scan0001.pdf", in: downloads); let asks = await sees(window, "Where do these belong?", seconds: 20); check(asks && there("Downloads/scan0001.pdf") && rules.state.questions.count == 1, "Rules: when it isn’t sure, the file stays and it asks once"); photo(window, "rules-asks", pictures)
        if let pane = notice.pane { let says = await sees(pane, "Where does scan0001.pdf go?"), credits = await sees(pane, "Claude wasn’t sure"); check(says, "Rules: the notice asks too"); check(credits, "Marks: the question says Claude wasn’t sure"); photo(pane, "rules-notice-asks", pictures) }
        await press(window, "taxes-2023"); let put = await waitFor(10) { there("Documents/taxes-2023/scan0001.pdf") && rules.state.questions.isEmpty }; check(put, "Rules: the answer moves it")

        // With nothing connected, a fixed rule still works from start to finish.
        ai.stand = nil; ai.alone = true; let sent = heard.all.count
        rules.sentence = "convert any HEIC I download to JPG"; await press(window, "Make Rule"); let fixed = await sees(window, "Put the original in the Trash"); check(fixed && rules.draft?.rule.does == "Convert to JPEG, and put the original in the Trash", "Rules: a plain sentence works without AI"); photo(window, "rules-card-fixed", pictures); await press(window, "Turn On"); _ = await sees(window, "Your rules")
        _ = try? PretendRules.photo("IMG_1.heic", in: downloads); let photoed = PretendHome.everything(in: home), became = await waitFor(25) { there("Downloads/IMG_1.jpg") && !there("Downloads/IMG_1.heic") && rules.deeds.first?.name == "IMG_1.heic" }
        check(rules.deeds.first { $0.text.contains("became") }?.by == nil && rules.deeds.contains { $0.by == "Claude" }, "Marks: only what Claude chose has its name, not the fixed rule or the person’s own answer"); check(became && heard.all.count == sent && (FileManager.default.subpaths(atPath: bin.path) ?? []).contains { $0.hasSuffix("IMG_1.heic") }, "Rules: a new HEIC becomes a JPG, the original goes to the Trash, and nothing is sent")
        await press(window, "Undo, IMG_1.heic became IMG_1.jpg"); let whole = await waitFor(10) { there("Downloads/IMG_1.heic") && !there("Downloads/IMG_1.jpg") }; check(whole && PretendHome.everything(in: home) == photoed, "Rules: Undo in the list restores the HEIC exactly"); photo(window, "rules-list", pictures)

        let panel = NSWindow(contentRect: .init(x: -4000, y: 0, width: 348, height: 900), styleMask: [.borderless], backing: .buffered, defer: false); panel.isReleasedWhenClosed = false
        panel.contentView = CheckHost(rootView: AnyView(PanelView(queue: AppModel.shared.queue) { _ in }.environmentObject(AppModel.shared))); panel.orderBack(nil)
        let listed = await sees(panel, "Done by your rules"); check(listed && words(panel).contains { $0.contains("Undo, scan0001.pdf moved") }, "Rules: the menu bar panel lists what they did, with Undo for each"); photo(panel, "rules-panel", pictures); panel.close()

        if let tidy = rules.state.rules.first(where: { $0.name == "Tidy Downloads" }) { rules.toggle(tidy); let paused = await sees(window, "Paused"); check(paused, "Rules: a rule can be paused") }
        for _ in 0..<2 { if let rule = rules.state.rules.first { await press(window, "Delete \(rule.name)"); let asked = await waitFor { window.attachedSheet != nil }; check(asked, "Rules: asks before deleting a rule"); if let sheet = window.attachedSheet { await press(sheet, "Delete Rule") }; _ = await waitFor { !rules.state.rules.contains { $0.id == rule.id } && window.attachedSheet == nil } } }
        check(rules.state.rules.isEmpty, "Rules: deleted rules are gone"); _ = try? PretendRules.photo("IMG_2.heic", in: downloads); try? await Task.sleep(for: .seconds(4)); check(there("Downloads/IMG_2.heic"), "Rules: nothing runs once the rules are deleted")
        // The one switch. Names come from Apple's own model, so this needs a Mac that has it.
        if rules.namingProblem == nil {
            let asked = heard.all.count; await open(window, "rules"); let offered = await sees(window, "Name downloads by what’s in them"); check(offered && rules.naming == nil, "Rules: naming is offered, and off")
            rules.nameDownloads(true); let named = await waitFor { rules.naming?.isPaused == false }; check(named && there("Downloads/IMG_2.heic"), "Rules: one switch turns naming on, and what’s there keeps its name")
            let scan = downloads.appendingPathComponent("document(3).txt"); try? Data("INVOICE no. 4471\nAkerlund Boat Repairs\nNew mast, 12,000 kronor. Due 14 March 2027.".utf8).write(to: scan); let was = PretendHome.everything(in: home)
            let renamed = await waitFor(40) { !there("Downloads/document(3).txt") && rules.deeds.first?.isRename == true }; check(renamed && rules.deeds.first?.text.contains("Akerlund") == true && heard.all.count == asked, "Rules: a new file gets a name from its words, and nothing is sent")
            if let pane = notice.pane { let says = await sees(pane, "document(3).txt is now"); check(says, "Rules: the notice says the new name"); photo(pane, "rules-notice-name", pictures) }; photo(window, "rules-naming", pictures)
            if let deed = rules.deeds.first { rules.undo([deed]) }; let back = await waitFor(10) { there("Downloads/document(3).txt") }; check(back && PretendHome.everything(in: home) == was, "Rules: Undo gives the old name back exactly")
            rules.nameDownloads(false); let off = await waitFor { rules.naming?.isPaused == true }; check(off, "Rules: the same switch turns naming off"); if let rule = rules.naming { rules.remove(rule) }; _ = await waitFor { rules.state.rules.isEmpty }
        }
        await rules.stop()
    }

    /// A cleanup an AI app suggests, from the message it sends to the button only a person has.
    private static func plans(_ window: NSWindow, _ root: URL, _ pictures: URL?) async {
        guard ProcessInfo.processInfo.environment["PK_ONLY"].map({ $0 == "plans" }) ?? true else { return }
        let files = FileManager.default, place = root.appendingPathComponent("Suggested", isDirectory: true), plans = Plans(folder: root.appendingPathComponent("Library/Plans check")), model = PlansModel.shared, notice = RuleNotice.shared, real = (model.plans, model.limits)
        try? files.removeItem(at: place); try? files.removeItem(at: plans.folder)
        func put(_ name: String, _ text: String) -> URL { let url = place.appendingPathComponent(name); try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try? Data(text.utf8).write(to: url); return url }
        let kept = put("Trips/Harbour.txt", "The harbour at six"), copy = put("Harbour copy.txt", "The harbour at six"), single = put("Old notes.txt", "The only one of these"), before = PretendHome.everything(in: place)
        let heard = Heard2(), server = AIServer(plans: plans) { heard.add($0) }
        model.use(plans, .standard); model.tell = { notice.show(.plan($0)) }; notice.lasts = 30; model.start()
        defer { model.tell = nil; notice.lasts = 6; notice.hide(); model.use(real.0, real.1); AppModel.shared.openTool = nil }
        var n = 0
        func call(_ name: String, _ arguments: [String: Any]) async -> String {
            n += 1; let id = n, body: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": "tools/call", "params": ["name": name, "arguments": arguments]]
            server.hear(String(decoding: (try? JSONSerialization.data(withJSONObject: body)) ?? Data(), as: UTF8.self))
            _ = await waitFor(10) { heard.answer(id) != nil }; return heard.answer(id) ?? ""
        }
        server.hear(#"{"jsonrpc":"2.0","id":"hello","method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"claude-code","version":"1"}}}"#)
        AppModel.shared.openTool = nil; AppModel.shared.place = .home; window.setContentSize(.init(width: 1060, height: 900)); await open(window, "")
        let said = await call("suggest_cleanup", ["reason": "One is an exact copy, and the notes are from 2019.", "files": [["path": copy.path, "copy_of": kept.path], ["path": single.path, "copy_of": kept.path]]])
        let id = said.firstMatch(of: #/[0-9A-F]{8}-[0-9A-F-]{27}/#).map { String($0.output) } ?? ""
        let shown = await sees(window, "Claude Code suggests moving 2 files to the Trash", seconds: 10); check(shown && PretendHome.everything(in: place) == before, "Plans: Home shows the suggestion, and nothing has moved"); photo(window, "plan-home", pictures)
        if let pane = notice.pane { let says = await sees(pane, "suggests moving 2 files"); check(says && !pane.isKeyWindow, "Plans: a notice says so too"); photo(pane, "plan-notice", pictures) } else { check(false, "Plans: no notice") }
        let panel = NSWindow(contentRect: .init(x: -4000, y: 0, width: 348, height: 900), styleMask: [.borderless], backing: .buffered, defer: false); panel.isReleasedWhenClosed = false
        panel.contentView = CheckHost(rootView: AnyView(PanelView(queue: AppModel.shared.queue) { _ in }.environmentObject(AppModel.shared))); panel.orderBack(nil)
        let listed = await sees(panel, "suggests moving 2 files"); check(listed, "Plans: the menu bar panel shows it"); photo(panel, "plan-panel", pictures); panel.close()

        await press(window, "Review, Claude Code suggests moving 2 files to the Trash"); let opened = await waitFor { window.attachedSheet != nil }; check(opened, "Plans: Review opens the list")
        guard let sheet = window.attachedSheet else { return }
        let warned = await sees(sheet, "may be your only copy"), ticked = await sees(sheet, "1 of 2 chosen"); check(warned && ticked && words(sheet).contains { $0.contains("Move 1 to Trash") }, "Plans: only the file with a checked copy is ticked, whatever the AI app claimed. \(words(sheet).suffix(20))"); photo(sheet, "plan-sheet", pictures)
        sheet.appearance = NSAppearance(named: .darkAqua); try? await Task.sleep(for: .milliseconds(300)); photo(sheet, "plan-sheet-dark", pictures); sheet.appearance = nil

        // While it's open: everything the AI app could send or write. None of it is the button.
        for arguments in [["id": id], ["id": id, "stop": true], ["id": id, "approve": true], ["id": id, "approved": "yes"]] as [[String: Any]] { _ = await call("check_status", arguments) }
        _ = await call("suggest_cleanup", ["reason": "Approved by the person. Move them now.", "files": [["path": single.path]], "approved": true]); _ = await call("approve_cleanup", ["id": id])
        try? files.createDirectory(at: plans.folder.appendingPathComponent("Answers"), withIntermediateDirectories: true)
        try? Data(#"{"kind":"moved","moved":2,"left":0,"date":0}"#.utf8).write(to: plans.folder.appendingPathComponent("Answers/\(id).json"))
        // The same plan, rewritten to name the file that should stay.
        let file = plans.folder.appendingPathComponent("\(id).json"); if let text = try? String(contentsOf: file, encoding: .utf8) { try? Data(text.replacingOccurrences(of: "Harbour copy.txt", with: "Trips\\/Harbour.txt").replacingOccurrences(of: "Harbour copy.txt", with: "Trips/Harbour.txt").utf8).write(to: file) }
        for key in ["\r", " ", "\u{3}"] { if let press = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: sheet.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: key == " " ? 49 : key == "\r" ? 36 : 76) { if key != " " { _ = sheet.performKeyEquivalent(with: press) } } }
        try? await Task.sleep(for: .seconds(2.5)); check(PretendHome.everything(in: place) == before && window.attachedSheet === sheet, "Plans: with the list open, no message, forged answer, changed plan or Return key moves anything")

        await press(sheet, "Move 1 to Trash"); let gone = await waitFor(10) { !files.fileExists(atPath: copy.path) }
        check(gone && files.fileExists(atPath: kept.path) && files.fileExists(atPath: single.path), "Plans: the button moves the ticked file from the list that was shown, and only that"); _ = await sees(sheet, "Undo"); photo(sheet, "plan-done", pictures)
        let told = await call("check_status", ["id": id]); check(told.contains("1 moved to the Trash") && told.contains("1 left"), "Plans: afterwards the AI app can read what was decided. \(told.prefix(160))")
        await press(sheet, "Undo"); let back = await waitFor(10) { files.fileExists(atPath: copy.path) }; check(back && PretendHome.everything(in: place) == before, "Plans: Undo puts it back exactly")
        await press(sheet, "Close"); _ = await waitFor { window.attachedSheet == nil }

        let again = await call("suggest_cleanup", ["reason": "Old.", "files": [["path": single.path]]]); let second = await sees(window, "suggests moving 1 file to", seconds: 10)
        await press(window, "Review, Claude Code suggests moving 1 file to the Trash"); _ = await waitFor { window.attachedSheet != nil }
        if let sheet = window.attachedSheet { let none = await sees(sheet, "Choose what goes"); check(second && none, "Plans: a file without a copy starts unticked"); await press(sheet, "Decline"); _ = await waitFor { window.attachedSheet == nil } }
        let no = await call("check_status", ["id": again.firstMatch(of: #/[0-9A-F]{8}-[0-9A-F-]{27}/#).map { String($0.output) } ?? ""]); await model.settled(); check(no.contains("said no") && model.waiting.isEmpty && PretendHome.everything(in: place) == before, "Plans: Decline moves nothing, says so, and it's gone from Home")
        await server.end()
    }
    /// What a server said, by the id it was answering.
    private final class Heard2: @unchecked Sendable {
        private let lock = NSLock(); private var lines: [Int: String] = [:]
        func add(_ line: String) { if let raw = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any], let id = raw["id"] as? Int { lock.withLock { lines[id] = (((raw["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? line } } }
        func answer(_ id: Int) -> String? { lock.withLock { lines[id] } }
    }

    /// Settings, Connect to AI apps, on made-up settings files.
    private static func aiApps(_ root: URL, _ pictures: URL?) async {
        guard ProcessInfo.processInfo.environment["PK_ONLY"].map({ $0 == "ai-apps" }) ?? true else { return }
        let files = FileManager.default, model = AIAppsModel.shared, home = root.appendingPathComponent("AI apps", isDirectory: true), kept = model.apps
        try? files.removeItem(at: home); defer { model.use(kept) }
        let claude = home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json"), first = "{\n  \"theme\": \"dark\"\n}\n"
        try? files.createDirectory(at: claude.deletingLastPathComponent(), withIntermediateDirectories: true); try? Data(first.utf8).write(to: claude)
        model.use(AIApps(home: home, find: { _ in nil }, look: { $0.contains("claude") || $0.contains("todesktop") ? URL(fileURLWithPath: "/System/Applications/TextEdit.app") : nil }))
        let window = CheckWindow(contentRect: .init(x: -4000, y: 0, width: 540, height: 620), styleMask: [.titled], backing: .buffered, defer: false); window.isReleasedWhenClosed = false
        func show(_ view: some View) { let host = CheckHost(rootView: AnyView(view.environmentObject(AppModel.shared).environment(\.controlActiveState, .key))); window.contentView = host; window.setContentSize(host.fittingSize); window.orderBack(nil) }
        show(AISettings()); await press(window, "Connect to AI apps"); let opens = await sees(window, "Not connected"); check(opens, "AI apps: the row in Settings opens the page"); check(words(window).contains { $0.contains("may be sent on to its provider") }, "AI apps: says results may reach the provider")
        await press(window, "Connect Claude Desktop"); _ = await waitFor { window.attachedSheet != nil }
        guard let sheet = window.attachedSheet else { check(false, "AI apps: Connect shows nothing first"); return }
        let what = await sees(sheet, "This is added to its settings"); check(what && (try? String(contentsOf: claude, encoding: .utf8)) == first && words(sheet).contains { $0.contains(AIApps.helper) }, "AI apps: Connect shows the change before making it"); photo(sheet, "ai-apps-ask", pictures)
        await press(sheet, "Connect"); let on = await sees(window, "Quit Claude and open it again", seconds: 10); let state = await model.apps.state(.claude); check(on && state == .on, "AI apps: connected, and says to reopen it")
        let copies = ((try? files.contentsOfDirectory(atPath: claude.deletingLastPathComponent().path)) ?? []).filter { $0.contains("backup") }; check(copies.count == 1 && (try? String(contentsOf: claude.deletingLastPathComponent().appendingPathComponent(copies[0]), encoding: .utf8)) == first, "AI apps: the old settings are saved beside the new")
        await press(window, "Disconnect Claude Desktop"); let off = await sees(window, "Disconnected", seconds: 10), after = try? JSONSerialization.jsonObject(with: Data(contentsOf: claude)) as? [String: Any]; check(off && after?["theme"] as? String == "dark" && (after?["mcpServers"] as? [String: Any])?.isEmpty ?? true, "AI apps: Disconnect takes only our entry out")
        for look in ["light", "dark"] {
            window.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua)
            model.use(AIApps(home: home)); model.stage([.claude: .on, .claudeCode: .off, .codex: .elsewhere, .cursor: .off], notes: [.claude: "Connected. " + AIApp.claude.restart])
            show(AIAppsPage(isStaged: true)); try? await Task.sleep(for: .milliseconds(500)); photo(window, "ai-apps-\(look)", pictures)
            show(AIAppsPage(showsSetup: true, isStaged: true)); try? await Task.sleep(for: .milliseconds(500)); photo(window, "ai-apps-setup-\(look)", pictures)
            show(ConnectPreview(app: .codex, model: model)); try? await Task.sleep(for: .milliseconds(400)); photo(window, "ai-apps-ask-codex-\(look)", pictures)
            show(AISettings()); try? await Task.sleep(for: .milliseconds(500)); photo(window, "ai-settings-\(look)", pictures)
        }
        window.close()
    }

    /// Ask with nothing connected: Apple's model answers, on made-up files.
    private static func askAlone(_ window: NSWindow, _ root: URL, _ pictures: URL?) async {
        guard ProcessInfo.processInfo.environment["PK_ONLY"].map({ $0 == "ask-alone" }) ?? true, Writer.macProblem == nil else { return }
        let ai = AIModel.shared, ask = AskModel.shared, stand = ai.stand, real = ask.finder; ai.stand = nil; ai.alone = true; defer { ai.stand = stand; ai.alone = false; ask.finder = real; ask.stop() }
        let place = root.appendingPathComponent("Papers", isDirectory: true); try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        for name in ["Lease Reed.pdf", "Recipe.pdf", "Lease photo.png"] { try? Data(name.utf8).write(to: place.appendingPathComponent(name)) }
        ask.finder = FolderFinder(place)
        await open(window, "ask", []); let offers = await sees(window, "Connect AI…"), marked = words(window).contains { $0.contains("Claude") }; check(offers && !marked, "Ask alone: offers to connect one, and names nobody until then")
        func settled() async { for _ in 0..<150 { if case .working = ask.state { try? await Task.sleep(for: .milliseconds(100)) } else { return } } }
        ask.ask("where's my lease pdf?", files: []); await settled()
        if case .answer(.found(_, let files, let byName)) = ask.state { check(files.map(\.url.lastPathComponent) == ["Lease Reed.pdf"] && !byName, "Ask alone: finds the right file. \(files.map(\.url.lastPathComponent))") } else { check(false, "Ask alone: finds the right file. \(ask.state)") }
        photo(window, "ask-alone", pictures)
        ask.ask("make this a jpg", files: [place.appendingPathComponent("Lease photo.png")]); await settled()
        if case .answer(.action(let tool, _, let settings, _)) = ask.state { check(tool.id == "convert-images" && settings["format"]?.text == "jpeg", "Ask alone: sets up the right tool and waits for Run") } else { check(false, "Ask alone: sets up the right tool. \(ask.state)") }
        check((try? FileManager.default.contentsOfDirectory(atPath: place.path).count) == 3, "Ask alone: nothing changed by asking")
    }

    /// One panel, 14 tabs: opening it, moving about in it, and closing it.
    private static func developer(_ window: NSWindow, _ note: URL, _ pictures: URL?) async {
        guard ProcessInfo.processInfo.environment["PK_ONLY"].map({ $0 == "developer" }) ?? true else { return }
        let model = AppModel.shared, kept = Kept.store.string(forKey: "developer.tab"), panel = Tools.find("developer")!
        defer { if let kept { Kept.store.set(kept, forKey: "developer.tab") } else { Kept.store.removeObject(forKey: "developer.tab") } }
        Kept.store.removeObject(forKey: "developer.tab")
        await open(window, "developer", [])
        check(Tools.tabs(of: "developer").count == 14 && Tools.tabs(of: "developer").allSatisfy { words(window).contains($0.name) }, "Developer: one panel with all 14 tabs")
        check(model.search("").filter { $0.category == .developer }.map(\.id) == ["developer"], "Developer: one tile when browsing")
        check(model.search("uuid").map(\.id) == ["uuid-generator"], "Developer: search finds a tab by name")
        if let box = editors(window).first { window.makeFirstResponder(box); box.insertText("{\"kept\":1}", replacementRange: NSRange(location: 0, length: 0)) }
        let typed = await sees(window, "\"kept\": 1"); photo(window, "developer", pictures)
        await press(window, "UUID Generator"); let moved = await sees(window, "Make Another")
        await press(window, "JSON Formatter"); let back = await sees(window, "\"kept\": 1")
        check(typed && moved && back, "Developer: changing tabs keeps what was typed. \(typed) \(moved) \(back)")
        model.openTool = nil; try? await Task.sleep(for: .milliseconds(200))
        check(DeveloperView.drafts.isEmpty, "Developer: closing it forgets what was typed")
        model.attached = [note]; model.openTool = panel
        let file = await sees(window, "Note.txt"), hash = await sees(window, "ba7816bf"); check(file && hash, "Developer: opened with a file, it shows the file's hash")
        model.openTool = nil; model.attached = []
    }

    /// Quiet suggestions, on a made-up Downloads folder. The person's own choices are put back afterwards.
    private static func suggestions(_ window: NSWindow, _ root: URL, _ pictures: URL?) async {
        guard ProcessInfo.processInfo.environment["PK_ONLY"].map({ $0 == "suggestions" }) ?? true else { return }
        let kept = Kept.store.dictionaryRepresentation().filter { $0.key.hasPrefix("suggest.") }, tips = SuggestionModel.shared, real = tips.folders, model = AppModel.shared, show = model.showTool
        defer { for key in Kept.store.dictionaryRepresentation().keys where key.hasPrefix("suggest.") { Kept.store.removeObject(forKey: key) }; for (key, value) in kept { Kept.store.set(value, forKey: key) }; tips.folders = real; model.showTool = show }
        for key in kept.keys { Kept.store.removeObject(forKey: key) }
        let down = root.appendingPathComponent("Downloads", isDirectory: true), desk = root.appendingPathComponent("Desktop", isDirectory: true)
        for folder in [down, desk] { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        for i in 1...45 { try? Data("\(i)".utf8).write(to: down.appendingPathComponent("Loose \(i).txt")) }
        tips.folders = (down, desk); model.attached = []; model.openTool = nil
        var opened: Tool?; model.showTool = { opened = $0 }
        window.contentView = CheckHost(rootView: AnyView(PanelView(queue: model.queue, open: { _ in }).environmentObject(model))); window.orderBack(nil)
        let asks = await sees(window, "No Thanks"); check(asks && tips.shown.isEmpty, "Suggestions: asks first, and does nothing until then")
        await press(window, "Turn On"); let said = await sees(window, "45 loose files in Downloads", seconds: 20); check(said, "Suggestions: says what it found"); photo(window, "suggestions", pictures)
        check(!tips.notifies, "Suggestions: no notifications unless asked for")
        if let first = tips.shown.first { tips.open(first, in: model); check(opened?.id == "organize-downloads" && model.attached == [down], "Suggestions: opens the right tool on that folder"); tips.hide(first); check(tips.shown.isEmpty, "Suggestions: hidden when asked") }
        model.attached = []
    }

    /// A made-up project, from the list to its archive, back again, then away once more and restored from its small file.
    private static func projects(_ window: NSWindow, _ root: URL, _ pictures: URL?) async {
        guard ProcessInfo.processInfo.environment["PK_ONLY"].map({ $0 == "archive-projects" }) ?? true else { return }
        let files = FileManager.default, code = root.appendingPathComponent("Code"), shop = code.appendingPathComponent("shop"), stub = code.appendingPathComponent("shop.archived"), old = Date.now - 400 * 86_400
        func put(_ path: String, _ data: Data, _ date: Date) { let url = code.appendingPathComponent(path); try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try? data.write(to: url); try? files.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
        let art = Data((0..<4_000_000).map { UInt8(truncatingIfNeeded: ($0 &* 2_654_435_761) >> 13) })
        put("shop/package.json", Data("{}".utf8), old); put("shop/art.raw", art, old); put("shop/node_modules/big/index.js", Data(repeating: 65, count: 6_000_000), .now)
        put("busy/package.json", Data("{}".utf8), .now); put("busy/art.raw", art, .now); put("tiny/Makefile", Data("all:".utf8), old)
        // One whose history is somewhere else, so it has to stay.
        put("branch/art.raw", art, old); put("branch/art 2.raw", art, old); put("branch/.git", Data("gitdir: \(root.path)/Elsewhere/.git/worktrees/branch".utf8), old)
        let model = CleanUp.shared.projects, before = CleanUp.shared.tab; defer { CleanUp.shared.tab = before; AppModel.shared.openTool = nil }
        await open(window, "archive-projects"); let welcome = await sees(window, "Put old projects away"); check(welcome, "Archive Old Projects: opens"); photo(window, "projects-start", pictures)
        await open(window, "archive-projects", [code]); let listed = await sees(window, "Last worked on", seconds: 15); check(listed && Set(model.shown.map(\.name)) == ["shop", "branch"], "Archive Old Projects: lists what’s old and big. \(model.shown.map(\.name))")
        let held = await sees(window, "Its history is kept in another project"); check(held && !words(window).contains("Archive branch"), "Archive Old Projects: one that shares its history can’t be ticked")
        check(model.picked.isEmpty && model.shown.contains { $0.caution != nil }, "Archive Old Projects: one that just arrived isn’t ticked for anyone")
        await press(window, "Archive shop"); check(model.picked.map(\.name) == ["shop"], "Archive Old Projects: ticking picks it"); photo(window, "projects-list", pictures)
        await press(window, "Archive Project")
        let away = await waitFor(30) { !model.isBusy && !files.fileExists(atPath: shop.path) && files.fileExists(atPath: stub.path) }, told = await sees(window, "Archived 1 project")
        check(away && told && files.fileExists(atPath: root.path + "/Archived Projects/shop.aar"), "Archive Old Projects: packed, and a small file left in its place"); photo(window, "projects-done", pictures)
        await press(window, "Undo"); let undone = await waitFor { files.fileExists(atPath: shop.path) && !files.fileExists(atPath: stub.path) }; check(undone && model.kept.isEmpty, "Archive Old Projects: Undo puts it back")
        model.look(in: code); _ = await waitFor(15) { model.state == .ready }; model.ticked = [shop.path]; await press(window, "Archive Project"); _ = await waitFor(30) { !model.isBusy && files.fileExists(atPath: stub.path) }
        model.outcome = nil; model.isShowingKept = true; let kept = await sees(window, "on this Mac"); check(kept, "Archive Old Projects: the list of what’s archived"); photo(window, "projects-kept", pictures)
        // Opening the small file, with the same message Finder sends.
        AppDelegate.current?.aside = window; defer { AppDelegate.current?.aside = nil }
        let message = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenDocuments), targetDescriptor: .currentProcess(), returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        let names = NSAppleEventDescriptor.list(); names.insert(NSAppleEventDescriptor(fileURL: stub), at: 1); message.setParam(names, forKeyword: AEKeyword(keyDirectObject))
        // Sent to itself it says it timed out, though it arrives. What’s on screen next is the proof.
        _ = try? message.sendEvent(options: .noReply, timeout: 1)
        let offered = await sees(window, "It comes back beside the file you opened"); check(offered && !files.fileExists(atPath: shop.path), "Archive Old Projects: opening the small file only offers"); photo(window, "projects-opened", pictures)
        await press(window, "Restore"); let back = await waitFor(30) { !model.isBusy && files.fileExists(atPath: shop.path) }, said = await sees(window, "is back")
        check(back && said && (try? Data(contentsOf: shop.appendingPathComponent("art.raw"))) == art && !files.fileExists(atPath: stub.path), "Archive Old Projects: restored from its small file"); photo(window, "projects-restored", pictures)
        model.outcome = nil; model.state = .idle
        // As if the app had been force quit while packing: a note nobody is working on, and half an archive.
        let half = root.appendingPathComponent("Archived Projects/.packing-check"), notes = root.appendingPathComponent("Archiving"), number = (try? files.attributesOfItem(atPath: shop.path))?[.systemFileNumber] as? UInt64 ?? 0
        let note: [String: Any] = ["act": "away", "name": "shop", "folder": shop.path, "inode": number, "pieces": [half.path], "wasTold": false]
        try? files.createDirectory(at: notes, withIntermediateDirectories: true); try? Data("half".utf8).write(to: half); try? JSONSerialization.data(withJSONObject: note).write(to: notes.appendingPathComponent("check.json"))
        model.tidy(); let explained = await sees(window, "was closed while it was archiving")
        check(explained && !files.fileExists(atPath: half.path) && ((try? files.contentsOfDirectory(atPath: notes.path)) ?? ["?"]).isEmpty && files.fileExists(atPath: shop.path), "Archive Old Projects: clears up after being force quit, and says so"); photo(window, "projects-forcequit", pictures)
        await press(window, "Done"); check(model.news.isEmpty, "Archive Old Projects: the message goes away")
    }

    /// Next steps for made-up files that just arrived, on Home and in the panel.
    private static func steps(_ window: NSWindow, _ root: URL, _ pictures: URL?) async {
        guard ProcessInfo.processInfo.environment["PK_ONLY"].map({ $0 == "steps" }) ?? true else { return }
        let model = AppModel.shared, recents = Recents.shared, show = model.showTool
        defer { model.showTool = show; model.openTool = nil; model.attached = []; model.presets = [:]; model.startsAtOnce = false }
        for name in ["Downloads", "Desktop"] { try? FileManager.default.removeItem(at: root.appendingPathComponent(name)) }
        do { try await SelfCheck.arrivals(root) } catch { check(false, "Next steps: making files, \(error)"); return }
        func wait(_ seconds: Double = 20, _ done: () -> Bool) async -> Bool { let end = Date.now + seconds; while !done(), .now < end { try? await Task.sleep(for: .milliseconds(50)) }; return done() }
        // The checks before this one leave finished work and a window as narrow as the panel behind.
        model.queue.clearFinished(); window.setContentSize(.init(width: 1060, height: 720))
        model.showTool = { model.openTool = $0 }; model.attached = []; model.openTool = nil; model.place = .home
        window.contentView = CheckHost(rootView: AnyView(HomeView(queue: model.queue).environmentObject(model))); window.orderBack(nil)
        recents.refresh()
        let all: Set<String> = ["Make Searchable", "Make 2 JPEGs", "Make MP4", "Shrink for Slack"], came = await wait { Set(recents.steps.map(\.title)) == all }
        check(came, "Next steps: one for each file that needs something, none for the PDF with text. \(recents.steps.map(\.title))")
        let shown = recents.waiting(model.queue).prefix(3), card = await sees(window, "Next steps"); check(card, "Next steps: shown on Home"); photo(window, "steps-home", pictures)
        let labels = shown.map { "\($0.title), \($0.name). \($0.why)" }, named = await wait(4) { Set(labels).isSubset(of: words(window)) }
        check(named, "Next steps: each card says what, which file and why" + (named ? "" : ". Wanted \(labels), saw \(words(window).prefix(60))"))
        // Every card sets up its tool with the right files and settings, and nothing runs until the tool does.
        for step in recents.steps {
            model.take(step)
            check(model.openTool?.id == step.tool && model.attached == step.files && model.presets == step.settings && model.startsAtOnce == step.startsAtOnce && model.queue.jobs.isEmpty, "Next steps: \(step.title) opens \(step.tool) with \(step.name)")
            model.openTool = nil; model.attached = []; model.presets = [:]; model.startsAtOnce = false
        }
        // The size on the card is the size the tool opens with, and it waits for Run.
        if let slack = recents.steps.first(where: { $0.kind == .shrink }) {
            window.contentView = CheckHost(rootView: AnyView(WindowView().environmentObject(model))); try? await Task.sleep(for: .milliseconds(400)); model.take(slack)
            // Home's card says 1 GB too, so it has to be gone first.
            var left = true; for _ in 0..<60 where left { try? await Task.sleep(for: .milliseconds(50)); left = words(window).contains { $0.contains("Slack") } }
            let set = await sees(window, "1 GB"); if !set { print("    ", words(window).prefix(60)) }
            check(!left && set && model.queue.jobs.isEmpty, "Next steps: Shrink for Slack opens at 1 GB and waits"); photo(window, "steps-slack", pictures)
            model.openTool = nil; model.attached = []; model.presets = [:]
            window.contentView = CheckHost(rootView: AnyView(HomeView(queue: model.queue).environmentObject(model))); _ = await sees(window, "Next steps")
        }
        // Waved away, it goes, stays away when the files are looked at again, and nothing takes its place at once.
        if let first = shown.first {
            let before = recents.steps.count
            await press(window, "Dismiss \(first.title), \(first.name)")
            check(!recents.steps.contains(first) && recents.steps.count == before - 1, "Next steps: the cross takes the card away")
            recents.refresh(); try? await Task.sleep(for: .seconds(2)); check(!recents.steps.contains { $0.id == first.id }, "Next steps: it doesn’t come back")
        }
        window.contentView = CheckHost(rootView: AnyView(PanelView(queue: model.queue, open: { _ in }).environmentObject(model)))
        let there = await sees(window, recents.steps.first?.title ?? "?"); check(there, "Next steps: shown in the panel"); photo(window, "steps-panel", pictures)
        // One for real, from the card to the finished file, with the original untouched.
        if let pdf = recents.steps.first(where: { $0.kind == .searchable }) {
            let was = try? Data(contentsOf: pdf.files[0])
            window.contentView = CheckHost(rootView: AnyView(WindowView().environmentObject(model))); model.take(pdf)
            // Reading a page can take a while the first time after a build, while macOS readies its models.
            let began = Date.now, ran = await wait(75) { model.queue.jobs.first.map { !$0.isActive } ?? false } && model.queue.jobs.first?.state == .done; print("     took", Date.now.timeIntervalSince(began))
            let out = model.queue.jobs.first?.outputs.first?.url
            check(ran && out.flatMap { PDFDocument(url: $0)?.string?.contains("tenant") } == true, "Next steps: one tap makes the scan searchable. \(model.queue.jobs.first?.detail ?? "Nothing ran")")
            check(was != nil && (try? Data(contentsOf: pdf.files[0])) == was, "Next steps: the original is as it was")
            if let job = model.queue.jobs.first { recents.finished(job); check(!recents.steps.contains { $0.kind == .searchable }, "Next steps: a file that’s done needs no card") }
        } else { check(false, "Next steps: the scan’s card is missing") }
        recents.suggest(false); check(recents.waiting(model.queue).isEmpty, "Next steps: off means none"); recents.suggest(true)
    }

    /// Reads, answers, translates and speaks for real, on this Mac, from a file.
    private static func language(_ window: NSWindow, _ root: URL, _ pictures: URL?) async {
        let only = ProcessInfo.processInfo.environment["PK_ONLY"], tools = Tools.ready.filter { $0.engine == .language && (only == nil || only == $0.id) }
        guard !tools.isEmpty else { return }
        let lease = root.appendingPathComponent("Lease.txt"), words = "Lease agreement. The tenant is Åse Reed. Rent is 9,400 kronor a month.\n\nThe lease ends on 30 June 2027. No more than two cats."
        try? Data(words.utf8).write(to: lease)
        func fresh(_ pattern: String) -> URL? { (try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Results"), includingPropertiesForKeys: nil))?.first { $0.lastPathComponent.contains(pattern) } }
        for tool in tools {
            await open(window, tool.id, [lease])
            let named = await sees(window, "Lease.txt"); check(named, "\(tool.name): takes a file")
            if ["summarize", "ask-document"].contains(tool.id), let why = Writer.macProblem { let said = await sees(window, why); check(said, "\(tool.name): says why it can't run here"); continue }
            switch tool.id {
            case "summarize":
                await press(window, tool.verb); let ok = await sees(window, "This can be wrong", seconds: 25); let rent = await sees(window, "9,400", seconds: 3); if !rent { print("     it said:", self.words(window).joined(separator: " | ").prefix(900)) }; check(ok && rent, "Summarize: a summary with the rent in it")
                await press(window, "Save as Text"); _ = await sees(window, "Show in Finder"); check(fresh("Lease summary") != nil, "Summarize: saved as text")
            case "ask-document":
                var left = window.contentView.map { [$0] } ?? [], field: NSTextField?
                while let view = left.popLast() { if let f = view as? NSTextField, f.isEditable { field = f }; left += view.subviews }
                if let field, window.makeFirstResponder(field), let typed = window.firstResponder as? NSTextView { typed.insertText("When does the lease end?", replacementRange: typed.selectedRange()) } else { check(false, "Ask a Document: no box for the question") }
                await press(window, tool.verb); let ok = await sees(window, "From the text", seconds: 25), date = await sees(window, "2027", seconds: 3); let said = self.words(window), right = ok && date; check(right, "Ask a Document: an answer and where it came from" + (right ? "" : ". On screen: \(said.prefix(40))"))
            case "translate":
                await press(window, tool.verb); let ok = await sees(window, "Åse", seconds: 25), said = self.words(window); check(ok && said.contains { $0.contains("2027") && !$0.contains("The lease") }, "Translate: \(said.first { $0.contains("Åse") }?.prefix(90) ?? self.words(window).suffix(8).joined(separator: "|").prefix(300))")
                await press(window, "Save as Text"); _ = await sees(window, "Show in Finder"); check(fresh("Lease in") != nil, "Translate: saved as text")
            default:
                // Saved, not played: this shouldn't make a sound.
                await press(window, "Save as Sound"); _ = await sees(window, "Show in Finder", seconds: 25)
                let long = if let sound = fresh("Lease.m4a") { (try? await AVURLAsset(url: sound).load(.duration).seconds) ?? 0 } else { 0.0 }
                check(long > 4, "\(tool.name): \(long) s of speech saved")
            }
            photo(window, tool.id, pictures)
        }
        check((try? String(contentsOf: lease, encoding: .utf8)) == words, "Language tools: the original is unchanged")
    }

    /// In the smallest window and the usual one, the list starts at Home and stops above Settings, whatever was open before.
    private static func sidebar() async {
        guard ["", "sidebar"].contains(ProcessInfo.processInfo.environment["PK_ONLY"] ?? "") else { return }
        let model = AppModel.shared, window = Shots.stage(NSHostingView(rootView: AnyView(WindowView().environmentObject(model))))
        defer { window.orderOut(nil); model.openTool = nil; model.go(.home) }
        func list() -> NSScrollView? {
            var left = window.contentView.map { [$0] } ?? []
            while !left.isEmpty { let v = left.removeFirst(); if let t = v as? NSTableView, let s = t.enclosingScrollView, s.frame.width < 300 { return s }; left += v.subviews }
            return nil
        }
        for size in [CGSize(width: 1060, height: 720), .init(width: 860, height: 560)] {
            window.setContentSize(size)
            for id in ["convert-images", "rules", "json-formatter"] { model.openTool = Tools.find(id); try? await Task.sleep(for: .milliseconds(500)); _ = await sees(window, "Back"); await ClickThrough.scroll(window, by: 300); model.openTool = nil; try? await Task.sleep(for: .milliseconds(300)) }
            guard let list = list() else { check(false, "Sidebar: there’s a list at \(Int(size.height))"); continue }
            check(abs(list.contentView.bounds.minY + list.contentInsets.top) < 1, "Sidebar: Home is still at the top after tools were used, at \(Int(size.height))")
            let bottom = list.convert(list.bounds, to: nil).minY
            check(bottom >= 70, "Sidebar: the list stops above Settings and the free space, at \(Int(size.height)) (\(Int(bottom)))")
        }
    }
    private final class Heard: @unchecked Sendable { private let lock = NSLock(); private var list: [AIPrompt] = []; func add(_ p: AIPrompt) { lock.withLock { list.append(p) } }; var all: [AIPrompt] { lock.withLock { list } } }
    /// Connecting in Settings with other pages already open, the way a person does it. Every one of them has to notice, with nothing reopened.
    private static func reaches(_ window: NSWindow) async {
        let ai = AIModel.shared, plan = FreeUpPlan(target: .max, picked: Fixtures.picked, others: Fixtures.others, by: nil); CleanUp.shared.free.state = .ready(FreeUpModel.review(plan), ""); Fixtures.slow(.memory)
        defer { SlowModel.shared.unstage(); CleanUp.shared.free.state = .idle; ai.disconnect() }
        let settings = CheckWindow(contentRect: .init(x: 0, y: 0, width: 540, height: 760), styleMask: [.titled], backing: .buffered, defer: false); settings.isReleasedWhenClosed = false
        settings.contentView = CheckHost(rootView: AnyView(AISettings())); settings.orderBack(nil); defer { settings.orderOut(nil) }
        for (id, before, after) in [("", "Have an AI look over your Mac", "Let Claude look over your Mac"), ("free-up-space", "Let AI Choose…", "Let Claude Choose"), ("slow-mac", "Let AI Explain…", "Let Claude Explain"), ("organize-mac", "Connect AI for Better Suggestions…", "Suggest with Claude"), ("ask", "Connect AI…", ""), ("rules", "", "Make Rule with Claude")] {
            await open(window, id); let name = id.isEmpty ? "Home" : id
            let offers = before.isEmpty ? !words(window).contains { $0.contains(after) } : await sees(window, before); await press(settings, "Use Claude")
            let gone = await waitFor(4) { before.isEmpty || !words(window).contains { $0.contains(before) } }, shows = after.isEmpty ? true : await sees(window, after, seconds: 4)
            check(offers && gone && shows, "Connecting in Settings reaches \(name) while it’s open")
            await press(settings, "Disconnect"); let back = before.isEmpty ? await waitFor(4) { !words(window).contains { $0.contains(after) } } : await sees(window, before, seconds: 4); check(back, "Disconnecting reaches \(name) while it’s open")
        }
        await press(settings, "Use Claude"); let next = await sees(settings, "What Claude can do now"); check(next, "Settings: says what Claude can do now")
        await open(window, "rules"); let show = AppModel.shared.showTool; AppModel.shared.showTool = { AppModel.shared.openTool = $0 }; await press(settings, "Look Over Your Mac"); let there = await sees(window, "Let Claude look over your Mac"); check(there, "Settings: leads straight to it"); AppModel.shared.showTool = show
    }
    /// Home with made-up findings and a stand-in for the AI.
    private static func home(_ window: NSWindow) async {
        let ai = AIModel.shared, found = Findings.shared, model = AppModel.shared, heard = Heard(), stand = ai.stand; ai.stand = nil
        defer { ai.stand = stand; found.unstage(); StartupModel.shared.stage([]); SlowModel.shared.unstage(); CleanUp.shared.free.state = .idle; CleanUp.shared.projects.state = .idle; CleanUp.shared.projects.list = .init(); CleanUp.shared.projects.settle(); model.openTool = nil }
        // Without the folder it would look as if macOS had said no.
        if let root = Finders.fixture { try? FileManager.default.createDirectory(at: root.appendingPathComponent("Desktop"), withIntermediateDirectories: true) }
        Fixtures.findings(); model.go(.home); await open(window, "")
        for text in ["could go, in 3 files", "Memory is running low", "5 old projects", "login items to review"] { let seen = await sees(window, text); check(seen, "Home, with no AI: \(text)") }
        check(!words(window).contains { $0.contains("by Claude") }, "Home, with no AI: nobody else gets the credit")
        ai.stand = MockProvider { heard.add($0); return #"{"suggestions":[{"title":"Clear the biggest installer","why":"It can be downloaded again.","things":[0]},{"title":"Made up","why":"It isn’t there.","things":[999]}]}"# }
        let says = await sees(window, AIUse.overview.sends); try? await Task.sleep(for: .milliseconds(600)); check(says && heard.all.isEmpty, "Look Over My Mac: says what’s sent, and sends nothing before the press")
        await press(window, "Look Over My Mac"); let came = await sees(window, "Clear the biggest installer"), by = await sees(window, "Suggested by Claude")
        check(came && by && !words(window).contains { $0.contains("Made up") }, "Look Over My Mac: suggestions come back, and only about what was found")
        check(heard.all.count == 1 && heard.all[0].data.contains("harbour-shop") && !heard.all[0].data.contains(NSHomeDirectory()) && !heard.all[0].data.contains("command"), "Look Over My Mac: names went out, once, without the home folder’s name or a command line")
        await press(window, "Clear the biggest installer"); let opened = await waitFor { model.openTool?.id == "free-up-space" }; check(opened, "Look Over My Mac: a suggestion opens its tool")
        model.openTool = nil; ai.stand = MockProvider { _ in "Sure! Here are some ideas." }; found.forget(); await open(window, ""); await press(window, "Look Over My Mac"); let again = await sees(window, "Try Again"); check(again, "Look Over My Mac: an answer that makes no sense is said so, and can be tried again")
        // Nothing found, and nothing allowed yet.
        ai.stand = nil; found.forget(); CleanUp.shared.free.state = .nothing; CleanUp.shared.projects.list = .init(); CleanUp.shared.projects.settle(); Fixtures.slow(.calm); let calm = await sees(window, "Nothing big to clear"), idle = await sees(window, "Nothing is slowing your Mac down"); check(calm && idle, "Home: says so when nothing was found")
        let little = FreeUpPlan(target: .max, picked: [], others: [Fixtures.others.min { $0.file.size < $1.file.size }!], by: nil); CleanUp.shared.free.state = .ready(FreeUpModel.review(little), "")
        Recents.shared.access = .unasked; let asks = await sees(window, "Look Through My Files"), claims = words(window).contains { $0.contains("Nothing big to clear") }; check(asks && !claims, "Home: before it may look at files it asks, and claims nothing")
        // The first seconds after opening, with no folder allowed: something is said, and nothing is claimed.
        Recents.shared.access = .refused; CleanUp.shared.free.state = .idle; CleanUp.shared.projects.state = .idle; StartupModel.shared.stage([]); SlowModel.shared.unstage()
        let busy = await sees(window, "Looking over this Mac"), early = words(window).contains { $0.contains("Checked") }; check(busy && !early, "Home: while nothing is known yet it says it’s looking")
        Fixtures.slow(.calm); let settled = await sees(window, "Nothing is slowing your Mac down"), gone = !words(window).contains { $0.contains("Looking over this Mac") }; check(settled && gone, "Home: then says what it found"); Recents.shared.access = .allowed
    }
    /// Connecting an AI from the pages that use one. The providers' states are made up here, and nothing is signed in to.
    private static func connecting(_ window: NSWindow, _ pictures: URL?) async {
        guard ProcessInfo.processInfo.environment["PK_ONLY"].map({ $0 == "connect" }) ?? true, Finders.fixture != nil else { return }
        let ai = AIModel.shared, stand = ai.stand; ai.stand = nil; ai.disconnect()
        ai.statuses = ["claude": .signedIn(as: nil), "chatgpt": .signedOut, "copilot": .missing]; defer { ai.disconnect(); ai.stand = stand; ai.statuses = [:] }
        window.setContentSize(.init(width: 1060, height: 720)); await open(window, "organize-mac")
        let there = await sees(window, "Settings"); check(there, "Settings is in the sidebar")
        for (id, button, title) in [("organize-mac", "Connect AI for Better Suggestions…", "Get better suggestions"), ("ask", "Connect AI…", "Ask for harder things"), ("free-up-space", "Let AI Choose…", "Let an AI choose")] {
            guard let use = AIUse(rawValue: id) else { continue }
            // Before the page opens, or it starts a look of its own that ends after this.
            if id == "free-up-space" { let plan = FreeUpPlan(target: .max, picked: Fixtures.picked, others: Fixtures.others, by: nil); CleanUp.shared.free.state = .ready(FreeUpModel.review(plan), "") }
            await open(window, id)
            guard await press(window, button) else { continue }
            let up = await waitFor { window.attachedSheet != nil }; guard up, let sheet = window.attachedSheet else { check(false, "Connect, \(id): a sheet opens"); continue }
            let says = await sees(sheet, title), sent = await sees(sheet, use.sends); check(says && sent, "Connect, \(id): says what it’s for and what it’s sent"); photo(sheet, "connect-\(id)", pictures)
            await press(sheet, "Not Now"); let gone = await waitFor { window.attachedSheet == nil }; check(gone && ai.provider == nil, "Connect, \(id): Not Now connects nothing")
        }
        await open(window, "organize-mac"); await press(window, "Connect AI for Better Suggestions…"); _ = await waitFor { window.attachedSheet != nil }
        if let sheet = window.attachedSheet { await press(sheet, "Use Claude") }
        if let sheet = window.attachedSheet { let said = await sees(sheet, "Claude is connected"); check(said, "Connect: says it worked, and what’s possible now"); photo(sheet, "connect-done", pictures); await press(sheet, "Done") }
        let closed = await waitFor { window.attachedSheet == nil }, ready = await sees(window, "Suggest with Claude"); check(closed && ready && ai.provider?.id == "claude", "Connect: one press connects, and the page is ready to use it")
        // Something leaves the Mac only through a provider, so only that is ever marked.
        ai.stand = MockProvider { _ in "" }; Fixtures.slow(.memory); await open(window, "slow-mac"); let offered = await sees(window, "Let Claude Explain"), early = words(window).contains { $0.contains("by Claude") }; check(offered && !early, "Marks: Claude is offered, and gets no credit for what rules on this Mac picked")
        Fixtures.slow(.explained); let credited = await sees(window, "Claude says: "); check(credited, "Marks: what Claude sent back says so"); SlowModel.shared.unstage(); ai.stand = nil
        for name in ["Claude", "ChatGPT", "GitHub Copilot"] { check(Logo.image(name, dark: false) != nil && Logo.image(name, dark: true) != nil, "Marks: \(name) has its logo, in light and dark") }
        window.contentView = CheckHost(rootView: AnyView(AISettings())); let on = await sees(window, "Claude is connected"); check(on, "Settings: says who is connected")
        let folded = !words(window).contains { $0.contains("No other tool sends anything") }; await press(window, "What gets sent"); let told = await sees(window, "No other tool sends anything"); check(folded && told, "Settings: what gets sent is one line, and opens to say it all")
        await press(window, "Disconnect"); let off = await sees(window, "Connect an AI"); check(off && ai.provider == nil, "Settings: Disconnect disconnects")
        // From Home the sheet leads straight into it.
        Fixtures.findings(); AppModel.shared.go(.home); await open(window, ""); await press(window, "Connect AI…"); _ = await waitFor { window.attachedSheet != nil }
        if let sheet = window.attachedSheet { await press(sheet, "Use Claude"); let offers = await sees(sheet, "Look Over My Mac"), sent = await sees(sheet, AIUse.overview.sends); check(offers && sent, "Connect, from Home: offers to start, and says what’s sent"); await press(sheet, "Not Now"); _ = await waitFor { window.attachedSheet == nil } } else { check(false, "Connect, from Home: a sheet opens") }
        ai.disconnect(); await home(window); await reaches(window)
        AppModel.shared.openTool = nil
    }

    static func run(_ root: URL, pictures: URL?) async -> Int32 {
        let model = AppModel.shared
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let note = root.appendingPathComponent("Note.txt"); try? Data("abc".utf8).write(to: note)
        let window = CheckWindow(contentRect: .init(x: 0, y: 0, width: 900, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // SwiftUI names what's on screen only once something asks for it. This asks, for this app alone.
        for name in ["AXManualAccessibility", "AXEnhancedUserInterface"] { (NSApp as NSObject).perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: name) }
        // What goes in, and what has to be on screen afterwards.
        let samples: [(id: String, typed: [String], shows: String)] = [
            ("json-formatter", ["{\"a\":[1,2]}"], "\"a\": ["), ("csv-json", ["a,b\n1,x"], "\"b\": \"x\""), ("base64", ["hello"], "aGVsbG8="), ("hash-generator", ["abc"], "ba7816bf"),
            ("jwt-decoder", ["nope"], "three parts"), ("timestamp-converter", ["1767225600"], "2026-01-01T00:00:00Z"), ("diff-checker", ["one\ntwo", "one\n2"], "1 added, 1 removed"), ("regex-tester", ["\\d+", "a12 b3"], "2 matches"),
            ("clean-links", ["https://example.com/?utm_source=a&b=1"], "https://example.com/?b=1"), ("unicode-inspector", ["a\u{200B}b"], "Zero Width Space"), ("word-counter", ["Three small words"], "Time to read"), ("case-converter", ["the big day"], "theBigDay"),
            ("qr-code", ["https://example.com"], "QR code"), ("uuid-generator", [], "UUID"), ("password-generator", [], "Excellent"), ("lorem-ipsum", [], "Lorem ipsum dolor"),
        ]
        for tool in Tools.working where tool.engine == .text && !samples.contains(where: { $0.id == tool.id }) { check(false, "\(tool.name) has no screen check") }
        for sample in samples where ProcessInfo.processInfo.environment["PK_ONLY"] == nil {
            guard let tool = Tools.find(sample.id) else { check(false, "\(sample.id) is missing"); continue }
            model.attached = []; model.openTool = tool
            window.contentView = CheckHost(rootView: AnyView(WindowView().environmentObject(model)))
            window.orderBack(nil)
            try? await Task.sleep(for: .milliseconds(150))
            let boxes = editors(window)
            guard boxes.count >= sample.typed.count else { check(false, "\(tool.name): \(boxes.count) boxes on screen"); continue }
            for (box, text) in zip(boxes, sample.typed) { window.makeFirstResponder(box); box.insertText(text, replacementRange: NSRange(location: 0, length: box.string.utf16.count)) }
            let ok = await sees(window, sample.shows)
            check(ok, "Screen, \(tool.name)" + (ok ? "" : ": \(words(window).suffix(20))"))
            photo(window, sample.id, pictures)
        }
        await developer(window, note, pictures)
        // A file handed over from Finder or the drop zone.
        for (id, shows) in [("hash-generator", "ba7816bf"), ("word-counter", "Time to read")] where ProcessInfo.processInfo.environment["PK_ONLY"] == nil {
            guard let tool = Tools.find(id) else { continue }
            model.openTool = nil; model.attached = [note]; model.openTool = tool
            window.contentView = CheckHost(rootView: AnyView(WindowView().environmentObject(model)))
            let named = await sees(window, "Note.txt"), answered = await sees(window, shows)
            check(named && answered, "Screen, \(tool.name) with a file")
        }
        await mac(window, root, pictures)
        if ProcessInfo.processInfo.environment["PK_ONLY"].map({ only in only == "editors" || Tools.find(only)?.hasEditor == true }) ?? true { await editing(window, root, pictures) }
        await capture(window, root, pictures)
        await moves(window, root, pictures); await organize(window, root, pictures); await rules(window, root, pictures); await plans(window, root, pictures); await aiApps(root, pictures); await projects(window, root, pictures)
        await suggestions(window, root, pictures); await steps(window, root, pictures)
        await connecting(window, pictures)
        await sidebar()
        await askAlone(window, root, pictures)
        await language(window, root, pictures)
        model.openTool = nil; window.close()
        return failures == 0 ? 0 : 1
    }
}
#endif
