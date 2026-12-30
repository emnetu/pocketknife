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

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Notice()
            if let file {
                Group {
                    switch tool.id {
                    case "trim-video", "trim-audio": TrimEditor(file: file, edits: $edits)
                    case "organize-pdf": PagesEditor(file: file, edits: $edits, extract: { save(["part": .flag(true)], $0) })
                    default: MarkEditor(tool: tool, file: file, edits: $edits)
                    }
                }.id(file).frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(spacing: Theme.Space.m) {
                    ForEach(tool.settings.filter { $0.control != .edits && $0.id != "part" }) { setting in
                        SettingControl(setting: setting, value: Binding { values[setting.id] ?? setting.initial } set: { values[setting.id] = $0 }).fixedSize()
                    }
                    Spacer()
                    if let job = queue.jobs.first(where: { $0.tool.id == tool.id }) { JobRow(job: job).frame(maxWidth: 380) }
                    Button("Save a copy") { save() }.main().controlSize(.extraLarge).keyboardShortcut("s", modifiers: .command)
                }
            } else {
                VStack(spacing: 18) {
                    ToolScene(tool: tool).frame(width: 300, height: 186).clipShape(.rect(cornerRadius: 20, style: .continuous)).shadow(color: .black.opacity(0.1), radius: 12, y: 5)
                    VStack(spacing: 4) { Text(tool.summary).font(.system(size: 20, weight: .bold)); Text("Drop a file here, or choose one. The original stays as it is.").foregroundStyle(.secondary) }
                    Button("Choose a file") { if let first = chooseFiles(for: tool).first { open(first) } }.main().controlSize(.extraLarge).keyboardShortcut(.defaultAction)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(targeted ? Color.accentColor : .clear, lineWidth: 2) }
            }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).paper(Theme.color(tool.category))
        .toolbar { if file != nil { ToolbarItem { Button { if let next = chooseFiles(for: tool).first { open(next) } } label: { Label("Choose another file", systemImage: "folder") }.help("Choose another file") } } }
        .onAppear {
            values = tool.defaults
            if let first = model.attached.first { open(first); if model.attached.count > 1 { model.notice = "\(tool.name) works on one file at a time, so it opened the first." }; model.attached = [] }
        }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { load($0) { if let first = $0.first { open(first) } } }
    }

    private func open(_ url: URL) {
        guard tool.accepts.contains(FileKind(url: url)) else { model.notice = "\(tool.name) can't use “\(url.lastPathComponent)”."; return }
        edits = Edits(); file = url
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
    @State private var clip: Peek.Clip?
    @State private var problem: String?
    @State private var player = AVPlayer()
    @State private var now = 0.0
    @State private var watcher: Any?

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            if let clip {
                if clip.hasPicture { PlayerView(player: player).clipShape(.rect(cornerRadius: Theme.Radius.control)).frame(maxHeight: .infinity) }
                strip(clip).frame(height: clip.hasPicture ? 64 : 150)
                controls(clip)
                if !clip.hasPicture { Spacer(minLength: 0) }
            } else if let problem { Text(problem).frame(maxHeight: .infinity) } else { ProgressView("Reading the file").frame(maxHeight: .infinity) }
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

    private func controls(_ clip: Peek.Clip) -> some View {
        HStack(spacing: Theme.Space.s) {
            Button(player.rate > 0 ? "Pause" : "Play") { if player.rate > 0 { player.pause() } else { if now >= (edits.keep.last?.end ?? 0) - 0.05 { seek(edits.keep.first?.start ?? 0) }; player.play() } }.keyboardShortcut(.space, modifiers: [])
            Text(Self.clock(now)).monospacedDigit()
            Divider().frame(height: 16)
            Button("Start here") { if let i = part { move(i, true, now, clip.length) } }.disabled(part == nil).keyboardShortcut("i", modifiers: [])
            Button("End here") { if let i = part { move(i, false, now, clip.length) } }.disabled(part == nil).keyboardShortcut("o", modifiers: [])
            Button("Split here") { split() }.disabled(part.map { now - edits.keep[$0].start < 0.1 || edits.keep[$0].end - now < 0.1 } ?? true)
            Button("Remove this part") { if let i = part, edits.keep.count > 1 { edits.keep.remove(at: i) } }.disabled(part == nil || edits.keep.count < 2)
            Button("Start over") { edits.keep = [.init(0, clip.length)] }
            Spacer()
            Text("Keeping \(Self.clock(edits.keep.reduce(0) { $0 + $1.length })) of \(Self.clock(clip.length))").monospacedDigit().foregroundStyle(Theme.quiet)
        }
    }

    private var part: Int? { edits.keep.firstIndex { now >= $0.start - 0.001 && now <= $0.end + 0.001 } }
    private func split() { guard let i = part else { return }; let whole = edits.keep[i]; edits.keep.replaceSubrange(i...i, with: [.init(whole.start, now), .init(now, whole.end)]) }

    static func clock(_ t: Double) -> String { let tenths = Int((max(0, t) * 10).rounded()); return tenths >= 36_000 ? String(format: "%d:%02d:%02d.%d", tenths / 36_000, tenths / 600 % 60, tenths / 10 % 60, tenths % 10) : String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10) }
}

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView { let view = AVPlayerView(); view.controlsStyle = .none; view.player = player; return view }
    func updateNSView(_ view: AVPlayerView, context: Context) {}
}

// MARK: Mark up, redact, fill and sign

struct MarkEditor: View {
    let tool: Tool, file: URL
    @Binding var edits: Edits
    @State private var pages = 1
    @State private var page = 0
    /// With the page it shows, so nobody draws on one page while looking at another.
    @State private var shown: (page: Int, image: CGImage)?
    @State private var problem: String?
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
            if let shown, shown.page == page {
                let image = shown.image
                ZStack {
                    MarkCanvas(image: image, page: page, marks: Binding { edits.marks } set: { edits.marks = $0 }, selected: $selected, tool: kind, color: color, size: size, words: kind == .number ? "\(edits.marks.filter { $0.kind == .number }.count + 1)" : (words.isEmpty ? "Text" : words), signature: signature) { mark in
                        past.append(Array(edits.marks.dropLast()))
                        if mark.kind == .text { words = mark.text == "Text" ? "" : mark.text }
                        // Words are typed next, and a signature is usually nudged into place.
                        if [.text, .signature].contains(mark.kind) { kind = nil }
                    }
                    if kind == nil, !fields.isEmpty { FieldLayer(ratio: Double(image.width) / Double(max(1, image.height)), page: page, fields: Binding { fields } set: { now in fields = now; edits.fields = now.map { .init($0.id, $0.value) } }) }
                }.padding(6).recess()
            } else if let problem { Text(problem).frame(maxWidth: .infinity, maxHeight: .infinity) } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            if pages > 1 { pager }
        }
        .task {
            if tool.id == "redact" { kind = .cover; color = 0 } else if tool.id == "mark-up" { kind = .arrow } else { color = 0x14213D }
            do { pages = try Peek.pages(file); if tool.id == "fill-sign" { fields = try FormField.all(in: file) } } catch { problem = error.localizedDescription }
        }
        .task(id: page) {
            let file = file, page = page
            switch await Task.detached(operation: { Result { try Peek.page(page, of: file) } }).value { case .success(let made): if page == self.page { shown = (page, made) }; case .failure(let error): problem = error.localizedDescription }
        }
        .onDisappear { AppModel.shared.notice = nil }
        .sheet(isPresented: $signing) { sign }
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
                Button("Cover every one") { cover(.words(find)) }.disabled(find.isEmpty || finding)
                Button("Find emails, phones and cards") { cover(.details) }.disabled(finding)
                if finding { ProgressView().controlSize(.small) }
            } else {
                ForEach(colors, id: \.0) { rgb, name in
                    Button { color = rgb; change { $0.color = rgb } } label: { Circle().fill(Color(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)).frame(width: 16, height: 16).overlay(Circle().strokeBorder(color == rgb ? Theme.ink : Theme.edge, lineWidth: color == rgb ? 2 : 1)) }.buttonStyle(.plain).accessibilityLabel(name)
                }
                Slider(value: Binding { size } set: { new in size = new; change { $0.size = new } }, in: 0.4...4).frame(width: 90).accessibilityLabel("Size")
                if kind == .text || current?.kind == .text { TextField("Type here", text: Binding { current?.kind == .text ? (current?.text == "Text" ? "" : current?.text ?? "") : words } set: { new in words = new; change { if $0.kind == .text { $0.text = new.isEmpty ? "Text" : new } } }).frame(maxWidth: 180).accessibilityLabel("Words to add") }
                if tool.id == "fill-sign" { Button(signature.isEmpty ? "Make a signature" : "Change signature") { signing = true } }
            }
            Spacer()
            Button("Undo") { if let last = past.popLast() { edits.marks = last; selected = nil } }.disabled(past.isEmpty).keyboardShortcut("z", modifiers: .command)
            Button("Delete") { remove() }.disabled(selected == nil).keyboardShortcut(.delete, modifiers: [])
        }
    }

    private var pager: some View {
        HStack {
            Button("Previous page", systemImage: "chevron.left") { page -= 1 }.labelStyle(.iconOnly).disabled(page == 0).keyboardShortcut(.leftArrow, modifiers: .command)
            Text("Page \(page + 1) of \(pages)").monospacedDigit()
            Button("Next page", systemImage: "chevron.right") { page += 1 }.labelStyle(.iconOnly).disabled(page + 1 >= pages).keyboardShortcut(.rightArrow, modifiers: .command)
            let others = Set(edits.marks.map(\.page)).count
            if others > 1 { Text("Changes on \(others) pages").foregroundStyle(Theme.quiet) }
        }
    }

    private var sign: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text("Your signature").font(Theme.Text.heading)
            Text("Draw it with the mouse or trackpad. It's kept on this Mac, and only here.").foregroundStyle(Theme.quiet)
            SignaturePad(strokes: $signature).frame(width: 460, height: 160)
            HStack { Button("Clear") { signature = [] }; Spacer(); Button("Use it") { signature = SignaturePad.trimmed(signature); SignaturePad.save(signature); signing = false; kind = signature.isEmpty ? nil : .signature }.keyboardShortcut(.defaultAction) }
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
                if !new.isEmpty { past.append(edits.marks); edits.marks += new; if !marks.contains(where: { $0.page == page }) { page = new[0].page } }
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
    let extract: (Edits) -> Void
    @State private var sheets: [Sheet] = []
    @State private var pictures: [Int: CGImage] = [:]
    @State private var chosen: Set<UUID> = []
    @State private var last: UUID?
    @State private var past: [[Sheet]] = []
    @State private var problem: String?
    struct Sheet: Identifiable, Equatable { let id = UUID(); var page: Edits.Page }

    var body: some View {
        VStack(spacing: Theme.Space.s) {
            HStack {
                Button("Turn left") { edit { $0.page.turns -= 1 } }.disabled(chosen.isEmpty)
                Button("Turn right") { edit { $0.page.turns += 1 } }.disabled(chosen.isEmpty)
                Button("Move earlier") { shift(-1) }.disabled(chosen.isEmpty).keyboardShortcut(.leftArrow, modifiers: .option)
                Button("Move later") { shift(1) }.disabled(chosen.isEmpty).keyboardShortcut(.rightArrow, modifiers: .option)
                Button("Delete") { remember(); sheets.removeAll { chosen.contains($0.id) }; chosen = [] }.disabled(chosen.isEmpty || chosen.count == sheets.count).keyboardShortcut(.delete, modifiers: [])
                Button("Save chosen as a new PDF") { extract(Edits(pages: sheets.filter { chosen.contains($0.id) }.map(\.page))) }.disabled(chosen.isEmpty || chosen.count == sheets.count)
                Spacer()
                Text(chosen.isEmpty ? "\(sheets.count) pages" : "\(chosen.count) of \(sheets.count) chosen").foregroundStyle(Theme.quiet)
                Button("Choose all") { chosen = Set(sheets.map(\.id)) }.keyboardShortcut("a", modifiers: .command)
                Button("Undo") { if let before = past.popLast() { sheets = before; chosen = [] } }.disabled(past.isEmpty).keyboardShortcut("z", modifiers: .command)
            }
            if let problem { Text(problem).frame(maxHeight: .infinity) } else {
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
