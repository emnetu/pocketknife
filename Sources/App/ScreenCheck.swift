#if DEBUG
import AppKit
import Core
import Registry
import SwiftUI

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
                let role = (next.accessibilityRole?() as NSAccessibility.Role??)??.rawValue ?? ""
                if ["AXButton", "AXCheckBox"].contains(role), [read(next, "accessibilityLabel"), read(next, "accessibilityTitle")].contains(label), next.isAccessibilityEnabled?() ?? true, let done = next.accessibilityPerformPress?() {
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
        window.contentView = NSHostingView(rootView: WindowView().environmentObject(model)); window.orderBack(nil)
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
        let shows = ["battery-health": "Charge cycles", "network-speed": "Apple's servers", "disk-speed": "1 GB file", "keep-awake": "Keep the screen on too", "eject-disks": "ejected", "wifi-qr": "Get the saved one", "clipboard-history": "Remember what I copy", "uninstall-app": "Choose an app", "presentation-mode": "Presenting", "clean-keyboard": "Turn the keyboard off",
                     "dead-pixels": "Fills the screen", "startup-items": "Programs that start", "damaged-app": "marks apps from the internet", "reset-permissions": "asks again", "hidden-settings": "Show hidden files", "display-control": "Every size", "mouse-fixes": "The trackpad keeps"]
        let only = ProcessInfo.processInfo.environment["PK_ONLY"]
        for tool in Tools.ready where tool.engine == .mac && (only == nil || tool.id == only) {
            guard let text = shows[tool.id] else { check(false, "\(tool.name) has no screen check"); continue }
            await open(window, tool.id)
            let ok = await sees(window, text, seconds: 10)
            check(ok, "Screen, \(tool.name)" + (ok ? "" : ": \(words(window).suffix(20))")); photo(window, tool.id, pictures)
        }
        guard only == nil else { return }
        let mac = MacModel.shared
        await open(window, "keep-awake"); await press(window, "Keep awake")
        let awake = await sees(window, "Awake until"); check(awake && mac.isAwake, "Keep Awake starts"); await press(window, "Turn off"); check(!mac.isAwake, "Keep Awake ends")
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
        if let sheet = window.attachedSheet { await press(sheet, "Let it through") }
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
    private static func waitFor(_ seconds: Double = 6, _ done: () -> Bool) async -> Bool { let end = Date.now + seconds; while !done(), .now < end { try? await Task.sleep(for: .milliseconds(40)) }; return done() }

    static func run(_ root: URL, pictures: URL?) async -> Int32 {
        let model = AppModel.shared
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let note = root.appendingPathComponent("Note.txt"); try? Data("abc".utf8).write(to: note)
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 900, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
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
        for tool in Tools.ready where tool.engine == .text && !samples.contains(where: { $0.id == tool.id }) { check(false, "\(tool.name) has no screen check") }
        for sample in samples where ProcessInfo.processInfo.environment["PK_ONLY"] == nil {
            guard let tool = Tools.find(sample.id) else { check(false, "\(sample.id) is missing"); continue }
            model.attached = []; model.openTool = tool
            window.contentView = NSHostingView(rootView: WindowView().environmentObject(model))
            window.orderBack(nil)
            try? await Task.sleep(for: .milliseconds(150))
            let boxes = editors(window)
            guard boxes.count >= sample.typed.count else { check(false, "\(tool.name): \(boxes.count) boxes on screen"); continue }
            for (box, text) in zip(boxes, sample.typed) { window.makeFirstResponder(box); box.insertText(text, replacementRange: NSRange(location: 0, length: box.string.utf16.count)) }
            let ok = await sees(window, sample.shows)
            check(ok, "Screen, \(tool.name)" + (ok ? "" : ": \(words(window).suffix(20))"))
            photo(window, sample.id, pictures)
        }
        // A file handed over from Finder or the drop zone.
        for (id, shows) in [("hash-generator", "ba7816bf"), ("word-counter", "Time to read")] {
            guard let tool = Tools.find(id) else { continue }
            model.openTool = nil; model.attached = [note]; model.openTool = tool
            window.contentView = NSHostingView(rootView: WindowView().environmentObject(model))
            let named = await sees(window, "Note.txt"), answered = await sees(window, shows)
            check(named && answered, "Screen, \(tool.name) with a file")
        }
        await mac(window, root, pictures)
        model.openTool = nil; window.close()
        return failures == 0 ? 0 : 1
    }
}
#endif
