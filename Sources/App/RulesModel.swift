import Core
import Registry
import SwiftUI

/// Rules on screen. The watching and the moving all happen in `RuleRunner`, which works without this.
@MainActor final class RulesModel: ObservableObject {
    static let shared = RulesModel()
    /// A rule someone is looking at before it's turned on or changed.
    struct Draft: Equatable {
        var rule: Rule, isNew = true
        var words: String
        /// Also what's there already, exactly as the preview shows it.
        var includes = false
        static func == (a: Draft, b: Draft) -> Bool { a.rule == b.rule && a.words == b.words && a.includes == b.includes }
    }
    enum Preview { case none, looking, ready(Rehearsed), failed(String) }
    /// What the menu bar says for a few seconds.
    enum Told { case did([RuleDeed]), asks(RuleQuestion), trouble(String, String), back(String), plan(PlanReview) }

    @Published private(set) var state = RuleRunner.State()
    @Published private(set) var deeds: [RuleDeed] = []
    @Published var sentence = ""
    @Published var draft: Draft?
    @Published private(set) var preview = Preview.none
    /// Who's reading the sentence. Nil when nobody is.
    @Published private(set) var reading: String?
    @Published var note: String?
    @Published private(set) var isSaving = false
    var tell: ((Told) -> Void)?

    private(set) var runner: RuleRunner, home: URL, limits: Limits
    private var task: Task<Void, Never>?, look: Task<Void, Never>?, isRunning = false

    init() {
        // Pictures and checks run on a pretend Mac, and leave the real rules alone.
        if let root = Finders.fixture { home = root; limits = Limits(allowed: [root]); runner = RuleRunner(Self.setup(root.appendingPathComponent("Library/Rules"), root, limits)) }
        else { home = .homeDirectory; limits = .standard; runner = RuleRunner(Self.setup(RuleRunner.place, .homeDirectory, .standard)) }
        listen()
    }
    private static func setup(_ place: URL, _ home: URL, _ limits: Limits, trash: (@Sendable (URL) throws -> URL)? = nil) -> RuleRunner.Setup {
        RuleRunner.Setup(place: place, home: home, limits: limits, trash: trash, provider: { await MainActor.run { AIModel.shared.provider } })
    }
    private func listen() {
        let runner = runner
        Task {
            await runner.listen(change: { state in Task { @MainActor in if self.runner === runner { self.state = state } } }, news: { news in Task { @MainActor in if self.runner === runner { self.hear(news) } } })
            if isRunning { await runner.start() }; await refresh()
        }
    }
    #if DEBUG
    /// Checks point this at folders they made, with a Trash and rules of their own.
    func use(_ home: URL, place: URL, trash: @escaping @Sendable (URL) throws -> URL) async {
        await stop(); self.home = home; limits = Limits(allowed: [home]); var setup = Self.setup(place, home, limits, trash: trash); setup.quietFile = 1; setup.quietFolder = 1
        runner = RuleRunner(setup); state = .init(); deeds = []; draft = nil; preview = .none; sentence = ""; note = nil; listen()
    }
    func pose(_ state: RuleRunner.State) { self.state = state }
    #endif

    func start() { isRunning = true; let runner = runner; Task { await runner.start() } }
    func stop() async { isRunning = false; task?.cancel(); look?.cancel(); await runner.stop() }
    func refresh() async { deeds = await runner.deeds(30); state = await runner.state }

    private func hear(_ news: RuleRunner.News) {
        Task { deeds = await runner.deeds(30) }
        switch news {
        case .did(let deeds): tell?(.did(deeds))
        case .asks(let question): tell?(.asks(question))
        case .failed(let rule, let item, let why): tell?(.trouble("\(rule) couldn’t handle \(item)", why))
        case .paused(let rule): tell?(.trouble("\(rule.name) is paused", rule.trouble ?? ""))
        }
    }

    // MARK: Making one

    /// Turns the sentence into a card. With a provider, only after someone pressed the button that says what it sends.
    func write() {
        let words = (draft?.words ?? sentence).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, reading == nil else { return }
        let provider = AIModel.shared.provider, earlier = draft?.rule, isNew = draft?.isNew ?? true, home = home, limits = limits
        note = nil; reading = provider?.name ?? "this Mac"; look?.cancel()
        task = Task {
            defer { reading = nil }
            var answer: RuleWriter.Draft?
            do { answer = try await RuleWriter.draft(words, earlier: earlier, home: home, limits: limits, provider: provider) }
            catch {
                if Task.isCancelled { return }
                // A provider that can't answer now shouldn't stop a plain sentence.
                let why = error.localizedDescription
                if provider != nil, let plain = try? await RuleWriter.draft(words, home: home, limits: limits, provider: nil), case .rule = plain { answer = plain; note = "\(why) So this was read by plain rules on this Mac." } else { note = why }
            }
            guard !Task.isCancelled, let answer else { return }
            switch answer {
            case .ask(let text): note = text
            case .rule(var rule):
                if !isNew, let earlier { rule = Rule(id: earlier.id, words: rule.words, name: rule.name, folders: rule.folders, match: rule.match, action: rule.action, created: earlier.created) }
                draft = Draft(rule: rule, isNew: isNew, words: words); rehearse()
            }
        }
    }
    func cancel() { task?.cancel(); look?.cancel(); reading = nil; draft = nil; preview = .none; note = nil }
    func edit(_ rule: Rule) { cancel(); draft = Draft(rule: rule, isNew: false, words: rule.words); if rule.isFixed { rehearse() } }
    /// Someone changed the card. A rule that judges is only previewed again when they ask, since that asks the AI again.
    func change(_ edit: (inout Rule) -> Void) {
        guard var now = draft else { return }
        edit(&now.rule); now.includes = false; draft = now; note = nil
        if now.rule.isFixed { rehearse() } else { look?.cancel(); preview = .none }
    }
    func rehearse() {
        guard let rule = draft?.rule else { return }
        look?.cancel(); preview = .looking; let runner = runner
        look = Task {
            do { let seen = try await runner.rehearse(rule); if !Task.isCancelled { preview = .ready(seen) } }
            catch { if !Task.isCancelled { preview = .failed(error.localizedDescription) } }
        }
    }
    func turnOn() {
        guard let draft, !isSaving else { return }
        var rows: [Rehearsed.Row] = []; if draft.includes, case .ready(let seen) = preview { rows = seen.rows.filter(\.acts) }
        isSaving = true; note = nil; look?.cancel(); let runner = runner
        Task {
            do {
                // The card closes as soon as the rule is on. What's there already is done after, however long it takes.
                try await runner.keep(draft.rule); self.draft = nil; preview = .none; sentence = ""; isSaving = false
                if !rows.isEmpty { await runner.carry(out: rows, for: draft.rule.id) }
            } catch { note = error.localizedDescription; isSaving = false }
            await refresh()
        }
    }

    // MARK: The one switch

    /// Why files can't be read here, or nil when they can.
    var namingProblem: String? { Writer.macProblem }
    var naming: Rule? { let downloads = home.appendingPathComponent("Downloads").path; return state.rules.first { $0.action == .name && $0.folders.contains { $0.path == downloads } } }
    /// Names new downloads by what's in them. It's an ordinary rule, made without a sentence. Off pauses it, and nothing that's there already is touched.
    func nameDownloads(_ on: Bool) {
        if let naming { if naming.isPaused == on { toggle(naming) }; return }
        guard on, !isSaving else { return }
        isSaving = true; note = nil; let runner = runner, rule = Rule(words: "name my downloads by what’s in them", name: "Name downloads", folders: [home.appendingPathComponent("Downloads", isDirectory: true)], action: .name)
        Task { do { try await runner.keep(rule) } catch { note = error.localizedDescription }; isSaving = false; await refresh() }
    }

    // MARK: Living with them

    func toggle(_ rule: Rule) { let runner = runner; Task { if rule.isPaused { await runner.resume(rule.id) } else { await runner.pause(rule.id) } } }
    func remove(_ rule: Rule) { if draft?.rule.id == rule.id { cancel() }; let runner = runner; Task { await runner.remove(rule.id) } }
    func answer(_ question: RuleQuestion, _ folder: URL?) {
        let runner = runner
        Task { do { try await runner.answer(question.id, folder) } catch { note = error.localizedDescription; tell?(.trouble(question.name, error.localizedDescription)) }; await refresh() }
    }
    func choose(for question: RuleQuestion) { if let url = pick("Move Here", from: home) { answer(question, url) } }
    func undo(_ some: [RuleDeed]) {
        let runner = runner
        Task {
            let back = await runner.undo(some); await refresh()
            if let left = back.left.first { note = "\((left.path as NSString).lastPathComponent): \(left.why)"; tell?(.trouble("Not everything could be put back", note ?? "")) }
            else { tell?(.back(some.count == 1 ? some[0].isRename ? "It’s called \(some[0].name) again" : "\(some[0].name) is back where it was" : "\(some.count.of("change")) taken back")) }
        }
    }
    func pick(_ verb: String, from: URL) -> URL? {
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true; panel.directoryURL = from; panel.prompt = verb
        NSApp.activate(); return panel.runModal() == .OK ? panel.url : nil
    }
    /// "Documents, Leases"
    func short(_ url: URL) -> String {
        let root = home.resolvingSymlinksInPath().path + "/", path = url.resolvingSymlinksInPath().path
        return path.hasPrefix(root) ? path.dropFirst(root.count).split(separator: "/").joined(separator: " › ") : url.lastPathComponent
    }
    func rule(_ id: UUID) -> Rule? { state.rules.first { $0.id == id } }
}
