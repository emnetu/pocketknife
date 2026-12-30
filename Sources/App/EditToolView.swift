import AppKit
import AVKit
import Core
import Registry
import SwiftUI

/// The shared frame for tools with an editor: one file, a place to work on it, and Save.
struct EditToolView: View {
    let tool: Tool
    @EnvironmentObject var model: AppModel
    @ObservedObject var queue: JobQueue
    @State private var file: URL?
    @State private var edits = Edits()
    @State private var values: SettingValues = [:]
    @State private var targeted = false
    /// Why the file can't be opened. Nothing else is offered while there's one.
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Notice()
            if let problem {
                VStack(spacing: Theme.Space.m) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 34, weight: .light)).foregroundStyle(Theme.quiet).accessibilityHidden(true)
                    Text(problem).font(Theme.Text.heading).foregroundStyle(Theme.ink).multilineTextAlignment(.center).frame(maxWidth: 420)
                    Button("Choose Another File…") { choose() }.main().controlSize(.extraLarge).keyboardShortcut("o").padding(.top, 4)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let file {
                Group {
                    switch tool.id {
                    case "trim-video", "trim-audio": TrimEditor(file: file, edits: $edits, problem: $problem)
                    case "organize-pdf": PagesEditor(file: file, edits: $edits, problem: $problem, extract: { save(["part": .flag(true)], $0) })
                    default: MarkEditor(tool: tool, file: file, edits: $edits, problem: $problem)
                    }
                }.id(file).frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(spacing: Theme.Space.m) {
                    ForEach(tool.settings.filter { $0.control != .edits && $0.id != "part" }) { setting in
                        SettingControl(setting: setting, value: Binding { values[setting.id] ?? setting.initial } set: { values[setting.id] = $0 }).fixedSize()
                    }
                    Spacer()
                    if let job = queue.jobs.first(where: { $0.tool.id == tool.id }) { JobRow(job: job).frame(maxWidth: 380) }
                    Button("Save a Copy") { save() }.main().controlSize(.extraLarge).keyboardShortcut("s", modifiers: .command)
                }
            } else {
                FileStart(tool: tool, targeted: targeted, one: true) { if let first = $0.first { open(first) } }
            }
        }
        .padding(file == nil ? 0 : 16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).paper(Theme.color(tool.category))
        .toolbar { if file != nil { ToolbarItem { Button { choose() } label: { Label("Choose another file", systemImage: "folder") }.help("Choose another file") } } }
        .onAppear {
            values = tool.defaults
            if let first = model.attached.first { open(first); if model.attached.count > 1 { model.notice = "\(tool.name) works on one file at a time, so it opened the first." }; model.attached = [] }
        }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { load($0) { if let first = $0.first { open(first) } } }
    }

    private func choose() { if let next = chooseFiles(for: tool).first { open(next) } }
    private func open(_ url: URL) {
        guard tool.accepts.contains(FileKind(url: url)) else { model.notice = "\(tool.name) can't use “\(url.lastPathComponent)”."; return }
        edits = Edits(); problem = nil; model.notice = nil; file = url
    }

    private func save(_ extra: SettingValues = [:], _ other: Edits? = nil) {
        guard let file else { return }
        var values = values.merging(extra) { $1 }
        values["edits"] = (other ?? edits).setting
        model.run(tool, [file], values, to: model.windowDestination)
    }
}

// MARK: Trim

struct TrimEditor: View {
    let file: URL
    @Binding var edits: Edits
    @Binding var problem: String?
    @State private var clip: Peek.Clip?
    @State private var player = AVPlayer()
    @State private var now = 0.0
    @State private var watcher: Any?

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            if let clip {
                if clip.hasPicture { PlayerView(player: player).clipShape(.rect(cornerRadius: Theme.Radius.control)).frame(maxHeight: .infinity) }
                VStack(spacing: 5) { playhead(clip); strip(clip).frame(height: clip.hasPicture ? 64 : 150); times(clip) }
                controls(clip)
                if !clip.hasPicture { Spacer(minLength: 0) }
            } else { ProgressView("Reading the file").frame(maxHeight: .infinity) }
        }
        .task {
            do { let read = try await Peek.clip(file); clip = read; if edits.keep.isEmpty { edits.keep = [.init(0, read.length)] } } catch { problem = error.localizedDescription }
        }
        .onAppear {
            player.replaceCurrentItem(with: AVPlayerItem(url: file))
            watcher = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { time in MainActor.assumeIsolated { tick(time.seconds) } }
        }
        .onDisappear { player.pause(); if let watcher { player.removeTimeObserver(watcher) }; watcher = nil }
    }

    /// Playing skips what's been cut, so it sounds like the result.
    private func tick(_ time: Double) {
        now = time
        guard player.rate > 0 else { return }
        if edits.keep.contains(where: { time >= $0.start - 0.05 && time < $0.end }) { return }
        if let next = edits.keep.first(where: { $0.start > time }) { seek(next.start) } else { player.pause() }
    }
    private func seek(_ time: Double) { now = time; player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }

    private func strip(_ clip: Peek.Clip) -> some View {
        GeometryReader { box in
            let width = box.size.width, x = { (t: Double) in t / clip.length * width }, time = { (x: Double) in min(clip.length, max(0, x / width * clip.length)) }
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) { ForEach(Array(clip.frames.enumerated()), id: \.offset) { Image(decorative: $1, scale: 1).resizable().scaledToFill().frame(width: width / Double(clip.frames.count), height: box.size.height).clipped() } }
                if !clip.wave.isEmpty {
                    Canvas { c, size in
                        let step = size.width / Double(clip.wave.count), middle = clip.hasPicture ? size.height * 0.8 : size.height / 2, room = clip.hasPicture ? size.height * 0.36 : size.height * 0.92
                        for (i, v) in clip.wave.enumerated() { let h = max(1.5, Double(v) * room); c.fill(Path(roundedRect: CGRect(x: Double(i) * step, y: middle - h / 2, width: max(1, step * 0.6), height: h), cornerRadius: 1), with: .color(clip.hasPicture ? .white.opacity(0.85) : Theme.color(.audio))) }
                    }.allowsHitTesting(false)
                }
                // What's cut is dimmed, between the parts being kept.
                ForEach(Array(gaps(clip.length).enumerated()), id: \.offset) { _, gap in Rectangle().fill(.black.opacity(0.62)).frame(width: max(0, x(gap.length))).offset(x: x(gap.start)).allowsHitTesting(false) }
                Color.clear.contentShape(.rect).gesture(DragGesture(minimumDistance: 0).onChanged { player.pause(); seek(time($0.location.x)) })
                ForEach(edits.keep.indices, id: \.self) { i in
                    ForEach([true, false], id: \.self) { start in
                        let at = start ? edits.keep[i].start : edits.keep[i].end
                        RoundedRectangle(cornerRadius: 3).fill(Color.accentColor).frame(width: 9).overlay(Capsule().fill(.white).frame(width: 2, height: 18)).contentShape(.rect.inset(by: -6))
                            .offset(x: x(at) - (start ? 0 : 9)).gesture(DragGesture(coordinateSpace: .named("strip")).onChanged { move(i, start, time($0.location.x), clip.length) })
                            .accessibilityElement().accessibilityLabel(start ? "Start of part \(i + 1)" : "End of part \(i + 1)").accessibilityValue(Self.clock(at))
                            .accessibilityAdjustableAction { move(i, start, at + ($0 == .increment ? 0.1 : -0.1), clip.length) }
                    }
                }
                Rectangle().fill(.white).frame(width: 2).shadow(radius: 1).offset(x: x(now) - 1).allowsHitTesting(false)
            }.clipShape(.rect(cornerRadius: Theme.Radius.control)).coordinateSpace(.named("strip"))
        }.recess()
    }

    private func gaps(_ length: Double) -> [Edits.Span] {
        var from = 0.0, result: [Edits.Span] = []
        for part in edits.keep { if part.start > from { result.append(.init(from, part.start)) }; from = part.end }
        if from < length { result.append(.init(from, length)) }
        return result
    }

    private func move(_ i: Int, _ start: Bool, _ time: Double, _ length: Double) {
        guard edits.keep.indices.contains(i) else { return }
        let low = i > 0 ? edits.keep[i - 1].end : 0, high = i + 1 < edits.keep.count ? edits.keep[i + 1].start : length
        if start { edits.keep[i].start = min(edits.keep[i].end - 0.1, max(low, time)) } else { edits.keep[i].end = max(edits.keep[i].start + 0.1, min(high, time)) }
        seek(start ? edits.keep[i].start : edits.keep[i].end)
    }

    /// The time at the white line, which is where the three buttons cut.
    private func playhead(_ clip: Peek.Clip) -> some View {
        GeometryReader { box in
            Text(Self.clock(now)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.ink).frame(width: 70)
                .offset(x: min(box.size.width - 58, max(-12, now / clip.length * box.size.width - 35)))
        }.frame(height: 15).accessibilityElement().accessibilityLabel("White line").accessibilityValue(Self.clock(now))
    }

    /// Under each part, where it starts and ends in the original.
    private func times(_ clip: Peek.Clip) -> some View {
        GeometryReader { box in
            ForEach(Array(edits.keep.enumerated()), id: \.offset) { _, part in
                let from = part.start / clip.length * box.size.width, wide = part.length / clip.length * box.size.width
                Group {
                    if wide > 110 { HStack { Text(Self.clock(part.start)); Spacer(minLength: 0); Text(Self.clock(part.end)) }.frame(width: wide) }
                    else if wide > 44 { Text(Self.clock(part.start)).frame(width: wide) }
                }.offset(x: from)
            }
        }.frame(height: 15).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(Theme.quiet).accessibilityHidden(true)
    }

    private func controls(_ clip: Peek.Clip) -> some View {
        let kept = edits.keep.reduce(0) { $0 + $1.length }, playing = player.rate > 0
        return HStack(spacing: Theme.Space.m) {
            Button { if playing { player.pause() } else { if now >= (edits.keep.last?.end ?? 0) - 0.05 { seek(edits.keep.first?.start ?? 0) }; player.play() } } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44).background(Color.accentColor, in: .circle).contentShape(.circle).contentTransition(.symbolEffect(.replace))
            }.buttonStyle(.plain).keyboardShortcut(.space, modifiers: []).help(playing ? "Pause" : "Play").accessibilityLabel(playing ? "Pause" : "Play")
            VStack(alignment: .leading, spacing: -2) {
                Text(Self.clock(kept)).font(.system(size: 30, weight: .bold)).monospacedDigit().foregroundStyle(Theme.ink)
                Text(kept < clip.length - 0.05 ? "kept of \(Self.clock(clip.length))" : "all of it").font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.quiet)
            }.fixedSize().accessibilityElement(children: .ignore).accessibilityLabel("Keeping \(Self.clock(kept)) of \(Self.clock(clip.length))")
            Spacer(minLength: Theme.Space.m)
            HStack(spacing: Theme.Space.s) {
                Button("Start Here") { if let i = part { move(i, true, now, clip.length) } }.disabled(part == nil).keyboardShortcut("i", modifiers: []).help("Cut everything before the white line (I)")
                Button("End Here") { if let i = part { move(i, false, now, clip.length) } }.disabled(part == nil).keyboardShortcut("o", modifiers: []).help("Cut everything after the white line (O)")
                Button("Split Here") { split() }.disabled(part.map { now - edits.keep[$0].start < 0.1 || edits.keep[$0].end - now < 0.1 } ?? true).help("Cut in two at the white line")
                // These two are only there once they'd do something.
                if edits.keep.count > 1 { Button("Remove This Part") { if let i = part { edits.keep.remove(at: i) } }.disabled(part == nil) }
                if edits.keep != [.init(0, clip.length)] { Button { edits.keep = [.init(0, clip.length)] } label: { Image(systemName: "arrow.counterclockwise") }.help("Start over").accessibilityLabel("Start Over") }
            }.controlSize(.large)
        }
    }

    private var part: Int? { edits.keep.firstIndex { now >= $0.start - 0.001 && now <= $0.end + 0.001 } }
    private func split() { guard let i = part else { return }; let whole = edits.keep[i]; edits.keep.replaceSubrange(i...i, with: [.init(whole.start, now), .init(now, whole.end)]) }

    static func clock(_ t: Double) -> String { let tenths = Int((max(0, t) * 10).rounded()); return tenths >= 36_000 ? String(format: "%d:%02d:%02d.%d", tenths / 36_000, tenths / 600 % 60, tenths / 10 % 60, tenths % 10) : String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10) }
}

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    var controls = AVPlayerViewControlsStyle.none
    func makeNSView(context: Context) -> AVPlayerView { let view = AVPlayerView(); view.controlsStyle = controls; view.player = player; return view }
    func updateNSView(_ view: AVPlayerView, context: Context) {}
}

// MARK: Mark up, redact, fill and sign

struct MarkEditor: View {
    let tool: Tool, file: URL
    @Binding var edits: Edits
    @Binding var problem: String?
    /// Where every page goes. Only the ones near the view are drawn.
    @State private var pile: Pile?
    @State private var seen = Seen(page: 0, pages: 0...0)
    private struct Seen: Equatable { var page: Int, pages: ClosedRange<Int> }
    private struct Drawn { let image: CGImage?, sharp: Int, problem: String? }
    @State private var drawn: [Int: Drawn] = [:]
    @State private var kind: Mark.Kind?
    @State private var selected: Mark.ID?
    @State private var color: UInt32 = 0xE5372C
    @State private var size = 1.0
    @State private var words = ""
    @State private var past: [[Mark]] = []
    @State private var find = ""
    @State private var finding = false
    @State private var fields: [FormField] = []
    @State private var signature = SignaturePad.saved()
    @State private var signing = false
    /// What's under each box, so the list shows it.
    @State private var under: [Mark.ID: Under] = [:]
    private struct Under: @unchecked Sendable { let frame: CGRect, image: CGImage }
    /// How wide the page is drawn. Nil means it opens to be read: a page fills the width, a picture shows whole.
    @State private var wide: Double?
    @State private var room = CGSize.zero
    @State private var scroll = ScrollPosition(edge: .top)
    /// Where it's scrolled to. Held apart, so scrolling doesn't redraw the screen.
    private final class Spot { var at = CGPoint.zero }
    @State private var spot = Spot()
    @State private var pinch: Double?
    @Environment(\.colorScheme) private var scheme

    private var kinds: [(Mark.Kind, String, String)] {
        switch tool.id {
        case "redact": [(.cover, "Cover", "rectangle.fill")]
        case "fill-sign": [(.text, "Words", "textformat"), (.tick, "Tick", "checkmark"), (.signature, "Signature", "signature"), (.pen, "Pen", "pencil.tip"), (.highlight, "Highlight", "highlighter")]
        default: [(.arrow, "Arrow", "arrow.up.right"), (.box, "Box", "rectangle"), (.oval, "Oval", "oval"), (.line, "Line", "line.diagonal"), (.pen, "Pen", "pencil.tip"), (.highlight, "Highlight", "highlighter"), (.text, "Words", "textformat"), (.number, "Number", "1.circle"), (.cover, "Cover", "rectangle.fill")]
        }
    }
    private let colors: [(UInt32, String)] = [(0xE5372C, "Red"), (0xF2A20C, "Amber"), (0x1E9E5A, "Green"), (0x2468E5, "Blue"), (0x14213D, "Navy"), (0xFFFFFF, "White")]

    var body: some View {
        VStack(spacing: Theme.Space.s) {
            bar
            HStack(alignment: .top, spacing: Theme.Space.m) {
            if let pile {
                let width = width(pile), tall = pile.total(width)
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .topLeading) {
                        ForEach(near(pile), id: \.self) { i in sheet(i, pile.ratios[i]).frame(width: width, height: pile.height(i, width)).offset(y: pile.top(i, width)) }
                    }.frame(width: width, height: tall, alignment: .topLeading).frame(minWidth: room.width, minHeight: room.height)
                }
                .scrollPosition($scroll).scrollBounceBehavior(.basedOnSize, axes: [.horizontal, .vertical])
                .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
                .onScrollGeometryChange(for: CGPoint.self) { $0.contentOffset } action: { spot.at = $1 }
                .onScrollGeometryChange(for: Seen.self) { Self.seen(pile, width, $0.contentOffset.y, $0.containerSize.height) } action: { seen = $1 }
                .simultaneousGesture(MagnifyGesture().onChanged { let from = pinch ?? width; pinch = from; zoom(to: from * $0.magnification, pile) }.onEnded { _ in pinch = nil })
                .clipShape(.rect(cornerRadius: Theme.Radius.control)).padding(6).recess()
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            // Always there, so the page doesn't shrink under someone's hand when the first box lands.
            if tool.id == "redact" { list.frame(width: 220) }
            }
            pager
        }
        .task {
            if tool.id == "redact" { kind = .cover; color = 0 } else if tool.id == "mark-up" { kind = .arrow } else { color = 0x14213D }
            let file = file
            do {
                let sizes = try await Task.detached { try Peek.sizes(file) }.value
                if tool.id == "fill-sign" { fields = try FormField.all(in: file) }
                pile = Pile(sizes)
            } catch { problem = error.localizedDescription }
        }
        .task(id: need) { await draw() }
        .onDisappear { AppModel.shared.notice = nil }
        .sheet(isPresented: $signing) { sign }
    }

    // MARK: Zoom

    /// The width that shows a whole page at once, and the width it opens at.
    private func whole(_ pile: Pile) -> Double { MarkCanvas.fit(pile.ratios[min(seen.page, pile.count - 1)], in: room).width }
    private func opening(_ pile: Pile) -> Double { FileKind(url: file) == .image ? whole(pile) : max(1, room.width) }
    private func width(_ pile: Pile) -> Double { wide ?? opening(pile) }
    /// How far down the pages start, when they're shorter than the space.
    private func inset(_ pile: Pile, _ width: Double) -> Double { max(0, (room.height - pile.total(width)) / 2) }
    private func zoom(to new: Double, _ pile: Pile) {
        let old = width(pile), low = min(whole(pile), opening(pile)), now = min(max(room.width, low) * 4, max(low, new))
        guard now != old else { return }
        // What's in the middle stays in the middle.
        let x = (spot.at.x + room.width / 2) * now / old, y = pile.moved(max(0, spot.at.y + room.height / 2 - inset(pile, old)), from: old, to: now)
        wide = now
        go(x, y, pile, now)
    }
    /// Brings a spot on the pages to the middle, as far as the edges allow.
    private func go(_ x: Double, _ y: Double, _ pile: Pile, _ width: Double) {
        scroll.scrollTo(point: .init(x: max(0, min(width - room.width, x - room.width / 2)), y: max(0, min(pile.total(width) - room.height, y - room.height / 2))))
    }
    private func turn(to page: Int, _ pile: Pile, _ width: Double) {
        scroll.scrollTo(point: .init(x: spot.at.x, y: max(0, min(pile.total(width) - room.height, pile.top(page, width)))))
    }
    private func show(_ mark: Mark) {
        guard let pile, mark.page < pile.count else { return }
        let w = width(pile)
        go(mark.frame.midX * w, pile.top(mark.page, w) + mark.frame.midY * pile.height(mark.page, w), pile, w)
    }

    // MARK: Pages

    /// The page in the middle is the one being looked at, except at either end, where the first or last can be too short to reach it.
    nonisolated private static func seen(_ pile: Pile, _ width: Double, _ top: Double, _ height: Double) -> Seen {
        let end = top + height, page = top <= 1 ? 0 : end >= pile.total(width) - 1 ? pile.count - 1 : pile.page(at: top + height / 2, width)
        return Seen(page: page, pages: pile.pages(from: top, to: end, width))
    }
    /// What's in view, and a page either side so scrolling meets it ready.
    private func near(_ pile: Pile) -> [Int] { Array(max(0, seen.pages.lowerBound - 1)...min(pile.count - 1, seen.pages.upperBound + 1)) }
    private struct Need: Equatable { var pages: [Int], seen: ClosedRange<Int>, sharp: Int }
    private var need: Need? {
        guard let pile, room.width > 0 else { return nil }
        // Sharper as it gets bigger. Goes up in steps so a pinch doesn't redraw it every time.
        let w = width(pile), long = seen.pages.map { $0 < pile.count ? max(w, pile.height($0, w)) * 2 : 0 }.max() ?? 0
        return Need(pages: near(pile), seen: seen.pages, sharp: [1800, 2800, 4400].first { Double($0) >= long } ?? 7000)
    }
    private func draw() async {
        guard let need else { return }
        drawn = drawn.filter { need.pages.contains($0.key) }
        let file = file
        for page in need.pages.sorted(by: { need.seen.contains($0) && !need.seen.contains($1) }) {
            // The ones waiting out of sight stay small.
            let sharp = need.seen.contains(page) ? need.sharp : 1800
            if let have = drawn[page], have.sharp >= sharp { continue }
            let made = await Task.detached { Result { try Peek.page(page, of: file, longest: Double(sharp)) } }.value
            if Task.isCancelled { return }
            switch made {
            case .success(let image): drawn[page] = Drawn(image: image, sharp: sharp, problem: nil)
            case .failure(let error): drawn[page] = Drawn(image: nil, sharp: .max, problem: error.localizedDescription)
            }
        }
    }
    @ViewBuilder private func sheet(_ page: Int, _ ratio: Double) -> some View {
        if let image = drawn[page]?.image {
            ZStack {
                MarkCanvas(image: image, page: page, marks: Binding { edits.marks } set: { edits.marks = $0 }, selected: $selected, tool: kind, color: color, size: size, words: kind == .number ? "\(edits.marks.filter { $0.kind == .number }.count + 1)" : (words.isEmpty ? "Text" : words), signature: signature) { mark in
                    past.append(Array(edits.marks.dropLast()))
                    if mark.kind == .text { words = mark.text == "Text" ? "" : mark.text }
                    // Words are typed next, and a signature is usually nudged into place.
                    if [.text, .signature].contains(mark.kind) { kind = nil }
                }
                if kind == nil, !fields.isEmpty { FieldLayer(ratio: ratio, page: page, fields: Binding { fields } set: { now in fields = now; edits.fields = now.map { .init($0.id, $0.value) } }) }
            }
        } else {
            // Nothing can be drawn on a page that isn't showing yet.
            ZStack { Color.white; if let problem = drawn[page]?.problem { Text(problem).foregroundStyle(.black.opacity(0.6)) } else { ProgressView().colorScheme(.light) } }
        }
    }

    // MARK: What's covered

    private var covers: [Mark] { edits.marks.filter { $0.kind == .cover }.sorted { ($0.page, $0.frame.minY, $0.frame.minX) < ($1.page, $1.frame.minY, $1.frame.minX) } }
    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(covers.isEmpty ? "Nothing covered yet" : "\(covers.count) covered").font(Theme.Text.heading).foregroundStyle(Theme.ink).contentTransition(.numericText())
                Text(covers.isEmpty ? "Drag over anything on the page, or have it look for you." : "Gone for good in the copy.").fixedSize(horizontal: false, vertical: true).font(.system(size: 12)).foregroundStyle(Theme.quiet)
            }.padding(14)
            Divider()
            ScrollView { LazyVStack(spacing: 0) { ForEach(covers) { row($0) } }.padding(6) }.scrollBounceBehavior(.basedOnSize)
        }.frame(maxHeight: .infinity, alignment: .top).card().task(id: covers) { await look() }
    }
    private func row(_ mark: Mark) -> some View {
        HStack(spacing: 8) {
            Button { selected = mark.id; show(mark) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Group { if let image = under[mark.id]?.image { Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit() } else { RoundedRectangle(cornerRadius: 3).fill(Theme.well) } }.frame(maxWidth: 156, alignment: .leading).frame(height: 18, alignment: .leading).clipShape(.rect(cornerRadius: 3)).colorMultiply(scheme == .dark ? Color(white: 0.84) : .white)
                    Text("Page \(mark.page + 1)").font(.system(size: 11)).foregroundStyle(Theme.quiet)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }.buttonStyle(.plain).help("Show it on the page").accessibilityLabel("Box on page \(mark.page + 1)")
            Button { past.append(edits.marks); edits.marks.removeAll { $0.id == mark.id }; if selected == mark.id { selected = nil } } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.secondary) }
                .buttonStyle(.plain).help("Take this box away").accessibilityLabel("Take away the box on page \(mark.page + 1)")
        }.padding(8).background(selected == mark.id ? Color.accentColor.opacity(0.14) : .clear, in: .rect(cornerRadius: 8, style: .continuous))
    }
    /// Cuts the list's small pictures out of the pages. Nothing is kept once the screen closes.
    private func look() async {
        let file = file, all = covers, new = all.filter { under[$0.id]?.frame != $0.frame }
        for (page, marks) in Dictionary(grouping: new, by: \.page).sorted(by: { $0.key < $1.key }) {
            let made = await Task.detached { () -> [Mark.ID: Under] in
                guard let image = try? Peek.page(page, of: file) else { return [:] }
                let w = Double(image.width), h = Double(image.height)
                return Dictionary(uniqueKeysWithValues: marks.compactMap { m in image.cropping(to: CGRect(x: m.frame.minX * w, y: m.frame.minY * h, width: m.frame.width * w, height: m.frame.height * h).integral).flatMap(Self.alone).map { (m.id, Under(frame: m.frame, image: $0)) } })
            }.value
            if Task.isCancelled { return }
            under.merge(made) { $1 }
        }
        under = under.filter { id, _ in all.contains { $0.id == id } }
    }
    /// A copy that doesn't hold on to the whole page behind it.
    nonisolated private static func alone(_ image: CGImage) -> CGImage? {
        guard let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)); return c.makeImage()
    }

    private var bar: some View {
        HStack(spacing: Theme.Space.s) {
            Picker("Tool", selection: $kind) {
                Label("Move", systemImage: "arrow.up.left.and.arrow.down.right").tag(Mark.Kind?.none)
                ForEach(kinds, id: \.0) { Label($0.1, systemImage: $0.2).tag(Mark.Kind?.some($0.0)) }
            }.pickerStyle(.segmented).labelsHidden().labelStyle(.iconOnly).fixedSize()
                .onChange(of: kind) { _, now in if now == .signature, signature.isEmpty { signing = true } }
            if tool.id == "redact" {
                TextField("Word or name to cover", text: $find).frame(maxWidth: 200).onSubmit { cover(.words(find)) }
                Button("Cover Every One") { cover(.words(find)) }.disabled(find.isEmpty || finding)
                Button("Find Emails, Phones and Cards") { cover(.details) }.disabled(finding)
                if finding { ProgressView().controlSize(.small) }
            } else {
                ForEach(colors, id: \.0) { rgb, name in
                    Button { color = rgb; change { $0.color = rgb } } label: { Circle().fill(Color(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)).frame(width: 16, height: 16).overlay(Circle().strokeBorder(color == rgb ? Theme.ink : Theme.edge, lineWidth: color == rgb ? 2 : 1)) }.buttonStyle(.plain).accessibilityLabel(name)
                }
                Slider(value: Binding { size } set: { new in size = new; change { $0.size = new } }, in: 0.4...4).frame(width: 90).accessibilityLabel("Size")
                if kind == .text || current?.kind == .text { TextField("Type here", text: Binding { current?.kind == .text ? (current?.text == "Text" ? "" : current?.text ?? "") : words } set: { new in words = new; change { if $0.kind == .text { $0.text = new.isEmpty ? "Text" : new } } }).frame(maxWidth: 180).accessibilityLabel("Words to add") }
                if tool.id == "fill-sign" { Button(signature.isEmpty ? "Make a Signature" : "Change Signature") { signing = true } }
            }
            Spacer()
            Button("Undo") { if let last = past.popLast() { edits.marks = last; selected = nil } }.disabled(past.isEmpty).keyboardShortcut("z", modifiers: .command)
            Button("Delete") { remove() }.disabled(selected == nil).keyboardShortcut(.delete, modifiers: [])
        }
    }

    private var pager: some View {
        HStack {
            if let pile {
                let now = width(pile), all = whole(pile), isWhole = abs(now - all) < 1, page = seen.page, name = FileKind(url: file) == .image ? "Picture" : "Page"
                if pile.count > 1 {
                    Button("Previous Page", systemImage: "chevron.up") { turn(to: page - 1, pile, now) }.labelStyle(.iconOnly).disabled(page == 0).keyboardShortcut(.upArrow, modifiers: .option).help("Previous page (⌥↑)")
                    Text("Page \(page + 1) of \(pile.count)").monospacedDigit()
                    Button("Next Page", systemImage: "chevron.down") { turn(to: page + 1, pile, now) }.labelStyle(.iconOnly).disabled(page + 1 >= pile.count).keyboardShortcut(.downArrow, modifiers: .option).help("Next page (⌥↓)")
                    let others = Set(edits.marks.map(\.page)).count
                    if others > 1 { Text("Changes on \(others) pages").foregroundStyle(Theme.quiet) }
                }
                Spacer()
                Button("Zoom Out", systemImage: "minus.magnifyingglass") { zoom(to: now / 1.25, pile) }.labelStyle(.iconOnly).disabled(now <= min(all, opening(pile)) + 0.5).keyboardShortcut("-", modifiers: .command).help("Zoom out (⌘−)")
                Button("Zoom In", systemImage: "plus.magnifyingglass") { zoom(to: now * 1.25, pile) }.labelStyle(.iconOnly).disabled(now >= room.width * 4 - 0.5).keyboardShortcut("=", modifiers: .command).help("Zoom in (⌘+)")
                Button(isWhole ? "Fill Width" : "Whole \(name)") { let next = isWhole ? room.width : all; wide = next; turn(to: page, pile, next) }.keyboardShortcut("0", modifiers: .command).help(isWhole ? "Make it as wide as the window (⌘0)" : "See all of it at once (⌘0)")
            }
        }
    }

    private var sign: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text("Your signature").font(Theme.Text.heading)
            Text("Draw it with the mouse or trackpad. It's kept on this Mac, and only here.").foregroundStyle(Theme.quiet)
            SignaturePad(strokes: $signature).frame(width: 460, height: 160)
            HStack { Button("Clear") { signature = [] }; Spacer(); Button("Use It") { signature = SignaturePad.trimmed(signature); SignaturePad.save(signature); signing = false; kind = signature.isEmpty ? nil : .signature }.keyboardShortcut(.defaultAction) }
        }.padding(Theme.Space.l)
    }

    private var current: Mark? { edits.marks.first { $0.id == selected } }
    private func change(_ edit: (inout Mark) -> Void) { if let i = edits.marks.firstIndex(where: { $0.id == selected }) { edit(&edits.marks[i]) } }
    private func remove() { guard let id = selected else { return }; past.append(edits.marks); edits.marks.removeAll { $0.id == id }; selected = nil }

    private func cover(_ look: Sensitive.Look) {
        finding = true
        let file = file
        Task {
            let found = await Task.detached { Result { try Sensitive.find(look, in: file) } }.value
            finding = false
            switch found {
            case .success(let marks):
                let new = marks.filter { m in !edits.marks.contains { $0.page == m.page && $0.frame == m.frame } }
                AppModel.shared.notice = marks.isEmpty ? "Nothing like that was found. Check the pages yourself too." : "\(marks.count) found. Check each page before you save, because some can be missed."
                if !new.isEmpty { past.append(edits.marks); edits.marks += new; if let first = new.first(where: { $0.page == seen.page }) ?? new.first { show(first) } }
            case .failure(let error): AppModel.shared.notice = error.localizedDescription
            }
        }
    }
}

/// The form's own boxes, ready to type in, over the picture of the page.
private struct FieldLayer: View {
    let ratio: Double, page: Int
    @Binding var fields: [FormField]

    var body: some View {
        GeometryReader { box in
            let area = MarkCanvas.fit(ratio, in: box.size), left = (box.size.width - area.width) / 2, top = (box.size.height - area.height) / 2
            ForEach($fields) { $field in
                if field.page == page {
                    let r = CGRect(x: left + field.place.minX * area.width, y: top + field.place.minY * area.height, width: field.place.width * area.width, height: field.place.height * area.height)
                    control($field, r).frame(width: r.width, height: r.height).background(Color.accentColor.opacity(0.13)).position(x: r.midX, y: r.midY)
                }
            }
        }
    }

    @ViewBuilder private func control(_ field: Binding<FormField>, _ r: CGRect) -> some View {
        let name = field.wrappedValue.name.isEmpty ? "Field" : field.wrappedValue.name
        switch field.wrappedValue.kind {
        case .text(let lines): TextField("", text: field.value, axis: lines ? .vertical : .horizontal).textFieldStyle(.plain).font(.system(size: min(15, max(7, r.height * (lines ? 0.2 : 0.6))))).foregroundStyle(.black).padding(.horizontal, 2).accessibilityLabel(name)
        case .tick, .radio:
            Button { toggle(field.wrappedValue) } label: { ZStack { Color.white.opacity(0.01); if field.wrappedValue.value == "on" { Image(systemName: "checkmark").resizable().scaledToFit().padding(r.height * 0.2).foregroundStyle(.black) } } }.buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(field.wrappedValue.value == "on" ? .isSelected : [])
        case .choice(let options): Picker(name, selection: field.value) { Text("").tag(""); ForEach(options, id: \.self) { Text($0).tag($0) } }.labelsHidden().controlSize(.mini)
        }
    }

    private func toggle(_ field: FormField) {
        for i in fields.indices {
            if fields[i].id == field.id { fields[i].value = fields[i].value == "on" && field.kind == .tick ? "" : "on" }
            else if case .radio(let group) = field.kind, fields[i].kind == .radio(group: group) { fields[i].value = "" }
        }
    }
}

// MARK: Pages

struct PagesEditor: View {
    let file: URL
    @Binding var edits: Edits
    @Binding var problem: String?
    let extract: (Edits) -> Void
    @State private var sheets: [Sheet] = []
    @State private var pictures: [Int: CGImage] = [:]
    @State private var chosen: Set<UUID> = []
    @State private var last: UUID?
    @State private var past: [[Sheet]] = []
    struct Sheet: Identifiable, Equatable { let id = UUID(); var page: Edits.Page }

    var body: some View {
        VStack(spacing: Theme.Space.s) {
            HStack {
                Button("Turn Left") { edit { $0.page.turns -= 1 } }.disabled(chosen.isEmpty)
                Button("Turn Right") { edit { $0.page.turns += 1 } }.disabled(chosen.isEmpty)
                Button("Move Earlier") { shift(-1) }.disabled(chosen.isEmpty).keyboardShortcut(.leftArrow, modifiers: .option)
                Button("Move Later") { shift(1) }.disabled(chosen.isEmpty).keyboardShortcut(.rightArrow, modifiers: .option)
                Button("Delete") { remember(); sheets.removeAll { chosen.contains($0.id) }; chosen = [] }.disabled(chosen.isEmpty || chosen.count == sheets.count).keyboardShortcut(.delete, modifiers: [])
                Button("Save Chosen as a New PDF") { extract(Edits(pages: sheets.filter { chosen.contains($0.id) }.map(\.page))) }.disabled(chosen.isEmpty || chosen.count == sheets.count)
                Spacer()
                Text(chosen.isEmpty ? "\(sheets.count) pages" : "\(chosen.count) of \(sheets.count) chosen").foregroundStyle(Theme.quiet)
                Button("Choose All") { chosen = Set(sheets.map(\.id)) }.keyboardShortcut("a", modifiers: .command)
                Button("Undo") { if let before = past.popLast() { sheets = before; chosen = [] } }.disabled(past.isEmpty).keyboardShortcut("z", modifiers: .command)
            }
            if sheets.isEmpty { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 180), spacing: Theme.Space.m)], spacing: Theme.Space.m) {
                        ForEach(Array(sheets.enumerated()), id: \.element.id) { i, sheet in cell(i, sheet) }
                    }.padding(Theme.Space.m)
                }.recess()
            }
        }
        .task { do { sheets = try (0..<Peek.pages(file)).map { Sheet(page: .init($0)) } } catch { problem = error.localizedDescription } }
        .onChange(of: sheets) { _, now in edits.pages = now.map(\.page) }
    }

    private func cell(_ i: Int, _ sheet: Sheet) -> some View {
        let on = chosen.contains(sheet.id)
        return Button { choose(sheet.id) } label: {
            VStack(spacing: 5) {
                ZStack {
                    if let image = pictures[sheet.page.source] { Image(decorative: image, scale: 1).resizable().scaledToFit().rotationEffect(.degrees(Double(sheet.page.turns) * 90)).shadow(radius: 1) } else { Rectangle().fill(.white).opacity(0.4) }
                }.frame(width: 118, height: 118).padding(6).background(on ? Color.accentColor.opacity(0.25) : .clear, in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2))
                Text("\(i + 1)").font(Theme.Text.small).monospacedDigit()
            }.contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("Page \(i + 1), was page \(sheet.page.source + 1)").accessibilityAddTraits(on ? .isSelected : [])
        .draggable(sheet.id.uuidString)
        .dropDestination(for: String.self) { ids, _ in drop(ids.first.flatMap(UUID.init(uuidString:)), before: sheet.id) }
        .task {
            // Only pages on screen are drawn, so a thousand-page file opens at once.
            guard pictures[sheet.page.source] == nil else { return }
            let file = file, page = sheet.page.source
            if let made = await Task.detached(operation: { try? Peek.page(page, of: file, longest: 260) }).value { pictures[page] = made }
        }
    }

    private func choose(_ id: UUID) {
        let keys = NSEvent.modifierFlags
        if keys.contains(.shift), let a = sheets.firstIndex(where: { $0.id == last }), let b = sheets.firstIndex(where: { $0.id == id }) { chosen.formUnion(sheets[min(a, b)...max(a, b)].map(\.id)) }
        else if keys.contains(.command) || chosen == [id] { chosen.formSymmetricDifference([id]) } else { chosen = [id] }
        last = id
    }
    private func remember() { past.append(sheets) }
    private func edit(_ change: (inout Sheet) -> Void) { remember(); for i in sheets.indices where chosen.contains(sheets[i].id) { change(&sheets[i]) } }
    private func shift(_ by: Int) {
        let places = sheets.indices.filter { chosen.contains(sheets[$0].id) }
        guard let first = places.first, let last = places.last, first + min(0, by) >= 0, last + max(0, by) < sheets.count else { return }
        remember()
        for i in by < 0 ? places : places.reversed() { sheets.swapAt(i, i + by) }
    }
    private func drop(_ id: UUID?, before target: UUID) -> Bool {
        guard let id, sheets.contains(where: { $0.id == id }), id != target else { return false }
        let moving = chosen.contains(id) ? chosen : [id]
        guard !moving.contains(target) else { return false }
        remember()
        let group = sheets.filter { moving.contains($0.id) }, from = sheets.firstIndex { $0.id == id } ?? 0, to = sheets.firstIndex { $0.id == target } ?? 0
        sheets.removeAll { moving.contains($0.id) }
        let at = (sheets.firstIndex { $0.id == target } ?? sheets.count) + (from < to ? 1 : 0)
        sheets.insert(contentsOf: group, at: min(at, sheets.count))
        return true
    }
}
