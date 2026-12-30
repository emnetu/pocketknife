import AppKit
import Core
import Registry
import SwiftUI

@MainActor final class AskModel: ObservableObject {
    enum Card {
        case found(String, [IndexedFile], byName: Bool)
        case plan(String, String, Review)
        case action(Tool, [URL], SettingValues, String)
        case question(String, [String])
        case ran([Job])
        case unsure(String)
        case nothing(String)
    }
    enum State { case idle, working(String), answer(Card), failed(String, signIn: Bool) }
    static let shared = AskModel()

    @Published var state = State.idle
    @Published var asked = ""
    @Published var reviewing = false
    private(set) var files: [URL] = []
    private var task: Task<Void, Never>?
    var finder: FileFinder = Finders.standard

    var isIdle: Bool { if case .idle = state { true } else { false } }

    func ask(_ text: String, files: [URL]) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        task?.cancel()
        asked = text; self.files = files; reviewing = false
        guard let provider = AIModel.shared.asker else { return searchByName(text) }
        state = .working(AIModel.shared.staysHere ? "Working it out" : "Asking \(provider.name)")
        task = Task {
            do {
                let answer = try await Asker(provider).ask(text, files: files)
                try Task.checkCancellation()
                try await show(answer)
            } catch is CancellationError {}
            catch { state = .failed(error.localizedDescription, signIn: error as? AIFailure == .notSignedIn) }
        }
    }
    func stop() { task?.cancel(); task = nil; state = .idle; asked = ""; reviewing = false }

    /// With no provider, Ask is still a search box.
    private func searchByName(_ text: String) {
        state = .working("Looking through your files")
        task = Task {
            do { try await find(FileQuery(words: text.split(separator: " ").map(String.init).filter { $0.count > 2 }), title: "Files that match", byName: true) }
            catch is CancellationError {}
            catch { state = .failed(error.localizedDescription, signIn: false) }
        }
    }

    private func find(_ query: FileQuery, title: String, byName: Bool = false) async throws {
        let all = try await finder.files(for: query)
        let files = await Task.detached { query.pick(from: all) }.value
        try Task.checkCancellation()
        state = .answer(files.isEmpty ? .nothing("No files match that.") : .found(title, files, byName: byName))
    }

    private func show(_ answer: Answer) async throws {
        switch answer {
        case .found(let title, let query):
            state = .working("Looking through your files")
            try await find(query, title: title)
        case .clean(let title, let reason, let query):
            state = .working("Looking through your files")
            let all = try await finder.files(for: query)
            let items = await Task.detached { query.pick(from: all, limit: 500).compactMap { $0.fresh() }.map { Proposal(file: $0, reason: Self.why($0, query), sure: true) } }.value
            try Task.checkCancellation()
            state = .answer(items.isEmpty ? .nothing("Nothing like that is taking up space.") : .plan(title, reason, Review([.init(title: title, items: items)], removing: Set(items.map(\.id)))))
        case .action(let id, let files, let settings, let reason):
            guard let tool = Tools.find(id) else { throw AIFailure.unreadable }
            state = .answer(.action(tool, files, settings, reason))
        case .question(let text, let choices): state = .answer(.question(text, choices))
        case .unsure(let text): state = .answer(.unsure(text))
        }
    }

    /// Written here from the file itself, so the reason on a row is always true.
    nonisolated private static func why(_ file: FoundFile, _ query: FileQuery) -> String {
        let kinds = FileQuery.kinds(of: file.path)
        if kinds.contains(.installer) { return "An installer." }
        if kinds.contains(.screenshot) || query.kinds == [.screenshot] { return "A screenshot." }
        if kinds.contains(.archive) { return "An archive." }
        return "Matches what you asked for."
    }

    func run(_ tool: Tool, _ files: [URL], _ settings: SettingValues) {
        let jobs = AppModel.shared.start(tool, files, settings, to: .besideOriginal)
        if !jobs.isEmpty { state = .answer(.ran(jobs)) }
    }
}

/// One answer, drawn as a card. The same in the menu bar and the window.
struct AnswerView: View {
    @ObservedObject var ask: AskModel
    /// The menu bar has room for a few rows and sends reviews to the window.
    var compact = false
    @EnvironmentObject var model: AppModel

    var body: some View {
        switch ask.state {
        case .idle: EmptyView()
        case .working(let what):
            HStack(spacing: Theme.Space.m) {
                ProgressView().controlSize(.small)
                Text(what).font(Theme.Text.strong).foregroundStyle(Theme.ink)
                Spacer()
                Button("Stop") { ask.stop() }.buttonStyle(MainButton(primary: false))
            }.padding(Theme.Space.m).card()
        case .failed(let why, let signIn):
            card { Text(why).font(Theme.Text.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                HStack { if signIn { AISettingsLink(title: "Sign in again") } else { Button("Try again") { ask.ask(ask.asked, files: ask.files) }.buttonStyle(MainButton()) }; done } }
        case .answer(let answer): answered(answer)
        }
    }

    private var done: some View { Button("Done") { ask.stop() }.buttonStyle(MainButton(primary: false)) }
    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) { content() }.padding(compact ? Theme.Space.m : Theme.Space.l).frame(maxWidth: .infinity, alignment: .leading).card()
    }
    private func title(_ text: String) -> some View { Text(text).font(Theme.Text.heading).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true) }
    private func quiet(_ text: String) -> some View { Text(text).font(Theme.Text.body).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true) }

    @ViewBuilder private func answered(_ answer: AskModel.Card) -> some View {
        switch answer {
        case .found(let name, let files, let byName):
            card {
                HStack { title(name); Spacer(); quiet(files.count == 1 ? "1 file" : "\(files.count) files") }
                let rows = VStack(spacing: 2) { ForEach(files.prefix(compact ? 5 : 60)) { FoundRow(file: $0) } }
                if compact { rows } else { ScrollView { rows.padding(6) }.recess(radius: Theme.Radius.control) }
                if byName { quiet("These match by name. Connect AI to ask in plain words.") }
                HStack {
                    if compact, files.count > 5 { Button("See all") { model.showTool(Tools.find("ask")) }.buttonStyle(MainButton()) }
                    if byName { AISettingsLink(primary: !(compact && files.count > 5)) }
                    done
                }
            }
        case .plan(let name, let reason, let review): PlanCard(title: name, reason: reason, review: review, compact: compact) { ask.reviewing = true; if compact { model.showTool(Tools.find("ask")) } } done: { ask.stop() }
        case .action(let tool, let files, let settings, let reason):
            card {
                HStack(spacing: Theme.Space.m) {
                    CutoutView(id: tool.id, color: Theme.color(tool.category), size: compact ? 44 : 64)
                    VStack(alignment: .leading, spacing: 2) { title(tool.name); quiet(reason) }
                }
                if !files.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(files.prefix(3), id: \.self) { url in HStack(spacing: 8) { FileIcon(url: url, size: 20); Text(url.lastPathComponent).font(Theme.Text.body).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle) } }
                        if files.count > 3 { quiet("and \((files.count - 3).of("other file"))") }
                    }
                }
                if !tool.settings.isEmpty { Text(tool.summary(of: settings)).font(Theme.Text.strong).foregroundStyle(Theme.ink) }
                HStack {
                    if files.isEmpty { Button("Choose files") { open(tool, files, settings) }.buttonStyle(MainButton()) }
                    else {
                        Button(tool.verb) { ask.run(tool, files, settings) }.buttonStyle(MainButton())
                        if !tool.settings.isEmpty { Button("Change") { open(tool, files, settings) }.buttonStyle(MainButton(primary: false)) }
                    }
                    Button("Cancel") { ask.stop() }.buttonStyle(MainButton(primary: false))
                }
            }
        case .question(let text, let choices):
            card {
                title(text)
                Flow { ForEach(choices, id: \.self) { choice in Button(choice) { ask.ask("\(ask.asked) (\(choice))", files: ask.files) }.buttonStyle(MainButton(primary: false)) } }
            }
        case .ran(let jobs): card { ForEach(jobs.prefix(compact ? 4 : 20)) { JobRow(job: $0) }; done }
        case .unsure(let text): card { title("Not something I can do"); quiet(text); done }
        case .nothing(let text): card { title(text); quiet("Try other words, or say where it might be."); done }
        }
    }

    private func open(_ tool: Tool, _ files: [URL], _ settings: SettingValues) {
        model.attached = files; model.presets = settings
        ask.stop(); model.showTool(tool)
    }
}

struct PlanCard: View {
    let title: String, reason: String
    @ObservedObject var review: Review
    var compact = false
    let start: () -> Void, done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.Text.heading).foregroundStyle(Theme.ink)
                Text(reason).font(Theme.Text.body).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(review.total.bytes).font(Theme.Text.title).monospacedDigit().foregroundStyle(Theme.ink)
                Text("in \(review.picked.count.of("file"))").font(Theme.Text.body).foregroundStyle(Theme.quiet)
            }
            HStack { Button("Review") { start() }.buttonStyle(MainButton()); Button("Cancel", action: done).buttonStyle(MainButton(primary: false)) }
        }.padding(compact ? Theme.Space.m : Theme.Space.l).frame(maxWidth: .infinity, alignment: .leading).card()
    }
}

struct FoundRow: View {
    let file: IndexedFile
    @State private var over = false
    var body: some View {
        HStack(spacing: 10) {
            FileIcon(url: file.url, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.url.lastPathComponent).font(Theme.Text.body.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                Text("\(file.url.place), \(file.added.formatted(date: .abbreviated, time: .omitted))").font(Theme.Text.small).foregroundStyle(Theme.quiet).lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 4)
            Button { NSWorkspace.shared.activateFileViewerSelecting([file.url]) } label: { Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink).frame(width: 26, height: 26).contentShape(.rect) }
                .buttonStyle(.plain).help("Show in Finder").accessibilityLabel("Show \(file.url.lastPathComponent) in Finder")
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(over ? Theme.ink.opacity(0.06) : .clear, in: .rect(cornerRadius: 7, style: .continuous))
        .contentShape(.rect).onHover { over = $0 }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(file.url) }
        .onDrag { NSItemProvider(contentsOf: file.url) ?? NSItemProvider() }
    }
}

/// Ask in the window: the field, then its answer with room to breathe.
struct AskView: View {
    @ObservedObject var ask = AskModel.shared
    @ObservedObject var ai = AIModel.shared
    @EnvironmentObject var model: AppModel
    @State private var text = ""
    @State private var targeted = false
    @FocusState private var typing: Bool
    private let examples = ["Find the lease I downloaded last month", "Clear out old installers", "Turn this into a small MP4"]

    var body: some View {
        VStack(spacing: 0) {
            ToolBar(title: "Ask") { if !ask.isIdle { Button("Ask something else") { ask.stop() }.buttonStyle(MainButton(primary: false)) } }
            Group {
                if ask.reviewing, case .answer(.plan(_, let reason, let review)) = ask.state { ReviewList(review: review, note: reason) }
                else {
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        if ask.isIdle { Spacer(); field; hints; Spacer(); Spacer() }
                        else { Text(ask.asked).font(Theme.Text.title).foregroundStyle(Theme.ink).lineLimit(3); AnswerView(ask: ask); Spacer(minLength: 0) }
                    }.frame(maxWidth: 620)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).padding([.horizontal, .bottom], Theme.Space.l)
        }
        .onAppear { typing = true }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { load($0) { model.attached = $0 } }
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: Theme.Space.m) {
                TextField("What do you need?", text: $text).textFieldStyle(.plain).font(.system(size: 18)).foregroundStyle(Theme.ink).focused($typing).onSubmit(send)
                Button("Ask", action: send).buttonStyle(MainButton()).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !model.attached.isEmpty {
                HStack(spacing: 8) {
                    FileIcon(url: model.attached[0], size: 20)
                    Text(model.attached.count == 1 ? model.attached[0].lastPathComponent : "\(model.attached.count) files").font(Theme.Text.body).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                    Button("Clear") { model.attached = [] }.buttonStyle(.plain).font(Theme.Text.small).foregroundStyle(Theme.quiet)
                }
            }
        }.padding(Theme.Space.l).recess(active: targeted)
    }

    private var hints: some View {
        VStack(alignment: .leading, spacing: 10) {
            Flow { ForEach(examples, id: \.self) { example in Button(example) { text = example; typing = true }.buttonStyle(MainButton(primary: false)) } }
            if let provider = ai.provider { Text("\(provider.name) gets your words and the names of files you attach. It never gets what’s inside them.").font(Theme.Text.small).foregroundStyle(Theme.quiet) }
            else if ai.asker != nil { HStack { Text("Apple’s model answers on this Mac, and nothing is sent. A connected provider understands harder requests.").font(Theme.Text.small).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true); AISettingsLink(primary: false) } }
            else {
                HStack { Text("Without AI, this searches your files by name. \(Writer.macProblem ?? "")").font(Theme.Text.body).foregroundStyle(Theme.quiet); AISettingsLink(primary: false) }
            }
        }
    }

    private func send() { ask.ask(text, files: model.attached); text = "" }
}

extension Tool {
    /// The settings in words, such as "JPEG, quality 60%".
    func summary(of values: SettingValues) -> String {
        settings.compactMap { setting in
            guard let value = values[setting.id] else { return nil }
            switch setting.control {
            case .choice(let options): return options.first { $0.id == value.text }?.title
            case .range(_, _, let unit): return value.number.map { "\(setting.title.lowercased()) \(unit == "%" ? "\(Int(($0 * 100).rounded()))%" : "\($0.formatted()) \(unit)")" }
            case .toggle: return value.flag == true ? setting.title.lowercased() : nil
            case .words(_, let secret): return secret ? nil : value.text
            case .edits: return nil
            }
        }.joined(separator: ", ")
    }
}
