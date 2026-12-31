import Combine
import Core
import Registry
import SwiftUI

/// The jobs one press of the button started, watched together.
@MainActor final class Run: ObservableObject {
    let jobs: [Job]
    private var watching: Set<AnyCancellable> = []
    init(_ jobs: [Job]) { self.jobs = jobs; for job in jobs { job.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &watching) } }
    var isActive: Bool { jobs.contains(where: \.isActive) }
    var isDone: Bool { !isActive }
    var progress: Double { jobs.isEmpty ? 1 : jobs.reduce(0) { $0 + ($1.isActive ? $1.progress : 1) } / Double(jobs.count) }
    var made: [Job] { jobs.filter(\.canUndo) }
    var outputs: [URL] { made.flatMap(\.outputs).map(\.url) }
    var before: Int64 { made.reduce(0) { $0 + $1.inputs.reduce(0) { $0 + $1.bytes } } }
    var after: Int64 { outputs.reduce(0) { $0 + $1.bytes } }
    var failed: [Job] { jobs.filter { if case .failed = $0.state { true } else { false } } }
    var undone: Bool { !jobs.isEmpty && jobs.allSatisfy { $0.state == .undone } }
    func job(for file: URL) -> Job? { jobs.first { $0.inputs.contains(file) } }
}

/// The run on screen, if there is one. Views watch this rather than each job.
@MainActor final class Watch: ObservableObject {
    @Published var run: Run? { didSet { following = run?.objectWillChange.sink { [weak self] in self?.objectWillChange.send() } } }
    private var following: AnyCancellable?
}

/// Every tool that turns files into other files. The file stays in front of you: first as it is, then beside what it will become, then as what it became.
struct ToolView: View {
    let tool: Tool
    @EnvironmentObject var model: AppModel
    @ObservedObject var queue: JobQueue
    @State var files: [URL] = []
    @State private var values: SettingValues = [:]
    @State private var targeted = false
    @State private var picked: URL?
    @StateObject private var ahead = Rehearsals()
    @StateObject private var watch = Watch()
    private var run: Run? { watch.run }
    @State private var before: Picture?
    @State private var after: Picture?
    /// Whether a picture of the file has been tried for, so its icon stands in only once there isn't one.
    @State private var looked = false
    @State private var seam = 0.5
    /// The size several clips come out in as one video, before it's made.
    @State private var joined: String?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                Notice().padding([.horizontal, .top], 16)
                stage.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !files.isEmpty { side.frame(width: 284) }
        }
        .background { Wash(glow: files.count == 1 && before?.isReal == true ? before?.glow : nil, hue: Theme.color(tool.category)).animation(still ? nil : .easeInOut(duration: 0.6), value: before) }.toolbarBackground(.hidden, for: .windowToolbar)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { load($0, then: add) }
        .animation(still ? nil : Theme.quick, value: targeted).animation(still ? nil : Theme.quick, value: files)
        .onAppear {
            values = tool.defaults
            if tool.id == "convert-images" { values["quality"] = .number(model.imageQuality) }
            values.merge(model.presets) { $1 }; model.presets = [:]
            sized = target != nil
            if files.isEmpty { add(model.attached); model.attached = [] }
            if model.startsAtOnce { model.startsAtOnce = false; Task { try? await Task.sleep(for: .milliseconds(250)); if canStart, run == nil { start() } } }
        }
        .onChange(of: files) { watch.run = nil; suggest(); rehearse() }
        .onChange(of: values) { if run?.isActive != true { watch.run = nil; seam = min(seam, 1) == 0 ? 0.5 : seam; rehearse() } }
        .task(id: files.count == 1 ? files.first : nil) { before = nil; after = nil; looked = false; seam = 0.5; if files.count == 1 { before = await Picture.load(files[0]); looked = !Task.isCancelled } }
        .task(id: tool.id == "merge-videos" ? files.map(\.path) + [values["size"]?.text ?? ""] : []) { let size = tool.id == "merge-videos" ? await MergeVideos.outcome(files, values) : nil; if !Task.isCancelled { joined = size } }
        .task(id: shownAfter) { if let shownAfter { let new = await Picture.load(shownAfter); if let new { after = new } } }
    }
    private func rehearse() { ahead.update(tool, tool.sizeSetting == nil ? files : target == nil ? [] : going, values) }

    /// The size to get under, when the tool takes one and it makes sense.
    private var target: Double? { tool.target(in: values).flatMap { $0 > 0 ? $0 : nil } }
    /// Once somebody has chosen a size, new files don't change it.
    @State private var sized = false
    /// A round size that suits the largest file, so the field never starts out empty.
    private func suggest() {
        guard let setting = tool.sizeSetting, !sized, !files.isEmpty else { return }
        var fresh = values; fresh[setting.id] = setting.initial
        values = tool.settled(fresh, for: files.map(\.bytes))
    }

    /// Files already in the chosen format. Saving them again only makes them worse or bigger, so a batch leaves them out.
    @State private var anyway: Set<URL> = []
    private var already: Set<URL> {
        if tool.sizeSetting != nil { return target.map { size in Set(files.filter { $0.bytes < TargetSize.bytes(size) }) } ?? [] }
        guard tool.id.hasPrefix("convert-"), let format = (values["format"]?.text).flatMap(Format.init) else { return [] }
        return Set(files.filter { format.matches($0.pathExtension) }).subtracting(anyway)
    }
    /// What the button will work on.
    private var going: [URL] { files.count == 1 && tool.sizeSetting == nil ? files : files.filter { !already.contains($0) } }
    /// The real result once there is one, and until then the rehearsal of it.
    private var shownAfter: URL? {
        guard files.count == 1 else { return nil }
        if let run, run.isDone, let made = run.outputs.first { return made }
        return ahead.entries[files[0]]?.outcome?.file
    }

    private func add(_ urls: [URL]) {
        let known = run?.isDone == true ? [] : files, fit = urls.filter { tool.accepts.contains(FileKind(url: $0)) && !known.contains($0) }
        if fit.count < urls.filter({ !known.contains($0) }).count { model.notice = "\(tool.name) can't use some of those files, so they were left out." }
        // Once the last lot is done, new files start a new one.
        if !fit.isEmpty { files = known + fit }
    }

    // MARK: Files

    @ViewBuilder private var stage: some View {
        if files.isEmpty { FileStart(tool: tool, targeted: targeted, add: add) } else if files.count == 1 { single(files[0]) } else { batch }
    }

    /// One file gets the room to be looked at.
    private func single(_ url: URL) -> some View {
        let active = run?.isActive == true, entry = ahead.entries[url]
        return VStack(spacing: 14) {
            Group {
                if Rehearsals.plans(tool) { Playback(original: url, made: done ? run?.outputs.first : nil, poster: before, isSound: FileKind(url: url) == .audio) }
                else if let before = before ?? after {
                    Compare(before: before, after: after, seam: Binding { active ? 1 - (run?.progress ?? 0) : seam } set: { seam = $0 },
                            leading: after == nil ? nil : tag(url), trailing: done ? run?.outputs.first.map(tag) : entry?.outcome?.file.map(tag), stale: entry?.fresh == false, held: active || done)
                    .animation(still ? nil : .easeInOut(duration: 0.35), value: active).animation(still ? nil : .easeOut(duration: 0.2), value: run?.progress)
                    .modifier(Carry(url: done ? run?.outputs.first : nil))
                } else if looked { FileIcon(url: url, size: 128).frame(maxWidth: .infinity, maxHeight: .infinity) } else { Color.clear }
            }
            HStack(spacing: 10) {
                if Rehearsals.plans(tool), done, let made = run?.outputs.first { FileIcon(url: made, size: 30).modifier(Carry(url: made)).help("Drag this to where you want it") }
                VStack(alignment: .leading, spacing: 2) {
                    Text((done ? run?.outputs.first : nil)?.lastPathComponent ?? url.lastPathComponent).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle).contentTransition(.opacity)
                    Text(facts(done ? run?.outputs.first ?? url : url, done ? after : before)).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                if done {
                    Text("Drag the \(Rehearsals.plans(tool) ? "icon" : "picture") out, or").font(.system(size: 12)).foregroundStyle(.secondary)
                    Button("Start Another") { files = [] }
                } else if !active {
                    Button("Add More…") { add(chooseFiles(for: tool)) }
                    Button("Remove") { files = [] }.accessibilityLabel("Remove \(url.lastPathComponent) from the list")
                }
            }
        }.padding(24).overlay { if targeted { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2).padding(8) } }
    }
    private func tag(_ url: URL) -> String { "\(FileFacts.format(url))  \(url.bytes.bytes)" }
    private func facts(_ url: URL, _ picture: Picture?) -> String {
        [picture.flatMap { $0.isReal ? "\(Int($0.pixels.width)) × \(Int($0.pixels.height))" : nil }, FileFacts.line(url)].compactMap { $0 }.joined(separator: ", ")
    }

    private var batch: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(files.count.of("file")).font(Theme.Text.heading)
                if tool.joins { Text("Drag to change the order").font(.system(size: 12)).foregroundStyle(.secondary) }
                Spacer()
                if run?.isActive != true {
                    Button("Add…") { add(chooseFiles(for: tool)) }
                    Button(run == nil ? "Remove All" : "Start Another") { files = [] }
                }
            }.padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 8)
            List(selection: $picked) {
                ForEach(files, id: \.self) { url in
                    BatchRow(url: url, entry: ahead.entries[url], job: tool.joins ? nil : run?.job(for: url), already: already.contains(url) && target == nil ? { anyway.insert(url) } : nil, under: already.contains(url) ? target : nil, remove: { files.removeAll { $0 == url } }).tag(url)
                        .listRowSeparator(.hidden).listRowBackground(Color.clear).listRowInsets(.init(top: 4, leading: 12, bottom: 4, trailing: 12))
                }
                .onMove { files.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.plain).scrollContentBackground(.hidden).padding(.horizontal, 12).onDeleteCommand { if run == nil { files.removeAll { $0 == picked } } }
        }.overlay { if targeted { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2).padding(8) } }
    }

    // MARK: Choices

    private var side: some View {
        VStack(spacing: 14) {
            ScrollView {
                VStack(spacing: 14) {
                    if !tool.settings.isEmpty {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(tool.shown(values)) { setting in
                                if setting.id == "format", case .choice(let options) = setting.control { FormatPicker(title: setting.title, options: options, sizes: ahead.formats, trying: ahead.trying, value: binding(setting)) }
                                else if case .size(let picks) = setting.control { sizes(setting, picks) }
                                else { SettingControl(setting: setting, value: binding(setting)) }
                            }
                        }.padding(16).card().disabled(run?.isActive == true)
                    }
                }.padding(.top, 16).padding(.trailing, 16).padding(.leading, 6)
            }.scrollBounceBehavior(.basedOnSize)
            if !files.isEmpty { ending.padding(16).card().padding(.trailing, 16).padding(.leading, 6).padding(.bottom, 16) }
        }
    }

    private func sizes(_ setting: Setting, _ picks: [Double]) -> some View {
        let largest = files.map(\.bytes).max() ?? 0
        return SizeTarget(title: setting.title, bytes: Binding { target.map(TargetSize.bytes) } set: { sized = true; values[setting.id] = $0.map { .number(Double($0) / 1_000_000) } ?? Self.unclear }, original: files.count > 1 ? largest : nil, several: files.count > 1, picks: TargetSize.picks(picks, for: largest).map(TargetSize.bytes))
    }
    /// Stands for something typed that isn't a size, which no tool accepts, so nothing can start on it.
    private static let unclear = SettingValue.number(-1)

    /// What you'll get, then what you got, in the same place and the same shape.
    private var ending: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let run, run.isDone, run.outputs.isEmpty, let why = run.failed.first?.detail { Label { Text(why).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle") }.foregroundStyle(Theme.alert) }
            else if done, let run { Got(run: run) }
            else if going.isEmpty, let target {
                Label { Text(files.count == 1 ? "Already under \(TargetSize.words(target)). Type a smaller size to go further." : "These are all under \(TargetSize.words(target)) already.").fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "checkmark.circle") }.foregroundStyle(.secondary)
            }
            else if going.isEmpty { Label { Text("These are all \(FileFacts.format(files[0])) already.") } icon: { Image(systemName: "checkmark.circle") }.foregroundStyle(.secondary) }
            else { Forecast(files: going, entries: ahead.entries, live: Rehearsals.suits(tool, files) && (tool.sizeSetting == nil || target != nil), planned: Rehearsals.plans(tool) ? target.map(TargetSize.bytes) : nil, running: run.flatMap { $0.isActive ? ($0.progress, $0.jobs.filter { !$0.isActive }.count, $0.jobs.count) : nil }) }
            if let least, run?.isActive != true { Button("Use \(TargetSize.words(least))") { sized = true; values["target"] = .number(least) }.controlSize(.large) }
            if run == nil, tool.sizeSetting == nil, files.count == 1, already.contains(files[0]) { Text("Already \(FileFacts.format(files[0])), so there’s little to gain.").font(.system(size: 12)).foregroundStyle(.secondary) }
            if let joined, !done { Text("The video will be \(joined).").font(.system(size: 12)).foregroundStyle(.secondary) }
            if let missing { Text(missing).font(.system(size: 12)).foregroundStyle(.secondary) }
            place
            if done, let run {
                Button { NSWorkspace.shared.activateFileViewerSelecting(run.outputs) } label: { Text("Show in Finder").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction)
                HStack(spacing: 8) {
                    Button { copy(run.outputs) } label: { Text("Copy").frame(maxWidth: .infinity) }
                    Button { undo(run) } label: { Text("Undo").frame(maxWidth: .infinity) }.help("Moves what was made to the Trash")
                }.controlSize(.large)
            } else if let run, run.isActive {
                Button { run.jobs.forEach(queue.cancel) } label: { Text("Stop").frame(maxWidth: .infinity) }.controlSize(.extraLarge).keyboardShortcut(.cancelAction)
            } else {
                Button { start() } label: { Text(files.count > 1 && !tool.joins && !going.isEmpty ? "\(tool.verb) \(going.count.of("file").titled)" : tool.verb).frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction).disabled(!canStart || going.isEmpty || (run == nil && least != nil)).accessibilityLabel(tool.verb)
            }
        }.transaction(value: done) { $0.animation = nil }.transaction(value: run?.isActive) { $0.animation = nil }
    }
    /// The size to offer when the one asked for is too small for this file.
    private var least: Double? { files.count != 1 || tool.sizeSetting == nil ? nil : run != nil ? run?.failed.first?.least : ahead.entries[files[0]]?.least }
    private var done: Bool { run?.isDone == true && run?.outputs.isEmpty == false }
    private var place: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder").foregroundStyle(.secondary)
            if case .folder(let folder) = model.windowDestination {
                Text(folder.lastPathComponent).lineLimit(1).truncationMode(.middle).help(folder.path)
                Spacer(minLength: 4)
                if run == nil { Button("Change…") { model.chooseDestination() }.buttonStyle(.link) }
            }
        }.font(.system(size: 12)).accessibilityElement(children: .contain).accessibilityLabel("Save to")
    }
    private var missing: String? {
        guard !files.isEmpty, !tool.takes(files.map(FileKind.init(url:))) else { return nil }
        return tool.isPair ? "Add one video and one \(tool.id == "replace-audio" ? "sound" : "subtitle") file." : "Add at least \(tool.minimumFiles) files."
    }

    private var canStart: Bool { tool.settings.allSatisfy { $0.allows(values[$0.id] ?? $0.initial) } && tool.takes(files.map(FileKind.init(url:))) && !(tool.needsWords && tool.settings.contains { if case .words = $0.control { (values[$0.id]?.text ?? "").isEmpty } else { false } }) }
    private func start() {
        let jobs = model.start(tool, going, values, to: model.windowDestination)
        if !jobs.isEmpty { seam = 0; watch.run = Run(jobs) }
    }
    private func undo(_ run: Run) {
        for job in run.made { do { try queue.undo(job) } catch { model.notice = error.localizedDescription } }
        if run.undone { watch.run = nil; seam = 0.5; rehearse() }
    }
    private func copy(_ urls: [URL]) { Board.current.clearContents(); Board.current.writeObjects(urls as [NSURL]); model.notice = "\(urls.count.of("file")) on the clipboard, ready to paste." }
    private func binding(_ setting: Setting) -> Binding<SettingValue> { Binding { values[setting.id] ?? setting.initial } set: { values[setting.id] = $0 } }
}

/// Lets a finished file be dragged straight out of the picture of it.
struct Carry: ViewModifier {
    let url: URL?
    func body(content: Content) -> some View { if let url { content.onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() } } else { content } }
}

/// One line about how a size changed: "89% smaller", or what's true if it isn't.
enum Change {
    static func words(_ before: Int64, _ after: Int64) -> String {
        guard before > 0, after > 0 else { return "" }
        let part = Double(after) / Double(before)
        return part < 0.995 ? "\(max(1, Int(((1 - part) * 100).rounded())))% smaller than \(before.bytes)" : part > 2 ? "\(part.formatted(.number.precision(.fractionLength(0...1)))) times bigger than \(before.bytes)" : part > 1.005 ? "\(max(1, Int(((part - 1) * 100).rounded())))% bigger than \(before.bytes)" : "The same size as before"
    }
}

/// The number, before you press.
private struct Forecast: View {
    let files: [URL], entries: [URL: Rehearsals.Entry], live: Bool
    /// The size each file must stay under, when the number comes from its length and nothing has been made yet.
    var planned: Int64?
    /// How far along it is and how many are done, once it has started.
    let running: (progress: Double, done: Int, all: Int)?
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        let known = files.compactMap { url in entries[url]?.outcome.map { (url.bytes, $0.size) } }, was = files.reduce(Int64(0)) { $0 + $1.bytes }
        let knownWas = known.reduce(Int64(0)) { $0 + $1.0 }, knownNow = known.reduce(Int64(0)) { $0 + $1.1 }
        let whole = known.count == files.count, now = whole ? knownNow : knownWas > 0 ? Int64(Double(knownNow) / Double(knownWas) * Double(was)) : 0
        let fresh = files.prefix(Rehearsals.limit).allSatisfy { entries[$0]?.fresh == true }
        if let running, !live || planned != nil || now == 0 {
            VStack(alignment: .leading, spacing: 6) {
                Head(text: running.all > 1 ? "\(running.done) of \(running.all) done" : "Working")
                Text("\(Int(running.progress * 100))%").font(Theme.Text.outcome).monospacedDigit().contentTransition(.numericText(value: running.progress))
                ProgressView(value: running.progress).progressViewStyle(Bar(color: .accentColor))
            }.animation(still ? nil : .easeOut(duration: 0.2), value: running.progress)
        } else if let why = files.count == 1 ? entries[files[0]]?.problem : nil {
            Label { Text(why).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "info.circle") }.foregroundStyle(.secondary)
        } else if live, now > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Head(text: running.map { $0.all > 1 ? "\($0.done) of \($0.all) done" : "Working" } ?? "You’ll get")
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if !whole || planned != nil { Text(whole && known.allSatisfy { $0.1 + 1 >= planned ?? 0 } ? "just under" : "about").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary) }
                    Amount(bytes: now)
                }
                Text(Change.words(was, now)).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
                if let running { ProgressView(value: running.progress).progressViewStyle(Bar(color: .accentColor)).frame(height: 8) } else if now < was { Shrink(part: Double(now) / Double(max(was, 1))) }
                if running == nil, files.count == 1, let note = entries[files[0]]?.outcome?.note { Text(note).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }.opacity(fresh ? 1 : 0.4).animation(still ? nil : .easeOut(duration: 0.15), value: fresh).accessibilityElement(children: .combine).accessibilityLabel("You’ll get \(now.bytes). \(Change.words(was, now))")
        } else if live { VStack(alignment: .leading, spacing: 6) { Head(text: "Working it out"); Amount(bytes: was).opacity(0.25); Text(" "); Shrink(part: 1).opacity(0.3) } }
        else {
            VStack(alignment: .leading, spacing: 4) {
                Head(text: "Now")
                Amount(bytes: was)
                Text(files.count == 1 ? "\(FileFacts.format(files[0])) file" : "in \(files.count) files").foregroundStyle(.secondary)
            }
        }
    }
}

struct Head: View { let text: String; var body: some View { Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).monospacedDigit() } }

/// The number, after.
private struct Got: View {
    @ObservedObject var run: Run
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(run.outputs.count == 1 ? "Saved" : "\(run.outputs.count) files saved", systemImage: "checkmark.circle.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(nsColor: .systemGreen))
            Amount(bytes: run.after)
            Text(Change.words(run.before, run.after)).foregroundStyle(.secondary).monospacedDigit()
            if run.after < run.before { Shrink(part: Double(run.after) / Double(max(run.before, 1))) }
            if run.jobs.count == 1, let note = run.made.first?.notes.first { Text(note).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if !run.failed.isEmpty { Text("\(run.failed.count.of("file")) couldn’t be done. The rest are safe.").foregroundStyle(Theme.alert).font(.system(size: 12)) }
        }.accessibilityElement(children: .combine)
    }
}

/// A size as a headline: the number large, the unit beside it.
struct Amount: View {
    let bytes: Int64
    var font = Theme.Text.outcome
    /// A tenth more than Finder gives, so the number answers the slider.
    private var said: String { if bytes >= 10_000_000_000 { return "\((Double(bytes) / 1e9).formatted(.number.precision(.fractionLength(bytes >= 100_000_000_000 ? 0 : 1)))) GB" }; let words = bytes.bytes; return !words.contains(".") && words.hasSuffix("MB") && bytes < 9_950_000 ? words.replacingOccurrences(of: "MB", with: "").trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "\u{00A0}"))) + ".0 MB" : words }
    var body: some View {
        let parts = said.split(whereSeparator: { $0 == " " || $0 == "\u{00A0}" }).map(String.init)
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(parts.first ?? "").font(font).monospacedDigit().contentTransition(.numericText(value: Double(bytes)))
            Text(parts.dropFirst().joined(separator: " ")).font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
        }.lineLimit(1).minimumScaleFactor(0.6)
    }
}

/// What's left of the original, drawn to scale.
struct Shrink: View {
    let part: Double
    var height = 8.0
    var body: some View {
        GeometryReader { g in
            Capsule().fill(.quaternary)
            Capsule().fill(part > 1 ? AnyShapeStyle(Color(nsColor: .systemGray)) : AnyShapeStyle(Color(nsColor: .systemGreen))).frame(width: max(height, g.size.width * min(1, part)))
        }.frame(height: height).accessibilityHidden(true)
    }
}

/// Formats as choices you can compare, each with the size this very file would be.
private struct FormatPicker: View {
    let title: String, options: [Setting.Option], sizes: [String: Int64], trying: Set<String>
    @Binding var value: SettingValue
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).fontWeight(.medium)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(options, id: \.id) { option in
                    let on = value.text == option.id
                    Button { value = .text(option.id) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(option.title).font(.system(size: 13, weight: .semibold))
                            if !sizes.isEmpty || !trying.isEmpty { Text(sizes[option.id]?.bytes ?? (trying.contains(option.id) ? "…" : "–")).font(.system(size: 11)).monospacedDigit().foregroundStyle(on ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary)) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).frame(height: sizes.isEmpty && trying.isEmpty ? 32 : 42)
                        .foregroundStyle(on ? .white : .primary).background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Theme.well), in: .rect(cornerRadius: 9, style: .continuous)).contentShape(.rect)
                    }.buttonStyle(.plain).accessibilityLabel(option.title).accessibilityValue(sizes[option.id]?.bytes ?? "").accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
}

/// One file of a batch, from start to finish on the same line.
struct BatchRow: View {
    let url: URL, entry: Rehearsals.Entry?
    let job: Job?
    /// Set when the file is left out for being in this format already. Calling it puts the file back in.
    var already: (() -> Void)?
    /// Set when the file is left out for being smaller than this already.
    var under: Double?
    let remove: () -> Void
    var body: some View { if let job { Running(url: url, job: job) } else { row { waiting } } }

    @ViewBuilder private var waiting: some View {
        if let already { Text("Already \(FileFacts.format(url)), left out").font(.system(size: 12)).foregroundStyle(.secondary); Button("Include", action: already).controlSize(.small) }
        else if let under { Text("Already under \(TargetSize.words(under)), left out").font(.system(size: 12)).foregroundStyle(.secondary) }
        else if let problem = entry?.problem { Text(problem).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.trailing).frame(maxWidth: 230, alignment: .trailing) }
        else if let now = entry?.outcome?.size { Sizes(was: url.bytes, now: now).opacity(entry?.fresh == true ? 1 : 0.4) }
        Button(action: remove) { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain).help("Remove from the list").accessibilityLabel("Remove \(url.lastPathComponent) from the list")
    }
    private func row(@ViewBuilder _ end: () -> some View) -> some View { Line(url: url, name: url.lastPathComponent, note: FileFacts.line(url), part: nil, end: end) }

    private struct Line<End: View>: View {
        let url: URL, name: String, note: String, part: Double?
        @ViewBuilder var end: End
        var body: some View {
            HStack(spacing: 14) {
                Thumbnail(url: url, size: 46).frame(width: 58, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Text(note).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                end
            }
            .padding(.horizontal, 12).frame(height: 62)
            // The row is its own progress bar.
            .background(alignment: .leading) { GeometryReader { g in Rectangle().fill(Color.accentColor.opacity(0.16)).frame(width: g.size.width * (part ?? 0)) } }
            .clipShape(.rect(cornerRadius: 12, style: .continuous)).card(12)
        }
    }
    struct Sizes: View {
        let was: Int64, now: Int64
        var body: some View {
            HStack(spacing: 12) {
                if now < was { Shrink(part: Double(now) / Double(max(was, 1)), height: 6).frame(width: 64) }
                VStack(alignment: .trailing, spacing: 1) {
                    Text(now.bytes).font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText(value: Double(now)))
                    Text(short).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                }.frame(width: 84, alignment: .trailing)
            }.accessibilityElement(children: .ignore).accessibilityLabel("\(now.bytes), \(Change.words(was, now))")
        }
        private var short: String { let p = Double(now) / Double(max(was, 1)); return p < 0.995 ? "\(Int(((1 - p) * 100).rounded()))% smaller" : p > 1.005 ? "\(p.formatted(.number.precision(.fractionLength(0...1))))× the size" : "the same" }
    }
    private struct Running: View {
        let url: URL
        @ObservedObject var job: Job
        @EnvironmentObject var model: AppModel
        @State private var over = false
        @Environment(\.accessibilityReduceMotion) private var still
        var body: some View {
            let made = job.canUndo ? job.outputs.first?.url : nil
            Line(url: made ?? url, name: made?.lastPathComponent ?? url.lastPathComponent, note: note, part: job.state == .running ? max(0.04, job.progress) : nil) {
                if job.canUndo {
                    if over {
                        Button { NSWorkspace.shared.activateFileViewerSelecting(job.outputs.map(\.url)) } label: { Image(systemName: "folder") }.buttonStyle(.borderless).help("Show in Finder").accessibilityLabel("Show in Finder")
                        Button { do { try model.queue.undo(job) } catch { model.notice = error.localizedDescription } } label: { Image(systemName: "arrow.uturn.backward") }.buttonStyle(.borderless).help("Undo. Moves the new file to the Trash").accessibilityLabel("Undo. Moves the new file to the Trash")
                    }
                    Sizes(was: url.bytes, now: job.outputs.reduce(0) { $0 + $1.url.bytes })
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: .systemGreen)).accessibilityLabel("Done")
                } else if job.state == .running { ProgressView().controlSize(.small) }
            }
            .animation(still ? nil : Theme.quick, value: job.progress).animation(still ? nil : Theme.quick, value: job.state).onHover { over = $0 }
            .modifier(Carry(url: made))
        }
        private var note: String { switch job.state { case .waiting: "Waiting"; case .running: "Working"; case .done: job.notes.first ?? FileFacts.line(job.outputs.first?.url ?? url); default: job.detail } }
    }
}

/// Before there's a file: what the tool does, a button, and the newest files it could start on.
struct FileStart: View {
    let tool: Tool, targeted: Bool
    var one = false
    let add: ([URL]) -> Void
    @ObservedObject private var recents = Recents.shared
    @State private var fits: [Recents.Item] = []
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        GeometryReader { room in page.padding(.top, ToolPlate.top(room.size.height)).frame(maxWidth: .infinity) }
           .overlay { if targeted { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2).padding(8) } }
            .task { if recents.access == .allowed { fits = await Recents.fitting(tool) } }
    }
    private var page: some View {
        VStack(spacing: 0) {
            ToolPlate(tool: tool, on: targeted || over, title: targeted ? "Let go to add" : nil).scaleEffect(targeted && !still ? 1.03 : 1).onHover { over = $0 }
            Text("Drop \(wanted) anywhere here. \(one ? "The original stays as it is." : "Your originals stay as they are.")").font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 20)
            Button(one ? "Choose a File…" : "Choose Files…") { add(chooseFiles(for: tool)) }.main().controlSize(.extraLarge).keyboardShortcut("o").padding(.top, 12)
            if !fits.isEmpty {
                VStack(spacing: 10) {
                    Text("Or start with one of these").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    HStack(spacing: 12) { ForEach(fits) { item in Starter(item: item) { add([item.url]) } } }
                }.padding(.top, 30).transition(.opacity)
            }
        }.padding(.horizontal, 24).animation(still ? nil : .easeOut(duration: 0.2), value: fits)
    }
    private var wanted: String {
        let names = FileKind.allCases.filter(tool.accepts.contains).map { $0.counted(one ? 1 : 2).dropFirst(2) }
        return names.count > 2 ? (one ? "a file" : "files") : names.map { one ? ("aeiou".contains($0.first ?? "x") ? "an \($0)" : "a \($0)") : String($0) }.joined(separator: " or ")
    }
}

/// A recent file to start on, as itself.
private struct Starter: View {
    let item: Recents.Item, act: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: act) {
            VStack(spacing: 0) {
                Thumbnail(url: item.url, size: 74).frame(width: 112, height: 78).padding(.top, 10)
                VStack(spacing: 1) {
                    Text(item.url.lastPathComponent).font(.system(size: 11.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Text(item.date, format: .relative(presentation: .named)).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                }.padding(.horizontal, 8).padding(.vertical, 9)
            }.frame(width: 124).card(12, over: over).contentShape(.rect)
        }.buttonStyle(.plain).onHover { over = $0 }.help(item.url.lastPathComponent).accessibilityLabel("Start with \(item.url.lastPathComponent)")
    }
}

/// One setting as the control macOS would use for it.
struct SettingControl: View {
    let setting: Setting
    @Binding var value: SettingValue

    var body: some View {
        switch setting.control {
        case .choice(let options):
            let chosen = Binding { value.text ?? options[0].id } set: { value = .text($0) }
            if options.count <= 3, options.reduce(0, { $0 + $1.title.count }) <= 22 {
                VStack(alignment: .leading, spacing: 8) {
                    Text(setting.title)
                    Picker(setting.title, selection: chosen) { ForEach(options, id: \.id) { Text($0.title).tag($0.id) } }.pickerStyle(.segmented).labelsHidden()
                }
            } else { Pick(setting.title, selection: chosen) { ForEach(options, id: \.id) { Text($0.title).tag($0.id) } } }
        case .range(let range, let step, let unit):
            let now = value.number ?? range.lowerBound
            ValueSlider(title: setting.title, value: Binding { now } set: { value = .number(min(range.upperBound, max(range.lowerBound, ($0 / step).rounded() * step))) }, range: range) { unit == "%" ? "\(Int(($0 * 100).rounded()))%" : "\($0.formatted()) \(unit)" }
        case .toggle: Toggle(setting.title, isOn: Binding { value.flag ?? false } set: { value = .flag($0) })
        // A target needs to know the files, so the tool's own page draws it.
        case .size, .edits: EmptyView()
        case .words(let hint, let secret):
            let words = Binding { value.text ?? "" } set: { value = .text($0) }
            VStack(alignment: .leading, spacing: 8) {
                Text(setting.title)
                Group { if secret { SecureField(hint, text: words) } else { TextField(hint, text: words) } }.labelsHidden().textFieldStyle(.roundedBorder).accessibilityLabel(setting.title)
            }
        }
    }
}

struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let say: (Double) -> String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(title); Spacer(); Text(say(value)).monospacedDigit().foregroundStyle(.secondary) }
            Slider(value: $value, in: range).controlSize(.small).labelsHidden().accessibilityLabel(title)
        }
    }
}
