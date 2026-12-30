import AppKit
import Core
import SwiftUI

/// Keeps an eye on what slows the Mac: a look every half minute while the app lives in the menu bar, and more often while someone is watching.
@MainActor final class SlowModel: ObservableObject {
    static let shared = SlowModel()
    enum Step: Equatable { case idle, quitting, done(Quitter.Outcome, before: MacLoad, after: MacLoad) }
    @Published private(set) var list: [Running] = []
    @Published private(set) var diagnosis = Diagnosis()
    @Published private(set) var load = ProcessReader.load()
    @Published private(set) var opening = ""
    /// The first look is in, and the second, which tells what's working from what's idle.
    @Published private(set) var isReady = false
    @Published var step = Step.idle
    /// The provider that's explaining, while it does, and the one that has.
    @Published private(set) var asking: String?
    @Published private(set) var answer: SlowAI.Answer?
    /// The leftovers the provider's sentence was about.
    private var foundAbout: Set<String> = []
    /// What the provider found, while the same things are still there to quit.
    var finding: String? { answer.flatMap { $0.finding.isEmpty || foundAbout != Set(chosen.map(\.id)) ? nil : $0.finding } }
    @Published var problem: String?
    /// The whole list rather than the summary. The card in the menu bar panel opens straight to it.
    @Published var showsList = false
    /// Leftovers someone wants to keep, and quiet ones they want gone. Everything else follows the list.
    @Published private var kept: Set<String> = []
    @Published private var added: Set<String> = []

    private var watch = LoadWatch(), watching = Date.now, used: [String: Date] = [:], quit: [String: Date] = [:], front: String?
    private var timer: Timer?, pressure: DispatchSourceMemoryPressure?, watchers: [NSObjectProtocol] = [], viewers = 0, looks = 0
    private var looking: Task<Void, Never>?, question: Task<Void, Never>?
    /// Checks and pictures may only see and quit what they started themselves.
    struct Rehearsal { var pids: Set<Int32> = [], later: TimeInterval = 0, open: Set<String> = [] }
    var rehearsal: Rehearsal? = Finders.fixture == nil ? nil : Rehearsal()
    private var isStaged = false

    // MARK: Watching

    func start() {
        guard watchers.isEmpty else { return }
        watching = .now
        let center = NSWorkspace.shared.notificationCenter
        note(NSWorkspace.shared.frontmostApplication)
        func app(_ note: Notification) -> NSRunningApplication? { note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
        watchers = [
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in let a = app(n); MainActor.assumeIsolated { self?.note(a) } },
            center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in let place = app(n)?.bundleURL?.path; MainActor.assumeIsolated { if let place { self?.quit[place] = .now } } },
            center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in let place = app(n)?.bundleURL?.path; MainActor.assumeIsolated { if let place { self?.quit[place] = nil } } },
        ]
        // macOS says when memory gets tight, so the card is there without waiting for the next look.
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.look() } }
        source.activate(); pressure = source
        look(); pace()
    }
    private func note(_ app: NSRunningApplication?) {
        // Leaving an app is the last moment it was used.
        if let front { used[front] = .now }
        // This app coming forward doesn't change what someone is working in.
        guard let app, app.processIdentifier != getpid(), let place = app.bundleURL?.path else { return }
        used[place] = .now; front = place
    }
    private func pace() {
        timer?.invalidate()
        guard !watchers.isEmpty || viewers > 0, !isStaged else { return }
        // Nothing can be said until the second look, so that one comes soon even when only Home is open.
        let every: TimeInterval = looks < 2 ? 2 : viewers > 0 ? (looks < 3 ? 2 : 5) : ProcessInfo.processInfo.isLowPowerModeEnabled ? 60 : 30
        let next = Timer(timeInterval: every, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.look(); self?.pace() } }
        next.tolerance = every / 4; RunLoop.main.add(next, forMode: .common); timer = next
    }
    func appear() { viewers += 1; look(); pace() }
    func disappear() { viewers = max(0, viewers - 1); if viewers == 0 { showsList = false }; pace() }

    private func surroundings() -> Surroundings {
        var a = Surroundings(); a.watching = watching; a.apps = Surroundings.running(); a.used = used; a.quit = quit
        a.front = NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == getpid() ? nil : $0.bundleURL?.path } ?? front
        return a
    }
    func look() { guard looking == nil, !isStaged else { return }; looking = Task { _ = await fresh(); looking = nil } }

    /// Everything as it is this moment.
    private func fresh() async -> [Running] {
        var around = surroundings()
        if let rehearsal { around.apps = []; around.open = rehearsal.open }
        let (found, watch) = await Surroundings.look(around, watch, only: rehearsal?.pids, later: rehearsal?.later ?? 0)
        guard !isStaged else { return [] }
        self.watch = watch; looks += 1; load = ProcessReader.load()
        list = answer.map { SlowAI.apply($0, to: found) } ?? found
        diagnosis = watch.diagnose(list); opening = Sorting.opening(around); isReady = looks > 1
        return found
    }

    // MARK: Choosing

    var chosen: [Running] { list.filter(isChosen) }
    func isChosen(_ one: Running) -> Bool { one.group == .leftover ? !kept.contains(one.id) : one.group == .idle && added.contains(one.id) }
    func choose(_ one: Running, _ on: Bool) {
        if one.group == .leftover { if on { kept.remove(one.id) } else { kept.insert(one.id) } }
        else if one.group == .idle { if on { added.insert(one.id) } else { added.remove(one.id) } }
    }
    func processor(_ one: Running) -> Double? { watch.processor(one.members.map(\.key)) }
    func graphics(_ one: Running) -> Double? { watch.graphics(one.members.map(\.key)) }

    // MARK: Acting

    func freeUp() { end(chosen) }
    /// Someone has said yes to this one by itself.
    func quitOne(_ one: Running) { end([one]) }
    private func end(_ these: [Running]) {
        guard step != .quitting, !these.isEmpty, !isStaged else { return }
        step = .quitting; problem = nil
        let quitter: Quitter = if let pids = rehearsal?.pids { Quitter(patience: 2, slowPatience: 2) { pids.contains($0) } } else { Quitter() }
        Task {
            let before = ProcessReader.load()
            let outcome = await quitter.quit(these) { await self.fresh() }
            // macOS takes a moment to hand memory back.
            try? await Task.sleep(for: .seconds(2))
            _ = await fresh()
            added.subtract(these.map(\.id))
            step = .done(outcome, before: before, after: load)
        }
    }

    func explain(with provider: AIProvider) {
        guard asking == nil else { return }
        asking = provider.name; problem = nil
        let list = list
        question = Task {
            defer { asking = nil }
            do { let said = try await SlowAI.ask(list, provider: provider); try Task.checkCancellation(); answer = said; self.list = SlowAI.apply(said, to: self.list); foundAbout = Set(chosen.map(\.id)) }
            catch is CancellationError {} catch { problem = "\(error.localizedDescription) The list is as it was." }
        }
    }
    func stopAsking() { question?.cancel(); asking = nil }

    #if DEBUG
    /// Made-up programs, for pictures.
    func stage(_ list: [Running], _ diagnosis: Diagnosis, _ load: MacLoad, opening: String, step: Step = .idle, by: String? = nil) {
        isStaged = true; timer?.invalidate(); self.list = list; self.diagnosis = diagnosis; self.load = load; self.opening = opening; self.step = step; isReady = true; problem = nil; kept = []; added = []
        answer = by.map { SlowAI.Answer(by: $0, finding: "Left from two closed projects and a finished agent run.") }; foundAbout = Set(chosen.map(\.id))
    }
    func unstage() { isStaged = false; showsList = false; list = []; diagnosis = .init(); step = .idle; answer = nil; looks = 0; isReady = false; watch = LoadWatch(); kept = []; added = []; load = ProcessReader.load() }
    #endif
}
