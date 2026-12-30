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
    @AppStorage("recordCamera") var camera = ""
    @AppStorage("recordMicrophone") var microphone = ""
    @AppStorage("recordSound") var sound = false
    private var capture: Capture?
    private var overlay: NSPanel?
    private var counting: Task<Void, Never>?
    /// Tells the menu bar what to show: the time while recording, or nil.
    var clock: (String?) -> Void = { _ in }
    private var tick: Timer?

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
            Text("\(n)").font(.system(size: 88, weight: .bold)).monospacedDigit().foregroundStyle(Theme.ink).contentTransition(.numericText(countsDown: true)).animation(Theme.quick, value: n)
                .frame(width: 160, height: 160).background(Theme.foam, in: .rect(cornerRadius: 40, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 40, style: .continuous).strokeBorder(Theme.edge)).padding(10)
                .accessibilityLabel("Recording starts in \(n)")
        }
    }
}

struct RecorderView: View {
    let tool: Tool
    @ObservedObject var recorder = RecorderModel.shared
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            ToolBar(title: tool.name) { if case .editing = recorder.state { Button("New recording") { recorder.state = .ready }.buttonStyle(MainButton(primary: false)) } }
            Group {
                switch recorder.state {
                case .editing(let editor): EditorView(editor: editor, queue: model.queue, tool: tool).id(ObjectIdentifier(editor))
                case .finishing: VStack(spacing: 10) { ProgressView().controlSize(.large); Text("Getting your recording ready").font(Theme.Text.heading).foregroundStyle(Theme.ink) }.frame(maxWidth: .infinity, maxHeight: .infinity).recess()
                default: setup
                }
            }.padding([.horizontal, .bottom], Theme.Space.l)
        }.onAppear { recorder.refresh() }
    }

    private var setup: some View {
        HStack(alignment: .top, spacing: Theme.Space.l) {
            VStack(spacing: 6) {
                CutoutView(id: tool.id, color: Theme.color(.video), size: 132, surface: Theme.sunk)
                if case .failed(let why) = recorder.state {
                    Text("The recording didn’t work").font(Theme.Text.heading).foregroundStyle(Theme.ink)
                    Text(why).font(Theme.Text.body).foregroundStyle(Theme.alert).multilineTextAlignment(.center).frame(maxWidth: 400)
                } else {
                    Text("Record a screen or a window").font(Theme.Text.heading).foregroundStyle(Theme.ink)
                    Text("Click as you normally would. Every click becomes a smooth zoom, and you can change each one afterwards.").font(Theme.Text.body).foregroundStyle(Theme.quiet).multilineTextAlignment(.center).frame(maxWidth: 360)
                }
                Button("Choose what to record") { recorder.choose() }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction).padding(.top, 8)
                Text("Stop from the menu bar, or with your \(AppInfo.name) shortcut.").font(Theme.Text.small).foregroundStyle(Theme.quiet).padding(.top, 2)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).recess()
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                source("Camera", recorder.cameras, $recorder.camera, .video)
                source("Microphone", recorder.microphones, $recorder.microphone, .audio)
                Toggle("Sound from the Mac", isOn: $recorder.sound).toggleStyle(.switch).controlSize(.small).tint(Theme.color(.video)).font(Theme.Text.body).foregroundStyle(Theme.ink)
                if !recorder.recent.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Earlier recordings").font(Theme.Text.strong).foregroundStyle(Theme.ink)
                        ForEach(recorder.recent.prefix(5), id: \.self) { folder in
                            Button { recorder.open(folder) } label: {
                                HStack(spacing: 8) { FileIcon(url: Recording.screen(folder), size: 28); Text(folder.lastPathComponent.replacingOccurrences(of: "Recording ", with: "")).font(Theme.Text.small).foregroundStyle(Theme.ink).lineLimit(1); Spacer() }.contentShape(.rect)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Spacer(minLength: 0)
            }.frame(width: 230, alignment: .leading)
        }
    }

    private func source(_ title: String, _ devices: [AVCaptureDevice], _ chosen: Binding<String>, _ type: AVMediaType) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(Theme.Text.small).foregroundStyle(Theme.quiet)
            Picker(title, selection: Binding { devices.contains { $0.uniqueID == chosen.wrappedValue } ? chosen.wrappedValue : "" } set: { id in
                guard !id.isEmpty else { chosen.wrappedValue = ""; return }
                Task {
                    if await recorder.allow(type) { chosen.wrappedValue = id }
                    else { model.notice = "\(AppInfo.name) isn’t allowed to use the \(title.lowercased()). You can change that in System Settings, under Privacy & Security." }
                }
            }) {
                Text("Off").tag("")
                ForEach(devices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
            }.labelsHidden()
        }
    }
}
