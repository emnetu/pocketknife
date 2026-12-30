import AppKit
import Core
import Registry
import SwiftUI

/// What the Mac tools keep going after their screen is closed.
@MainActor final class MacModel: ObservableObject {
    static let shared = MacModel()
    @Published private(set) var awakeUntil: Date?
    @Published private(set) var isAwake = false
    @Published private(set) var isPresenting = false
    @Published private(set) var wheelReversed = false
    @Published private(set) var cleaningUntil: Date?
    let clipboard = ClipboardHistory()
    private let awake = Wakefulness(), stageAwake = Wakefulness()
    private let wheel = InputTap(.reverseWheel), keys = InputTap(.muteKeys)
    private var timer: Task<Void, Never>?, cleaning: Task<Void, Never>?, covers: [NSWindow] = [], watch: NSObjectProtocol?

    /// Picks up what was left on last time. Never asks for anything.
    func resume() {
        if UserDefaults.standard.bool(forKey: "mac.clipboard") { clipboard.start() }
        if UserDefaults.standard.bool(forKey: "mac.wheel"), InputTap.isAllowed { wheelReversed = wheel.start() }
    }

    func stayAwake(minutes: Int?, screenToo: Bool) {
        timer?.cancel()
        isAwake = awake.start(screenToo: screenToo); awakeUntil = isAwake ? minutes.map { .now + Double($0) * 60 } : nil
        if let end = awakeUntil { timer = Task { [weak self] in try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow)); if !Task.isCancelled { self?.sleepAgain() } } }
    }
    func sleepAgain() { timer?.cancel(); timer = nil; awake.stop(); isAwake = false; awakeUntil = nil }

    func keepClipboard(_ on: Bool) { UserDefaults.standard.set(on, forKey: "mac.clipboard"); if on { clipboard.start() } else { clipboard.stop() } }
    /// False when macOS hasn't allowed it yet.
    @discardableResult func reverseWheel(_ on: Bool) -> Bool {
        if on { guard InputTap.isAllowed else { InputTap.ask(); return false }; wheelReversed = wheel.start() } else { wheel.stop(); wheelReversed = false }
        UserDefaults.standard.set(wheelReversed, forKey: "mac.wheel")
        return wheelReversed == on
    }

    // MARK: Presenting

    /// A picture of the wallpaper goes over the desktop's icons. Nothing on the desktop, and no setting, is touched.
    func present(_ on: Bool) {
        covers.forEach { $0.close() }; covers = []; if let watch { NotificationCenter.default.removeObserver(watch) }; watch = nil
        isPresenting = on
        guard on else { stageAwake.stop(); return }
        stageAwake.start(screenToo: true); cover()
        watch = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.cover() } }
    }
    private func cover() {
        covers.forEach { $0.close() }
        covers = NSScreen.screens.map { screen in
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = .init(Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]; window.ignoresMouseEvents = true; window.backgroundColor = .black
            let wall = NSWorkspace.shared.desktopImageURL(for: screen).flatMap { NSImage(contentsOf: $0) }
            window.contentView = NSHostingView(rootView: ZStack { Color.black; if let wall { Image(nsImage: wall).resizable().scaledToFill() } }.frame(width: screen.frame.width, height: screen.frame.height).clipped())
            window.setFrame(screen.frame, display: true); window.orderFront(nil)
            return window
        }
    }

    // MARK: Cleaning the keyboard

    @discardableResult func clean(seconds: Double = 120) -> Bool {
        guard InputTap.isAllowed else { InputTap.ask(); return false }
        guard keys.start() else { return false }
        cleaningUntil = .now + seconds
        // It always ends by itself, so nobody can be locked out.
        cleaning = Task { [weak self] in try? await Task.sleep(for: .seconds(seconds)); if !Task.isCancelled { self?.doneCleaning() } }
        return true
    }
    func doneCleaning() { cleaning?.cancel(); cleaning = nil; keys.stop(); cleaningUntil = nil }
}

/// One plain colour after another over the whole screen, to make a stuck pixel stand out.
@MainActor final class PixelTest {
    static let shared = PixelTest()
    static let colors: [NSColor] = [.black, .white, .init(srgbRed: 1, green: 0, blue: 0, alpha: 1), .init(srgbRed: 0, green: 1, blue: 0, alpha: 1), .init(srgbRed: 0, green: 0, blue: 1, alpha: 1)]
    private(set) var windows: [NSWindow] = []
    private(set) var step = 0
    private var monitor: Any?

    func start() {
        stop(); step = 0
        windows = NSScreen.screens.map { screen in
            let window = Full(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.level = .screenSaver; window.backgroundColor = Self.colors[0]; window.setFrame(screen.frame, display: true); window.makeKeyAndOrderFront(nil)
            return window
        }
        NSCursor.hide()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { if event.type == .keyDown, event.keyCode == 53 { self?.stop() } else { self?.next() } }
            return nil
        }
    }
    func next() { step += 1; if step >= Self.colors.count { stop() } else { windows.forEach { $0.backgroundColor = Self.colors[step] } } }
    func stop() {
        guard !windows.isEmpty else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil
        windows.forEach { $0.close() }; windows = []; NSCursor.unhide()
    }
    private final class Full: NSWindow { override var canBecomeKey: Bool { true } }
}
