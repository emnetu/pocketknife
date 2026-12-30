import Core
import Registry
import SwiftUI

/// Organize My Mac from start to finish. Everything it does to files goes through `Organizer`, which other tools can call without this.
@MainActor final class OrganizeModel: ObservableObject {
    static let shared = OrganizeModel()
    enum State { case idle, looking(Int), asking(String), ready, moving(Int, Int), done(Organizer.Result), undoing, undone(MoveRecord.Undone), failed(String) }
    struct Answer: Equatable { let question: String, text: String, by: String? }

    @Published var state = State.idle
    /// Where to start. Nil means the home folder.
    @Published var folder: URL?
    @Published private(set) var map: FolderMap?
    @Published private(set) var plan: FolderPlan?
    @Published private(set) var settled: Settled?
    @Published private(set) var off: Set<Int> = []
    @Published private(set) var warnings: [OldPath] = []
    @Published var selected: Int?
    @Published var openBefore: Set<Int> = []
    @Published var openAfter: Set<Int> = []
    /// Names inside projects, fetched when someone opens one.
    @Published private(set) var inside: [Int: [String]] = [:]
    @Published private(set) var wishes: [String] = []
    @Published private(set) var answers: [Int: Answer] = [:]
    @Published private(set) var answering: Int?
    @Published private(set) var last: MoveRecord?
    @Published var note: String?
    @Published var isConfirming = false

    /// Checks point these at folders they made. The app itself never changes them.
    var home = URL.homeDirectory, limits = Limits.standard, logs = MoveLog.place, trash: (@Sendable (URL) throws -> URL)?
    private var task: Task<Void, Never>?, settling: Task<Void, Never>?, asked: Task<Void, Never>?
    private let brake = Brake()

    var start: URL { folder ?? home }
    var isHome: Bool { folder == nil || folder?.standardizedFileURL.path == home.standardizedFileURL.path }
    var startName: String { isHome ? "your home folder" : "“\(start.lastPathComponent)”" }
    var isBusy: Bool { switch state { case .moving, .undoing: true; default: false } }

    func check() { let logs = logs; Task { last = await Task.detached { Organizer.last(in: logs) }.value } }

    /// Reads the folders, then plans. With a provider, only after someone pressed the button that says what it sends.
    func look(with provider: AIProvider?) {
        guard !isBusy else { return }
        clear(); state = .looking(0)
        let start = start, home = home, limits = limits
        task = Task {
            do {
                let map = try await FolderMap.read(start, home: home, limits: limits) { n in Task { @MainActor in if case .looking = self.state { self.state = .looking(n) } } }
                try Task.checkCancellation()
                self.map = map
                await make(map, provider)
            } catch is CancellationError { state = .idle } catch { if !Task.isCancelled { state = .failed(error.localizedDescription) } }
        }
    }
    /// Plans again for the same folders, with a note or with a provider that wasn't asked before.
    func again(with provider: AIProvider?, wish: String = "") {
        guard let map, !isBusy else { return }
        let wish = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        if provider == nil, !wish.isEmpty, !LocalPlan.understands(wish, on: map) {
            note = "Without AI, a note can only name folders to leave alone, such as “keep my Desktop as it is”."; return
        }
        // What was unticked stays unticked, whatever the next plan says.
        let kept = off.sorted().prefix(20).filter { map.holds($0) && map[$0].isFolder }.map { "Leave “\(map[$0].name)” alone" }
        for text in kept + [wish] where !text.isEmpty && !wishes.contains(text) { wishes.append(text) }
        task?.cancel(); task = Task { await make(map, provider, earlier: plan) }
    }
    func drop(_ wish: String, with provider: AIProvider?) { wishes.removeAll { $0 == wish }; again(with: provider) }

    private func make(_ map: FolderMap, _ provider: AIProvider?, earlier: FolderPlan? = nil) async {
        var made: FolderPlan?; note = nil
        let before = plan
        if let provider {
            state = .asking(provider.name)
            do { made = try await FolderPlanner.plan(map, wishes: wishes, earlier: earlier, provider: provider) }
            catch {
                if Task.isCancelled || error is CancellationError { state = before == nil ? .idle : .ready; return }
                if before != nil { note = "\(error.localizedDescription) The plan is as it was."; state = .ready; return }
                note = "\(error.localizedDescription) So this plan follows simple rules on this Mac."
            }
            if Task.isCancelled { state = before == nil ? .idle : .ready; return }
        }
        let wishes = wishes
        let done: FolderPlan
        if let made { done = made } else { done = await Task.detached { LocalPlan.make(for: map, wishes: wishes) }.value }
        plan = done; off = []; answers = [:]; selected = nil; inside = [:]; settled = nil
        await settle(opening: true)
        state = .ready
    }

    func toggle(_ id: Int) { if off.remove(id) == nil { off.insert(id) }; settling?.cancel(); settling = Task { await settle() } }
    func tickAll(_ on: Bool) { off = on ? [] : Set(plan?.changes.map(\.id) ?? []); settling?.cancel(); settling = Task { await settle() } }
    private func settle(opening: Bool = false) async {
        guard let map, let plan else { return }
        let off = off, made = await Task.detached { plan.settled(on: map, without: off) }.value
        guard !Task.isCancelled || opening else { return }
        settled = made
        var before = openBefore, after = openAfter
        for change in plan.changes { var at = map[change.id].parent; while let i = at { before.insert(i); at = map[i].parent } }
        for (id, node) in made.nodes where node.isMoved || node.was != nil || id < 0 || plan.changes.contains(where: { $0.id == id }) { var at = node.parent; while let i = at { after.insert(i); at = made.nodes[i]?.parent } }
        if opening || !after.isSubset(of: openAfter) { openAfter = after }
        if opening { openBefore = before }
        let home = home; settling = Task { let found = await OldPaths.find(map, made, home: home); if !Task.isCancelled { warnings = found } }
    }

    /// Picks one thing and makes sure it can be seen in both trees. Picking it again lets go.
    func pick(_ id: Int) {
        guard selected != id else { selected = nil; return }
        if let map, map.holds(id) { var at = map[id].parent; while let i = at { openBefore.insert(i); at = map[i].parent } }
        if let settled { var at = settled.nodes[id]?.parent; while let i = at { openAfter.insert(i); at = settled.nodes[i]?.parent } }
        selected = id
    }
    func reveal(_ id: Int) { if let map, map.holds(id), map[id].isWhole, inside[id] == nil { inside[id] = []; Task { inside[id] = await Task.detached { map.names(in: id) }.value } } }

    /// Goes to a provider only when a provider made the plan. Otherwise the app says what it knows itself.
    func ask(_ question: String, about id: Int, with provider: AIProvider?) {
        guard let map, let plan, let settled, !question.isEmpty else { return }
        let local = Answer(question: question, text: FolderPlanner.answer(about: id, map, plan, settled), by: nil)
        guard plan.by != nil, let provider else { answers[id] = local; return }
        asked?.cancel(); answering = id
        asked = Task {
            do { let text = try await FolderPlanner.answer(question, about: id, map, plan, settled, provider: provider); guard !Task.isCancelled else { return }; answers[id] = Answer(question: question, text: text, by: provider.name) }
            catch { guard !Task.isCancelled else { return }; answers[id] = Answer(question: question, text: "\(error.localizedDescription) Here’s what the app knows: \(local.text)", by: nil) }
            answering = nil
        }
    }

    /// Only the button in the confirmation calls this.
    func apply() {
        guard let map, let settled, case .ready = state, settled.count + settled.made > 0 else { return }
        isConfirming = false; brake.isOn = false; state = .moving(0, settled.steps.count)
        let organizer = Organizer(map, logs: logs, trash: trash), brake = brake
        Task {
            do {
                let result = try await organizer.apply(settled, progress: { n, all in Task { @MainActor in if case .moving = self.state { self.state = .moving(n, all) } } }, stop: { brake.isOn })
                last = result.record; state = .done(result)
            } catch { state = .failed(error.localizedDescription) }
        }
    }
    func undo() {
        guard let record = last, !isBusy else { return }
        state = .undoing
        Task { let back = await record.undo(); state = .undone(back); check() }
    }
    func stop() { if case .moving = state { brake.isOn = true } else { task?.cancel(); if case .looking = state { state = .idle } } }
    func startOver() { guard !isBusy else { return }; task?.cancel(); clear(); state = .idle; check() }
    private func clear() { settling?.cancel(); asked?.cancel(); map = nil; plan = nil; settled = nil; off = []; warnings = []; selected = nil; openBefore = []; openAfter = []; inside = [:]; wishes = []; answers = [:]; answering = nil; note = nil; isConfirming = false }
}

/// Pressed on one thread, read on another.
private final class Brake: @unchecked Sendable {
    private let lock = NSLock(); private var on = false
    var isOn: Bool { get { lock.withLock { on } } set { lock.withLock { on = newValue } } }
}
