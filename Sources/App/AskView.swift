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
        case fits(String)
        case unsure(String)
        case nothing(String)
    }
    enum State { case idle, working(String), answer(Card), failed(String, signIn: Bool) }
    static let shared = AskModel()

    @Published var state = State.idle
    @Published var asked = ""
    @Published var reviewing = false
    private(set) var files: [URL] = []
    /// The provider that answers this one. Nil when it stays on this Mac.
    private(set) var by: String?
    private var task: Task<Void, Never>?
    var finder: FileFinder = Finders.standard

    var isIdle: Bool { if case .idle = state { true } else { false } }

    func ask(_ text: String, files: [URL]) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        task?.cancel()
        asked = text; self.files = files; reviewing = false
        guard let provider = AIModel.shared.asker else { by = nil; return searchByName(text) }
        by = AIModel.shared.staysHere ? nil : provider.name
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
            let items = await Task.detached { query.pick(from: all, limit: 500).compactMap { file in file.fresh().map { Proposal(file: $0, reason: Self.why($0, query), sure: true, canGetBack: FreeUp.canGetBack(file)) } } }.value
            try Task.checkCancellation()
            state = .answer(items.isEmpty ? .nothing("Nothing like that is taking up space.") : .plan(title, reason, Review([.init(title: title, items: items)], removing: Set(items.map(\.id)))))
        case .action(let id, let files, let settings, let reason):
            guard let tool = Tools.find(id) else { throw AIFailure.unreadable }
            state = .answer(.action(tool, files, settings, reason))
        case .question(let text, let choices): state = .answer(.question(text, choices))
        case .fits(let text): state = .answer(.fits(text))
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
                Button("Stop") { ask.stop() }.main(false)
            }.padding(Theme.Space.m).card()
        case .failed(let why, let signIn):
            card { Text(why).font(Theme.Text.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                HStack { if signIn { ConnectAI(title: "Sign In Again", use: .ask, look: .main, inSettings: compact) } else { Button("Try Again") { ask.ask(ask.asked, files: ask.files) }.main() }; done } }
        case .answer(let answer): VStack(alignment: .leading, spacing: 8) { answered(answer); if let by = ask.by { MadeBy(by, "Answered").padding(.leading, 4) } }
        }
    }

    private var done: some View { Button("Done") { ask.stop() }.main(false) }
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
                rows
                if byName { quiet("These match by name. Connect AI to ask in plain words.") }
                HStack {
                    if compact, files.count > 5 { Button("See All") { model.showTool(Tools.find("ask")) }.main() }
                    if byName { ConnectAI(use: .ask, look: compact && files.count > 5 ? .button : .main, inSettings: compact) }
                    done
                }
            }
        case .plan(let name, let reason, let review): PlanCard(title: name, reason: reason, review: review, compact: compact) { ask.reviewing = true; if compact { model.showTool(Tools.find("ask")) } } done: { ask.stop() }
        case .action(let tool, let files, let settings, let reason):
            card {
                HStack(spacing: Theme.Space.m) {
                    ToolIcon(tool, size: min(compact ? 44 : 64, 76))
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
                    if files.isEmpty { Button("Choose Files…") { open(tool, files, settings) }.main() }
                    else {
                        Button(tool.verb.titled) { ask.run(tool, files, settings) }.main()
                        if !tool.settings.isEmpty { Button("Change") { open(tool, files, settings) }.main(false) }
                    }
                    Button("Cancel") { ask.stop() }.main(false)
                }
            }
        case .question(let text, let choices):
            card {
                title(text)
                Flow { ForEach(choices, id: \.self) { choice in Button(choice) { ask.ask("\(ask.asked) (\(choice))", files: ask.files) }.main(false) } }
            }
        case .ran(let jobs): card { ForEach(jobs.prefix(compact ? 4 : 20)) { JobRow(job: $0) }; done }
        case .fits(let text): card { title(text); done }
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
                Text(review.total.bytes).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(Theme.ink)
                Text("in \(review.picked.count.of("file"))").font(Theme.Text.body).foregroundStyle(Theme.quiet)
            }
            HStack { Button("Review Files") { start() }.main(); Button("Cancel", action: done).main(false) }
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
            Button { NSWorkspace.shared.activateFileViewerSelecting([file.url]) } label: { Image(systemName: "folder").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink).frame(width: 26, height: 26).contentShape(.rect) }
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
    private let examples: [(String, String, ToolCategory)] = [("Find the lease I downloaded last month", "doc.text.magnifyingglass", .docs), ("Clear out old installers", "shippingbox", .files), ("Turn this into a small MP4", "film", .video)]

    var body: some View {
        Group {
            if ask.reviewing, case .answer(.plan(_, let reason, let review)) = ask.state { ReviewList(review: review, note: reason) }
            else if ask.isIdle { start }
            else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(ask.asked).font(.system(size: 22, weight: .bold)).lineLimit(3).textSelection(.enabled)
                        AnswerView(ask: ask).controlSize(.large)
                    }.frame(maxWidth: 640).padding(28).frame(maxWidth: .infinity)
                }
            }
        }
        .toolbar { if !ask.isIdle { ToolbarItem { Button { ask.stop() } label: { Label("Ask Something Else", systemImage: "square.and.pencil") }.help("Ask something else") } } }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { typing = true }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { load($0) { model.attached = $0 } }
    }

    private var start: some View {
        VStack(spacing: 22) {
            VStack(spacing: 6) {
                Text("What do you need?").font(.system(size: 26, weight: .bold))
                Text(ai.asker == nil ? "Search your files by name, or connect AI to ask in plain words." : "Find a file, clear things out, or set up a tool.").foregroundStyle(.secondary)
            }
            field
            VStack(spacing: 0) {
                ForEach(examples, id: \.0) { example in
                    ExampleRow(text: example.0, symbol: example.1, color: Theme.color(example.2)) { text = example.0; typing = true }
                    if example.0 != examples.last?.0 { Divider().padding(.leading, 46) }
                }
            }.card(14)
            if let provider = ai.provider { Text("\(provider.name) gets your words and the names of attached files, never what’s inside.").font(.system(size: 11.5)).foregroundStyle(.secondary) }
            else {
                VStack(spacing: 10) {
                    if ai.asker == nil { Text("Without AI, this searches your files by name. \(Writer.macProblem ?? "")").font(.system(size: 11.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
                    ConnectAI(title: "Connect AI…", use: .ask, sparkle: true)
                }
            }
        }.frame(maxWidth: 540).padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if let provider = ai.provider { ProviderMark(name: provider.name, size: 17) } else { Image(systemName: "magnifyingglass").font(.system(size: 16)).foregroundStyle(.secondary) }
                TextField("Ask or search", text: $text).textFieldStyle(.plain).font(.system(size: 16)).focused($typing).onSubmit(send)
                Button(action: send) { Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.white).frame(width: 28, height: 28).background(empty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.accentColor), in: .circle) }.buttonStyle(.plain).disabled(empty).accessibilityLabel("Ask")
            }
            if !model.attached.isEmpty {
                HStack(spacing: 8) {
                    FileIcon(url: model.attached[0], size: 20)
                    Text(model.attached.count == 1 ? model.attached[0].lastPathComponent : "\(model.attached.count) files").font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                    Button { model.attached = [] } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel("Clear")
                }
            }
        }
        .padding(.leading, 16).padding(.trailing, 9).padding(.vertical, 9)
        .background(Theme.field, in: .rect(cornerRadius: 23, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 23, style: .continuous).strokeBorder(targeted ? Color.accentColor : Theme.edge, lineWidth: targeted ? 2 : 1) }
        .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
    }
    private var empty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }
    private func send() { ask.ask(text, files: model.attached); text = "" }
}

private struct ExampleRow: View {
    let text: String, symbol: String, color: Color, action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(color).frame(width: 22)
                Text(text); Spacer(); Image(systemName: "arrow.up.left").font(.system(size: 11)).foregroundStyle(.tertiary).opacity(over ? 1 : 0)
            }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(.rect)
        }.buttonStyle(.plain).onHover { over = $0 }
    }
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
            case .size: return value.number.flatMap { $0 > 0 ? "under \(TargetSize.words($0))" : nil }
            case .edits: return nil
            }
        }.joined(separator: ", ")
    }
}
