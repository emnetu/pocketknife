import Foundation
import Testing
@testable import Core

@Suite struct LoginItemTests {
    /// Prints what would be said about this Mac. It only looks. PK_LOOK=1
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PK_LOOK"] != nil)) func look() async {
        let start = Date.now, report = await StartupReport.look(); print("took \(Int(-start.timeIntervalSinceNow * 1000)) ms")
        for (title, list) in [("UNUSED", report.unused), ("ON", StartupReport.sort(report.kept, by: .memory)), ("OFF", report.off), ("NOT STARTED", report.notStarted)] {
            print("== \(title)"); for u in list { print("\(u.name) | \(u.item.label) | \(u.advice ?? u.note) | \(u.memory.map { "\($0 / 1_000_000) MB" } ?? "not running") | \(u.processor.map { String(format: "%.3f", $0) } ?? "-") | app \(u.app?.lastPathComponent ?? "-")") }
        }
    }

    /// Is "saved nothing since" a fair sign of not being used? For every app on this Mac whose last opening macOS does know, its files must not look older than that. Prints counts only. PK_LOOK=1
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PK_LOOK"] != nil)) func filesAgreeWithOpenings() async {
        let running = await MainActor.run { Surroundings.running() }, now = Date.now
        var known = 0, unread = 0, gaps: [Double] = [], silent = [30: 0, 60: 0, 90: 0], openGaps: [Double] = []
        for app in InstalledApp.all() {
            var item = StartupItem(label: app.bundleID, program: app.url.path, file: app.url, reach: .you, startsAtLogin: true, isOn: true); item.source = .openAtLogin
            var f = StartupFacts(now: now, item: item); f.look(running: running)
            guard let saved = f.changed else { unread += 1; continue }
            if f.isOpen { openGaps.append(now.timeIntervalSince(saved) / 86_400) }
            if let opened = f.opened { known += 1; gaps.append(max(0, opened.timeIntervalSince(saved)) / 86_400) }
            else { for d in silent.keys where now.timeIntervalSince(saved) > Double(d) * 86_400 { silent[d]! += 1 } }
        }
        print("COUNT known \(known), files unreadable or none \(unread), days files lag behind the opening: \(gaps.sorted().map { ($0 * 10).rounded() / 10 }), open now, days since a save: \(openGaps.sorted().map { ($0 * 10).rounded() / 10 }), no date and silent for more than: \(silent)")
    }
    static let printed = "gui/501 = {\n\ttype = login\n\n\tservices = {\n\t\t       0      0 \tcom.example.b\n\t\t     812      - \tcom.example.c\n\t\t     764      - \tapplication.com.example.app.1.2\n\t}\n\n\tdisabled services = {\n\t\t\"com.example.a\" => disabled\n\t\t\"com.example.b\" => enabled\n\t\t\"com.example.old\" => true\n\t}\n}\n"
    @Test func whatMacOSHasLoadedIsRead() {
        let state = LaunchState(Self.printed)
        #expect(state.loaded == ["com.example.b": 0, "com.example.c": 812, "application.com.example.app.1.2": 764]); #expect(state.off == ["com.example.a", "com.example.old"]); #expect(state.on == ["com.example.b"])
        #expect(StartupItem.parent("x = {\n\tmanaged_by = com.apple.xpc.ServiceManagement\n\tparent bundle identifier = com.example.app\n}") == "com.example.app"); #expect(StartupItem.parent("x = {\n\tparent bundle identifier = com.example.app\n}") == nil)
        #expect(ProcessReader.estimates("  812  2048   1:02.50 01-00:00:10\n junk\n")[812].map { $0.memory == 2_097_152 && $0.cpu == 62.5 && $0.age == 86_410 } == true)
    }
    @Test func startupItemsAreReadWithTheirState() throws {
        let f = try Fixture()
        func plist(_ name: String, _ body: [String: Any]) throws { try PropertyListSerialization.data(fromPropertyList: body, format: .binary, options: 0).write(to: f.folder.appendingPathComponent(name)) }
        try plist("a.plist", ["Label": "com.example.a", "ProgramArguments": ["/usr/bin/true", "-x"], "RunAtLoad": true]); try plist("b.plist", ["Label": "com.example.b", "Program": "/bin/b", "KeepAlive": ["SuccessfulExit": false], "Disabled": true]); try plist("c.plist", ["Label": "com.example.c", "StartInterval": 60]); try plist("d.plist", ["Label": "com.example.d", "Disabled": true]); _ = try f.text("e.plist", "junk")
        let items = StartupItem.read([(f.folder, .you)], state: LaunchState(Self.printed))
        #expect(items.map(\.label) == ["com.example.a", "com.example.b", "com.example.c", "com.example.d"]); #expect(items.map(\.isOn) == [false, true, true, false]); #expect(items.map(\.startsAtLogin) == [true, true, false, false]); #expect(items[0].program == "/usr/bin/true")
        #expect(items.map(\.isLoaded) == [false, true, true, false]); #expect(items.map(\.pid) == [nil, nil, 812, nil]); #expect(items[2].every == 60)
        // When macOS doesn't answer, nothing is said about it.
        #expect(StartupItem.read([(f.folder, .you)], state: nil).map(\.isLoaded) == [nil, nil, nil, nil])
    }

    /// Puts a made-up app in macOS's real list for a moment, takes it off, puts it back and takes it off again. PK_LOGIN_LIST=1
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PK_LOGIN_LIST"] != nil)) @MainActor func aMadeUpAppIsSwitchedOffAndBackOn() throws {
        let f = try Fixture(), app = f.folder.resolvingSymlinksInPath().appendingPathComponent("Harbour Test.app"), memory = try #require(UserDefaults(suiteName: f.folder.appendingPathComponent("memory").path))
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.harbourtest", "CFBundleExecutable": "run", "CFBundlePackageType": "APPL", "LSUIElement": true] as [String: Any], format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        try Data("#!/bin/sh\n".utf8).write(to: app.appendingPathComponent("Contents/MacOS/run"))
        func others() -> [String] { LoginList.items(memory: memory).filter { $0.label != "com.example.harbourtest" }.map(\.file.path) }
        func mine() -> StartupItem? { LoginList.items(memory: memory).first { $0.label == "com.example.harbourtest" } }
        let before = others(); defer { try? LoginList.set(app, on: false, memory: memory) }
        #expect(mine() == nil); try LoginList.set(app, on: true, memory: memory); #expect(mine()?.isOn == true)
        try LoginList.set(app, on: false, memory: memory); #expect(mine()?.isOn == false)
        try LoginList.set(app, on: true, memory: memory); #expect(mine()?.isOn == true); #expect(memory.stringArray(forKey: "startup.removed") == [])
        try LoginList.set(app, on: false, memory: memory); #expect(mine()?.isOn == false); #expect(others() == before)
    }

    /// Switches a made-up label in launchd's own list. It leaves "enabled" beside that label, which macOS has no way to take out again. PK_LAUNCHD=1
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PK_LAUNCHD"] != nil)) func aMadeUpFileIsSwitchedOffAndBackOn() async throws {
        let f = try Fixture(), file = f.folder.appendingPathComponent("x.plist"), label = "com.example.harbourtest"
        try PropertyListSerialization.data(fromPropertyList: ["Label": label, "Program": "/usr/bin/true", "RunAtLoad": true] as [String: Any], format: .xml, options: 0).write(to: file)
        func one() async throws -> StartupItem { try #require(StartupItem.read([(f.folder, .you)], state: await LaunchState.read("gui/\(getuid())")).first) }
        #expect(try await one().isOn); try await one().set(on: false); #expect(try await !one().isOn); try await one().set(on: true); #expect(try await one().isOn)
    }

    // MARK: Judging, with made-up facts

    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func item(_ label: String = "com.example.harbour.helper", program: String = "/Applications/Harbour.app/Contents/Library/Harbour Helper", atLogin: Bool = true, source: StartupItem.Source = .file) -> StartupItem {
        var i = StartupItem(label: label, program: program, file: source == .openAtLogin ? URL(fileURLWithPath: "/Applications/Harbour.app") : URL(fileURLWithPath: "/tmp/\(label).plist"), reach: .you, startsAtLogin: atLogin, isOn: true)
        i.source = source; i.isLoaded = true; return i
    }
    private func facts(_ item: StartupItem? = nil, opened: Double? = nil, changed: Double? = nil, _ change: (inout StartupFacts) -> Void = { _ in }) -> StartupFacts {
        var f = StartupFacts(now: Self.now, item: item ?? self.item()); f.app = URL(fileURLWithPath: "/Applications/Harbour.app"); f.appName = "Harbour"; f.bundleID = "com.example.harbour"
        f.opened = opened.map { Self.now - $0 * 86_400 }; f.changed = changed.map { Self.now - $0 * 86_400 }; change(&f); return f
    }
    private func program(_ pid: Int32 = 500, age: Double = 1_000, memory: Int64 = 1_000, cpu: Double = 0) -> ProcessFacts {
        var p = ProcessFacts(key: .init(pid: pid, seconds: Int(Self.now.timeIntervalSince1970 - age), micros: 0), parent: 1); p.memory = memory; p.cpu = cpu; p.path = "/x/\(pid)"; p.arguments = ["/x/\(pid)"]; return p
    }

    @Test func onlyAClearReasonIsAdvice() {
        #expect(facts(opened: 100).advice == "You last opened Harbour 3 months ago."); #expect(facts(opened: 29).advice == nil)
        #expect(facts(changed: 100).advice?.hasPrefix("Harbour hasn’t saved anything since ") == true); #expect(facts(changed: 60).advice == nil)
        // Nothing known is not a reason, and neither are two things that disagree.
        #expect(facts().advice == nil); #expect(facts(opened: 100, changed: 2).advice == nil)
    }
    @Test func whatMayBeWorkingIsNeverAdvised() {
        let old = { (change: (inout StartupFacts) -> Void) in self.facts(opened: 400, changed: 400, change).advice }
        #expect(old { _ in } != nil)
        #expect(old { $0.isOpen = true } == nil); #expect(old { $0.isAwake = true } == nil); #expect(old { $0.appName = nil } == nil)
        #expect(old { var p = self.program(); p.ports = [8080]; $0.programs = [p] } == nil); #expect(old { var p = self.program(); p.reachesOut = true; $0.programs = [p] } == nil); #expect(old { var p = self.program(); p.isPartial = true; $0.programs = [p] } == nil)
        // Running, but out of sight, as everything for the whole Mac is.
        #expect(old { $0.item.pid = 77 } == nil)
        #expect(old { $0.item = self.item(atLogin: false) } == nil); #expect(old { $0.item.isOn = false } == nil); #expect(old { $0.item.isLoaded = false } == nil)
        #expect(old { $0.isUnseen = true; $0.item = self.item(program: "/Applications/Harbour.app/Contents/MacOS/Harbour") } == nil)
        for label in ["com.apple.thing", "com.emnetu.pocketknife.x", "com.getdropbox.agent", "com.backblaze.bzbmenu", "com.1password.launcher", "io.tailscale.helper", "com.logi.optionsplus", "org.pqrs.karabiner.agent", "com.google.keystone.agent", "us.zoom.updater", "com.malwarebytes.agent", "com.wacom.DataStoreMgr", "homebrew.mxcl.postgresql"] { #expect(old { $0.item = self.item(label) } == nil, "\(label)") }
    }
    @Test func aMissingProgramIsAReason() throws {
        let f = try Fixture()
        #expect(StartupFacts.isMissing(f.folder.appendingPathComponent("none").path)); #expect(!StartupFacts.isMissing(f.folder.path)); #expect(!StartupFacts.isMissing("/Volumes/Gone/x")); #expect(!StartupFacts.isMissing("tool"))
        #expect(facts { $0.item = self.item(program: "/Applications/Harbour.app/Contents/MacOS/Harbour Updater"); $0.isGone = true; $0.isAppGone = true }.advice == "Harbour isn’t on this Mac any more, so this has nothing to do."); #expect(facts { $0.isGone = true }.advice == "What it starts isn’t on this Mac any more.")
        var gone = item(program: f.folder.appendingPathComponent("Applications/Harbour.app/Contents/MacOS/up").path); gone.arguments = [gone.program]
        var read = StartupFacts(now: Self.now, item: gone); read.look(running: [], library: f.folder); #expect(read.isGone && read.isAppGone && read.appName == "Harbour" && read.advice != nil)
    }
    @Test func anAppNobodyLooksAtIsAReasonAfterTwoWeeks() {
        let open = item("com.example.harbour", program: "/Applications/Harbour.app/Contents/MacOS/Harbour", source: .openAtLogin)
        func advice(_ days: Int?, windows: Bool = true, isOpen: Bool = true) -> String? { facts(open, opened: 0.1) { $0.isOpen = isOpen; $0.hasWindows = windows; $0.quietDays = days; $0.programs = [self.program()] }.advice }
        #expect(advice(14) != nil); #expect(advice(13) == nil); #expect(advice(nil) == nil); #expect(advice(40, windows: false) == nil); #expect(advice(40, isOpen: false) == nil)
        var log = FrontLog(); let day = 86_400.0
        log.front("a", now: Self.now); #expect(log.quietDays("a") == nil)
        for i in 0...20 { log.watched(["a", "b"], now: Self.now + Double(i) * day); if i == 5 { log.front("a", now: Self.now + 5 * day) } }
        #expect(log.quietDays("a") == 15); #expect(log.quietDays("b") == 20)
        // Days this app wasn't running don't count, and what leaves the list is forgotten.
        log.watched(["a"], now: Self.now + 90 * day); #expect(log.quietDays("a") == 16); #expect(log.quietDays("b") == nil)
    }
    @Test func eachItemHasItsOwnPrograms() {
        func p(_ pid: Int32, _ path: String, _ words: [String]? = nil) -> ProcessFacts { var f = program(pid); f.path = path; f.arguments = words ?? [path]; return f }
        let all = [p(10, "/Applications/Harbour.app/Contents/MacOS/Harbour"), p(11, "/usr/local/bin/part"), p(12, "/bin/zsh", ["-zsh"]), p(13, "/usr/local/bin/node", ["node", "x.js"]), p(20, "/opt/other")], parents: [Int32: Int32] = [10: 1, 11: 10, 12: 10, 13: 12, 20: 1]
        let app = item("com.example.harbour", source: .openAtLogin); #expect(StartupReport.programs(of: app, app: nil, in: all, parents: parents, apps: []).map(\.pid) == [10, 11])
        var agent = item(); #expect(StartupReport.programs(of: agent, app: nil, in: all, parents: parents, apps: []).isEmpty); agent.pid = 20; #expect(StartupReport.programs(of: agent, app: nil, in: all, parents: parents, apps: []).map(\.pid) == [20])
    }
    @Test func useIsAddedUpAndSorted() {
        let a = facts { $0.programs = [self.program(1, age: 1_000, memory: 300, cpu: 50), self.program(2, age: 500, memory: 200, cpu: 50)] }.judge(); #expect(a.memory == 500 && a.processor == 0.1)
        #expect(facts { $0.programs = [self.program(1, age: 2, cpu: 2)] }.judge().processor == nil); #expect(!facts().judge().isRunning)
        func use(_ n: String, _ m: Int64?, _ c: Double?) -> StartupUse { StartupUse(item: item(n), name: n, memory: m, processor: c) }
        let list = [use("d", nil, nil), use("a", 10, 0.5), use("c", nil, nil), use("b", 90, 0.1)]
        #expect(StartupReport.sort(list, by: .memory).map(\.name) == ["b", "a", "c", "d"]); #expect(StartupReport.sort(list, by: .processor).map(\.name) == ["a", "b", "c", "d"])
        #expect(facts { $0.item.isLoaded = false }.judge().state == .notStarted); #expect(facts { $0.item.isLoaded = false; $0.wasTurnedOn = true }.judge().state == .on); #expect(facts { $0.item.isOn = false }.judge().state == .off)
    }
    @Test func theLastSaveIsReadFromAnAppsOwnFiles() throws {
        let f = try Fixture(), files = FileManager.default, old = Date(timeIntervalSince1970: 1_700_000_000), id = "com.example.harbour"
        func make(_ path: String, _ date: Date) throws { let url = f.folder.appendingPathComponent(path); try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try Data("x".utf8).write(to: url); try files.setAttributes([.modificationDate: date], ofItemAtPath: url.path); try files.setAttributes([.modificationDate: date], ofItemAtPath: url.deletingLastPathComponent().path) }
        try make("Caches/\(id)/a", old); #expect(StartupFacts.lastSaved(id, "Harbour", in: f.folder) == nil)
        try make("Preferences/\(id).plist", old - 50); #expect(StartupFacts.lastSaved(id, "Harbour", in: f.folder) == old)
        try make("Application Support/Harbour/b", old + 90); #expect(StartupFacts.lastSaved(id, "Harbour", in: f.folder) == old + 90)
        try make("Containers/\(id)/c", old); #expect(StartupFacts.lastSaved(id, "Harbour", in: f.folder) == nil)
    }
    @Test func withNothingUnusedTheHeaviestSafeOnesAreAChoice() {
        let open = item("com.example.harbour", program: "/Applications/Harbour.app/Contents/MacOS/Harbour", source: .openAtLogin)
        func choice(_ i: StartupItem, _ change: (inout StartupFacts) -> Void = { _ in }) -> Bool { facts(i, opened: 0.1) { $0.isOpen = true; $0.hasWindows = true; $0.programs = [self.program()]; change(&$0) }.judge().isChoice }
        #expect(choice(open)); #expect(choice(open) { $0.programs = []; $0.isOpen = false }); #expect(choice(item())); #expect(!choice(item()) { $0.programs = [] })
        #expect(!choice(open) { $0.programs[0].ports = [80] }); #expect(!choice(open) { $0.isAwake = true }); #expect(!choice(open) { $0.appName = nil }); #expect(!choice(item("com.getdropbox.agent")))
        #expect(choice(open) { $0.programs[0].reachesOut = true }); #expect(!choice(open) { $0.programs[0].reachesOut = true; $0.hasWindows = false })
        var system = item(); system = StartupItem(label: system.label, program: system.program, file: system.file, reach: .system, startsAtLogin: true, isOn: true); #expect(!choice(system))
        func use(_ n: String, _ m: Int64?, choice: Bool = true, advice: String? = nil) -> StartupUse { var u = StartupUse(item: item(n), name: n, advice: advice, memory: m); u.isChoice = choice; return u }
        let list = [use("a", 1), use("closed", nil), use("b", 9), use("sync", 99, choice: false), use("c", 5)]
        #expect(StartupReport(list).choices(by: .memory).map(\.name) == ["b", "c", "a"]); #expect(StartupReport(Array(list.prefix(2))).choices(by: .memory).map(\.name) == ["a", "closed"])
        // A real reason goes first, and then nothing else is put forward.
        #expect(StartupReport(list + [use("old", 2, advice: "why")]).choices(by: .memory).isEmpty)
    }
    /// Counts for this Mac, without a single name. PK_LOOK=1
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PK_LOOK"] != nil)) func counts() async {
        let r = await StartupReport.look(), on = r.unused + r.kept, lead = r.choices(by: .memory)
        print("COUNT items \(r.all.count), starting by themselves \(on.count), running \(on.filter(\.isRunning).count), unused \(r.unused.count), leading \(lead.count) (running \(lead.filter(\.isRunning).count)), not put forward \(on.count - lead.count - r.unused.count), off \(r.off.count), not started \(r.notStarted.count)")
        for u in on { print("PRIVATE \(u.name) | \(u.isChoice) | \(u.note)") }
    }
}
