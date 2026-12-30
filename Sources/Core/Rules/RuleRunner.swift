import Foundation
import Network
import Registry

/// Watches the folders, waits until each new thing is whole, and does what the rules say. It all happens inside the app: nothing is installed, and nothing runs when Pocketknife is closed.
public actor RuleRunner {
    public struct Setup: Sendable {
        /// Where the rules and their log of moves are kept.
        public var place: URL
        public var home: URL, limits: Limits
        /// How long the copy that waits lets pass before it looks again.
        public var retry: Double = 5
        /// Only tests and checks change these two.
        public var trash: (@Sendable (URL) throws -> URL)?
        public var inUse: @Sendable () -> OpenFiles
        /// Who judges, for rules that need it. Nil means plain rules on this Mac.
        public var provider: @Sendable () async -> AIProvider?
        /// Whether there's a network at all. Without one, nothing is asked and nothing counts as a failure.
        public var isOnline: @Sendable () -> Bool = { Online.now }
        /// How many seconds something has to stay exactly the same before it counts as finished.
        public var quietFile = 3.0, quietFolder = 8.0
        public init(place: URL = RuleRunner.place, home: URL = .homeDirectory, limits: Limits = .standard, trash: (@Sendable (URL) throws -> URL)? = nil,
                    inUse: @escaping @Sendable () -> OpenFiles = { OpenFiles.now() }, provider: @escaping @Sendable () async -> AIProvider? = { nil }) {
            self.place = place; self.home = home; self.limits = limits; self.trash = trash; self.inUse = inUse; self.provider = provider
        }
    }
    public static var place: URL { URL.applicationSupportDirectory.appending(path: "Pocketknife/Rules", directoryHint: .isDirectory) }

    public struct State: Equatable, Sendable {
        public var rules: [Rule] = [], questions: [RuleQuestion] = []
        /// What's still on its way in, and why it's being waited for.
        public var waiting: [Waiting] = []
        /// The saved rules couldn't be read. They're left as they are, and nothing runs.
        public var trouble: String?
        public init() {}
    }
    public struct Waiting: Equatable, Sendable { public let url: URL, why: String }
    public enum News: Sendable { case did([RuleDeed]), asks(RuleQuestion), failed(rule: String, item: String, why: String), paused(Rule) }

    private struct Pending { var item: Arrival, print: UInt64, since: Date, looks = 0, isRetry = false, notBefore = Date.distantPast, why = "Making sure it’s finished" }

    let setup: Setup, hands: RuleHands, file: URL
    private var book = RuleBook(), pending: [String: Pending] = [:], trouble: String?
    private var onChange: (@Sendable (State) -> Void)?, onNews: (@Sendable (News) -> Void)?
    private var watch: FolderWatch?, loop: Task<Void, Never>?, nap: Task<Void, Never>?, asking: [UUID: (tries: Int, until: Date)] = [:], again = false, isStepping = false, isOpen = false, lock: Int32 = -1
    /// Waiting means another copy may be running the rules, so this one changes nothing. Busy counts what's being done to files right now.
    private var isWaiting = false, isStopped = false, busy = 0, retry: Task<Void, Never>?

    public init(_ setup: Setup = Setup()) {
        self.setup = setup; file = setup.place.appendingPathComponent("rules.json")
        hands = RuleHands(logs: setup.place.appendingPathComponent("Moves", isDirectory: true), home: setup.home, limits: setup.limits, trash: setup.trash)
    }

    // MARK: Starting and stopping

    public func listen(change: @escaping @Sendable (State) -> Void, news: @escaping @Sendable (News) -> Void) { onChange = change; onNews = news }

    func open() {
        guard !isOpen else { return }
        isOpen = true
        do { book = try RuleBook.read(file); book.tidy(now: .now) } catch { trouble = "Your rules couldn’t be read, so none of them are running. They’re still in \(file.path)." }
        for (i, record) in MoveRecord.all(tool: RuleHands.tool, in: hands.logs).enumerated() where i >= 200 || record.date < .now - 30 * 86_400 { record.forget() }
    }
    /// Reads the rules and starts watching. What arrived while the app was closed is caught up on.
    /// Two copies of the app never run the same rules at once. The second waits until the first has quit, and touches nothing until then.
    public func start() {
        isStopped = false
        guard watch == nil, retry == nil else { return }
        if let why = takeLock() {
            open(); isWaiting = true; trouble = why; tell()
            retry = Task { [weak self, setup] in try? await Task.sleep(for: .seconds(setup.retry)); if !Task.isCancelled { await self?.takeOver() } }
            return
        }
        isWaiting = false; open(); tell()
        guard trouble == nil else { return }
        watch = FolderWatch { [weak self] in Task { await self?.wake() } }
        rewatch(); wake()
    }
    /// Nothing new is begun. The lock goes once what's being done is done.
    public func stop() { isStopped = true; quiet(); if busy == 0 { letGo() } }
    private func quiet() { watch?.stop(); watch = nil; loop?.cancel(); nap?.cancel(); loop = nil; retry?.cancel(); retry = nil }
    private func letGo() { if lock >= 0 { close(lock); lock = -1 } }
    private func begin() { busy += 1 }
    private func end() { busy -= 1; if busy == 0, isStopped { letGo() } }
    /// Reads everything again, since another copy may have changed it.
    private func takeOver() { retry = nil; guard watch == nil, !isStopped else { return }; isOpen = false; trouble = nil; book = RuleBook(); pending = [:]; start() }
    /// Nil when the lock is this copy's, or why it isn't.
    private func takeLock() -> String? {
        guard lock < 0 else { return nil }
        try? FileManager.default.createDirectory(at: setup.place, withIntermediateDirectories: true)
        lock = Darwin.open(lockFile, O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
        let error = errno
        if lock >= 0 { return nil }
        return error == EWOULDBLOCK ? "Another copy of Pocketknife is open and runs your rules. This one takes over when it quits." : "Your rules couldn’t start: \(String(cString: strerror(error))). Pocketknife keeps trying."
    }
    private var lockFile: String { setup.place.appendingPathComponent("running").path }
    /// A lock on a file that's been deleted keeps nobody out, because the next copy makes a new one.
    private var ownsLock: Bool {
        guard lock >= 0 else { return !isWaiting }
        var mine = stat(), there = stat()
        return fstat(lock, &mine) == 0 && stat(lockFile, &there) == 0 && mine.st_ino == there.st_ino && mine.st_dev == there.st_dev
    }

    private var active: [Rule] { trouble == nil ? book.rules.filter { !$0.isPaused } : [] }
    private func rewatch() { watch?.watch(Array(Set(active.flatMap(\.folders)))) }
    private func wake() {
        again = true; nap?.cancel()
        guard loop == nil, watch != nil else { return }
        loop = Task {
            while !Task.isCancelled {
                again = false
                let wait = await step()
                if again { try? await Task.sleep(for: .milliseconds(300)); continue }
                guard let wait else { break }
                let rest = Task { _ = try? await Task.sleep(for: .seconds(wait)) }; nap = rest; await rest.value
            }
            if !Task.isCancelled { loop = nil }
        }
    }
    private func save() { guard trouble == nil, ownsLock else { return }; try? book.write(file); tell() }
    private func tell() { onChange?(state) }
    public var state: State {
        var state = State(); state.rules = book.rules; state.questions = book.questions; state.trouble = trouble
        state.waiting = pending.values.sorted { $0.item.name < $1.item.name }.map { Waiting(url: $0.item.url, why: $0.why) }; return state
    }

    // MARK: Changing rules

    /// Whether a folder may be watched or moved into. Throws a sentence the person can act on.
    public func check(_ rule: Rule) throws {
        guard !rule.folders.isEmpty else { throw Problem("Pick at least one folder to watch.") }
        for folder in rule.folders {
            _ = try FolderMap.start(folder, home: setup.home)
            guard folder.resolvingSymlinksInPath().path != setup.home.resolvingSymlinksInPath().path else { throw Problem("Your whole home folder is too much to watch. Pick a folder in it, such as Downloads.") }
            if let why = setup.limits.refusal(into: folder) { throw Problem("“\(folder.lastPathComponent)” can’t be watched. \(why)") }
        }
        switch rule.action {
        case .move(let to, let makes):
            if MoveLog.exists(to) {
                if to.resolvingSymlinksInPath().path != setup.home.resolvingSymlinksInPath().path { _ = try FolderMap.start(to, home: setup.home) }
                if let why = setup.limits.refusal(into: to) { throw Problem("Nothing can go into “\(to.lastPathComponent)”. \(why)") }
                if rule.folders.contains(where: { $0.resolvingSymlinksInPath().path == to.resolvingSymlinksInPath().path }) { throw Problem("“\(to.lastPathComponent)” is the folder it watches, so there’s nothing to move.") }
                for folder in rule.folders { var a = stat(), b = stat(); if stat(folder.path, &a) == 0, stat(to.path, &b) == 0, a.st_dev != b.st_dev { throw Problem("“\(to.lastPathComponent)” is on another disk. Rules only move things on the same one.") } }
            } else {
                guard makes, PlanCheck.problem(to.lastPathComponent) == nil else { throw Problem("The folder “\(to.lastPathComponent)” isn’t there.") }
                if let why = setup.limits.refusal(into: to.deletingLastPathComponent()) { throw Problem("“\(to.lastPathComponent)” can’t be made there. \(why)") }
            }
        case .tool(let id, let settings, _):
            guard let tool = Rule.usable.first(where: { $0.id == id }), (try? tool.checked(settings)) != nil else { throw Problem("That tool can’t run by itself.") }
        case .name:
            if let why = Writer.macProblem { throw Problem("Reading files to name them uses Apple’s model on this Mac. \(why)") }
            for folder in rule.folders { if RuleHands.project(around: folder, home: setup.home) != nil { throw Problem("“\(folder.lastPathComponent)” is part of a project. Names in a project matter to it, so rules don’t change them.") } }
        case .sort:
            var home = stat(); guard stat(setup.home.path, &home) == 0 else { throw Problem("Your home folder can’t be found.") }
            for folder in rule.folders { var info = stat(); if stat(folder.path, &info) == 0, info.st_dev != home.st_dev { throw Problem("“\(folder.lastPathComponent)” is on another disk. Rules only move things on the same one.") } }
        }
    }

    /// Turns a rule on, or saves changes to one. What's in its folders now stays as it is, except the rows the person said yes to.
    public func keep(_ rule: Rule, doing rows: [Rehearsed.Row] = []) async throws {
        open(); if let trouble { throw Problem(trouble) }
        try check(rule)
        var rule = rule; rule.failures = 0; rule.trouble = nil; rule.isPaused = false
        let watched = Set(active.filter { $0.id != rule.id }.flatMap(\.folders).map(\.path))
        if let i = book.rules.firstIndex(where: { $0.id == rule.id }) { rule.choices = book.rules[i].choices; rule.count = book.rules[i].count; book.rules[i] = rule } else { book.rules.insert(rule, at: 0) }
        for folder in rule.folders where !watched.contains(folder.path) { note(folder) }
        book.questions.removeAll { $0.rule == rule.id }; book.stuck[rule.id] = nil
        save(); rewatch(); wake()
        await perform(rows, for: rule.id)
    }
    /// Does to what's already there exactly what the preview showed. Anything that changed since is left.
    public func carry(out rows: [Rehearsed.Row], for id: UUID) async { await perform(rows, for: id); save() }
    public func pause(_ id: UUID) { guard !isWaiting else { tell(); return }; change(id) { $0.isPaused = true; $0.trouble = nil }; book.stuck[id] = nil; save(); rewatch() }
    public func resume(_ id: UUID) {
        guard !isWaiting else { tell(); return }
        guard let rule = book.rules.first(where: { $0.id == id }), rule.isPaused else { return }
        let watched = Set(active.flatMap(\.folders).map(\.path))
        // Paused by hand, what came in meanwhile is left alone. Paused by itself, it catches up.
        if rule.trouble == nil { for folder in rule.folders where !watched.contains(folder.path) { note(folder) } }
        for path in book.stuck.removeValue(forKey: id) ?? [] { let url = URL(fileURLWithPath: path); if let item = Arrival(url) { forget(url); pending[url.path] = Pending(item: item, print: item.fingerprint(), since: .now, isRetry: true) } }
        asking[id] = nil; change(id) { $0.isPaused = false; $0.trouble = nil; $0.failures = 0 }
        save(); rewatch(); wake()
    }
    /// Takes the rule away. What it did stays done, and can still be undone from the list.
    public func remove(_ id: UUID) { guard !isWaiting else { tell(); return }; book.rules.removeAll { $0.id == id }; book.questions.removeAll { $0.rule == id }; book.stuck[id] = nil; save(); rewatch() }
    private func change(_ id: UUID, _ edit: (inout Rule) -> Void) { if let i = book.rules.firstIndex(where: { $0.id == id }) { edit(&book.rules[i]) } }

    // MARK: What it did

    public func deeds(_ most: Int = 50) -> [RuleDeed] { MoveRecord.all(tool: RuleHands.tool, in: hands.logs).prefix(most).map(RuleDeed.init) }
    /// Puts everything back, and leaves it alone from then on.
    public func undo(_ deeds: [RuleDeed]) -> MoveRecord.Undone {
        var all = MoveRecord.Undone()
        // The copy that runs the rules wouldn't know, and could do it all again.
        if isWaiting { all.left = deeds.map { .init(path: $0.record.whereabouts.first?.path ?? $0.name, why: trouble ?? "") }; return all }
        // What another rule did with the result since goes back too, or the first step couldn't be exact.
        var deeds = deeds, places = Set(deeds.flatMap { $0.record.whereabouts.map(\.path) })
        for later in self.deeds(200).reversed() where !later.isUndone && !deeds.contains(where: { $0.id == later.id }) {
            guard deeds.contains(where: { $0.date <= later.date }), later.record.sources.contains(where: places.contains) else { continue }
            deeds.append(later); places.formUnion(later.record.whereabouts.map(\.path))
        }
        // The last one first, so each folder gets back the date it had before.
        for deed in deeds.sorted(by: { $0.date > $1.date }) where !deed.isUndone {
            for url in deed.record.whereabouts { if let mark = Arrival.mark(of: url) { book.touched[mark, default: .init()].isLeft = true } }
            let one = deed.record.back(setup.trash)
            all.back += one.back; all.left += one.left; all.kept += one.kept
        }
        save(); wake()
        return all
    }

    /// The answer to a question. Nil leaves it where it is.
    public func answer(_ id: UUID, _ folder: URL?) async throws {
        if isWaiting { throw Problem(trouble ?? "") }
        guard let asked = book.questions.first(where: { $0.id == id }) else { return }
        book.questions.removeAll { $0.id == id }; defer { save() }
        guard let item = Arrival(asked.url), item.mark == asked.mark else { throw Problem("“\(asked.name)” isn’t where it was, so nothing was moved.") }
        change(asked.rule) { rule in
            rule.choices.append(.init(name: item.name, kind: RulePicker.kind(item), ending: item.isFolder ? "" : item.url.pathExtension.lowercased(), to: folder)); rule.choices = rule.choices.suffix(40)
        }
        guard let folder else { return }
        if let program = setup.inUse().user(of: item.url) { book.questions.append(asked); throw Problem("\(program) is using “\(asked.name)”. Close it there first.") }
        do {
            let record = try hands.move(item, to: folder)
            after(record, item, by: asked.rule); onNews?(.did([RuleDeed(record: record)]))
        } catch is RuleHands.Nothing {} catch { throw Problem(error.localizedDescription) }
    }

    // MARK: What it would do

    /// What the rule would do to what's already there. Nothing is moved or made.
    public func rehearse(_ rule: Rule, most: Int = 40) async throws -> Rehearsed {
        open(); try check(rule)
        var items: [Arrival] = []
        for folder in rule.folders {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { throw Problem("macOS didn’t let \(folder.lastPathComponent) be looked at.") }
            let all = Set(names), users = OpenFiles(paths: [])
            items += names.compactMap { Arrival(folder.appendingPathComponent($0)) }.filter { rule.takes($0) && !$0.isInCloud && $0.unfinishedWork(beside: all, inUse: users) == nil && setup.limits.refusal($0.url.path, folders: true) == nil }
        }
        items.sort { $0.changed > $1.changed }
        let some = Array(items.prefix(rule.isFixed ? 500 : most)), provider = rule.isFixed ? nil : await setup.provider()
        if rule.action == .name {
            // Reading takes a second or two for each, so only the latest few are read. The rest aren't shown, because nobody looked.
            var rows: [Rehearsed.Row] = [], read = 0, more = 0
            for item in items {
                try Task.checkCancellation()
                if NameIdeas.says(item.url.stem) { if rows.count < most { rows.append(.init(item: item, outcome: .stays("Its name already says what it is."))) }; continue }
                guard read < 10 else { more += 1; continue }
                read += 1; let name = try await RuleHands.idea(for: item)
                rows.append(.init(item: item, outcome: name.map { .renames(RuleHands.free(item.url.pathExtension.isEmpty ? $0 : "\($0).\(item.url.pathExtension)", isFolder: false, in: item.url.deletingLastPathComponent()).lastPathComponent) } ?? .stays("It isn’t clear what’s in it.")))
            }
            return Rehearsed(rows: rows.filter(\.acts) + rows.filter { !$0.acts }, more: more, by: nil)
        }
        let outcomes: [Rehearsed.Outcome]
        switch rule.action {
        case .move(let to, _): outcomes = some.map { $0.url.deletingLastPathComponent().path == to.path ? .stays("") : .moves(to, "") }
        case .tool(let id, let settings, _): outcomes = some.map { _ in .becomes(settings["format"]?.text.flatMap(Format.init)?.fileExtension ?? Tools.find(id)?.name ?? "") }
        case .name: outcomes = []
        case .sort:
            outcomes = some.isEmpty ? [] : try await RulePicker.pick(some, rule: rule, map: await map(), provider: provider).map { pick in
                switch pick { case .into(let to, let why): .moves(to, why); case .stays(let why): .stays(why); case .unsure(let guesses, let why): .asks(guesses, why) }
            }
        }
        return Rehearsed(rows: zip(some, outcomes).map { Rehearsed.Row(item: $0, outcome: $1, by: provider?.name) }, more: items.count - some.count, by: provider?.name)
    }
    private func map() async throws -> FolderMap { try await FolderMap.read(setup.home, home: setup.home, limits: setup.limits, weighing: false) }

    private func perform(_ rows: [Rehearsed.Row], for id: UUID) async {
        guard !isWaiting else { return }
        begin(); defer { end() }
        var done: [RuleDeed] = []
        for row in rows {
            guard let rule = book.rules.first(where: { $0.id == id }), !rule.isPaused else { break }
            guard let now = Arrival(row.item.url), now.mark == row.item.mark, now.size == row.item.size, now.changed == row.item.changed, setup.inUse().user(of: now.url) == nil else { continue }
            switch (row.outcome, rule.action) {
            case (.moves(let to, _), .move), (.moves(let to, _), .sort): done += await act(rule, now) { try self.hands.move(now, to: to, makes: rule.makes, by: row.by) }
            case (.renames(let name), .name): done += await act(rule, now) { try self.hands.rename(now, to: (name as NSString).deletingPathExtension) }
            case (.becomes, .tool(let tool, let settings, let replaces)): done += await use(rule, tool, settings, replaces, now)
            default: continue
            }
        }
        if !done.isEmpty { onNews?(.did(done)) }
    }

    // MARK: One round

    /// Remembers what's in a folder now, so it isn't taken for new.
    private func note(_ folder: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        book.seen[folder.path] = Dictionary(uniqueKeysWithValues: names.filter { !Arrival.isLeftOut($0) }.compactMap { name in Arrival.mark(of: folder.appendingPathComponent(name)).map { (name, $0) } })
        for path in pending.keys where URL(fileURLWithPath: path).deletingLastPathComponent().path == folder.path { pending[path] = nil }
    }
    private func forget(_ url: URL) { book.seen[url.deletingLastPathComponent().path]?[url.lastPathComponent] = nil }
    /// It's dealt with, whatever came of it.
    private func settle(_ item: Arrival) {
        pending[item.url.path] = nil
        if Arrival.mark(of: item.url) == item.mark { book.seen[item.url.deletingLastPathComponent().path, default: [:]][item.name] = item.mark }
    }

    /// Looks once and does what can be done. Returns how long to wait before the next look, or nil when there's nothing to wait for.
    @discardableResult func step(now: Date = .now) async -> Double? {
        guard !isStepping else { again = true; return nil }
        guard !isWaiting else { return nil }
        // Someone deleted the lock. Taking a new one works only if no other copy has.
        if !ownsLock { quiet(); letGo(); takeOver(); return nil }
        isStepping = true; begin(); defer { isStepping = false; end() }
        let folders = Set(active.flatMap(\.folders)).sorted { $0.path < $1.path }, before = state, kept = book
        book.questions.removeAll { Arrival.mark(of: $0.url) != $0.mark }
        for folder in folders { look(folder, now) }
        pending = pending.filter { entry in folders.contains { $0.path == entry.value.item.url.deletingLastPathComponent().path } }

        // What's whole, and what still needs time.
        var ready: [Arrival] = []
        let users = pending.values.contains { $0.notBefore <= now } ? setup.inUse() : OpenFiles(paths: [])
        for (path, one) in pending where one.notBefore <= now {
            guard let item = Arrival(URL(fileURLWithPath: path)), item.mark == one.item.mark else { pending[path] = nil; continue }
            // Something kept only in iCloud isn't fetched for a rule's sake.
            if item.isInCloud { settle(item); continue }
            var next = one; next.item = item; next.looks += 1
            let print = item.fingerprint(), names = Set((try? FileManager.default.contentsOfDirectory(atPath: item.url.deletingLastPathComponent().path)) ?? [])
            if print != one.print { next.print = print; next.since = now; next.looks = 0 }
            let quiet = item.isFolder ? setup.quietFolder : setup.quietFile
            if let why = item.unfinishedWork(beside: names, inUse: users) {
                next.why = why; next.since = now
                // An empty file that stays empty was meant to be. There's nothing to judge it by, so it stays.
                if item.size == 0, !item.isFolder, now.timeIntervalSince(item.changed) > 600 { settle(item); continue }
            } else if now.timeIntervalSince(next.since) >= quiet { ready.append(item); continue }
            else { next.why = "Making sure it’s finished" }
            // The longer it takes, the less often it's looked at.
            next.notBefore = now + min(120, quiet * Double(1 + next.looks / 4)); pending[path] = next
        }
        await deal(with: ready.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, now)
        if state != before { save() } else if book != kept, trouble == nil, ownsLock { try? book.write(file) }
        return pending.values.map(\.notBefore).min().map { max(0.2, $0.timeIntervalSince(.now)) }
    }

    private func look(_ folder: URL, _ now: Date) {
        // A disk that was taken out, or a folder macOS won't show, isn't an empty folder.
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        guard let known = book.seen[folder.path] else { note(folder); return }
        let marks = Set(known.values); var seen: [String: String] = [:]
        for name in names where !Arrival.isLeftOut(name) {
            let url = folder.appendingPathComponent(name)
            guard let mark = Arrival.mark(of: url) else { continue }
            if let one = pending[url.path], one.item.mark == mark { continue }
            // The same name again is a file being saved over, and the same file under another name was renamed. Neither just arrived.
            if known[name] != nil || marks.contains(mark) { seen[name] = mark; continue }
            guard let item = Arrival(url), book.touched[mark]?.isLeft != true else { seen[name] = mark; continue }
            pending[url.path] = Pending(item: item, print: item.fingerprint(), since: now)
        }
        book.seen[folder.path] = seen
    }

    private func deal(with ready: [Arrival], _ now: Date) async {
        var toJudge: [UUID: [Arrival]] = [:], done: [RuleDeed] = []
        for item in ready {
            let here = item.url.deletingLastPathComponent().path, seen = book.touched[item.mark]?.rules ?? []
            let mine = book.rules.filter { rule in rule.folders.contains { $0.path == here } && !seen.contains(rule.id) && rule.takes(item) }
            for rule in mine where rule.isPaused && rule.trouble != nil { book.stuck[rule.id, default: []].append(item.url.path) }
            // Never something that belongs to macOS or an app, or that's locked.
            guard setup.limits.refusal(item.url.path, folders: true) == nil, !(item.isFolder && !Weight.of(item.url).libraries.isEmpty) else { settle(item); continue }
            // Put back while it was waiting for its next rule.
            if book.touched[item.mark]?.isLeft == true { settle(item); continue }
            // Naming goes first, so what comes after sees the name it ends up with. Then rules with one plain answer, and last the ones that judge.
            guard let rule = mine.first(where: { !$0.isPaused && $0.action == .name }) ?? mine.first(where: { !$0.isPaused && $0.isFixed }) ?? mine.first(where: { !$0.isPaused }) else { settle(item); continue }
            switch rule.action {
            case .move(let to, _): done += await act(rule, item) { try self.hands.move(item, to: to, makes: rule.makes) }
            case .tool(let id, let settings, let replaces): done += await use(rule, id, settings, replaces, item)
            case .sort: toJudge[rule.id, default: []].append(item)
            case .name:
                // Reading many takes a while, so each is told as it happens.
                let named = await act(rule, item) { guard let name = try await RuleHands.idea(for: item) else { throw RuleHands.Nothing() }; return try self.hands.rename(item, to: name) }
                if !named.isEmpty { onNews?(.did(named)); save() }
            }
        }
        for (id, items) in toJudge { done += await judge(id, items, now) }
        if !done.isEmpty { onNews?(.did(done)) }
    }
    private func use(_ rule: Rule, _ id: String, _ settings: SettingValues, _ replaces: Bool, _ item: Arrival) async -> [RuleDeed] {
        guard let tool = Rule.usable.first(where: { $0.id == id }) else { trip(rule.id, item, "That tool isn’t here any more.", for: true); settle(item); return [] }
        return await act(rule, item) { try await self.hands.run(tool, settings, on: item, replaces: replaces) }
    }

    /// Does one thing for one rule, and keeps count of how it went.
    private func act(_ rule: Rule, _ item: Arrival, _ work: @Sendable () async throws -> MoveRecord) async -> [RuleDeed] {
        // Whoever runs the rules next finds it as new as it was.
        guard !isStopped, ownsLock else { forget(item.url); pending[item.url.path] = nil; return [] }
        do {
            let record = try await work()
            after(record, item, by: rule.id); settle(item); passOn(record.moves.last?.to ?? item.url, item)
            return [RuleDeed(record: record)]
        } catch is RuleHands.Nothing { book.touched[item.mark, default: .init()].rules.insert(rule.id); passOn(item.url, item) }
        catch is CancellationError { pending[item.url.path] = nil }
        catch { trip(rule.id, item, error.localizedDescription, for: error is RuleHands.Stuck); settle(item) }
        return []
    }
    /// The same file, still in the folder, may be for the next rule too. It's known to be whole, so it doesn't wait again.
    private func passOn(_ url: URL, _ item: Arrival) {
        settle(item)
        guard url.deletingLastPathComponent().path == item.url.deletingLastPathComponent().path, let same = Arrival(url), same.mark == item.mark else { return }
        pending[url.path] = Pending(item: same, print: same.fingerprint(), since: .distantPast)
    }
    private func after(_ record: MoveRecord, _ item: Arrival, by id: UUID) {
        // What a rule made counts as touched by it and by every rule before it, so two rules can't pass a file back and forth.
        var touch = book.touched[item.mark] ?? .init(); touch.rules.insert(id); touch.date = .now
        for url in record.whereabouts { if let mark = Arrival.mark(of: url) { book.touched[mark] = touch } }
        book.touched[item.mark] = touch
        // It works, so what failed before was about that one file.
        book.stuck[id] = nil
        change(id) { rule in rule.failures = 0; rule.count += 1; if case .move(let to, true) = rule.action, MoveLog.exists(to) { rule.action = .move(to: to, makes: false) } }
    }
    /// Something went wrong. Three times in a row, or once if nothing could work, and the rule pauses itself and says why.
    private func trip(_ id: UUID, _ item: Arrival, _ why: String, for good: Bool) {
        // One that failed before the pause says nothing new when it fails again, unless nothing can work.
        let isRetry = pending[item.url.path]?.isRetry == true && !good
        if !isRetry { book.stuck[id, default: []].append(item.url.path) }
        change(id) { rule in
            if !isRetry { rule.failures += 1 }
            if good || rule.failures >= Rule.mostFailures { rule.isPaused = true; rule.trouble = why }
        }
        guard let rule = book.rules.first(where: { $0.id == id }) else { return }
        if rule.isPaused { onNews?(.paused(rule)); rewatch() } else { onNews?(.failed(rule: rule.name, item: item.name, why: why)) }
    }

    private func judge(_ id: UUID, _ items: [Arrival], _ now: Date) async -> [RuleDeed] {
        guard let rule = book.rules.first(where: { $0.id == id }) else { return [] }
        func hold(_ until: Date, _ why: String) { for item in items { pending[item.url.path]?.notBefore = until; pending[item.url.path]?.why = why } }
        // New files don't make it ask sooner than it said it would.
        if let last = asking[id], last.until > now { hold(last.until, "Waiting to try again"); return [] }
        let picks: [RulePicker.Pick], provider = await setup.provider()
        if provider != nil, !setup.isOnline() { hold(now + 60, "Waiting for the internet"); return [] }
        do { picks = try await RulePicker.pick(items, rule: rule, map: await map(), provider: provider) }
        catch {
            // The files are fine. It's the asking that didn't work, so they wait and it's tried again later.
            let tries = (asking[id]?.tries ?? 0) + 1, until = now + [60, 900, 3_600][min(2, tries - 1)]
            asking[id] = (tries, until); hold(until, "Waiting to try again")
            var paused: Rule?
            if tries >= Rule.mostAsks { asking[id] = nil; change(id) { rule in rule.isPaused = true; rule.trouble = error.localizedDescription; paused = rule } }
            if let paused { for item in items { book.stuck[id, default: []].append(item.url.path); settle(item) }; rewatch(); onNews?(.paused(paused)) }
            return []
        }
        var done: [RuleDeed] = []; asking[id] = nil; change(id) { $0.failures = 0 }
        for (item, pick) in zip(items, picks) {
            // Asking takes a while. The rule may be gone by now, and so may the file.
            guard book.rules.first(where: { $0.id == id })?.isPaused == false else { settle(item); continue }
            guard let same = Arrival(item.url), same.mark == item.mark, same.size == item.size, same.changed == item.changed, setup.inUse().user(of: item.url) == nil else { pending[item.url.path]?.since = now; continue }
            switch pick {
            case .into(let folder, _): done += await act(rule, item) { try self.hands.move(item, to: folder, by: provider?.name) }
            case .stays: book.touched[item.mark, default: .init()].rules.insert(id); settle(item)
            case .unsure(let guesses, let reason):
                book.touched[item.mark, default: .init()].rules.insert(id); settle(item)
                let question = RuleQuestion(id: UUID(), rule: id, url: item.url, guesses: guesses, reason: reason, date: now, mark: item.mark, by: provider?.name)
                book.questions.append(question); onNews?(.asks(question))
            }
        }
        return done
    }
}

private extension Rule { var makes: Bool { if case .move(_, let makes) = action { makes } else { false } } }

/// What a rule would do to what's already in its folders.
public struct Rehearsed: Sendable {
    public enum Outcome: Equatable, Sendable {
        case moves(URL, String), stays(String), asks([URL], String)
        /// The new ending, or the tool's name when there isn't one.
        case becomes(String)
        /// The whole new name, ending included.
        case renames(String)
    }
    public struct Row: Identifiable, Sendable {
        let item: Arrival
        public let outcome: Outcome
        /// The provider that chose, if one did.
        var by: String? = nil
        public var id: String { item.url.path }
        public var url: URL { item.url }
        public var kind: String { RulePicker.kind(item) }
        /// Whether something would happen without asking.
        public var acts: Bool { switch outcome { case .moves, .becomes, .renames: true; case .stays, .asks: false } }
    }
    public internal(set) var rows: [Row]
    /// How many there were beyond the ones looked at.
    public let more: Int
    /// Who judged. Nil when no judging was needed, or this Mac's own rules did it.
    public let by: String?
}

/// Whether this Mac has a network. Taken as yes until macOS says otherwise.
private final class Online: @unchecked Sendable {
    private static let one = Online()
    static var now: Bool { one.lock.withLock { one.isOn } }
    private let lock = NSLock(), monitor = NWPathMonitor(); private var isOn = true
    private init() {
        monitor.pathUpdateHandler = { [weak self] path in guard let self else { return }; self.lock.withLock { self.isOn = path.status == .satisfied } }
        monitor.start(queue: DispatchQueue(label: "rules.online"))
    }
}
