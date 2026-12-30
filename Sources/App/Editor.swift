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
    /// Small stills along the recording, for the timeline.
    @Published var frames: [CGImage] = []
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
    func loadFrames(_ count: Int = 14) async {
        guard frames.isEmpty else { return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: Recording.screen(recording.folder)))
        generator.maximumSize = .init(width: 240, height: 160); generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .positiveInfinity; generator.requestedTimeToleranceAfter = .positiveInfinity
        var made: [CGImage] = []
        for i in 0..<count { if let image = try? await generator.image(at: CMTime(seconds: length * (Double(i) + 0.5) / Double(count), preferredTimescale: 600)).image { made.append(image) } }
        frames = made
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
        HStack(spacing: 0) {
            VStack(spacing: 12) {
                Notice()
                Group { if let still { Image(nsImage: still).resizable().aspectRatio(contentMode: .fit) } else { PlayerSurface(player: editor.player) } }
                    .clipShape(.rect(cornerRadius: 10, style: .continuous)).shadow(color: .black.opacity(0.16), radius: 12, y: 5)
                    .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity).recess(radius: 18)
                controls
                Timeline(editor: editor).frame(height: Timeline.height)
            }.padding(16)
            Divider()
            side.frame(width: 272)
        }
        .task { await editor.loadFrames() }
        .onDisappear { if editor.playing { editor.play() } }
    }

    private var controls: some View {
        ZStack {
            HStack {
                Text(stamp(editor.time)).monospacedDigit() + Text("  /  \(stamp(editor.length))").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                if editor.selected != nil { Button { editor.removeZoom() } label: { Label("Remove Zoom", systemImage: "minus.magnifyingglass") }.keyboardShortcut(.delete, modifiers: []) }
                Button { editor.addZoom() } label: { Label("Add Zoom", systemImage: "plus.magnifyingglass") }
            }.font(.system(size: 12))
            Button { editor.play() } label: { Image(systemName: editor.playing ? "pause.fill" : "play.fill").font(.system(size: 19)).frame(width: 44, height: 32).contentShape(.rect).contentTransition(.symbolEffect(.replace)) }
                .buttonStyle(.plain).keyboardShortcut(.space, modifiers: []).accessibilityLabel(editor.playing ? "Pause" : "Play")
        }
    }

    private func stamp(_ t: Double) -> String { Duration.seconds(t).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 1))) }

    private var side: some View {
        VStack(spacing: 0) {
            Form {
                if let id = editor.selected, let i = editor.zoom(id) {
                    let scale = Binding<Double> { editor.zoom(id).map { editor.recording.edit.zooms[$0].scale } ?? 1.9 } set: { if editor.recording.edit.zooms.indices.contains(i) { editor.recording.edit.zooms[i].scale = $0 } }
                    Section("Selected Zoom") { ValueSlider(title: "Amount", value: scale, range: 1.2...4, say: times) }
                }
                Section("Frame") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) { ForEach(Edit.Backdrop.allCases, id: \.self) { swatch($0) } }.padding(.vertical, 2)
                    if editor.recording.edit.backdrop != .none { ValueSlider(title: "Space around", value: $editor.recording.edit.padding, range: 0...0.15, say: percent) }
                    Picker("Shape", selection: $editor.recording.edit.shape) { Text("As recorded").tag(Edit.Shape.original); Text("16:9").tag(Edit.Shape.wide); Text("Square").tag(Edit.Shape.square); Text("9:16").tag(Edit.Shape.tall) }
                }
                Section("Pointer") { ValueSlider(title: "Size", value: $editor.recording.edit.pointerSize, range: 0...3) { $0 == 0 ? "Hidden" : times($0) } }
                if editor.hasCamera {
                    Section("Camera") {
                        Toggle("Show camera", isOn: $editor.recording.edit.showCamera)
                        if editor.recording.edit.showCamera {
                            ValueSlider(title: "Size", value: $editor.recording.edit.cameraSize, range: 0.12...0.4, say: percent)
                            Picker("Shape", selection: $editor.recording.edit.cameraIsRound) { Text("Round").tag(true); Text("Square").tag(false) }
                            LabeledContent("Corner") { CornerPicker(corner: $editor.recording.edit.cameraCorner) }
                        }
                    }
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
            VStack(spacing: 10) {
                ForEach(queue.jobs.filter { $0.inputs.first == editor.recording.folder }.prefix(1)) { JobRow(job: $0) }
                HStack(spacing: 8) {
                    Button { save("gif") } label: { Text("GIF").frame(maxWidth: 52) }.accessibilityLabel("GIF")
                    Button { save("mp4") } label: { Text("Save Video").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).keyboardShortcut("s").accessibilityLabel("Save Video")
                }.controlSize(.large)
            }.padding(16)
        }
    }
    private func times(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) + "×" }
    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    private func swatch(_ b: Edit.Backdrop) -> some View {
        let chosen = editor.recording.edit.backdrop == b
        let paint = b == .none ? AnyShapeStyle(.quaternary) : AnyShapeStyle(LinearGradient(colors: b.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
        return Button { editor.recording.edit.backdrop = b } label: {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(paint).frame(height: 32)
                .overlay { if b == .none { Image(systemName: "circle.slash").foregroundStyle(.secondary) } }
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.edge, lineWidth: 0.5))
                .padding(3).overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(chosen ? Color.accentColor : .clear, lineWidth: 2)).contentShape(.rect)
        }.buttonStyle(.plain).help(b == .none ? "No background" : b.rawValue.capitalized).accessibilityLabel(b == .none ? "No background" : b.rawValue.capitalized).accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func save(_ format: String) {
        do { try editor.recording.save() } catch { model.notice = error.localizedDescription; return }
        model.run(tool, [editor.recording.folder], ["format": .text(format)], to: model.windowDestination)
    }
}

/// The screen in miniature: click the corner the camera should sit in.
struct CornerPicker: View {
    @Binding var corner: Edit.Corner
    private let spots: [(Edit.Corner, String, Alignment)] = [(.topLeft, "Top left", .topLeading), (.topRight, "Top right", .topTrailing), (.bottomLeft, "Bottom left", .bottomLeading), (.bottomRight, "Bottom right", .bottomTrailing)]
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.quaternary)
            ForEach(spots, id: \.0) { spot, name, place in
                Button { corner = spot } label: {
                    Circle().fill(corner == spot ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary)).frame(width: 11, height: 11).padding(5).frame(width: 32, height: 22, alignment: place).contentShape(.rect)
                }.buttonStyle(.plain).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: place).help(name).accessibilityLabel(name).accessibilityAddTraits(corner == spot ? .isSelected : [])
            }
        }.frame(width: 72, height: 46)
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

/// The whole recording as a strip of film, with its zooms underneath. Drag the yellow ends to trim, drag a zoom to move or stretch it, click anywhere to look.
struct Timeline: View {
    @ObservedObject var editor: EditorModel
    @State private var grabbed: Zoom?
    static let height = 92.0
    private let grip = 13.0, film = 52.0, lane = 28.0, laneTop = 62.0
    private let trim = Color(nsColor: .systemYellow)

    var body: some View {
        GeometryReader { space in strip((space.size.width - grip * 2) / max(editor.length, 0.1), space.size.width) }.coordinateSpace(.named("timeline"))
    }

    private func strip(_ unit: Double, _ width: Double) -> some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(Array(editor.frames.enumerated()), id: \.offset) { _, frame in Color.clear.overlay { Image(decorative: frame, scale: 2).resizable().aspectRatio(contentMode: .fill) }.clipped() }
            }
            .frame(width: max(0, width - grip * 2), height: film).background(.quaternary).clipShape(.rect(cornerRadius: 4)).offset(x: grip).contentShape(.rect).gesture(scrub(unit))
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.well).frame(height: lane).padding(.horizontal, grip).offset(y: laneTop).contentShape(.rect).gesture(scrub(unit))
            clicks(unit)
            ForEach(editor.recording.edit.zooms) { zoom in block(zoom, unit).offset(x: grip + zoom.start * unit, y: laneTop) }
            ends(unit)
            playhead.offset(x: grip + editor.time * unit - 5.5, y: -5).allowsHitTesting(false)
        }
    }

    private var playhead: some View {
        VStack(spacing: -1) {
            RoundedRectangle(cornerRadius: 3).fill(.primary).frame(width: 11, height: 9)
            Rectangle().fill(.primary).frame(width: 2, height: Self.height - 3)
        }.shadow(color: Theme.page.opacity(0.8), radius: 1)
    }

    private func clicks(_ unit: Double) -> some View {
        Canvas { context, _ in
            for click in editor.recording.log.clicks { context.fill(Path(ellipseIn: CGRect(x: grip + click.t * unit - 2, y: laneTop + lane / 2 - 2, width: 4, height: 4)), with: .color(.secondary)) }
        }.allowsHitTesting(false)
    }

    @ViewBuilder private func ends(_ unit: Double) -> some View {
        let from = editor.recording.edit.start, to = editor.recording.edit.end
        cut(from * unit).offset(x: grip)
        cut((editor.length - to) * unit).offset(x: grip + to * unit)
        // The part that's kept, framed the way QuickTime frames it.
        Rectangle().strokeBorder(trim, lineWidth: 3).frame(width: max(0, (to - from) * unit + 6), height: film).offset(x: grip + from * unit - 3).allowsHitTesting(false)
        end("Start", from, "chevron.compact.left", true).offset(x: from * unit).gesture(drag { value in
            editor.recording.edit.start = min(max(0, (value.location.x - grip) / unit), to - 0.5)
            editor.seek(editor.recording.edit.start)
        })
        end("End", to, "chevron.compact.right", false).offset(x: grip + to * unit).gesture(drag { value in
            editor.recording.edit.end = max(min(editor.length, (value.location.x - grip) / unit), from + 0.5)
            editor.seek(editor.recording.edit.end)
        })
    }
    private func cut(_ width: Double) -> some View { Rectangle().fill(Theme.page.opacity(0.75)).frame(width: max(0, width), height: film).allowsHitTesting(false) }

    private func scrub(_ unit: Double) -> some Gesture {
        drag { value in
            editor.selected = nil
            if editor.playing { editor.play() }
            editor.seek((value.location.x - grip) / unit)
        }
    }

    private func drag(_ change: @escaping (DragGesture.Value) -> Void) -> some Gesture { DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline")).onChanged(change) }

    private func end(_ name: String, _ at: Double, _ symbol: String, _ left: Bool) -> some View {
        let r = 7.0
        return trim.frame(width: grip, height: film).clipShape(.rect(topLeadingRadius: left ? r : 0, bottomLeadingRadius: left ? r : 0, bottomTrailingRadius: left ? 0 : r, topTrailingRadius: left ? 0 : r, style: .continuous))
            .overlay { Image(systemName: symbol).font(.system(size: 15, weight: .bold)).foregroundStyle(.black.opacity(0.65)) }.contentShape(.rect)
            .accessibilityElement().accessibilityLabel(name).accessibilityValue("\(at.formatted(.number.precision(.fractionLength(1)))) seconds")
    }

    private func block(_ zoom: Zoom, _ unit: Double) -> some View {
        let chosen = editor.selected == zoom.id, width = max(8, (zoom.end - zoom.start) * unit), shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return shape.fill(Theme.color(.video).gradient)
            .overlay(shape.strokeBorder(chosen ? AnyShapeStyle(.primary) : AnyShapeStyle(.white.opacity(0.2)), lineWidth: chosen ? 2 : 1))
            .overlay { if width > 58 { Label("\(zoom.scale.formatted(.number.precision(.fractionLength(1))))×", systemImage: "plus.magnifyingglass").labelStyle(.titleAndIcon).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white) } }
            .frame(width: width, height: lane).contentShape(.rect)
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
