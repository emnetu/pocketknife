#if DEBUG
import AppKit
import AVFoundation
import Core
import Registry
import SwiftUI

/// Films the real screens for the launch video, off screen and sharper than any display, with the made-up files. --film FOLDER SCENE
/// Each take is a movie of one part of one window, and a list of when things happened and where the pointer was. The pointer itself isn't in the picture.
@MainActor enum Film {
    /// A window that says it's on a much finer screen, so its text and shapes are drawn for close-ups.
    final class Stage: NSWindow {
        var grain = 6.0
        override var backingScaleFactor: CGFloat { grain }
        override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        @objc func hasKeyAppearance() -> Bool { true }
        @objc func hasMainAppearance() -> Bool { true }
        @objc func _hasActiveAppearance() -> Bool { true }
        @objc func _hasActiveControls() -> Bool { true }
    }
    /// The window is never in front, so without this the first click would only bring it forward.
    final class Host<Content: View>: NSHostingView<Content> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

    static func sharpen(_ window: NSWindow, _ grain: Double) {
        typealias Main = @convention(c) () -> UInt32; typealias Set = @convention(c) (UInt32, UInt32, Double) -> Int32
        let all = UnsafeMutableRawPointer(bitPattern: -2)
        guard let main = dlsym(all, "CGSMainConnectionID"), let set = dlsym(all, "SLSSetWindowResolution") else { return print("no sharp window") }
        _ = unsafeBitCast(set, to: Set.self)(unsafeBitCast(main, to: Main.self)(), UInt32(window.windowNumber), grain)
    }
    static func settle(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

    static func window(_ view: some View, _ size: NSSize = .init(width: 1060, height: 720), grain: Double = 6) async -> Stage {
        let made = Stage(contentRect: .init(origin: .init(x: -4000, y: 200), size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false), host = Host(rootView: view.environmentObject(AppModel.shared).environment(\.controlActiveState, .key))
        made.grain = grain; made.isReleasedWhenClosed = false; made.toolbarStyle = .unified; made.titlebarAppearsTransparent = true; made.appearance = NSApp.appearance; host.sizingOptions = []; host.sceneBridgingOptions = [.toolbars, .title]
        made.contentView = host; made.setContentSize(size); made.setFrameOrigin(.init(x: -4000, y: 200)); made.orderFrontRegardless()
        // macOS puts it back to the display's own sharpness a moment after a window opens or changes size.
        await settle(0.8); sharpen(made, grain); await settle(0.4); return made
    }

    // MARK: The camera

    /// Takes the same part of one window again and again, on a thread of its own, and writes it down.
    final class Camera: @unchecked Sendable {
        let writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor
        let number: UInt32, wide: Int, high: Int, rate: Double, file: URL
        private let clock = DispatchQueue(label: "film.clock", qos: .userInteractive), press = DispatchQueue(label: "film.press", qos: .userInitiated, attributes: .concurrent), ink = DispatchQueue(label: "film.ink", qos: .userInitiated)
        private let grain: Double, part: CGRect, group = DispatchGroup()
        private var timer: DispatchSourceTimer?, taken = 0, waiting = 0, count = 0, next = 0, dry: [Int: (Double, CVPixelBuffer?)] = [:]
        private(set) var times: [Double] = [], missed = 0
        let began = ProcessInfo.processInfo.systemUptime
        var now: Double { ProcessInfo.processInfo.systemUptime - began }

        /// `part` is in points from the window's top left corner.
        init(_ window: NSWindow, _ part: CGRect, grain: Double, rate: Double, clear: Bool, to file: URL) throws {
            try? FileManager.default.removeItem(at: file)
            number = UInt32(window.windowNumber); self.rate = rate; self.file = file; self.grain = grain; self.part = part
            wide = Int(part.width * grain) / 2 * 2; high = Int(part.height * grain) / 2 * 2
            writer = try AVAssetWriter(outputURL: file, fileType: .mov)
            input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: clear ? AVVideoCodecType.proRes4444 : .proRes422, AVVideoWidthKey: wide, AVVideoHeightKey: high, AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]])
            input.expectsMediaDataInRealTime = true
            adaptor = .init(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: wide, kCVPixelBufferHeightKey as String: high, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
            writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
        }
        func start() {
            let t = DispatchSource.makeTimerSource(flags: .strict, queue: clock); t.schedule(deadline: .now(), repeating: 1 / rate, leeway: .nanoseconds(0)); t.setEventHandler { [self] in shot() }; timer = t; t.resume()
        }
        private func shot() {
            let at = now
            if waiting >= 6 { missed += 1; return }
            guard let whole = Shots.grab?(.null, 8, number, 1)?.takeRetainedValue(), let picture = whole.cropping(to: .init(x: part.minX * grain, y: part.minY * grain, width: Double(wide), height: Double(high))) else { missed += 1; return }
            let order = taken; taken += 1; waiting += 1
            // Reading a picture back from the window server is the slow part, so several are read at once and put back in order.
            press.async(group: group) { [self] in
                var made: CVPixelBuffer?
                if let pool = adaptor.pixelBufferPool, picture.width == wide, picture.height == high { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) } else if order < 3 { print("wrong size", whole.width, whole.height, picture.width, picture.height, "wanted", wide, high) }
                if let buffer = made {
                    CVPixelBufferLockBaseAddress(buffer, [])
                    // Kept in the display's own colours. Changing them here would take longer than the reading.
                    if let c = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: wide, height: high, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: picture.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) { c.setBlendMode(.copy); c.interpolationQuality = .none; c.draw(picture, in: .init(x: 0, y: 0, width: wide, height: high)) }
                    CVPixelBufferUnlockBaseAddress(buffer, [])
                }
                let done = made
                ink.async(group: group) { [self] in
                    dry[order] = (at, done)
                    while let (when, sheet) = dry.removeValue(forKey: next) {
                        next += 1; guard let sheet else { continue }
                        while !input.isReadyForMoreMediaData, writer.status == .writing { usleep(300) }
                        adaptor.append(sheet, withPresentationTime: .init(value: CMTimeValue(count), timescale: 60)); count += 1; times.append(when)
                    }
                    clock.async { self.waiting -= 1 }
                }
            }
        }
        func stop() async {
            clock.sync { timer?.cancel(); timer = nil }
            await withCheckedContinuation { done in group.notify(queue: ink) { done.resume() } }
            input.markAsFinished(); await writer.finishWriting()
            let gaps = zip(times.dropFirst(), times).map { $0 - $1 }.sorted()
            print(file.lastPathComponent, writer.status == .completed ? "ok" : "FAILED \(String(describing: writer.error))", times.count, "frames", String(format: "%.2fs, %.1f a second, middle gap %.1f ms, worst %.1f ms, missed %d", now, Double(times.count) / max(0.001, (times.last ?? 0) - (times.first ?? 0)), (gaps.isEmpty ? 0 : gaps[gaps.count / 2]) * 1000, (gaps.last ?? 0) * 1000, missed)); fflush(stdout)
        }
    }

    // MARK: The hand

    /// Moves a pretend pointer over the window with real mouse events, and remembers where it was.
    @MainActor final class Hand {
        let window: NSWindow, camera: Camera
        private(set) var path: [[Double]] = [], marks: [(String, Double)] = []
        var at: CGPoint
        /// How many times slower than life everything here runs.
        let slow: Double
        init(_ window: NSWindow, _ camera: Camera, slow: Double, at: CGPoint) { self.window = window; self.camera = camera; self.slow = slow; self.at = at; note() }
        func mark(_ name: String) { marks.append((name, camera.now)) }
        private func note() { path.append([camera.now, at.x, at.y]) }
        private func send(_ kind: NSEvent.EventType, _ pressure: Float = 0) {
            if let e = NSEvent.mouseEvent(with: kind, location: .init(x: at.x, y: window.frame.height - at.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: kind == .mouseMoved ? 0 : 1, pressure: pressure) { window.sendEvent(e) }
        }
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s * slow)) }
        /// Like a hand: quick off, slow in, and slightly curved.
        func move(to end: CGPoint, _ seconds: Double, bend: Double = 0.06, dragging: Bool = false, ease: (Double) -> Double = { let u = 1 - $0; return 1 - u * u * u * (1 + 3 * $0) * 1 }) async {
            let from = at, began = camera.now, long = seconds * slow, dx = end.x - from.x, dy = end.y - from.y
            while true {
                let t = min(1, (camera.now - began) / long), e = ease(t), side = sin(.pi * e) * bend
                at = .init(x: from.x + dx * e - dy * side, y: from.y + dy * e + dx * side); note(); send(dragging ? .leftMouseDragged : .mouseMoved, dragging ? 1 : 0)
                if t >= 1 { break }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
        func down() async {
            // The split view holds views of its own that refuse a first press while the app is behind others, as it always is here.
            if let hit = window.contentView?.superview?.hitTest(.init(x: at.x, y: window.frame.height - at.y)) {
                let yes: @convention(block) (AnyObject, NSEvent?) -> Bool = { _, _ in true }
                class_replaceMethod(Swift.type(of: hit), #selector(NSView.acceptsFirstMouse(for:)), imp_implementationWithBlock(yes), "c@:@")
            }
            mark("down"); send(.leftMouseDown, 1)
        }
        func up() { mark("up"); send(.leftMouseUp) }
        /// Some controls hold on until the button comes up, so that's sent from somewhere else.
        func click(_ held: Double = 0.09) async {
            mark("down"); let spot = CGPoint(x: at.x, y: window.frame.height - at.y), number = window.windowNumber
            DispatchQueue.global().asyncAfter(deadline: .now() + held * slow) { if let e = NSEvent.mouseEvent(with: .leftMouseUp, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 0) { NSApplication.shared.postEvent(e, atStart: false) } }
            send(.leftMouseDown, 1); await settle(held * slow + 0.02); mark("up")
        }
        func save(_ part: CGRect, grain: Double) {
            let said: [String: Any] = ["slow": slow, "part": [part.minX, part.minY, part.width, part.height], "window": [window.frame.width, window.frame.height], "grain": grain, "times": camera.times, "path": path, "marks": marks.map { ["name": $0.0, "at": $0.1] }]
            try? JSONSerialization.data(withJSONObject: said).write(to: camera.file.deletingPathExtension().appendingPathExtension("json"))
        }
    }
    /// How much slower than life the app's own springs run while they're filmed, so there's a picture for every moment of them. The cut plays them at their real speed.
    nonisolated(unsafe) static var pace = 1.0
    nonisolated static func slowed(_ a: Animation) -> Animation { pace == 1 ? a : a.speed(1 / pace) }
    static func take(_ name: String, _ window: NSWindow, _ part: CGRect, grain: Double, rate: Double = 60, slow: Double = 1, clear: Bool = false, from: CGPoint, _ act: (Hand) async -> Void) async {
        do {
            let camera = try Camera(window, part, grain: grain, rate: rate, clear: clear, to: folder.appendingPathComponent(name + ".mov")), hand = Hand(window, camera, slow: slow, at: from)
            sharpen(window, grain); await settle(0.3); camera.start(); await settle(0.25); await act(hand); await settle(0.25); await camera.stop(); hand.save(part, grain: grain)
        } catch { print("FAILED", name, error) }
    }
    static var folder = URL(fileURLWithPath: "/tmp")

    static func run(to place: URL, _ scene: String) async {
        guard Finders.fixture != nil else { print("set PK_FIXTURE"); return }
        folder = place; try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSApp.appearance = NSAppearance(named: .darkAqua); ClickThrough.ready()
        AppModel.shared.finderEnabled = true; AppModel.shared.tools = Tools.all; Recents.shared.access = .allowed
        switch scene {
        case "free-up": await freeUp()
        case "slow": await slowMac()
        case "upscale": await upscale()
        case "rules": await rules()
        case "organize": await organize()
        case "map": await map()
        case "sweep": await sweep()
        case "wall": await wall()
        case "copies": await copies()
        case "icon": icon()
        case let one where one.hasPrefix("tile-"): await tile(String(one.dropFirst(5)))
        default: print("no scene called \(scene)")
        }
    }

    // MARK: Scenes

    /// Clean Up with 18.4 GB that could go: dragged up from nothing, then sent off.
    private static func freeUp() async {
        func one(_ name: String, _ megabytes: Double, _ days: Double, _ reason: String, _ sure: Bool) -> Proposal {
            let url = (Finders.fixture ?? .temporaryDirectory).appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try? Data("made up".utf8).write(to: url) }
            return Proposal(file: Fixtures.file(url.path, megabytes, days), reason: reason, sure: sure, canGetBack: sure)
        }
        let again = "An installer you can download again.", open = "Everything in it is already unpacked beside it."
        let sure = [("Xcode_27.xip", 3_420.0, 96.0, again), ("Studio 11.pkg", 3_100, 410, again), ("Installer 4.2.dmg", 2_640, 240, again), ("Sound library.zip", 2_180, 151, open), ("Textures pack.zip", 1_760, 208, open), ("Trip photos.zip", 1_490, 330, open), ("Blender 5.1.dmg", 1_130, 122, again), ("Dataset march.zip", 980, 287, open), ("Fonts backup.zip", 740, 320, open), ("old-shop.zip", 510, 402, open), ("Player 8.dmg", 450, 187, again)].map { one("Downloads/" + $0.0, $0.1, $0.2, $0.3, true) }
        let other = [("Downloads/Conference talk.mov", 4_900.0, 400.0, "A download not opened in a year."), ("Movies/Beach day.mov", 3_700, 800, "A video not opened in 2 years."), ("Documents/Archive 2023.zip", 1_900, 760, "Not opened in 2 years."), ("Music/Live set.wav", 1_200, 740, "Not opened in 2 years."), ("Downloads/Poster large.jpg", 310, 150, "A download not opened in 5 months.")].map { one($0.0, $0.1, $0.2, $0.3, false) }
        let plan = FreeUpPlan(target: .max, picked: sure, others: other, by: nil), review = FreeUpModel.review(plan)
        Fixtures.findings(); CleanUp.shared.free.state = .ready(review, FreeUpModel.note(plan)); AppModel.shared.openTool = Tools.find("free-up-space")
        let w = await window(WindowView(), grain: 8), wide = 797.0, unit = wide / Double(review.all), left = 238.0, bar = 163.0, end = left + Double(review.total) * unit
        review.reach(0); await settle(0.5)
        await take("free-up", w, .init(x: 214, y: 52, width: 846, height: 476), grain: 8, rate: 40, slow: 7, from: .init(x: left + 2, y: bar)) { hand in
            await hand.down(); await hand.wait(0.1)
            await hand.move(to: .init(x: end + 3, y: bar), 1.5, bend: 0, dragging: true, ease: { $0 * $0 * (3 - 2 * $0) }); hand.mark("full")
            await hand.wait(0.1); hand.up(); await hand.wait(0.15)
            await hand.move(to: .init(x: 968, y: 99), 0.55); hand.mark("there"); await hand.wait(0.12)
            await hand.down(); await hand.wait(0.1)
            // The question in between is left out. This is what the page does once the files have gone.
            hand.at = .init(x: hand.at.x, y: hand.at.y + 60); hand.up(); hand.at = .init(x: hand.at.x, y: hand.at.y - 60)
            review.cleanup.changed(Set(sure.map(\.id))); hand.mark("gone"); await hand.wait(0.7)
            review.cleanup.step = .emptied(18_400_000_000, left: 0); hand.mark("freed"); await hand.wait(0.8)
        }
        w.orderOut(nil)
    }

    /// Memory is low, and four forgotten things go.
    private static func slowMac() async {
        AIModel.shared.stand = MockProvider { _ in "" }; Fixtures.slow(.memory); SlowModel.shared.showsList = false; AppModel.shared.openTool = Tools.find("slow-mac")
        let w = await window(WindowView(), grain: 7); await settle(0.4)
        await take("slow", w, .init(x: 300, y: 56, width: 674, height: 588), grain: 7, rate: 40, slow: 4, from: .init(x: 700, y: 470)) { hand in
            await hand.wait(0.15); await hand.move(to: .init(x: 868, y: 582), 0.45); hand.mark("there"); await hand.wait(0.1)
            await hand.click(0.07); SlowModel.shared.step = .quitting; hand.mark("quitting"); await hand.wait(0.3)
            Fixtures.slow(.after); hand.mark("after"); await hand.wait(1.1)
        }
        w.orderOut(nil)
    }

    /// The real thing: the picture is made larger by the app itself, then the seam is pulled across.
    private static func upscale() async {
        let model = AppModel.shared, out = folder.deletingLastPathComponent().appendingPathComponent("made"); try? FileManager.default.removeItem(at: out); try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true); model.resultsFolder = out.path
        let picture = folder.deletingLastPathComponent().appendingPathComponent("look/samples/Harbour.png"); model.attached = [picture]; model.openTool = Tools.find("upscale-image")
        let w = await window(WindowView(), .init(width: 1500, height: 860), grain: 2); await settle(1); Shots.shoot(w, "upscale-before", folder)
        _ = await ClickThrough.click(w, "Upscale"); let end = Date.now + 100; await settle(1)
        while model.queue.jobs.contains(where: \.isActive), .now < end { await settle(0.3) }
        await settle(2.5); Shots.shoot(w, "upscale-after", folder); print("made", (try? FileManager.default.contentsOfDirectory(atPath: out.path)) ?? [])
        // The picture is 16:9 and as wide as the page lets it be.
        let wide = 1500.0 - 214 - 312 - 48, high = wide * 9 / 16, room = CGRect(x: 214, y: 0, width: wide + 48, height: 860)
        guard let seam = await ScreenCheck.place(w, "Before and after") else { return print("no seam", room, high) }
        print("seam", seam); let mid = CGPoint(x: seam.midX, y: seam.midY)
        await take("upscale", w, .init(x: seam.minX - 12, y: seam.minY - 11.5, width: seam.width + 24, height: seam.height + 23), grain: 5, rate: 40, slow: 10, from: mid) { hand in
            await hand.down(); await hand.wait(0.02)
            await hand.move(to: .init(x: seam.minX + seam.width * 0.93, y: mid.y), 0.08, bend: 0, dragging: true, ease: { $0 * $0 * (3 - 2 * $0) }); hand.mark("right"); await hand.wait(0.06)
            hand.mark("go"); await hand.move(to: .init(x: seam.minX + seam.width * 0.06, y: mid.y), 0.9, bend: 0, dragging: true, ease: { $0 * $0 * (3 - 2 * $0) }); hand.mark("left"); await hand.wait(0.06); hand.up()
        }
        w.orderOut(nil)
    }

    /// A sentence, the rule it becomes, and the first file it looks after.
    private static func rules() async {
        guard let (home, _) = try? await PretendRules.use(folder.deletingLastPathComponent().appendingPathComponent("look/rules-film-\(Int(Date.now.timeIntervalSince1970))")) else { return print("no home") }
        let rules = RulesModel.shared, notice = RuleNotice.shared, downloads = home.appendingPathComponent("Downloads"); AIModel.shared.stand = PretendRules.provider(); notice.lasts = 60
        notice.anchor = { NSScreen.main.map { (NSRect(x: -3000, y: 900, width: 20, height: 20), $0) } }; var told = false
        AppModel.shared.openTool = Tools.find("rules"); let w = await window(WindowView(), grain: 6); await settle(0.6)
        await take("rules", w, .init(x: 214, y: 40, width: 846, height: 680), grain: 6, rate: 40, slow: 4, from: .init(x: 640, y: 560)) { hand in
            hand.mark("type"); for c in "Keep my Downloads tidy" { rules.sentence.append(c); await hand.wait(c == " " ? 0.05 : 0.032) }; hand.mark("typed")
            await hand.move(to: .init(x: 812, y: 441), 0.35); hand.mark("there"); await hand.wait(0.06); await hand.click(0.07); await hand.wait(0.05)
            for _ in 0..<200 where rules.draft == nil { await settle(0.02) }; hand.mark("card"); await hand.wait(1.0)
            await hand.move(to: .init(x: 1005, y: 692), 0.45); hand.mark("on"); await hand.wait(0.06); await hand.click(0.07); rules.turnOn(); await hand.wait(0.5)
        }
        // The rule looks after a real file, and the notice says so.
        rules.tell = { t in told = true; notice.show(t) }; notice.show(.back("")); await settle(0.3)
        _ = try? PretendRules.drop("lease 2026.pdf", in: downloads); for _ in 0..<400 where !told { await settle(0.05) }
        await settle(1); let size = notice.pane?.frame.size ?? .init(width: 340, height: 72), small = await bare(NoticeView(notice: notice), size, grain: 10)
        print("notice", size, told); await take("notice", small, .init(origin: .zero, size: size), grain: 10, rate: 30, clear: true, from: .zero) { await $0.wait(0.4) }; small.orderOut(nil)
        await settle(0.3); await take("rules-did", w, .init(x: 214, y: 40, width: 846, height: 680), grain: 6, rate: 30, from: .zero) { await $0.wait(0.4) }
        notice.hide(); rules.tell = nil; await rules.stop(); w.orderOut(nil)
    }

    /// Now and After, as Claude suggests it, then done.
    private static func organize() async {
        guard let home = try? PretendHome.use(folder.deletingLastPathComponent().appendingPathComponent("look/organize-film-\(Int(Date.now.timeIntervalSince1970))")) else { return print("no home") }
        try? FileManager.default.moveItem(at: home.appendingPathComponent("UW Capstone Project"), to: home.appendingPathComponent("Final project"))
        // Two things that would still name an old place. The page about them is good, but there's no time to read it.
        for one in [".zshrc", "site-link"] { try? FileManager.default.removeItem(at: home.appendingPathComponent(one)) }
        let organize = OrganizeModel.shared; AIModel.shared.stand = PretendHome.provider(); AppModel.shared.openTool = Tools.find("organize-mac")
        let w = await window(WindowView(), grain: 6); organize.look(with: AIModel.shared.provider); for _ in 0..<200 where organize.settled == nil { await settle(0.05) }; await settle(0.8)
        await take("organize", w, .init(x: 214, y: 52, width: 846, height: 668), grain: 6, rate: 40, slow: 4, from: .init(x: 800, y: 560)) { hand in
            await hand.wait(0.2); await hand.move(to: .init(x: 972, y: 688), 0.45); hand.mark("there"); await hand.wait(0.1); await hand.down(); await hand.wait(0.1)
            // The question in between is left out.
            hand.at = .init(x: hand.at.x, y: hand.at.y - 90); hand.up(); hand.at = .init(x: hand.at.x, y: hand.at.y + 90)
            organize.apply(); hand.mark("go"); for _ in 0..<400 { if case .done = organize.state { break }; await settle(0.02) }; hand.mark("done"); await hand.wait(1.0)
        }
        AIModel.shared.stand = nil; PretendHome.putBack(); w.orderOut(nil)
    }

    /// Everything on the disk as blocks, then into one of them.
    private static func map() async {
        let root = "/Users/you/Home", clean = CleanUp.shared; var made: [String: [StorageModel.Node]] = [:]
        func add(_ path: String, _ gigabytes: Double) {
            var at = root + "/" + path; let bytes = Int64(gigabytes * 1e9)
            made[StorageModel.parent(at), default: []].append(.init(path: at, size: bytes, kind: .file(Fixtures.file(at, gigabytes * 1000, 200))))
            while StorageModel.parent(at) != root { at = StorageModel.parent(at); let up = StorageModel.parent(at), old = made[up]?.first { $0.path == at }?.size ?? 0; made[up]?.removeAll { $0.path == at }; made[up, default: []].append(.init(path: at, size: old + bytes, kind: .folder)) }
        }
        for (path, size) in [("Movies/Beach day.mov", 18.2), ("Movies/Conference talk.mov", 9.4), ("Movies/Exports/Cut 3.mp4", 7.1), ("Movies/Exports/Cut 2.mp4", 6.8), ("Movies/Drone/Coast 1.mov", 5.9), ("Movies/Drone/Coast 2.mov", 4.2), ("Movies/Interview.mov", 3.7), ("Pictures/Trip/IMG 1.heic", 4.6), ("Pictures/Trip/IMG 2.heic", 3.9), ("Pictures/Scans/a.png", 3.1), ("Pictures/Raw/b.dng", 6.4), ("Music/Live set.wav", 5.2), ("Music/Demos/one.aiff", 3.3), ("Music/Demos/two.aiff", 2.1), ("Documents/Thesis/figures.pdf", 2.7), ("Documents/Archive 2023.zip", 3.6), ("Documents/Book.pdf", 1.9), ("Downloads/Xcode_27.xip", 3.4), ("Downloads/Studio 11.pkg", 3.1), ("Downloads/Trip photos.zip", 4.8), ("Projects/old-shop/node_modules.zip", 5.6), ("Projects/weather/build.zip", 3.9), ("Projects/pocket-garden/a.zip", 2.2), ("Holiday.mov", 11.3), ("Backup.zip", 6.2)] as [(String, Double)] { add(path, size) }
        clean.map.stage(root, made.mapValues { $0.sorted { $0.size > $1.size } }); AppModel.shared.openTool = Tools.find("storage-explorer"); Fixtures.findings()
        let w = await window(WindowView(), grain: 6); await settle(0.4); Shots.shoot(w, "map-look", folder)
        await take("map", w, .init(x: 214, y: 52, width: 846, height: 668), grain: 6, rate: 40, slow: 4, from: .init(x: 640, y: 420)) { hand in
            await hand.wait(0.1); await hand.move(to: .init(x: 380, y: 330), 0.3); hand.mark("there"); await hand.wait(0.05); await hand.click(0.06); hand.mark("in"); await hand.wait(0.7)
        }
        w.orderOut(nil)
    }

    /// Old screenshots, picked by pulling the bar.
    private static func sweep() async {
        let pictures = PretendShot.all(in: folder.appendingPathComponent("pretend")), sweep = CleanUp.shared.sweep, more = folder.appendingPathComponent("pretend-more")
        // As many as pile up on a real Mac, at the size a Retina screen makes them.
        try? FileManager.default.removeItem(at: more); try? FileManager.default.createDirectory(at: more, withIntermediateDirectories: true)
        let shots = (0..<84).map { i in let from = pictures[i % pictures.count], url = i < pictures.count ? from : more.appendingPathComponent("\(i) \(from.lastPathComponent)"); if i >= pictures.count { try? FileManager.default.copyItem(at: from, to: url) }
            return Proposal(file: Fixtures.file(url.path, 3.1 + Double(i * 7 % 11) * 0.55, i < 52 ? 380 + Double(i * 9) : 20 + Double(i) * 1.7), reason: PretendShot.kinds[i % 5], sure: true) }
        sweep.review = Review([.init(title: "Over a year old", items: Array(shots.prefix(52))), .init(title: "Last six months", items: Array(shots.dropFirst(52)))], removing: []); sweep.state = .ready; Fixtures.findings(); AppModel.shared.openTool = Tools.find("screenshot-sweep")
        let w = await window(WindowView(), grain: 6); await settle(0.8)
        await take("sweep", w, .init(x: 214, y: 52, width: 846, height: 668), grain: 6, rate: 40, slow: 4, from: .init(x: 240, y: 163)) { hand in
            await hand.down(); await hand.wait(0.06); await hand.move(to: .init(x: 640, y: 163), 0.8, bend: 0, dragging: true, ease: { $0 }); hand.mark("full"); await hand.wait(0.2); hand.up(); await hand.wait(0.2)
        }
        w.orderOut(nil)
    }

    /// A real scan of 12,006 real files, at its real speed. The same sizes and copies as Benchmark/run.py, under kinder names.
    private static func copies() async {
        let place = Finders.fixture!, model = AppModel.shared, clean = CleanUp.shared
        model.attached = []; Fixtures.findings(); model.openTool = Tools.find("find-duplicates"); let w = await window(WindowView(), grain: 6); await settle(0.5)
        for name in ["warm", "copies"] {
            let began = Date.now
            if name == "warm" { clean.copies.scan(place); while clean.copies.state != .ready { await settle(0.005) }; print("scan", Date.now.timeIntervalSince(began), clean.copies.totals.files, clean.copies.extras.count); clean.copies.state = .idle; await settle(1); continue }
            await take(name, w, .init(x: 214, y: 52, width: 846, height: 476), grain: 6, rate: 60, slow: 1, from: .init(x: 800, y: 300)) { hand in
                await hand.wait(0.3); clean.copies.scan(place); hand.mark("go"); while clean.copies.state != .ready { await settle(0.004) }; hand.mark("done"); await hand.wait(0.6)
            }
        }
        // Down through what it found.
        func scroller(_ v: NSView) -> NSScrollView? { if let s = v as? NSScrollView, s.frame.width > 700 { return s }; for one in v.subviews { if let s = scroller(one) { return s } }; return nil }
        if let list = scroller(w.contentView!) {
            list.verticalScroller?.alphaValue = 0; list.hasVerticalScroller = false; let from = list.contentView.bounds.origin.y
            await take("copies-list", w, .init(x: 214, y: 52, width: 846, height: 668), grain: 5, rate: 40, slow: 12, from: .init(x: 800, y: 300)) { hand in
                await hand.wait(0.02); hand.mark("roll"); let began = ProcessInfo.processInfo.systemUptime
                while true { let t = (ProcessInfo.processInfo.systemUptime - began) / hand.slow / 1.2; if t >= 1 { break }; let k = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2; list.contentView.scroll(to: .init(x: 0, y: from + k * 3000)); list.reflectScrolledClipView(list.contentView); await settle(0.012) }
                hand.mark("end"); await hand.wait(0.02)
            }
        } else { print("no list to scroll") }
        print("extras", clean.copies.extras.count, clean.copies.totals); Shots.shoot(w, "copies-look", folder); w.orderOut(nil)
    }

    /// The icon in pieces, so the ending can open its blades.
    private static func icon() {
        let knife = Knife(), shape = RoundedRectangle(cornerRadius: 186, style: .continuous)
        func save(_ v: some View, _ name: String) {
            let r = ImageRenderer(content: v); r.scale = 1.5; guard let i = r.cgImage else { return print("no", name) }
            try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("icon-\(name).png"))
        }
        save(shape.fill(Knife.tone(0xFFFFFF, 0xE9ECF1)).overlay { shape.strokeBorder(.black.opacity(0.05), lineWidth: 2) }.frame(width: 824, height: 824).shadow(color: .black.opacity(0.28), radius: 14, y: 10).frame(width: 1024, height: 1024), "tile")
        for (name, one) in [("orange", knife.blade(0xFFA550, 0xF07A14, 0, 280, 84)), ("teal", knife.blade(0x2CC4B1, 0x0F9585, 0, 335, 88)), ("purple", knife.blade(0x7B7BFA, 0x5252DC, 0, 375, 92))] { save(one.frame(width: 640, height: 640), name) }
        save(knife.handle.frame(width: 640, height: 640), "handle")
    }

    /// Every tool's picture, waking up from the middle outward.
    private final class Ripple: ObservableObject { @Published var far = -1.0 }
    private struct Wall: View {
        @ObservedObject var ripple: Ripple
        static let across = 12, gap = 12.0, all = Tools.working
        /// Where each one is, from the middle, counted in tiles.
        static func far(_ i: Int) -> Double { let rows = (all.count + across - 1) / across, x = Double(i % across) - Double(across - 1) / 2, y = Double(i / across) - Double(rows - 1) / 2; return hypot(x, y * 0.8) }
        var body: some View {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(200), spacing: Self.gap), count: Self.across), spacing: Self.gap) {
                ForEach(Array(Self.all.enumerated()), id: \.element.id) { i, tool in ToolScene(tool: tool, on: Self.far(i) <= ripple.far).frame(width: 200, height: 124).background(Theme.pair(0xFFFFFF, 0x242427)).clipShape(.rect(cornerRadius: 14, style: .continuous)) }
            }.environment(\.night, true)
        }
    }
    private static func wall() async {
        let ripple = Ripple(), rows = (Wall.all.count + Wall.across - 1) / Wall.across, size = NSSize(width: Double(Wall.across) * 212 - 12, height: Double(rows) * 136 - 12), w = await bare(Wall(ripple: ripple), size, grain: 3)
        print("wall", Wall.all.count, "tools", rows, "rows"); for (i, t) in Wall.all.enumerated() { print(i, t.id, terminator: "  ") }; print()
        await take("wall", w, .init(origin: .zero, size: size), grain: 3, rate: 40, slow: 4, clear: true, from: .zero) { hand in
            await hand.wait(0.1); hand.mark("wake"); let began = ProcessInfo.processInfo.systemUptime
            // All at once. The cut lays them out and sets them going.
            _ = began; ripple.far = 99; await hand.wait(0.75)
        }
        w.orderOut(nil)
    }
    /// One tool's picture, large.
    private static func tile(_ ids: String) async {
        for id in ids.split(separator: "+").map(String.init) {
            guard let tool = Tools.find(id) else { print("no tool", id); continue }
            let ripple = Ripple(); struct One: View { let tool: Tool; @ObservedObject var ripple: Ripple; var body: some View { ToolScene(tool: tool, on: ripple.far > 0).background(Theme.pair(0xFFFFFF, 0x242427)).environment(\.night, true) } }
            let size = NSSize(width: 480, height: 298), w = await bare(One(tool: tool, ripple: ripple), size, grain: 7)
            await take("tile-" + id, w, .init(origin: .zero, size: size), grain: 7, rate: 40, slow: 4, from: .zero) { hand in await hand.wait(0.05); hand.mark("wake"); ripple.far = 1; await hand.wait(0.65) }
            w.orderOut(nil)
        }
    }
    /// A window with nothing of its own around the view.
    private static func bare(_ view: some View, _ size: NSSize, grain: Double) async -> Stage {
        let made = Stage(contentRect: .init(origin: .init(x: -8000, y: 100), size: size), styleMask: [.borderless], backing: .buffered, defer: false), host = NSHostingView(rootView: view.environmentObject(AppModel.shared).environment(\.controlActiveState, .key))
        made.grain = grain; made.isReleasedWhenClosed = false; made.isOpaque = false; made.backgroundColor = .clear; made.hasShadow = false; made.appearance = NSApp.appearance; host.sizingOptions = []; made.contentView = host; made.setContentSize(size); made.setFrameOrigin(.init(x: -8000, y: 100)); made.orderFrontRegardless()
        await settle(0.8); sharpen(made, grain); await settle(0.5); return made
    }
}
#endif
