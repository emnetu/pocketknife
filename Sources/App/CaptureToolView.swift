import AppKit
import Core
import Registry
import SwiftUI

/// The tools that start from the screen, the microphone or a web address. Each has a small screen of its own.
struct CaptureToolView: View {
    let tool: Tool
    @EnvironmentObject var model: AppModel

    var body: some View { ToolPage(tool: tool) { screen } }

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
            if FileKind(url: url) == .image { Button("Mark Up") { model.attached = [url]; model.openTool = Tools.find("mark-up") } }
            Button("Open") { NSWorkspace.shared.open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }.padding(.horizontal, 14).padding(.vertical, 12).card().isBare()
    }
}

/// macOS asks about the screen once, and only after a button that says why.
private struct ScreenPermission: View {
    @State private var asked = false
    static var isGiven: Bool { Shot.isStandIn || CGPreflightScreenCaptureAccess() }
    var body: some View {
        Rows {
            Hint("macOS needs your permission before \(AppInfo.name) can see the screen. Pictures stay on this Mac.")
            Button("Ask macOS") { CGRequestScreenCaptureAccess(); asked = true }.main()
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
    @AppStorage("shot.shadow", store: Kept.store) private var shadow = true
    @AppStorage("shot.copy", store: Kept.store) private var copies = true
    var body: some View {
        Rows {
            if ScreenPermission.isGiven {
                Pick("Take", selection: $what) { Text("Part of the screen").tag(Shot.What.area); Text("A window").tag(Shot.What.window); Text("Whole screen").tag(Shot.What.screen) }.pickerStyle(.segmented)
                Pick("Wait", selection: $wait) { Text("No wait").tag(0); Text("3 seconds").tag(3); Text("10 seconds").tag(10) }.pickerStyle(.segmented)
                if what == .window { Toggle("Keep the window's shadow", isOn: $shadow) }
                Toggle("Copy it too", isOn: $copies)
                Button("Take Screenshot", action: take).main().keyboardShortcut(.defaultAction).disabled(run.isBusy)
                ProblemText(text: run.problem)
                if let made = run.value ?? nil {
                    if let image = NSImage(contentsOf: made) { Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 300).clipShape(.rect(cornerRadius: 10, style: .continuous)).shadow(color: .black.opacity(0.18), radius: 10, y: 4).accessibilityLabel("The screenshot").isBare() }
                    SavedFile(url: made)
                }
            } else { ScreenPermission() }
        }
    }
    private func take() {
        let what = what, shadow = shadow, wait = wait, folder = folder, copies = copies
        run.run {
            let made = try await outOfTheWay { try await Task.sleep(for: .seconds(wait)); return try await Shot.take(what, shadow: shadow, in: folder) }
            if copies, let made, let data = try? Data(contentsOf: made) { await MainActor.run { Board.current.clearContents(); Board.current.setData(data, forType: .png) } }
            return made
        }
    }
}

private struct CaptureTextScreen: View {
    @StateObject private var run = Runner<String?>()
    var body: some View {
        Rows {
            if ScreenPermission.isGiven {
                Hint("Drag over any words on screen, even in a video. They're copied for you.")
                Button("Choose Part of the Screen") {
                    run.run {
                        let words = try await outOfTheWay { try await Shot.words() }
                        if let words { await MainActor.run { Board.current.clearContents(); Board.current.setString(words, forType: .string) } }
                        return words
                    }
                }.main().keyboardShortcut(.defaultAction).disabled(run.isBusy)
                ProblemText(text: run.problem)
                if let words = run.value ?? nil { TextResultView(result: TextResult("Copied", words)).isBare() }
            } else { ScreenPermission() }
        }
    }
}

private struct ColorScreen: View {
    @AppStorage("colors.recent", store: Kept.store) private var stored = Data()
    @State private var now: Tint?
    private var recent: [Tint] { (try? JSONDecoder().decode([Tint].self, from: stored)) ?? [] }
    var body: some View {
        Rows {
            Button("Pick a Color") {
                NSColorSampler().show { color in
                    guard let color, let tint = Tint(color) else { return }
                    Task { @MainActor in choose(tint) }
                }
            }.main().keyboardShortcut(.defaultAction)
            if let tint = now ?? recent.first {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(red: tint.r, green: tint.g, blue: tint.b)).frame(height: 132).overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.edge) }.overlay(alignment: .bottomLeading) { Text(tint.hex).font(.system(size: 26, weight: .bold, design: .monospaced)).foregroundStyle(0.299 * tint.r + 0.587 * tint.g + 0.114 * tint.b > 0.6 ? .black.opacity(0.85) : .white).padding(16) }.accessibilityElement(children: .ignore).accessibilityLabel("The color \(tint.hex)").isBare()
                ForEach(tint.ways) { TextResultView(result: $0).isBare() }
            } else { Hint("Click anywhere on screen. The color is copied as a hex code.") }
            if recent.count > 1 {
                HStack { ForEach(recent) { tint in Button { now = tint } label: { Circle().fill(Color(red: tint.r, green: tint.g, blue: tint.b)).frame(width: 30, height: 30).overlay(Circle().strokeBorder(Theme.edge)) }.buttonStyle(.plain).help(tint.hex).accessibilityLabel(tint.hex) } }.isBare()
            }
        }
    }
    private func choose(_ tint: Tint) {
        now = tint; Board.current.clearContents(); Board.current.setString(tint.hex, forType: .string)
        stored = (try? JSONEncoder().encode(Array(([tint] + recent.filter { $0 != tint }).prefix(12)))) ?? stored
    }
}

private struct SpotScreen: View {
    @State private var results: [TextResult] = []
    var body: some View {
        Rows {
            Hint("Click for a place, or drag for a size. Counted in points from the top left of the main screen. Press Esc to stop.")
            Button("Point at the Screen") {
                if !SpotPicker.shared.isQuiet { NSApp.hide(nil) }
                SpotPicker.shared.start { found in
                    if !SpotPicker.shared.isQuiet { NSApp.unhide(nil); NSApp.activate() }
                    guard let found else { return }
                    results = [TextResult(found.title, found.text)]
                    Board.current.clearContents(); Board.current.setString(found.text, forType: .string)
                }
            }.main().keyboardShortcut(.defaultAction)
            ForEach(results) { TextResultView(result: $0).isBare() }
        }.onDisappear { SpotPicker.shared.stop(nil) }
    }
}

private struct SoundScreen: View {
    let folder: URL
    @ObservedObject private var tape = SoundRecorder.shared
    var body: some View {
        Rows {
            if tape.isRecording {
                Text(Duration.seconds(tape.seconds).formatted(.time(pattern: .minuteSecond))).font(.system(size: 56, weight: .bold, design: .rounded)).monospacedDigit().frame(maxWidth: .infinity).isBare()
                ProgressView(value: tape.level).accessibilityLabel("How loud it is")
                HStack(spacing: 10) {
                    Button("Stop and Save") { tape.stop() }.main().keyboardShortcut(.defaultAction)
                    Button(tape.isPaused ? "Carry On" : "Pause") { tape.pause() }.main(false)
                }.containerValue(\.rowKind, .action)
            } else {
                Hint("Uses the microphone chosen in System Settings, under Sound. It keeps going if you open another tool.")
                Button("Start Recording") { Task { await tape.start(into: folder) } }.main()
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
        Rows {
            TextField("Web address", text: $address).textFieldStyle(.plain).font(.system(size: 15)).onSubmit(save)
            Pick("As", selection: $shape) { Text("Pages to print").tag(WebToPDF.Shape.pages); Text("One long page").tag(WebToPDF.Shape.long) }.pickerStyle(.segmented)
            Hint("Visits the page from this Mac like a private window, so pages you have to sign in to won't show your account.")
            if run.isBusy { HStack { ProgressView().controlSize(.small); Text("Opening the page"); Spacer(); Button("Stop") { run.stop() } } }
            else { Button("Save as PDF", action: save).main().disabled(address.isEmpty) }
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
    @State private var helper = Download.helper()
    /// Set when a newer downloader, or a first one, is worth trying.
    @State private var want: Download.Want?
    @State private var isUpdating = false
    var body: some View {
        Rows {
            TextField("Link to the video", text: $address).textFieldStyle(.plain).font(.system(size: 15)).onSubmit { save() }
            Toggle("Only the sound", isOn: $soundOnly)
            Hint("Save only what's yours or what you have permission to keep.")
            if run.isBusy {
                if isUpdating { Hint("Getting the newest downloader. Your video is next.") }
                HStack { ProgressView(value: run.progress).accessibilityLabel(isUpdating ? "Getting the newest downloader" : "Downloading"); Button("Stop") { run.stop() } }
            } else if let want {
                Label(want.localizedDescription, systemImage: want.hasOne ? "arrow.triangle.2.circlepath" : "arrow.down.circle").fixedSize(horizontal: false, vertical: true)
                Button(want.hasOne ? "Update and Try Again" : "Get It and Try Again") { save(updating: true) }.main()
                Hint("Gets yt-dlp and Deno, which it needs for some sites, from their pages on GitHub. About 95 MB, checked before use.\(want.hasOne && isTheirs ? " The copy you installed stays as it is." : "")")
                if !want.said.isEmpty { DisclosureGroup("What yt-dlp said") { Hint(want.said).textSelection(.enabled) }.font(.system(size: 12)).foregroundStyle(Theme.quiet).isBare() }
            } else { Button("Download") { save() }.main().disabled(address.isEmpty) }
            ProblemText(text: run.problem)
            if let made = run.value { SavedFile(url: made) }
        }
        .onChange(of: address) { want = nil }
        .onDisappear { run.stop() }
    }
    private var isTheirs: Bool { Downloader.own(Downloader.ytdlp) == nil }
    private func save(updating: Bool = false) {
        guard !address.isEmpty, !run.isBusy else { return }
        let address = address, soundOnly = soundOnly, folder = folder, run = run
        run.value = nil; isUpdating = updating
        run.run {
            let link = try WebAddress.read(address), show: @Sendable (Double) -> Void = { done in Task { @MainActor in run.progress = done } }
            let stuck = Problem("The site still won't hand over this video, even with the newest downloader. Check that it plays in your browser, or try again another day.")
            if updating {
                let isNew = try await Downloader.update(progress: show)
                await MainActor.run { helper = Download.helper(); isUpdating = false; run.progress = 0; if !isNew { want = nil } }
                guard isNew else { throw stuck }
            }
            do {
                let made = try await Download.save(link, soundOnly: soundOnly, in: folder, helper: Download.helper(), progress: show)
                await MainActor.run { want = nil }
                return made
            } catch let found as Download.Want {
                await MainActor.run { want = updating ? nil : found }
                throw updating ? stuck : CancellationError() as Error
            }
        }
    }
}

private struct InfoScreen: View {
    let tool: Tool
    @EnvironmentObject var model: AppModel
    @StateObject private var run = Runner<[TextResult]>()
    @State private var file: URL?
    @State private var targeted = false
    var body: some View {
        Rows {
            HStack {
                if let file { FileIcon(url: file); Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle) } else { Text("Drop a video, sound or picture here").foregroundStyle(Theme.quiet) }
                Spacer()
                Button("Choose a File") { if let first = chooseFiles(for: tool).first { open(first) } }
            }.overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(targeted ? Color.accentColor : .clear, lineWidth: 2).padding(-6) }
            ProblemText(text: run.problem)
            if let rows = run.value {
                    ForEach(rows) { row in HStack(alignment: .firstTextBaseline) { Text(row.title).foregroundStyle(Theme.quiet).frame(width: 130, alignment: .leading); Text(row.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) } }
                Button("Copy All") { Board.current.clearContents(); Board.current.setString(rows.map { "\($0.title): \($0.text)" }.joined(separator: "\n"), forType: .string) }.main(false)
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
