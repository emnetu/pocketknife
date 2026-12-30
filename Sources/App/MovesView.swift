import AppKit
import Core
import Registry
import SwiftUI

/// Batch Rename and Organize Downloads: a list of what would change, one button that does it, and Undo.
struct MovesView: View {
    let tool: Tool
    @EnvironmentObject var model: AppModel
    @State private var files: [URL] = []
    @State private var folder: URL?
    @State private var rule = NameRule()
    @State private var by = Tidy.By.kind
    @State private var plan: [Move] = []
    @State private var moved: Moved?
    @State private var said: String?
    @State private var problem: String?
    @State private var busy = false
    @State private var targeted = false
    @State private var reading: Double?
    @State private var ideas: Task<Void, Never>?
    @State private var note: String?

    private var renames: Bool { tool.id == "batch-rename" }
    private var going: Int { plan.filter { $0.changes && $0.problem == nil }.count }
    private var stuck: Int { plan.filter { $0.problem != nil }.count }
    private struct Asked: Equatable { let files: [URL], folder: URL?, rule: NameRule, by: Tidy.By }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Button { model.openTool = nil } label: { Label("All tools", systemImage: "chevron.left") }.keyboardShortcut(.cancelAction)
            VStack(alignment: .leading, spacing: 4) {
                Text(tool.name).font(Theme.Text.title)
                Text(tool.summary).font(Theme.Text.body).foregroundStyle(Theme.quiet)
            }
            Notice()
            if moved == nil { if renames { naming } else { sorting } }
            if let note, moved == nil { Text(note).font(Theme.Text.small).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true) }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.alert).fixedSize(horizontal: false, vertical: true) }
            if let said { outcome(said) } else { list; confirm }
        }
        .padding(Theme.Space.l).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(.rect)
        .onAppear {
            if renames { files = model.attached } else { folder = model.attached.first { FileKind(url: $0) == .folder } }
            model.attached = []
        }
        .onDisappear { ideas?.cancel() }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { load($0) { urls in if renames { add(urls) } else if let first = urls.first(where: { FileKind(url: $0) == .folder }) { reset(); folder = first } } }
        .task(id: Asked(files: files, folder: folder, rule: rule, by: by)) { await look() }
    }

    private var naming: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack {
                TextField("New name", text: $rule.pattern).textFieldStyle(.roundedBorder).frame(maxWidth: 320).accessibilityLabel("New name")
                Button("Name") { rule.pattern += "{name}" }.accessibilityLabel("Add name")
                Button("Number") { rule.pattern += (rule.pattern.isEmpty || rule.pattern.hasSuffix(" ") ? "" : " ") + "{number}" }.accessibilityLabel("Add number")
                Button("Date") { rule.pattern += (rule.pattern.isEmpty || rule.pattern.hasSuffix(" ") ? "" : " ") + "{date}" }.accessibilityLabel("Add date")
                if rule.pattern.contains("{number}") { Stepper("From \(rule.start)", value: $rule.start, in: 0...99_999) }
            }
            HStack {
                TextField("Find in the name", text: $rule.find).textFieldStyle(.roundedBorder).frame(maxWidth: 200)
                TextField("Replace with", text: $rule.replace).textFieldStyle(.roundedBorder).frame(maxWidth: 200)
                Picker("Letters", selection: $rule.letters) { Text("As they are").tag(NameRule.Letters.same); Text("lower case").tag(NameRule.Letters.lower); Text("UPPER CASE").tag(NameRule.Letters.upper); Text("Title Case").tag(NameRule.Letters.title) }.fixedSize()
                Spacer()
                if let reading { ProgressView(value: reading).frame(width: 90).accessibilityLabel("Reading the files"); Button("Stop") { ideas?.cancel(); self.reading = nil } }
                else if !rule.ideas.isEmpty { Button("Use the old names") { rule.ideas = [:]; note = nil } }
                else if Writer.macProblem == nil { Button("Suggest names", action: suggest).disabled(files.isEmpty).help("Apple’s model reads the words inside each file, on this Mac") }
                Button("Add files") { add(chooseFiles(for: tool)) }
            }
        }
    }
    private var sorting: some View {
        HStack {
            if let folder { FileIcon(url: folder); Text(folder.lastPathComponent).lineLimit(1).truncationMode(.middle) }
            else { Button("Look in Downloads") { reset(); folder = .downloadsDirectory }.buttonStyle(MainButton()) }
            Button(folder == nil ? "Choose a folder" : "Choose another folder") {
                let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.directoryURL = .downloadsDirectory
                if panel.runModal() == .OK, let url = panel.url { reset(); folder = url }
            }
            Spacer()
            Picker("Sort by", selection: $by) { Text("Kind").tag(Tidy.By.kind); Text("Month").tag(Tidy.By.month) }.pickerStyle(.segmented).fixedSize()
        }
    }

    @ViewBuilder private var list: some View {
        if plan.isEmpty {
            Text(renames ? "Drop the files to rename here." : folder == nil ? "Nothing moves until you’ve seen the list and said yes. Folders, apps and unfinished downloads stay where they are." : "Nothing loose to sort in here.").font(Theme.Text.body).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            Spacer()
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(plan) { move in
                        HStack(spacing: 10) {
                            FileIcon(url: move.from, size: 24)
                            Text(move.from.lastPathComponent).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                            if let why = move.problem { Text(why).font(Theme.Text.small).foregroundStyle(Theme.alert).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }
                            else if renames { Text(move.changes ? move.to.lastPathComponent : "No change").foregroundStyle(move.changes ? Theme.ink : Theme.quiet).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading) }
                            else { Label(move.to.deletingLastPathComponent().lastPathComponent, systemImage: "folder").frame(maxWidth: .infinity, alignment: .leading) }
                        }.font(Theme.Text.body).padding(.vertical, 4).padding(.horizontal, 10).accessibilityElement(children: .combine)
                    }
                }
            }.recess(active: targeted)
        }
    }
    private var confirm: some View {
        HStack {
            if stuck > 0 { Text("\(stuck.of("file")) will stay as \(stuck == 1 ? "it is" : "they are").").font(Theme.Text.small).foregroundStyle(Theme.quiet) }
            Spacer()
            Button("\(renames ? "Rename" : "Move") \(going.of("file"))", action: go).buttonStyle(MainButton()).disabled(going == 0 || busy)
        }
    }
    private func outcome(_ said: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text(said).font(Theme.Text.heading)
            if let moved {
                ForEach(moved.refused.prefix(20), id: \.path) { Text("\(($0.path as NSString).lastPathComponent): \($0.why)").font(Theme.Text.small).foregroundStyle(Theme.alert) }
                HStack {
                    Button("Undo", action: undo).buttonStyle(MainButton(primary: false)).disabled(busy)
                    if let first = moved.done.first { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([first.to]) }.buttonStyle(MainButton(primary: false)) }
                    Button("Done") { reset(); files = []; folder = nil }.buttonStyle(MainButton())
                }
            } else { Button("Start again") { reset() }.buttonStyle(MainButton(primary: false)) }
            Spacer()
        }
    }

    private func suggest() {
        let files = Array(files.prefix(200))
        reading = 0; note = nil
        ideas = Task {
            do {
                let made = try await NameIdeas.suggest(files) { done in Task { @MainActor in if reading != nil { reading = done } } }
                guard !Task.isCancelled else { return }
                rule.ideas = made.names
                note = "Names from the words inside, read on this Mac. Check them before you rename." + (made.failed == 0 ? "" : " \(made.failed.of("file")) had nothing to go by, and \(made.failed == 1 ? "keeps its" : "keep their") name.")
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
            reading = nil
        }
    }
    private func add(_ urls: [URL]) { if moved != nil { reset(); files = [] }; files += urls.filter { !files.contains($0) } }
    private func reset() { rule.ideas = [:]; note = nil; moved = nil; said = nil; problem = nil }
    private func look() async {
        guard moved == nil else { return }
        let files = files, folder = folder, rule = rule, by = by, renames = renames
        let made = await Task.detached { Result { renames ? rule.plan(files) : try folder.map { try Tidy.plan($0, by: by) } ?? [] } }.value
        guard !Task.isCancelled else { return }
        switch made { case .success(let list): plan = list; problem = nil; case .failure(let error): plan = []; problem = error.localizedDescription }
    }
    private func go() {
        busy = true
        Task {
            let result = await Mover().perform(plan)
            moved = result; said = "\(result.done.count.of("file")) \(renames ? "renamed" : "moved")"; busy = false
        }
    }
    private func undo() {
        guard let moved else { return }
        busy = true
        Task {
            let back = await Mover().undo(moved)
            self.moved = nil; busy = false
            said = "\(back.done.count.of("file")) put back" + (back.refused.isEmpty ? "" : ". \(back.refused.count) couldn’t be, because they have moved or their old name is taken.")
            await look()
        }
    }
}
