import AppKit
import Core
import Registry
import SwiftUI

/// The tools that start from the screen, the microphone or a web address. Each has a small screen of its own.
struct CaptureToolView: View {
    let tool: Tool
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Button { model.openTool = nil } label: { Label("All tools", systemImage: "chevron.left") }.keyboardShortcut(.cancelAction)
            VStack(alignment: .leading, spacing: 4) {
                Text(tool.name).font(Theme.Text.title)
                Text(tool.summary).font(Theme.Text.body).foregroundStyle(Theme.quiet)
            }
            Notice()
            ScrollView { screen.frame(maxWidth: 620, alignment: .topLeading).frame(maxWidth: .infinity, alignment: .topLeading) }
        }.padding(Theme.Space.l).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var screen: some View {
        switch tool.id {
        case "screenshot": ScreenshotScreen(folder: folder)
        case "capture-text": CaptureTextScreen()
        case "color-picker": ColorScreen()
        case "coordinate-picker": SpotScreen()
        case "record-audio": SoundScreen(folder: folder)
        case "web-to-pdf": WebScreen(folder: folder)
        case "download-video": DownloadScreen(folder: folder)
        case "media-info": InfoScreen(tool: tool)
        default: EmptyView()
        }
    }
    private var folder: URL { if case .folder(let folder) = model.windowDestination { folder } else { .downloadsDirectory } }
}

/// A finished file, with the ways on from it.
private struct SavedFile: View {
    let url: URL
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack {
            FileIcon(url: url); Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle); Spacer()
            if FileKind(url: url) == .image { Button("Mark up") { model.attached = [url]; model.openTool = Tools.find("mark-up") } }
            Button("Open") { NSWorkspace.shared.open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }.padding(10).card()
    }
}

/// macOS asks about the screen once, and only after a button that says why.
private struct ScreenPermission: View {
    @State private var asked = false
    static var isGiven: Bool { Shot.isStandIn || CGPreflightScreenCaptureAccess() }
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Hint("macOS needs your permission before \(AppInfo.name) can see the screen. Pictures stay on this Mac.")
            Button("Ask macOS") { CGRequestScreenCaptureAccess(); asked = true }.buttonStyle(MainButton())
            if asked { Hint("After you switch it on in System Settings, quit \(AppInfo.name) and open it again.") }
        }
    }
}

/// Gets the app's own windows out of the way while the screen is being read.
@MainActor private func outOfTheWay<T: Sendable>(_ work: @Sendable () async throws -> T) async rethrows -> T {
    guard !Shot.isStandIn else { return try await work() }
    NSApp.hide(nil); try? await Task.sleep(for: .milliseconds(300))
    defer { NSApp.unhide(nil); NSApp.activate() }
    return try await work()
}

private struct ScreenshotScreen: View {
    let folder: URL
    @StateObject private var run = Runner<URL?>()
    @State private var what = Shot.What.area
    @State private var wait = 0
    @AppStorage("shot.shadow") private var shadow = true
    @AppStorage("shot.copy") private var copies = true
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if ScreenPermission.isGiven {
                Picker("Take", selection: $what) { Text("Part of the screen").tag(Shot.What.area); Text("A window").tag(Shot.What.window); Text("Whole screen").tag(Shot.What.screen) }.pickerStyle(.segmented)
                Picker("Wait", selection: $wait) { Text("No wait").tag(0); Text("3 seconds").tag(3); Text("10 seconds").tag(10) }.pickerStyle(.segmented)
                if what == .window { Toggle("Keep the window's shadow", isOn: $shadow) }
                Toggle("Copy it too", isOn: $copies)
                Button("Take screenshot", action: take).buttonStyle(MainButton()).keyboardShortcut(.defaultAction).disabled(run.isBusy)
                ProblemText(text: run.problem)
                if let made = run.value ?? nil {
                    if let image = NSImage(contentsOf: made) { Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: 420, maxHeight: 260, alignment: .leading).accessibilityLabel("The screenshot") }
                    SavedFile(url: made)
                }
            } else { ScreenPermission() }
        }
    }
    private func take() {
        let what = what, shadow = shadow, wait = wait, folder = folder, copies = copies
        run.run {
            let made = try await outOfTheWay { try await Task.sleep(for: .seconds(wait)); return try await Shot.take(what, shadow: shadow, in: folder) }
            if copies, let made, let data = try? Data(contentsOf: made) { await MainActor.run { NSPasteboard.general.clearContents(); NSPasteboard.general.setData(data, forType: .png) } }
            return made
        }
    }
}

private struct CaptureTextScreen: View {
    @StateObject private var run = Runner<String?>()
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if ScreenPermission.isGiven {
                Hint("Drag over words in a video, a picture or anything else on screen. They're copied, and the picture isn't kept.")
                Button("Choose part of the screen") {
                    run.run {
                        let words = try await outOfTheWay { try await Shot.words() }
                        if let words { await MainActor.run { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(words, forType: .string) } }
                        return words
                    }
                }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction).disabled(run.isBusy)
                ProblemText(text: run.problem)
                if let words = run.value ?? nil { TextResultView(result: TextResult("Copied", words)) }
            } else { ScreenPermission() }
        }
    }
}

private struct ColorScreen: View {
    @AppStorage("colors.recent") private var stored = Data()
    @State private var now: Tint?
    private var recent: [Tint] { (try? JSONDecoder().decode([Tint].self, from: stored)) ?? [] }
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Button("Pick a colour") {
                NSColorSampler().show { color in
                    guard let color, let tint = Tint(color) else { return }
                    Task { @MainActor in choose(tint) }
                }
            }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
            if let tint = now ?? recent.first {
                RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Color(red: tint.r, green: tint.g, blue: tint.b)).frame(height: 70).accessibilityLabel("The colour \(tint.hex)")
                ForEach(tint.ways) { TextResultView(result: $0) }
            } else { Hint("Click anywhere on screen. The colour is copied as a hex code.") }
            if recent.count > 1 {
                HStack { ForEach(recent) { tint in Button { now = tint } label: { Circle().fill(Color(red: tint.r, green: tint.g, blue: tint.b)).frame(width: 24, height: 24) }.buttonStyle(.plain).help(tint.hex).accessibilityLabel(tint.hex) } }
            }
        }
    }
    private func choose(_ tint: Tint) {
        now = tint; NSPasteboard.general.clearContents(); NSPasteboard.general.setString(tint.hex, forType: .string)
        stored = (try? JSONEncoder().encode(Array(([tint] + recent.filter { $0 != tint }).prefix(12)))) ?? stored
    }
}

private struct SpotScreen: View {
    @State private var results: [TextResult] = []
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Hint("Click for a place, or drag for a size. Counted in points from the top left of the main screen. Press Esc to stop.")
            Button("Point at the screen") {
                NSApp.hide(nil)
                SpotPicker.shared.start { found in
                    NSApp.unhide(nil); NSApp.activate()
                    guard let found else { return }
                    results = [TextResult(found.title, found.text)]
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(found.text, forType: .string)
                }
            }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
            ForEach(results) { TextResultView(result: $0) }
        }.onDisappear { SpotPicker.shared.stop(nil) }
    }
}

private struct SoundScreen: View {
    let folder: URL
    @ObservedObject private var tape = SoundRecorder.shared
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if tape.isRecording {
                Text(Duration.seconds(tape.seconds).formatted(.time(pattern: .minuteSecond))).font(Theme.Text.title).monospacedDigit()
                ProgressView(value: tape.level).accessibilityLabel("How loud it is")
                HStack {
                    Button("Stop and save") { tape.stop() }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
                    Button(tape.isPaused ? "Carry on" : "Pause") { tape.pause() }.buttonStyle(MainButton(primary: false))
                }
            } else {
                Hint("Uses the microphone chosen in System Settings, under Sound. It keeps going if you open another tool.")
                Button("Start recording") { Task { await tape.start(into: folder) } }.buttonStyle(MainButton())
            }
            ProblemText(text: tape.problem)
            if let saved = tape.saved { SavedFile(url: saved) }
        }
    }
}

private struct WebScreen: View {
    let folder: URL
    @StateObject private var run = Runner<URL>()
    @State private var address = ""
    @State private var shape = WebToPDF.Shape.pages
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            TextField("Web address", text: $address).textFieldStyle(.roundedBorder).onSubmit(save)
            Picker("As", selection: $shape) { Text("Pages to print").tag(WebToPDF.Shape.pages); Text("One long page").tag(WebToPDF.Shape.long) }.pickerStyle(.segmented)
            Hint("Visits the page from this Mac like a private window, so pages you have to sign in to won't show your account.")
            if run.isBusy { HStack { ProgressView().controlSize(.small); Text("Opening the page"); Button("Stop") { run.stop() } } }
            else { Button("Save as PDF", action: save).buttonStyle(MainButton()).disabled(address.isEmpty) }
            ProblemText(text: run.problem)
            if let made = run.value { SavedFile(url: made) }
        }.onDisappear { run.stop() }
    }
    private func save() { let address = address, shape = shape, folder = folder; run.value = nil; run.run { try await WebToPDF.save(WebAddress.read(address), as: shape, in: folder) } }
}

private struct DownloadScreen: View {
    let folder: URL
    @StateObject private var run = Runner<URL>()
    @State private var address = ""
    @State private var soundOnly = false
    private let helper = Download.helper()
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            TextField("Link to the video", text: $address).textFieldStyle(.roundedBorder).onSubmit(save)
            Toggle("Only the sound", isOn: $soundOnly)
            Hint("Save only what's yours or what you have permission to keep.")
            if helper == nil {
                Hint("Direct links to a video file work now. For pages with a video in them, install the free yt-dlp and open this again.")
                Link("How to install yt-dlp", destination: URL(string: "https://github.com/yt-dlp/yt-dlp/wiki/Installation")!)
            } else { Hint("Uses the yt-dlp you have installed.") }
            if run.isBusy { HStack { ProgressView(value: run.progress).accessibilityLabel("Downloading"); Button("Stop") { run.stop() } } }
            else { Button("Download", action: save).buttonStyle(MainButton()).disabled(address.isEmpty) }
            ProblemText(text: run.problem)
            if let made = run.value { SavedFile(url: made) }
        }.onDisappear { run.stop() }
    }
    private func save() {
        let address = address, soundOnly = soundOnly, folder = folder, run = run, helper = helper
        run.value = nil
        run.run { try await Download.save(WebAddress.read(address), soundOnly: soundOnly, in: folder, helper: helper) { done in Task { @MainActor in run.progress = done } } }
    }
}

private struct InfoScreen: View {
    let tool: Tool
    @EnvironmentObject var model: AppModel
    @StateObject private var run = Runner<[TextResult]>()
    @State private var file: URL?
    @State private var targeted = false
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack {
                if let file { FileIcon(url: file); Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle) } else { Text("Drop a video, sound or picture here").foregroundStyle(Theme.quiet) }
                Spacer()
                Button("Choose a file") { if let first = chooseFiles(for: tool).first { open(first) } }
            }.padding(10).recess(active: targeted)
            ProblemText(text: run.problem)
            if let rows = run.value {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows) { row in HStack(alignment: .firstTextBaseline) { Text(row.title).foregroundStyle(Theme.quiet).frame(width: 130, alignment: .leading); Text(row.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) } }
                }.padding(Theme.Space.m).frame(maxWidth: .infinity, alignment: .leading).card()
                Button("Copy all") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(rows.map { "\($0.title): \($0.text)" }.joined(separator: "\n"), forType: .string) }
            }
        }
        .onAppear { if let first = model.attached.first { open(first); model.attached = [] } }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { load($0) { if let first = $0.first { open(first) } } }
    }
    private func open(_ url: URL) {
        guard tool.accepts.contains(FileKind(url: url)) else { model.notice = "\(tool.name) can't use “\(url.lastPathComponent)”."; return }
        file = url; run.value = nil; run.run { try await MediaInfo.read(url) }
    }
}
