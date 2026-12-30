import AppKit
import AVFoundation
import Core
import Registry
import SwiftUI

@MainActor final class EditorModel: ObservableObject {
    @Published var recording: Recording { didSet { if recording.edit != oldValue.edit { changed() } } }
    @Published var time = 0.0
    @Published var playing = false
    @Published var selected: Zoom.ID?
    let player: AVPlayer
    private let movie: Movie, item: AVPlayerItem
    private var watch: Any?
    private var pending: Task<Void, Never>?

    init(_ recording: Recording) async throws {
        self.recording = recording
        movie = try await Movie(recording)
        item = AVPlayerItem(asset: movie.asset)
        player = AVPlayer(playerItem: item)
        player.actionAtItemEnd = .pause
        draw()
        watch = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] now in
            MainActor.assumeIsolated {
                guard let self, self.playing else { return }
                self.time = now.seconds
                if self.time >= self.recording.edit.end - 0.02 { self.player.pause(); self.playing = false }
            }
        }
    }
    deinit { if let watch { player.removeTimeObserver(watch) } }

    var length: Double { recording.info.length }
    var hasCamera: Bool { recording.info.camera != nil }

    private func draw() { item.videoComposition = movie.picture(Stage(info: recording.info, log: recording.log, edit: recording.edit, longSide: 1600)) }
    /// Redraws straight after a change settles, and keeps the edit on disk.
    private func changed() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            draw()
            try? recording.save()
        }
    }

    func play() {
        if playing { player.pause(); playing = false; return }
        if time >= recording.edit.end - 0.05 || time < recording.edit.start { seek(recording.edit.start) }
        player.play(); playing = true
    }
    func seek(_ t: Double) {
        time = min(max(0, t), length)
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func zoom(_ id: Zoom.ID) -> Int? { recording.edit.zooms.firstIndex { $0.id == id } }
    func addZoom() {
        let start = min(time, length - 1)
        // Never on top of another one.
        guard start >= 0, !recording.edit.zooms.contains(where: { $0.start < start + 2 && start < $0.end }) else { NSSound.beep(); return }
        let spot = recording.log.moves.last { $0.t <= time } ?? .init(t: time, x: 0.5, y: 0.5)
        let made = Zoom(start: start, end: min(length, start + 2.5), scale: 1.9, stops: [.init(t: start, x: min(1, max(0, spot.x)), y: min(1, max(0, spot.y)))])
        recording.edit.zooms.append(made); selected = made.id
    }
    func removeZoom() { recording.edit.zooms.removeAll { $0.id == selected }; selected = nil }

    /// Moves one edge of a zoom, or all of it, without running into its neighbours.
    func move(_ id: Zoom.ID, start: Double?, end: Double?) {
        guard let i = zoom(id) else { return }
        let others = recording.edit.zooms.filter { $0.id != id }, now = recording.edit.zooms[i]
        let low = others.filter { $0.end <= now.start }.map(\.end).max() ?? 0, high = others.filter { $0.start >= now.end }.map(\.start).min() ?? length
        if let start, let end {
            let long = now.end - now.start, from = min(max(low, start), high - long)
            let by = from - now.start
            recording.edit.zooms[i].start = from; recording.edit.zooms[i].end = from + long
            for j in recording.edit.zooms[i].stops.indices { recording.edit.zooms[i].stops[j].t += by }
            _ = end
        } else if let start { recording.edit.zooms[i].start = min(max(low, start), now.end - 0.6) }
        else if let end { recording.edit.zooms[i].end = max(min(high, end), now.start + 0.6) }
    }
}

struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    final class Surface: NSView {
        let video = AVPlayerLayer()
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer = CALayer(); video.videoGravity = .resizeAspect; layer?.addSublayer(video) }
        required init?(coder: NSCoder) { nil }
        override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); video.frame = bounds; CATransaction.commit() }
    }
    func makeNSView(context: Context) -> Surface { let view = Surface(); view.video.player = player; return view }
    func updateNSView(_ view: Surface, context: Context) { view.video.player = player }
}

struct EditorView: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var queue: JobQueue
    let tool: Tool
    /// Snapshots can't see a video layer, so they pass a still.
    var still: NSImage?
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.l) {
            VStack(spacing: Theme.Space.m) {
                Group { if let still { Image(nsImage: still).resizable().aspectRatio(contentMode: .fit) } else { PlayerSurface(player: editor.player) } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).clipShape(.rect(cornerRadius: Theme.Radius.control, style: .continuous)).padding(10).recess()
                Notice()
                HStack(spacing: Theme.Space.m) {
                    Button { editor.play() } label: { Image(systemName: editor.playing ? "pause.fill" : "play.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.ink).frame(width: 34, height: 30).contentShape(.rect) }
                        .buttonStyle(.plain).keyboardShortcut(.space, modifiers: []).accessibilityLabel(editor.playing ? "Pause" : "Play")
                    Text("\(stamp(editor.time)) of \(stamp(editor.length))").font(Theme.Text.body).monospacedDigit().foregroundStyle(Theme.quiet)
                    Spacer()
                    if editor.selected != nil { Button("Remove zoom") { editor.removeZoom() }.keyboardShortcut(.delete, modifiers: []) }
                    Button("Add zoom") { editor.addZoom() }
                }.buttonStyle(MainButton(primary: false))
                Timeline(editor: editor).frame(height: 58)
            }
            side.frame(width: 230)
        }.onDisappear { if editor.playing { editor.play() } }
    }

    private func stamp(_ t: Double) -> String { Duration.seconds(t).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 1))) }

    private var side: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    zoomControl
                    backdropControl
                    frameControls
                    if editor.hasCamera { cameraControls }
                }.padding(.trailing, 6)
            }
            ForEach(queue.jobs.filter { $0.inputs.first == editor.recording.folder }.prefix(1)) { JobRow(job: $0) }
            HStack {
                Button("Save video") { save("mp4") }.buttonStyle(MainButton()).keyboardShortcut("s")
                Button("GIF") { save("gif") }.buttonStyle(MainButton(primary: false))
            }
        }
    }

    @ViewBuilder private var zoomControl: some View {
        if let id = editor.selected, let i = editor.zoom(id) {
            let scale = Binding<Double> { editor.zoom(id).map { editor.recording.edit.zooms[$0].scale } ?? 1.9 } set: { if editor.recording.edit.zooms.indices.contains(i) { editor.recording.edit.zooms[i].scale = $0 } }
            slider("This zoom", scale, 1.2...4) { times($0) }
        }
    }
    private func times(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) + "x" }
    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    private var backdropControl: some View {
        VStack(alignment: .leading, spacing: 7) {
            label("Background")
            Flow(spacing: 7) { ForEach(Edit.Backdrop.allCases, id: \.self) { swatch($0) } }
        }
    }
    private func swatch(_ b: Edit.Backdrop) -> some View {
        let chosen = editor.recording.edit.backdrop == b
        let paint = b == .none ? AnyShapeStyle(Theme.sunk) : AnyShapeStyle(LinearGradient(colors: b.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
        return Button { editor.recording.edit.backdrop = b } label: {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(paint)
                .overlay { if b == .none { Image(systemName: "nosign").foregroundStyle(Theme.quiet) } }
                .frame(width: 34, height: 26).padding(3)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(chosen ? Theme.ink : .clear, lineWidth: 2))
        }.buttonStyle(.plain).accessibilityLabel(b.rawValue.capitalized).accessibilityAddTraits(chosen ? .isSelected : [])
    }

    @ViewBuilder private var frameControls: some View {
        if editor.recording.edit.backdrop != .none { slider("Space around", $editor.recording.edit.padding, 0...0.15) { percent($0) } }
        choice("Shape", [("original", "As recorded"), ("wide", "16:9"), ("square", "Square"), ("tall", "9:16")], Binding { editor.recording.edit.shape.rawValue } set: { editor.recording.edit.shape = .init(rawValue: $0) ?? .original })
        slider("Pointer size", $editor.recording.edit.pointerSize, 0...3) { $0 == 0 ? "Hidden" : times($0) }
    }

    @ViewBuilder private var cameraControls: some View {
        Toggle("Show camera", isOn: $editor.recording.edit.showCamera).toggleStyle(.switch).controlSize(.small).tint(Theme.color(.video)).font(Theme.Text.body).foregroundStyle(Theme.ink)
        if editor.recording.edit.showCamera {
            slider("Camera size", $editor.recording.edit.cameraSize, 0.12...0.4) { percent($0) }
            choice("Camera corner", [("topLeft", "Top left"), ("topRight", "Top right"), ("bottomLeft", "Bottom left"), ("bottomRight", "Bottom right")], Binding { editor.recording.edit.cameraCorner.rawValue } set: { editor.recording.edit.cameraCorner = .init(rawValue: $0) ?? .bottomRight })
            choice("Camera shape", [("round", "Round"), ("soft", "Soft square")], Binding { editor.recording.edit.cameraIsRound ? "round" : "soft" } set: { editor.recording.edit.cameraIsRound = $0 == "round" })
        }
    }

    private func save(_ format: String) {
        do { try editor.recording.save() } catch { model.notice = error.localizedDescription; return }
        model.run(tool, [editor.recording.folder], ["format": .text(format)], to: model.windowDestination)
    }

    private func label(_ text: String) -> some View { Text(text).font(Theme.Text.small).foregroundStyle(Theme.quiet) }
    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ say: (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { label(title); Spacer(); Text(say(value.wrappedValue)).font(Theme.Text.small).monospacedDigit().foregroundStyle(Theme.quiet) }
            Slider(value: value, in: range).controlSize(.small).tint(Theme.color(.video)).accessibilityLabel(title)
        }
    }
    private func choice(_ title: String, _ options: [(String, String)], _ value: Binding<String>) -> some View {
        SettingControl(setting: Setting(title, title, .choice(options.map { .init($0.0, $0.1) }), initial: .text(options[0].0)), color: Theme.color(.video), value: Binding { .text(value.wrappedValue) } set: { value.wrappedValue = $0.text ?? "" })
    }
}

extension Edit.Backdrop {
    var colors: [Color] {
        let (a, b) = Stage.colors(self)
        return [Self.color(a), Self.color(b)]
    }
    private static func color(_ h: UInt32) -> Color {
        let r = Double((h >> 16) & 255), g = Double((h >> 8) & 255), b = Double(h & 255)
        return Color(red: r / 255, green: g / 255, blue: b / 255)
    }
}

/// The whole recording in one strip: drag the ends to trim, drag a zoom to move it, click anywhere to look.
struct Timeline: View {
    @ObservedObject var editor: EditorModel
    @State private var grabbed: Zoom?
    private let grip = 11.0

    var body: some View {
        GeometryReader { space in
            strip((space.size.width - grip * 2) / max(editor.length, 0.1))
        }.coordinateSpace(.named("timeline"))
    }

    private func strip(_ unit: Double) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.recess(radius: Theme.Radius.control).contentShape(.rect).gesture(scrub(unit))
            ForEach(editor.recording.edit.zooms) { zoom in block(zoom, unit).offset(x: grip + zoom.start * unit, y: 9) }
            clicks(unit)
            ends(unit)
            Capsule().fill(Theme.ink).frame(width: 2.5, height: 66).offset(x: grip + editor.time * unit - 1.25, y: -4).allowsHitTesting(false)
        }
    }

    private func clicks(_ unit: Double) -> some View {
        Canvas { context, _ in
            for click in editor.recording.log.clicks { context.fill(Path(ellipseIn: CGRect(x: grip + click.t * unit - 2, y: 47, width: 4, height: 4)), with: .color(Theme.quiet)) }
        }.allowsHitTesting(false)
    }

    @ViewBuilder private func ends(_ unit: Double) -> some View {
        let from = editor.recording.edit.start, to = editor.recording.edit.end
        cut(from * unit).offset(x: grip)
        cut((editor.length - to) * unit).offset(x: grip + to * unit)
        end("Start", from, "chevron.compact.left").offset(x: from * unit).gesture(drag { value in
            editor.recording.edit.start = min(max(0, (value.location.x - grip) / unit), to - 0.5)
            editor.seek(editor.recording.edit.start)
        })
        end("End", to, "chevron.compact.right").offset(x: grip + to * unit).gesture(drag { value in
            editor.recording.edit.end = max(min(editor.length, (value.location.x - grip) / unit), from + 0.5)
            editor.seek(editor.recording.edit.end)
        })
    }
    private func cut(_ width: Double) -> some View { Rectangle().fill(Theme.foam.opacity(0.75)).frame(width: max(0, width), height: 58).allowsHitTesting(false) }

    private func scrub(_ unit: Double) -> some Gesture {
        drag { value in
            editor.selected = nil
            if editor.playing { editor.play() }
            editor.seek((value.location.x - grip) / unit)
        }
    }

    private func drag(_ change: @escaping (DragGesture.Value) -> Void) -> some Gesture { DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline")).onChanged(change) }

    private func end(_ name: String, _ at: Double, _ symbol: String) -> some View {
        Theme.ink.frame(width: grip, height: 58).clipShape(.rect(cornerRadius: 5, style: .continuous)).overlay { Image(systemName: symbol).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.foam) }
            .accessibilityLabel(name).accessibilityValue("\(at.formatted(.number.precision(.fractionLength(1)))) seconds")
    }

    private func block(_ zoom: Zoom, _ unit: Double) -> some View {
        let chosen = editor.selected == zoom.id, width = max(8, (zoom.end - zoom.start) * unit)
        return RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.color(.video))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(chosen ? Theme.ink : .clear, lineWidth: 2))
            .overlay { if width > 40 { Text("\(zoom.scale.formatted(.number.precision(.fractionLength(1))))x").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.black.opacity(0.8)) } }
            .frame(width: width, height: 34).contentShape(.rect)
            .gesture(drag { value in
                let from = grabbed ?? zoom
                if grabbed == nil { grabbed = zoom; editor.selected = zoom.id }
                let by = value.translation.width / unit, near = min(10, width / 4), at = value.startLocation.x - grip - from.start * unit
                if abs(value.translation.width) < 2 { return }
                if at < near { editor.move(zoom.id, start: from.start + by, end: nil) }
                else if at > (from.end - from.start) * unit - near { editor.move(zoom.id, start: nil, end: from.end + by) }
                else { editor.move(zoom.id, start: from.start + by, end: from.end + by) }
            }.onEnded { _ in grabbed = nil })
            .accessibilityElement().accessibilityLabel("Zoom, \(zoom.scale.formatted(.number.precision(.fractionLength(1)))) times").accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton).accessibilityAction { editor.selected = zoom.id; editor.seek(zoom.start) }
    }
}
