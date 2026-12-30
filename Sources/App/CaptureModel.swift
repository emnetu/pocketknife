import AppKit
import AVFoundation
import Core

/// The clipboard. Checks use one of their own, so they never touch what the person has copied.
@MainActor enum Board { static var current = NSPasteboard.general }

/// Lets someone point at the screen: a click gives a place, a drag gives a size.
@MainActor final class SpotPicker {
    static let shared = SpotPicker()
    private var windows: [NSWindow] = [], answer: ((String, String)?) -> Void = { _ in }
    /// For checks: works without covering anyone's screen.
    var isQuiet = false
    var first: NSWindow? { windows.first }
    var isOpen: Bool { !windows.isEmpty }

    func start(_ done: @escaping ((title: String, text: String)?) -> Void) {
        stop(nil); answer = done
        windows = NSScreen.screens.map { screen in
            let window = Glass(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.level = .screenSaver; window.isOpaque = false; window.setFrame(screen.frame, display: true)
            // Nearly clear: macOS sends clicks straight through a window that's completely clear.
            window.backgroundColor = NSColor.black.withAlphaComponent(0.01)
            window.contentView = SpotView(frame: .init(origin: .zero, size: screen.frame.size)); if !isQuiet { window.orderFrontRegardless() }
            return window
        }
        if !isQuiet { windows.first?.makeKey() }
    }
    func stop(_ result: (String, String)?) {
        guard isOpen else { return }
        windows.forEach { $0.close() }; windows = []
        let tell = answer; answer = { _ in }; tell(result)
    }
    private final class Glass: NSWindow { override var canBecomeKey: Bool { true } }
}

final class SpotView: NSView {
    private var here: CGPoint?, start: CGPoint?
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() { trackingAreas.forEach(removeTrackingArea); addTrackingArea(.init(rect: bounds, options: [.mouseMoved, .activeAlways, .cursorUpdate, .mouseEnteredAndExited], owner: self)) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func mouseMoved(with event: NSEvent) { here = event.locationInWindow; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { here = nil; needsDisplay = true }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow; here = start; needsDisplay = true }
    override func mouseDragged(with event: NSEvent) { here = event.locationInWindow; needsDisplay = true }
    override func mouseUp(with event: NSEvent) {
        guard let start else { return }
        let a = screen(start), b = screen(event.locationInWindow), box = Spot.rect(from: a, to: b)
        SpotPicker.shared.stop(box.width < 3 && box.height < 3 ? ("Place", Spot.text(b)) : ("Area: x, y, width, height", Spot.text(box)))
    }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { SpotPicker.shared.stop(nil) } }

    private func screen(_ p: CGPoint) -> CGPoint { Spot.point(window?.convertPoint(toScreen: p) ?? p, mainHeight: Double(NSScreen.screens.first?.frame.height ?? 0)) }
    override func draw(_ dirty: NSRect) {
        guard let here else { return }
        NSColor.controlAccentColor.setStroke()
        var words = Spot.text(screen(here))
        if let start {
            let box = Spot.rect(from: start, to: here); let line = NSBezierPath(rect: box); line.lineWidth = 1.5; line.stroke(); NSColor.controlAccentColor.withAlphaComponent(0.15).setFill(); box.fill()
            words += "   \(Int(box.width)) × \(Int(box.height))"
        } else {
            for (a, b) in [(CGPoint(x: here.x, y: 0), CGPoint(x: here.x, y: bounds.maxY)), (CGPoint(x: 0, y: here.y), CGPoint(x: bounds.maxX, y: here.y))] { NSBezierPath.strokeLine(from: a, to: b) }
        }
        let text = NSAttributedString(string: words, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white]), size = text.size()
        let at = CGPoint(x: min(here.x + 14, bounds.maxX - size.width - 16), y: max(8, here.y - size.height - 18)), back = CGRect(origin: at, size: size).insetBy(dx: -8, dy: -4)
        NSColor.black.withAlphaComponent(0.8).setFill(); NSBezierPath(roundedRect: back, xRadius: 6, yRadius: 6).fill(); text.draw(at: at)
    }
}

/// Records sound until told to stop, even if its screen is closed. Quitting the app saves what there is.
@MainActor final class SoundRecorder: ObservableObject {
    static let shared = SoundRecorder()
    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    @Published private(set) var seconds = 0.0
    @Published private(set) var level = 0.0
    @Published private(set) var saved: URL?
    @Published var problem: String?
    private var tape: AVAudioRecorder?, space: URL?, folder: URL?, clock: Timer?, ending: NSObjectProtocol?

    func start(into folder: URL) async {
        guard !isRecording else { return }
        problem = nil; saved = nil
        guard await AVCaptureDevice.requestAccess(for: .audio) else { problem = "Allow the microphone in System Settings, under Privacy & Security."; return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let space = try Placer.workspace(near: folder)
            let tape = try AVAudioRecorder(url: space.appendingPathComponent("sound.m4a"), settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000])
            tape.isMeteringEnabled = true
            guard tape.record() else { try? FileManager.default.removeItem(at: space); throw Problem("The microphone couldn't be started. Another app may be holding it.") }
            self.tape = tape; self.space = space; self.folder = folder; isRecording = true; isPaused = false; seconds = 0
            clock = .scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            ending = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } }
        } catch { problem = error.localizedDescription }
    }
    private func tick() { guard let tape else { return }; tape.updateMeters(); seconds = tape.currentTime; level = isPaused ? 0 : max(0, min(1, (Double(tape.averagePower(forChannel: 0)) + 50) / 50)) }
    func pause() { guard let tape else { return }; if isPaused { tape.record() } else { tape.pause() }; isPaused.toggle() }
    func stop() {
        guard let tape, let space, let folder else { return }
        tape.stop(); clock?.invalidate(); if let ending { NotificationCenter.default.removeObserver(ending) }
        let now = Date.now.formatted(.iso8601.year().month().day())
        do { saved = try Placer.place(tape.url, in: folder, name: "Recording \(now)", extension: "m4a"); try? FileManager.default.removeItem(at: space) }
        // The sound is worth more than a tidy disk, so it stays where it was written.
        catch { problem = "\(error.localizedDescription) The recording is still at \(tape.url.path)." }
        self.tape = nil; self.space = nil; self.folder = nil; clock = nil; ending = nil; isRecording = false; isPaused = false; level = 0
    }
}
