import Core
import Registry
import SwiftUI

/// Upscale Image: the picture in front of you, how large to make it, and which model does the work.
struct UpscaleView: View {
    let tool: Tool
    @EnvironmentObject var model: AppModel
    @ObservedObject var queue: JobQueue
    @ObservedObject var store = ModelStore.shared
    @State var files: [URL] = []
    @State var size = UpscaleSize.fourK
    @State var chosen = UpscaleModel.curated[0]
    @State private var sizes: [URL: CGSize] = [:]
    @State private var before: Picture?
    @State private var after: Picture?
    @State private var seam = 0.5
    @State private var spot = CGPoint(x: 0.5, y: 0.5)
    @StateObject private var trial = TrialRun()
    @StateObject private var watch = Watch()
    @State private var targeted = false
    @State private var picked: URL?
    @State private var adding = false
    @Environment(\.accessibilityReduceMotion) private var still
    private var run: Run? { watch.run }
    private var active: Bool { run?.isActive == true }
    private var done: Bool { run?.isDone == true && run?.outputs.isEmpty == false }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                Notice().padding([.horizontal, .top], 16)
                Group { if files.isEmpty { FileStart(tool: tool, targeted: targeted, add: add) } else if files.count == 1 { single(files[0]) } else { batch } }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !files.isEmpty { side.frame(width: 312) }
        }
        .background { Wash(glow: files.count == 1 ? before?.glow : nil, hue: Theme.color(tool.category)).animation(still ? nil : .easeInOut(duration: 0.6), value: before) }.toolbarBackground(.hidden, for: .windowToolbar)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { load($0, then: add) }
        .animation(still ? nil : Theme.quick, value: files).animation(still ? nil : Theme.quick, value: targeted)
        .onAppear {
            if let preset = model.presets["size"]?.text.flatMap(UpscaleSize.init) { size = preset }
            model.presets = [:]
            if files.isEmpty { add(model.attached); model.attached = [] }
            model.startsAtOnce = false
        }
        .onChange(of: files) { watch.run = nil; trial.clear(); after = nil; seam = 0.5; measure() }
        .onChange(of: size) { reset() }.onChange(of: chosen) { reset() }.onChange(of: spot) { trial.clear() }
        .task(id: files.count == 1 ? files.first : nil) { before = nil; if files.count == 1 { before = await Picture.load(files[0], side: 4096) } }
        .task(id: done ? run?.outputs.first : nil) { if done, files.count == 1, let made = run?.outputs.first { after = await Picture.load(made, side: 7680) } }
        .onChange(of: store.added) { if !store.all.contains(chosen) { chosen = UpscaleModel.curated[0] } }
        .onDisappear { trial.clear() }
    }
    private func reset() { guard !active else { return }; watch.run = nil; after = nil; trial.clear() }
    private func add(_ urls: [URL]) {
        let known = run?.isDone == true ? [] : files, fit = urls.filter { FileKind(url: $0) == .image && !known.contains($0) }
        if fit.count < urls.filter({ !known.contains($0) }).count { model.notice = "Upscale Image works on pictures, so the other files were left out." }
        if !fit.isEmpty { files = known + fit }
    }
    private func measure() { for file in files where sizes[file] == nil { if let d = Upscaler.dimensions(file) { sizes[file] = .init(width: d.width, height: d.height) } } }

    // MARK: What it comes to

    private func result(_ file: URL, _ size: UpscaleSize) -> CGSize? {
        sizes[file].flatMap { size.result(width: Int($0.width), height: Int($0.height)) }.map { .init(width: $0.width, height: $0.height) }
    }
    /// Files the chosen size would make larger.
    private var going: [URL] { files.filter { result($0, size) != nil } }
    private func seconds(_ model: UpscaleModel) -> Double {
        let results = going.compactMap { result($0, size) }
        return results.reduce(0) { $0 + model.seconds(width: Int($1.width), height: Int($1.height), pace: Pace.of(model)) }
    }
    private var ready: Bool { store.state(chosen) == .ready && chosen.fits(.this) }
    private var room: Bool { going.allSatisfy { file in result(file, size).map { chosen.hasRoom(width: Int($0.width), height: Int($0.height)) } ?? true } }

    // MARK: The picture

    private func single(_ url: URL) -> some View {
        VStack(spacing: 14) {
            Group {
                if let tried = trial.result, !active, !done {
                    Compare(before: tried.before, after: tried.after, seam: $seam, leading: "Now", trailing: "\(chosen.name), \(size.title)")
                } else if let before {
                    Compare(before: before, after: done ? after : nil, seam: $seam, leading: done ? said(before.pixels) : nil, trailing: after.map { said($0.pixels) }, held: active)
                        .overlay { if !done, !active { PartPicker(picture: before.pixels, size: size, spot: $spot, busy: trial.progress) } }
                        .modifier(Carry(url: nil))
                } else { Color.clear }
            }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text((done ? run?.outputs.first : nil)?.lastPathComponent ?? url.lastPathComponent).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(trial.result != nil && !done && !active ? "A small part, at its final size" : [(done ? result(url, size) : sizes[url]).map(said), FileFacts.line((done ? run?.outputs.first : nil) ?? url)].compactMap { $0 }.joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                if done { Button("Start Another") { files = [] } }
                else if active { EmptyView() }
                else if trial.result != nil { Button("Whole Picture") { trial.clear() } }
                else if trial.progress != nil { Button("Stop Preview") { trial.clear() } }
                else {
                    if result(url, size) != nil { Button("Preview a Part") { seam = 0.5; trial.start(url, size, chosen, spot) }.disabled(!ready).help("Drag the frame to the part you care about, then try it") }
                    Button("Add More…") { add(chooseFiles(for: tool)) }
                    Button("Remove") { files = [] }.accessibilityLabel("Remove \(url.lastPathComponent) from the list")
                }
            }
            if let problem = trial.problem { Label(problem, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(Theme.alert) }
        }.padding(24).overlay { if targeted { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2).padding(8) } }
    }

    private var batch: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(files.count.of("picture")).font(Theme.Text.heading)
                Spacer()
                if !active { Button("Add…") { add(chooseFiles(for: tool)) }; Button(run == nil ? "Remove All" : "Start Another") { files = [] } }
            }.padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 8)
            List(selection: $picked) {
                ForEach(files, id: \.self) { url in
                    BatchRow(url: url, entry: result(url, size) == nil && sizes[url] != nil ? .init(problem: size == .fourK ? "Already 4K or larger, left out" : "Already as large as this goes, left out") : nil, job: run?.job(for: url), remove: { files.removeAll { $0 == url } }).tag(url)
                        .listRowSeparator(.hidden).listRowBackground(Color.clear).listRowInsets(.init(top: 4, leading: 12, bottom: 4, trailing: 12))
                }
            }.listStyle(.plain).scrollContentBackground(.hidden).padding(.horizontal, 12).onDeleteCommand { if run == nil { files.removeAll { $0 == picked } } }
        }
    }

    // MARK: Choices

    /// Which kind of thing the card is showing, without how far along it is.
    private func stage(of model: UpscaleModel) -> Int { switch store.state(model) { case .absent: 0; case .downloading: 1; case .paused: 2; case .checking: 3; case .ready: 4; case .failed: 5 } }

    private var side: some View {
        VStack(spacing: 14) {
          ScrollViewReader { list in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Make it").fontWeight(.medium)
                        Picker("Make it", selection: $size) { ForEach(UpscaleSize.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden()
                        outcome
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading).card()
                    ForEach(store.all) { item in
                        ModelCard(item: item, store: store, on: chosen.id == item.id, best: UpscaleModel.recommended(for: .this, pace: Pace.of).id == item.id, seconds: going.isEmpty ? nil : seconds(item)) { chosen = item }.id(item.id)
                    }
                    Button("Add a model…") { adding = true }.buttonStyle(.link).font(.system(size: 12)).padding(.leading, 14).padding(.bottom, 4)
                        .popover(isPresented: $adding, arrowEdge: .leading) { AddModel(store: store) { chosen = $0; adding = false } }
                }.disabled(active).padding(.top, 16).padding(.trailing, 16).padding(.leading, 6)
            }.scrollBounceBehavior(.basedOnSize)
            // The panel below grows as a card is chosen, and would otherwise cover that card's progress and Cancel.
            .task(id: "\(chosen.id) \(stage(of: chosen))") {
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, chosen.id != UpscaleModel.curated[0].id else { return }
                withAnimation(.easeOut(duration: 0.2)) { list.scrollTo(chosen.id) }
            }
          }
            ending.padding(16).card().padding(.trailing, 16).padding(.leading, 6).padding(.bottom, 16)
        }
    }

    /// The final size, or why there isn't one.
    @ViewBuilder private var outcome: some View {
        if files.count == 1, let now = sizes[files[0]] {
            if let new = result(files[0], size) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(said(new)).font(.system(size: 19, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                    Text("from \(said(now))").font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                }.accessibilityElement(children: .combine)
            } else {
                Label { Text(size == .fourK ? "Already 4K or larger, at \(said(now))." : "Already as large as this goes, at \(said(now)).").fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "checkmark.circle") }.foregroundStyle(.secondary)
            }
        } else if going.count < files.count { Text("\((files.count - going.count).of("picture")) already that large, so left out.").font(.system(size: 12)).foregroundStyle(.secondary) }
        else if size == .fourK { Text("The longest side becomes 3,840 pixels.").font(.system(size: 12)).foregroundStyle(.secondary) }
    }

    private var ending: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let run, run.isActive {
                Text(run.jobs.count > 1 ? "\(run.jobs.filter { !$0.isActive }.count) of \(run.jobs.count) done" : "\(Int(run.progress * 100))%").font(Theme.Text.outcome).monospacedDigit().contentTransition(.numericText(value: run.progress))
                ProgressView(value: run.progress).progressViewStyle(Bar(color: .accentColor))
                Button { run.jobs.forEach(queue.cancel) } label: { Text("Stop").frame(maxWidth: .infinity) }.controlSize(.extraLarge).keyboardShortcut(.cancelAction)
            } else if done, let run {
                Label(run.outputs.count == 1 ? "Saved" : "\(run.outputs.count) pictures saved", systemImage: "checkmark.circle.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(nsColor: .systemGreen))
                if let why = run.failed.first?.detail { Text(why).font(.system(size: 12)).foregroundStyle(Theme.alert) }
                Button { NSWorkspace.shared.activateFileViewerSelecting(run.outputs) } label: { Text("Show in Finder").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction)
                Button { undo(run) } label: { Text("Undo").frame(maxWidth: .infinity) }.controlSize(.large).help("Moves what was made to the Trash")
            } else {
                if let why = run?.failed.first?.detail { Label { Text(why).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle") }.foregroundStyle(Theme.alert) }
                if !room { Text(chosen.tooLarge()).font(.system(size: 12)).foregroundStyle(Theme.alert).fixedSize(horizontal: false, vertical: true) }
                else if ready, !going.isEmpty { HStack { Text("Takes").foregroundStyle(.secondary); Spacer(); Text(Self.about(seconds(chosen))).fontWeight(.medium).monospacedDigit() }.font(.system(size: 13)) }
                else if !ready { Text("Download \(chosen.name) first.").font(.system(size: 12)).foregroundStyle(.secondary) }
                if chosen.mayChangeText { Text("Can change small letters. For text or screenshots, use Fast.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                Button { start() } label: { Text(files.count > 1 && !going.isEmpty ? "Upscale \(going.count.of("picture").capitalized)" : "Upscale").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction).disabled(!ready || !room || going.isEmpty)
            }
        }.transaction(value: done) { $0.animation = nil }
    }

    private func start() {
        trial.clear(); after = nil; seam = 0.5
        let jobs = model.start(tool, going, ["size": .text(size.rawValue), "model": .text(chosen.id)], to: model.windowDestination)
        if !jobs.isEmpty { watch.run = Run(jobs) }
    }
    private func undo(_ run: Run) {
        for job in run.made { do { try queue.undo(job) } catch { model.notice = error.localizedDescription } }
        if run.undone { watch.run = nil; after = nil }
    }
    private func said(_ size: CGSize) -> String { "\(Int(size.width)) × \(Int(size.height))" }

    static func about(_ seconds: Double) -> String {
        switch seconds {
        case ..<1.5: "about a second"
        case ..<10: "about \(Int(seconds.rounded())) seconds"
        case ..<95: "about \(Int((seconds / 5).rounded()) * 5) seconds"
        case ..<3000: "about \(Int((seconds / 60).rounded())) minutes"
        default: "over \(Int(seconds / 3600) + (seconds < 3600 ? 1 : 0)) hour\(seconds < 7200 ? "" : "s")"
        }
    }
}

/// One model: what it's best for, what it costs, and its download.
private struct ModelCard: View {
    let item: UpscaleModel
    @ObservedObject var store: ModelStore
    let on: Bool, best: Bool
    /// For the pictures in hand, if there are any to make larger.
    let seconds: Double?
    let choose: () -> Void
    @State private var asking = false
    @State private var over = false
    private var state: ModelStore.State { store.state(item) }
    private var fits: Bool { item.fits(.this) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: choose) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 15)).foregroundStyle(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                        Text(item.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        if item.isBuiltIn { Text("Included").font(.system(size: 11)).foregroundStyle(.secondary) }
                    }
                    Text(item.best).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if best { Text("Recommended for your Mac").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.accentColor).padding(.horizontal, 8).padding(.vertical, 3).background(Color.accentColor.opacity(0.13), in: .capsule) }
                    Text(facts).font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }.buttonStyle(.plain).disabled(!fits).accessibilityAddTraits(on ? .isSelected : [])
            if !fits { Text("Needs \(item.memory) GB of memory. This Mac has \(Mac.this.memory) GB.").font(.system(size: 11.5)).foregroundStyle(Theme.alert) }
            else if !item.isBuiltIn { download }
        }
        .padding(14).opacity(fits ? 1 : 0.6).card(over: over && fits).onHover { over = $0 }
        .overlay { RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2) }
        .confirmationDialog("Remove \(item.name)?", isPresented: $asking) {
            Button("Move to Trash", role: .destructive) { remove() }
        } message: { Text("Its \(size) goes to the Trash. You can download it again later.") }
    }

    private func remove() { Task { do { try await store.delete(item) } catch { AppModel.shared.notice = error.localizedDescription } } }
    private var size: String { ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file) }
    private var facts: String { ["\(size)", "\(item.memory) GB memory", seconds.map(UpscaleView.about)].compactMap { $0 }.joined(separator: "  ·  ") }
    /// Said before the download, not after.
    private var slow: String? {
        let time = item.seconds(width: 3840, height: 2160, pace: UpscaleModel.steady(Pace.of(item)))
        return time > 60 ? "Slow on this Mac: \(UpscaleView.about(time)) for a 4K picture." : nil
    }

    @ViewBuilder private var download: some View {
        switch state {
        case .absent, .failed:
            if case .failed(let why) = state { Text(why).font(.system(size: 11.5)).foregroundStyle(Theme.alert).fixedSize(horizontal: false, vertical: true) }
            if let slow { Text(slow).font(.system(size: 11.5)).foregroundStyle(Theme.alert).fixedSize(horizontal: false, vertical: true) }
            HStack { Button("Download \(size)") { choose(); store.download(item) }.controlSize(.small); Spacer(); if item.isAdded { Button("Remove") { remove() }.buttonStyle(.link).font(.system(size: 11.5)) } }
        case .downloading(let part):
            ProgressView(value: part).progressViewStyle(Bar(color: .accentColor)).accessibilityLabel("Downloading \(item.name)")
            HStack { Text("\(ByteCountFormatter.string(fromByteCount: Int64(part * Double(item.bytes)), countStyle: .file)) of \(size)").font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit(); Spacer(); Button("Cancel") { store.cancel(item) }.controlSize(.small) }
        case .paused(let part):
            ProgressView(value: part).progressViewStyle(Bar(color: Color(nsColor: .systemGray)))
            HStack(spacing: 8) { Text("Stopped at \(Int(part * 100))%").font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit(); Spacer(); Button("Delete") { remove() }.controlSize(.small); Button("Resume") { store.download(item) }.controlSize(.small) }
        case .checking: HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Checking the file").font(.system(size: 11.5)).foregroundStyle(.secondary) }
        case .ready: HStack { Label("On this Mac", systemImage: "checkmark").font(.system(size: 11.5)).foregroundStyle(.secondary); Spacer(); Button("Remove…") { asking = true }.buttonStyle(.link).font(.system(size: 11.5)) }
        }
    }
}

/// Pasting a link, seeing what it is, and only then putting it on the list.
struct AddModel: View {
    @ObservedObject var store: ModelStore
    @State var address = ""
    @State var found: UpscaleModel?
    @State private var problem: String?
    @State private var looking = false
    @FocusState private var typing: Bool
    let done: (UpscaleModel) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add a model").font(.system(size: 15, weight: .semibold))
                Text("Works with 4x RealPLKSR models, and with SeedVR2 3B and Kandinsky ImageSR 2.0 Flash as saved by mflux. Only safetensors files.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                TextField("Hugging Face link", text: $address, prompt: Text(verbatim: "https://huggingface.co/…")).textFieldStyle(.roundedBorder).labelsHidden().focused($typing).onSubmit(look)
                Button("Check") { look() }.disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || looking)
            }
            if looking { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Reading what it is").foregroundStyle(.secondary) }.font(.system(size: 12)) }
            if let problem { Label { Text(problem).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle") }.font(.system(size: 12)).foregroundStyle(Theme.alert) }
            if let found {
                VStack(alignment: .leading, spacing: 8) {
                    Text(found.name).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        line("Kind", found.engine)
                        line("Download", ByteCountFormatter.string(fromByteCount: found.bytes, countStyle: .file))
                        line("Memory", "\(found.memory) GB" + (found.fits(.this) ? "" : ", and this Mac has \(Mac.this.memory)"))
                        line("4K picture", UpscaleView.about(found.seconds(width: 3840, height: 2160)))
                        line("License", found.licence)
                    }.font(.system(size: 12))
                    Text("Made by \(found.credit). We haven’t tried this one, so results may vary.").font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack { Spacer(); Button("Add and Download") { do { try store.add(found); store.download(found); done(found) } catch { problem = error.localizedDescription } }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!found.fits(.this)) }
            }
        }.padding(18).frame(width: 340).onAppear { typing = true }.onChange(of: address) { found = nil; problem = nil }
    }
    private func line(_ name: String, _ value: String) -> some View { GridRow { Text(name).foregroundStyle(.secondary); Text(value).monospacedDigit() } }
    private func look() {
        guard !looking else { return }
        looking = true; problem = nil; found = nil; let asked = address
        Task {
            defer { looking = false }
            do { let model = try await AddedModels.look(asked); if asked == address { found = model } } catch { if asked == address { problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription } }
        }
    }
}

/// A trial of one small part.
@MainActor final class TrialRun: ObservableObject {
    @Published private(set) var result: (before: Picture, after: Picture)?
    @Published private(set) var progress: Double?
    @Published private(set) var problem: String?
    private var task: Task<Void, Never>?

    func clear() { task?.cancel(); task = nil; result = nil; progress = nil; problem = nil }
    func start(_ file: URL, _ size: UpscaleSize, _ model: UpscaleModel, _ spot: CGPoint) {
        clear(); progress = 0
        task = Task {
            do {
                let made = try await Upscaler.trial(file, size: size, model: model, at: spot) { value in Task { @MainActor [weak self] in if self?.progress != nil { self?.progress = value } } }
                guard !Task.isCancelled else { return }
                let picture = { (i: CGImage) in Picture(image: i, pixels: .init(width: i.width, height: i.height), isReal: true) }
                progress = nil; result = (picture(made.before), picture(made.after))
            } catch { if !Task.isCancelled { progress = nil; problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription } }
        }
    }
}

/// The frame that says which part a preview will show. Drag it, or click somewhere else.
private struct PartPicker: View {
    let picture: CGSize, size: UpscaleSize
    @Binding var spot: CGPoint
    let busy: Double?
    var body: some View {
        GeometryReader { space in
            let fit = Compare.fit(picture, in: space.size), left = (space.size.width - fit.width) / 2, top = (space.size.height - fit.height) / 2
            if let part = Upscaler.part(of: Int(picture.width), Int(picture.height), size: size, at: spot), part.width < 0.98 || part.height < 0.98 {
                RoundedRectangle(cornerRadius: 4).strokeBorder(.white, lineWidth: 2).shadow(color: .black.opacity(0.5), radius: 3)
                    .overlay { if let busy { ProgressView(value: busy).progressViewStyle(Bar(color: .white)).frame(maxWidth: 120).padding(8) } }
                    .frame(width: part.width * fit.width, height: part.height * fit.height).offset(x: left + part.minX * fit.width, y: top + part.minY * fit.height)
                Color.clear.contentShape(.rect).frame(width: fit.width, height: fit.height).offset(x: left, y: top)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("spot")).onChanged { spot = .init(x: min(1, max(0, ($0.location.x - left) / fit.width)), y: min(1, max(0, ($0.location.y - top) / fit.height))) }).allowsHitTesting(busy == nil)
            }
        }.coordinateSpace(.named("spot")).accessibilityElement().accessibilityLabel("Part to preview").accessibilityValue("\(Int(spot.x * 100))% across, \(Int(spot.y * 100))% down")
    }
}
