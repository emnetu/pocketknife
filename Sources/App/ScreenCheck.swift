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

    /// Everything the screen says, as VoiceOver would read it.
    static func words(_ window: NSWindow) -> [String] {
        var said: [String] = [], left: [AnyObject] = window.contentView.map { [$0] } ?? [], seen = 0
        while let next = left.popLast(), seen < 4_000 {
            seen += 1
            for text in [next.accessibilityLabel?(), next.accessibilityTitle?(), (next as? NSObject).flatMap { $0.responds(to: NSSelectorFromString("accessibilityValue")) ? $0.value(forKey: "accessibilityValue") as? String : nil }] { if let text, !text.isEmpty { said.append(text) } }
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
    private static func photo(_ window: NSWindow, _ name: String, _ folder: URL?) {
        guard let folder, let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
    }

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
        for sample in samples {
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
        model.openTool = nil; window.close()
        return failures == 0 ? 0 : 1
    }
}
#endif
