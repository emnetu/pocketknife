import AppKit
import AVFoundation
import Core
import Registry
import ScreenCaptureKit
import SwiftUI

/// Takes a recording from "choose what to record" to the editor.
@MainActor final class RecorderModel: NSObject, ObservableObject, SCContentSharingPickerObserver {
    enum State { case ready, choosing, countdown(Int), recording(Date), finishing, editing(EditorModel), failed(String) }
    static let shared = RecorderModel()

    @Published var state = State.ready
    @Published var recent: [URL] = []
    @AppStorage("recordCamera", store: Kept.store) var camera = ""
    @AppStorage("recordMicrophone", store: Kept.store) var microphone = ""
    @AppStorage("recordSound", store: Kept.store) var sound = false
    private var capture: Capture?
    private var overlay: NSPanel?
    private var counting: Task<Void, Never>?
    /// Tells the menu bar what to show: the time while recording, or nil.
    var clock: (String?) -> Void = { _ in }
    private var tick: Timer?

    var isReady: Bool { if case .ready = state { true } else { false } }
    var isRecording: Bool { if case .recording = state { true } else { false } }
    var cameras: [AVCaptureDevice] { AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices }
    var microphones: [AVCaptureDevice] { AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices }

    func refresh() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: Recording.home, includingPropertiesForKeys: nil)) ?? []
        recent = folders.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("info.json").path) }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Asked for only when someone turns the camera or microphone on.
    func allow(_ type: AVMediaType) async -> Bool { await AVCaptureDevice.requestAccess(for: type) }

    /// macOS shows its own picker, so this app only ever sees the window or screen that was picked.
    func choose() {
        let picker = SCContentSharingPicker.shared
        var options = SCContentSharingPickerConfiguration()
        options.allowedPickerModes = [.singleDisplay, .singleWindow, .singleApplication]
        options.excludedBundleIDs = [AppInfo.bundleID]
        picker.defaultConfiguration = options; picker.maximumStreamCount = 1
        picker.add(self); picker.isActive = true
        state = .choosing
        picker.present()
    }
    private func closePicker() { SCContentSharingPicker.shared.remove(self); SCContentSharingPicker.shared.isActive = false }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        nonisolated(unsafe) let filter = filter
        Task { @MainActor in guard case .choosing = state else { return }; closePicker(); countdown(filter) }
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) { Task { @MainActor in closePicker(); if case .choosing = state { state = .ready } } }
    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) { Task { @MainActor in closePicker(); state = .failed(error.localizedDescription) } }

    private func countdown(_ filter: SCContentFilter) {
        NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) }?.orderOut(nil)
        show(3)
        counting = Task {
            for n in [3, 2, 1] {
                state = .countdown(n)
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { hide(); state = .ready; return }
            }
            hide()
            await start(filter)
        }
    }

    private func start(_ filter: SCContentFilter) async {
        let stamp = Date().formatted(Date.VerbatimFormatStyle(format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) at \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .current))
        let folder = Recording.home.appendingPathComponent("Recording \(stamp)", isDirectory: true)
        let options = CaptureOptions(camera: cameras.contains { $0.uniqueID == camera } ? camera : nil, microphone: microphones.contains { $0.uniqueID == microphone } ? microphone : nil, sound: sound)
        do {
            let capture = try Capture(filter, options: options, folder: folder)
            capture.ended = { [weak self] _ in Task { @MainActor in self?.stop() } }
            self.capture = capture
            try await capture.start()
            let began = Date()
            state = .recording(began); clock("0:00")
            tick = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.clock(Duration.seconds(Date().timeIntervalSince(began)).formatted(.time(pattern: .minuteSecond))) }
            }
        } catch { fail(error) }
    }

    /// The menu bar icon, the shortcut and macOS's own stop button all end up here.
    func stop() {
        counting?.cancel(); counting = nil
        guard isRecording, let capture else { return }
        state = .finishing; tick?.invalidate(); tick = nil; clock(nil); self.capture = nil
        Task {
            do { try await edit(capture.stop()) } catch { fail(error) }
            AppModel.shared.showTool(Tools.find("record-screen"))
        }
    }

    func open(_ folder: URL) { Task { do { try await edit(Recording(opening: folder)) } catch { fail(error) } } }
    private func edit(_ recording: Recording) async throws { state = .editing(try await EditorModel(recording)); refresh() }
    private func fail(_ error: Error) {
        tick?.invalidate(); clock(nil); capture = nil
        state = .failed(error.localizedDescription)
        AppModel.shared.showTool(Tools.find("record-screen"))
    }

    private func show(_ n: Int) {
        let panel = NSPanel(contentRect: .init(x: 0, y: 0, width: 180, height: 180), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver; panel.isOpaque = false; panel.backgroundColor = .clear; panel.ignoresMouseEvents = true; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: CountdownView(recorder: self))
        if let screen = NSScreen.main?.frame { panel.setFrameOrigin(.init(x: screen.midX - 90, y: screen.midY - 90)) }
        panel.orderFrontRegardless(); overlay = panel
    }
    private func hide() { overlay?.orderOut(nil); overlay = nil }
}

struct CountdownView: View {
    @ObservedObject var recorder: RecorderModel
    var body: some View {
        if case .countdown(let n) = recorder.state {
            Text("\(n)").font(.system(size: 84, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText(countsDown: true)).animation(Theme.quick, value: n)
                .frame(width: 160, height: 160).background(.regularMaterial, in: .circle).overlay(Circle().strokeBorder(Theme.edge)).padding(10)
                .accessibilityLabel("Recording starts in \(n)")
        }
    }
}

struct RecorderView: View {
    let tool: Tool
    @ObservedObject var recorder = RecorderModel.shared
    @EnvironmentObject var model: AppModel
    /// Pictures of the editor pass a still, since they can't see a video layer.
    var still: NSImage?
    /// Runs only after someone switches the camera or microphone on during this visit, so opening the page never lights the camera.
    @StateObject private var mirror = Mirror()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var calm

    @AppStorage("shortcut", store: Kept.store) private var shortcut = Shortcut.optionCommandK.rawValue
    var body: some View {
        Group {
            switch recorder.state {
            case .editing(let editor):
                EditorView(editor: editor, queue: model.queue, tool: tool, still: still).id(ObjectIdentifier(editor))
                    .toolbar { ToolbarItem { Button { recorder.state = .ready } label: { Label("New Recording", systemImage: "plus") }.help("New recording") } }
            case .finishing: VStack(spacing: 12) { ProgressView(); Text("Getting your recording ready").foregroundStyle(.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            default: setup
            }
        }.onAppear { recorder.refresh() }
            .onChange(of: recorder.isReady) { if !recorder.isReady { mirror.stop() } }
    }

    private var setup: some View {
        GeometryReader { room in ScrollView {
            VStack(spacing: 24) {
                Notice()
                VStack(spacing: 18) {
                    demo.environment(\.night, scheme == .dark).frame(width: 340, height: 192).clipShape(.rect(cornerRadius: 16, style: .continuous)).shadow(color: .black.opacity(0.14), radius: 14, y: 6)
                    VStack(spacing: 6) {
                        if case .failed(let why) = recorder.state {
                            Text("The recording didn’t work").font(.system(size: 22, weight: .bold))
                            Text(why).foregroundStyle(Theme.alert)
                        } else {
                            Text("Record a demo that edits itself").font(.system(size: 22, weight: .bold))
                            Text("Click as you normally would. Every click becomes a smooth zoom you can change afterwards.").foregroundStyle(.secondary)
                        }
                    }.multilineTextAlignment(.center).frame(maxWidth: 380)
                }
                HStack(spacing: 10) {
                    source("Camera", "video", recorder.cameras, $recorder.camera, .video)
                    source("Microphone", "mic", recorder.microphones, $recorder.microphone, .audio)
                    SourceTile(title: "Mac Sound", value: recorder.sound ? "On" : "Off", symbol: "speaker.wave.2", on: recorder.sound) { Button("Off") { recorder.sound = false }; Button("On") { recorder.sound = true } }
                }.frame(maxWidth: 520)
                VStack(spacing: 8) {
                    Button { recorder.choose() } label: { Label("Choose What to Record", systemImage: "record.circle").padding(.horizontal, 10) }.buttonStyle(.borderedProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction).accessibilityLabel("Choose what to record")
                    Text("Stop from the menu bar" + ((Shortcut(rawValue: shortcut) ?? .none) == .none ? "." : ", or press \((Shortcut(rawValue: shortcut) ?? .none).title).")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                if !recorder.recent.isEmpty { earlier }
            }.padding(32).frame(maxWidth: .infinity, minHeight: room.size.height)
        }.scrollBounceBehavior(.basedOnSize) }.paper(Theme.color(.video)).onDisappear { mirror.stop() }
    }

    /// Clicks and zooms by itself, the way a recording will. Once the camera is switched on here, the circle is you.
    @ViewBuilder private var demo: some View {
        if calm || Finders.fixture != nil { RecordScene(on: false) { face } }
        else { PhaseAnimator([false, true]) { on in RecordScene(on: on) { face } } animation: { $0 ? .spring(response: 0.7, dampingFraction: 0.8).delay(1.4) : .spring(response: 0.7, dampingFraction: 0.9).delay(1.8) } }
    }
    @ViewBuilder private var face: some View {
        let size = mirror.camera == nil ? 40.0 : 74
        Group { if let camera = mirror.camera { Looking(session: camera) } else { Circle().fill(Color(white: 0.93)).overlay { Image(systemName: "person.fill").font(.system(size: 18)).foregroundStyle(Color(white: 0.45)) } } }
            .frame(width: size, height: size).clipShape(.circle).overlay(Circle().strokeBorder(.white, lineWidth: 2.5)).shadow(color: .black.opacity(0.25), radius: 5, y: 2)
    }

    private var earlier: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Earlier recordings").font(Theme.Text.heading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(recorder.recent.prefix(8), id: \.self) { folder in
                        Button { recorder.open(folder) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Thumbnail(url: Recording.screen(folder), size: 150).frame(width: 160, height: 100).recess(radius: 12)
                                Text(folder.lastPathComponent.replacingOccurrences(of: "Recording ", with: "")).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                            }.contentShape(.rect)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.frame(maxWidth: 720, alignment: .leading).padding(.top, 12)
    }

    private func source(_ title: String, _ symbol: String, _ devices: [AVCaptureDevice], _ chosen: Binding<String>, _ type: AVMediaType) -> some View {
        let now = devices.first { $0.uniqueID == chosen.wrappedValue }
        return SourceTile(title: title, value: now?.localizedName ?? "Off", symbol: symbol, on: now != nil, level: type == .audio ? mirror.level : nil) {
            Button("Off") { chosen.wrappedValue = ""; mirror.show(nil, type) }
            Divider()
            ForEach(devices, id: \.uniqueID) { device in
                Button(device.localizedName) {
                    Task {
                        if await recorder.allow(type) { chosen.wrappedValue = device.uniqueID; mirror.show(device, type) }
                        else { model.notice = "\(AppInfo.name) isn’t allowed to use the \(title.lowercased()). You can change that in System Settings, under Privacy & Security." }
                    }
                }
            }
        }
    }
}

/// One thing that can be recorded along with the screen: lit when it's on, a menu when it's clicked.
private struct SourceTile<Choices: View>: View {
    let title: String, value: String, symbol: String, on: Bool
    /// How loud it is right now, from 0 to 1, once it's being listened to.
    var level: Double?
    @ViewBuilder var choices: Choices
    @State private var over = false
    var body: some View {
        Menu { choices } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? symbol + ".fill" : symbol + (symbol == "speaker.wave.2" ? "" : ".slash")).font(.system(size: 14)).foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    .frame(width: 32, height: 32).background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary), in: .circle)
                VStack(alignment: .leading, spacing: 1) { Text(title).font(.system(size: 12.5, weight: .semibold)); Text(value).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 0)
                if let level {
                    Capsule().fill(.quaternary).overlay(alignment: .bottom) { Capsule().fill(level > 0.92 ? Theme.alert : Color(nsColor: .systemGreen)).frame(height: max(5, 30 * level)) }.clipShape(.capsule).frame(width: 5, height: 30)
                        .animation(.linear(duration: 0.08), value: level).accessibilityHidden(true)
                }
            }.padding(10).card(14, over: over).contentShape(.rect)
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).onHover { over = $0 }.accessibilityLabel(title).accessibilityValue(value)
    }
}

/// What the chosen camera sees and how loud the chosen microphone is, before anything is recorded. Nothing is kept.
@MainActor final class Mirror: NSObject, ObservableObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    @Published private(set) var camera: AVCaptureSession?
    @Published private(set) var level: Double?
    private var ear: AVCaptureSession?
    nonisolated private static let queue = DispatchQueue(label: "mirror", qos: .userInitiated)

    func show(_ device: AVCaptureDevice?, _ type: AVMediaType) {
        let old = type == .video ? camera : ear
        if type == .video { camera = nil } else { ear = nil; level = nil }
        Self.run(old, false)
        guard let device, let input = try? AVCaptureDeviceInput(device: device) else { return }
        let session = AVCaptureSession(); guard session.canAddInput(input) else { return }
        session.addInput(input)
        if type == .video { camera = session } else {
            let output = AVCaptureAudioDataOutput(); guard session.canAddOutput(output) else { return }
            session.addOutput(output); output.setSampleBufferDelegate(self, queue: Self.queue); ear = session; level = 0
        }
        Self.run(session, true)
    }
    func stop() { Self.run(camera, false); Self.run(ear, false); camera = nil; ear = nil; level = nil }
    /// Starting and stopping can take a moment, so neither holds up the window.
    private static func run(_ session: AVCaptureSession?, _ on: Bool) {
        guard let session else { return }
        nonisolated(unsafe) let it = session
        queue.async { if on { it.startRunning() } else { it.stopRunning() } }
    }
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let power = connection.audioChannels.map(\.averagePowerLevel).max() else { return }
        let now = Self.height(power)
        Task { @MainActor in if level != nil { level = max(now, (level ?? 0) - 0.06) } }
    }
    /// Decibels to a height: silence at the bottom, as loud as it goes at the top.
    nonisolated static func height(_ decibels: Float) -> Double { min(1, max(0, (Double(decibels) + 55) / 55)) }
}

/// The camera's own picture, the way a mirror shows it.
private struct Looking: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> NSView {
        let view = NSView(), layer = AVCaptureVideoPreviewLayer(session: session); layer.videoGravity = .resizeAspectFill
        if let c = layer.connection, c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = true }
        view.layer = layer; view.wantsLayer = true; return view
    }
    func updateNSView(_ view: NSView, context: Context) { (view.layer as? AVCaptureVideoPreviewLayer)?.session = session }
}
