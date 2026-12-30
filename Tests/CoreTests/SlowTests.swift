import Foundation
import Testing
@testable import Core

/// Made-up programs, so nothing here depends on what this Mac is doing.
@Suite struct SlowTests {
    private let now = Date.now, hour = 3600.0
    private func program(_ pid: Int32, _ line: String, parent: Int32 = 1, hours: Double = 9, folder: String? = nil, path: String? = nil, _ change: (inout ProcessFacts) -> Void = { _ in }) -> ProcessFacts {
        let words = line.split(separator: " ").map(String.init), start = Int(now.timeIntervalSince1970 - hours * hour)
        var f = ProcessFacts(key: .init(pid: pid, seconds: start, micros: 7), parent: parent); f.path = path ?? "/opt/homebrew/bin/\(words[0])"; f.arguments = words; f.folder = folder; f.memory = 300_000_000; f.cpu = 4
        change(&f); return f
    }
    private func sort(_ all: [ProcessFacts], busy: Set<Int32> = [], _ change: (inout Surroundings) -> Void = { _ in }) -> [String: Running] {
        var a = Surroundings(); a.now = now; a.watching = now - 5 * hour; a.me = 1
        for f in all { a.busy[f.key] = busy.contains(f.pid); a.worked[f.key] = busy.contains(f.pid) ? now : f.key.started }
        // Every folder is a project of its own. "open" ones changed a minute ago.
        let now = now
        a.project = { $0.hasPrefix("/w/") ? NearbyProject(root: $0, name: String($0.dropFirst(3)), changed: $0.contains("open") ? now - 60 : now - 90_000) : nil }
        change(&a)
        let sorted = Sorting.sort(Snapshot(date: now, processes: all), parents: Dictionary(uniqueKeysWithValues: all.map { ($0.pid, $0.parent) }), a)
        return Dictionary(sorted.flatMap { one in one.members.map { ("\($0.pid)", one) } }, uniquingKeysWith: { a, _ in a })
    }
    private func group(_ f: ProcessFacts, busy: Bool = false, _ change: (inout Surroundings) -> Void = { _ in }) -> Running.Group? { sort([f], busy: busy ? [f.pid] : [], change)["\(f.pid)"]?.group }

    @Test func leftoversAreOnlyWhatNobodyNeeds() throws {
        let found = sort([
            program(10, "npm run dev", folder: "/w/shop"), program(11, "node /w/shop/node_modules/.bin/vite", parent: 10, folder: "/w/shop") { $0.ports = [5173] },
            program(20, "node /x/github-mcp-server/index.js"), program(30, "node seed.js", folder: "/w/shop"),
        ])
        #expect(found["10"]?.group == .leftover && found["10"]?.members.map(\.pid) == [10, 11] && found["10"]?.name == "npm run dev" && found["10"]?.project == "shop", "\(found)")
        #expect(found["20"]?.group == .leftover && found["20"]!.reason.contains("agent")); #expect(found["30"]?.group == .leftover)
    }
    @Test func anythingWithAPurposeStays() {
        let cases: [(String, ProcessFacts)] = [
            ("webhook", program(1_0, "python3 webhook_listener.py", folder: "/w/shop") { $0.ports = [9000] }), ("GitHub webhooks", program(11, "gh webhook forward --repo a/b", folder: "/w/shop")), ("Stripe", program(12, "stripe listen --forward-to localhost:3000", folder: "/w/shop")),
            ("port 8080", program(13, "node server.js", folder: "/w/shop") { $0.ports = [8080] }), ("database", program(14, "postgres -D /data")), ("start by itself", program(15, "node bot.js", folder: "/w/shop") { $0.job = "com.me.bot" }),
            ("another computer", program(16, "node bot.js", folder: "/w/shop") { $0.reachesOut = true }), ("by itself", program(17, "python3 train.py", folder: "/w/shop") { $0.keepsLog = true }), ("by itself", program(18, "python3 train.py", folder: "/w/shop") { $0.outlivesTerminal = true }),
            ("a lot of work", program(19, "python3 train.py", folder: "/w/shop") { $0.cpu = 9_000 }), ("Not sure", program(20, "gopls serve")), ("Not sure", program(21, "node thing.js")), ("Started", program(22, "npm run dev", hours: 0.4, folder: "/w/shop")), ("tunnel", program(23, "ngrok http 3000")), ("sessions", program(24, "tmux")),
        ]
        for (words, f) in cases { let one = sort([f])["\(f.pid)"]; #expect(one?.group == .onPurpose && one!.reason.contains(words), "\(f.arguments): \(String(describing: one?.reason))") }
        #expect(group(program(30, "python3 train.py", folder: "/w/shop"), busy: true) == .onPurpose)
        #expect(group(program(31, "node bot.js", folder: "/w/shop")) { $0.jobs = [31: "homebrew.mxcl.bot"] } == .onPurpose)
        #expect(group(program(32, "node /usr/local/bot/run.js", folder: "/w/shop")) { $0.scheduled = ["/usr/local/bot/run.js"] } == .onPurpose)
        // Never watched twice, so nobody knows whether it's working.
        #expect(group(program(33, "npm run dev", folder: "/w/shop")) { $0.busy = [:] } == .onPurpose)
    }
    @Test func openProjectsAreInUse() {
        #expect(group(program(10, "npm run dev", folder: "/w/open")) == .inUse, "its files are changing")
        #expect(group(program(10, "npm run dev", folder: "/w/shop")) { $0.open = ["/w/shop"] } == .inUse, "an editor has it")
        #expect(group(program(10, "npm run dev", folder: "/w/shop")) { $0.open = ["/w"] } == .inUse, "an editor has the folder it's in")
        #expect(group(program(10, "npm run dev", folder: "/w/shop") { $0.ports = [3000]; $0.hasVisitors = true }) == .inUse, "a browser has it open")
        #expect(group(program(10, "npm run dev", folder: "/w/shop")) { $0.awake = [10] } == .inUse)
        #expect(group(program(10, "npm run dev", folder: "/w/shop")) { $0.project = { NearbyProject(root: $0, name: "a", changed: nil) } } == .inUse, "one it can't look into counts as open")
        // A terminal being typed in keeps its project open for everything else in there.
        let shell = program(5, "-zsh", parent: 4, folder: "/w/shop", path: "/bin/zsh") { $0.terminalUsed = now - 300 }, terminal = program(4, "Term", path: "/Applications/Term.app/Contents/MacOS/Term")
        let all = sort([terminal, shell, program(10, "npm run dev", folder: "/w/shop")]) { $0.apps = [.init(pid: 4, place: "/Applications/Term.app", bundleID: "x.term", name: "Term")] }
        #expect(all["10"]?.group == .inUse && all["5"]?.id == "/Applications/Term.app")
    }
    @Test func appsAreJudgedByWhenTheyWereUsed() {
        let slack = program(40, "Slack", path: "/Applications/Slack.app/Contents/MacOS/Slack"), helper = program(41, "Slack Helper", parent: 40, path: "/Applications/Slack.app/Contents/Frameworks/Slack Helper.app/Contents/MacOS/Slack Helper"), place = "/Applications/Slack.app"
        func said(_ change: (inout Surroundings) -> Void) -> Running { sort([slack, helper]) { $0.apps = [.init(pid: 40, place: place, bundleID: "com.slack", name: "Slack")]; change(&$0) }["41"]! }
        #expect(said { $0.front = place }.group == .inUse); #expect(said { $0.used = [place: now - 600] }.group == .inUse)
        let idle = said { $0.used = [place: now - 4 * hour] }; #expect(idle.group == .idle && idle.reason == "Open, but not used for 4 hours." && idle.members.count == 2 && idle.isApp)
        #expect(said { _ in }.group == .idle); #expect(said { $0.awake = [41] }.group == .inUse, "in a call"); #expect(said { $0.apps[0].hasWindows = false }.group == .onPurpose)
        // Quit, with a helper that stayed.
        func after(_ h: Double) -> Running.Group? { sort([helper]) { $0.quit = [place: now - h * hour] }["41"]?.group }
        #expect(after(3) == .leftover); #expect(after(0.2) == .onPurpose)
        #expect(sort([helper]) { $0.quit = [place: now - 3 * hour]; $0.jobs = [41: "com.slack.agent"] }["41"]?.group == .onPurpose)
        #expect(sort([helper]) { $0.watching = now - 60 }["41"]?.group == .onPurpose, "nobody saw when it quit")
    }
    @Test func aQuietAgentInATerminalIsListedAndNotCounted() {
        let place = "/Applications/Term.app", used = now - 3 * hour
        let all = [program(4, "Term", path: place + "/Contents/MacOS/Term"), program(5, "-zsh", parent: 4, folder: "/w/shop", path: "/bin/zsh") { $0.terminalUsed = used }, program(6, "claude", parent: 5, folder: "/w/shop") { $0.terminalUsed = used }]
        let found = sort(all) { $0.apps = [.init(pid: 4, place: place, bundleID: "x", name: "Term")] }
        #expect(found["6"]?.group == .idle && found["6"]?.name == "Claude Code" && found["6"]!.reason.contains("Quiet in Term")); #expect(found["4"]?.group == .idle && found["4"]!.reason.contains("also ends “Claude Code”"))
        #expect(sort(all, busy: [6]) { $0.apps = [.init(pid: 4, place: place, bundleID: "x", name: "Term")] }["4"]?.group == .inUse)
    }
    @Test func macOSAndOthersAreNeverListed() {
        for path in ["/System/Applications/Mail.app/Contents/MacOS/Mail", "/usr/libexec/rapportd", "/sbin/launchd", "/usr/sbin/cfprefsd", ""] { #expect(sort([program(10, "x", path: path)]).isEmpty, "\(path)") }
        var root = program(10, "npm run dev", folder: "/w/shop"); root.user = 0; #expect(sort([root]).isEmpty)
        #expect(sort([program(10, "npm run dev", folder: "/w/shop") { $0.job = "com.apple.thing" }]).isEmpty)
        #expect(group(program(10, "npm run dev", folder: "/w/shop")) { $0.me = 10 } == .inUse)
    }

    // MARK: Secrets

    @Test func nothingPrivateGetsThrough() {
        let key = "sk-ant-api03-AbCdEf1234567890GhIjKl", hex = "9f86d081884c7d659a2feaa0c55ad015"
        for (line, secret) in [("node a.js --token \(key)", key), ("x --api-key=\(hex)", hex), ("API_KEY=hunter2 node a", "hunter2"), ("psql postgres://bob:pa55@db.example.com/x", "pa55"), ("curl -H Authorization: Bearer abc.def", "abc.def"), ("curl https://hooks.slack.com/services/T0/B0/XyZ", "XyZ"), ("mysql -u root -psecretword", "secretword"), ("mysql -p hunter2", "hunter2"),
                               ("x --password hunter2 --port 3000", "hunter2"), ("node \(key)", key), ("a /tmp/\(hex)/b", hex), ("curl https://a.b/?token=q1w2e3", "q1w2e3"), ("x DB_PASSWORD=hunter2", "hunter2"), ("stripe listen --secret whsec_abcdef123456", "whsec_abcdef123456"), ("x --user bob:hunter2", "hunter2"), ("mail me@example.com", "me@example.com"), ("x --auth-token=abc", "=abc")] {
            #expect(!Secrets.hide(line).contains(secret), "\(line) → \(Secrets.hide(line))")
        }
        #expect(!Secrets.hide(["curl", "-H", "Authorization: Bearer abc123", "x"]).contains("abc123")); #expect(!Secrets.hide(["curl", "--data", "password: hunter2"]).contains("hunter2"))
        #expect(!Secrets.hide(["python3", "-c", "key = 'hunter2'"]).contains("hunter2")); #expect(!Secrets.hide(["node", "-e", "login('hunter2')"]).contains("hunter2"))
        #expect(!Secrets.hide([NSHomeDirectory() + "/a"]).contains(NSUserName()))
        #expect(Secrets.hide("npm run dev --port 3000") == "npm run dev --port 3000"); #expect(Secrets.hide("node /w/shop/node_modules/.bin/vite") == "node /w/shop/node_modules/.bin/vite")
    }

    // MARK: AI

    private func list() -> [Running] {
        Array(Dictionary(sort([program(10, "npm run dev --token hunter2", folder: "/w/shop"), program(20, "gopls serve"), program(30, "python3 webhook_listener.py") { $0.ports = [9000] }, program(40, "npm run dev", folder: "/w/open")]).values.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }).values).sorted { ($0.group.rawValue, $0.root.pid) < ($1.group.rawValue, $1.root.pid) }
    }
    @Test func whatItFoundIsOneShortLineAndCanBeMissing() throws {
        func said(_ text: String) throws -> String { try SlowAI.check(Data(text.utf8), sent: [], by: "Claude").finding }
        #expect(try said(#"{"finding":"Most of this is left from this morning.","programs":[]}"#) == "Most of this is left from this morning."); #expect(try said(#"{"programs":[]}"#) == "")
        #expect(try said("{\"finding\":\"\(String(repeating: "word ", count: 90))\",\"programs\":[]}").count <= 141)
    }
    private func reply(_ picks: [(Int, String)]) -> Data { Data("{\"programs\":[\(picks.map { "{\"id\":\($0.0),\"group\":\"\($0.1)\",\"reason\":\"Because.\"}" }.joined(separator: ","))]}".utf8) }

    @Test func aiSeesNoSecretsAndNothingInUse() throws {
        let list = list(); #expect(list.map(\.root.pid) == [10, 20, 30, 40])
        let prompt = try SlowAI.prompt(SlowAI.asked(list)); #expect(!prompt.data.contains("hunter2") && !prompt.data.contains("open") && prompt.data.contains("npm run dev")); #expect(!prompt.data.contains("\"pid\""))
        #expect(try JSONSerialization.jsonObject(with: Data(prompt.schema.utf8)) is [String: Any])
    }
    @Test func aiCanOnlyBeMoreCareful() throws {
        let list = list()
        func groups(_ picks: [(Int, String)]) throws -> [Int32: Running.Group] { Dictionary(uniqueKeysWithValues: SlowAI.apply(try SlowAI.check(reply(picks), sent: SlowAI.asked(list), by: "x"), to: list).map { ($0.root.pid, $0.group) }) }
        // The unknown program may be called a leftover. The listener never is, whatever the answer says.
        #expect(try groups([(0, "leftover"), (1, "leftover"), (2, "leftover")]) == [10: .leftover, 20: .leftover, 30: .onPurpose, 40: .inUse])
        #expect(try groups([(0, "not sure"), (1, "not sure"), (2, "on purpose")])[10] == .onPurpose); #expect(try groups([(1, "on purpose")])[10] == .onPurpose, "left out means not sure")
        for bad in [reply([(3, "leftover")]), reply([(0, "leftover"), (0, "leftover")]), reply([(0, "delete")]), reply([(-1, "idle")]), Data("no".utf8)] { #expect(throws: AIFailure.unreadable) { try SlowAI.check(bad, sent: SlowAI.asked(list), by: "x") } }
    }

    // MARK: Load

    private func shot(_ s: Double, cpu: [Int32: Double] = [:], others: [(Int32, String, Double)] = [], busy: Double = 0.1, _ pressure: MacLoad.Pressure = .normal, graphics: Double = 0) -> Snapshot {
        var load = MacLoad(); load.pressure = pressure; load.allTicks = UInt64(1000 + s * 1000); load.busyTicks = UInt64(100 + s * 1000 * busy); load.graphics = graphics
        return Snapshot(date: now + s, processes: cpu.map { id, rate in program(id, "render") { $0.cpu = rate * s } }, load: load, others: others.map { .init(pid: $0.0, name: $0.1, cpu: $0.2 * s) })
    }
    /// On an overloaded Mac a program can want to work and get nothing done. None of that may look like being idle.
    @Test func gettingNoTurnsIsNotBeingIdle() throws {
        let f = program(30, "python3 train.py", folder: "/w/shop"), start = Date(timeIntervalSince1970: 1_000_000)
        func seen(_ steps: [(inout ProcessFacts) -> Void]) -> LoadWatch {
            var w = LoadWatch(cores: 10)
            for (i, step) in steps.enumerated() { var g = f; step(&g); w.add(Snapshot(date: start + Double(i) * 10, processes: [g])) }
            return w
        }
        func group(_ w: LoadWatch, after: Double = 0) -> Running? {
            sort([f]) { a in a.busy = w.busy; a.worked = w.worked; a.seenWorking = w.seenWorking.mapValues { _ in a.now - after } }["30"]
        }
        let asleep: (inout ProcessFacts) -> Void = { _ in }, starved: (inout ProcessFacts) -> Void = { $0.wantsTurn = true }
        #expect(group(seen([asleep, asleep]))?.group == .leftover)
        #expect(group(seen([starved, starved]))?.group == .onPurpose, "no processor time at all")
        #expect(group(seen([asleep, { $0.wanted = 3 }]))?.group == .onPurpose, "macOS counts a wait once it's over")
        #expect(group(seen([asleep, { $0.moved = 5_000_000 }]))?.group == .onPurpose, "held up by the disk")
        #expect(group(seen([asleep, { $0.pagesBack = 400 }]))?.group == .onPurpose, "its memory is still coming back")
        #expect(group(seen([asleep, { $0.isPartial = true }]))?.group == .onPurpose, "macOS didn't answer")
        // Work, then a pause: it may only be between two rounds. An hour later it isn't.
        let paused = seen([starved, starved, asleep, asleep]); #expect(paused.busy[f.key] == false)
        #expect(group(paused)?.group == .onPurpose && group(paused)!.reason.contains("may not be finished")); #expect(group(paused, after: 2 * hour)?.group == .leftover)
        // Waking up for an instant isn't work.
        let blip = seen([asleep, starved, asleep]); #expect(blip.seenWorking.isEmpty && group(blip)?.group == .leftover)
        // After a hole in the watching, nothing old counts.
        var late = seen([asleep, asleep]); late.add(Snapshot(date: start + 900, processes: [f])); #expect(late.busy[f.key] == nil && group(late)?.group == .onPurpose)
    }
    @Test func notKnowingWhatStartsByItselfMeansNothingIsLeftOver() {
        #expect(sort([program(10, "npm run dev", folder: "/w/shop"), program(20, "node /x/github-mcp-server/index.js")]) { $0.knowsJobs = false }.values.allSatisfy { $0.group == .onPurpose })
        #expect(group(program(10, "vite build", folder: "/w/shop"), busy: true) == .onPurpose, "a build isn't a server")
    }
    @Test func hangingIsNotTheSameAsWaiting() {
        let was = program(30, "python3 train.py") { $0.cpu = 5; $0.wantsTurn = true }
        func held(_ change: (inout ProcessFacts) -> Void) -> Bool { var f = was; change(&f); return Quitter.isHeldUp(f, since: was, 0.1) }
        #expect(held { _ in }, "wants a turn and got none"); #expect(!held { $0.cpu = 5.09 }, "got its turn and is still here"); #expect(!held { $0.wantsTurn = false }, "asleep, and ignoring it"); #expect(held { $0.wantsTurn = false; $0.pagesBack = 9 })
    }

    private func watched(_ shots: [Snapshot]) -> (LoadWatch, [Running]) {
        var w = LoadWatch(cores: 10); shots.forEach { w.add($0) }
        return (w, shots.last!.processes.map { Running(id: "\($0.pid)", name: "P\($0.pid)", members: [$0], group: .idle, reason: "") })
    }
    @Test func onlyALastingLoadIsFlagged() {
        let steps = stride(from: 0.0, through: 120, by: 15)
        func said(_ shots: [Snapshot]) -> Diagnosis { let (w, list) = watched(shots); return w.diagnose(list) }
        let steady = said(steps.map { shot($0, cpu: [5: 3, 6: 0.1]) }); #expect(steady.problem == .processor && steady.culprit == "P5")
        #expect(said([0, 15, 30].map { shot($0, cpu: [5: 3]) }).problem == nil, "half a minute isn't lasting"); #expect(said([0, 15, 30].map { shot($0, cpu: [5: 3]) }).isSettling)
        // Hard work for a while, then nothing.
        #expect(said(steps.map { s in Snapshot(date: now + s, processes: [program(5, "x") { $0.cpu = min(s, 45) * 3 }], load: shot(s).load) }).problem == nil)
        #expect(said(steps.map { shot($0, cpu: [5: 3], .high) }).problem == .memory, "memory comes first"); #expect(said(steps.map { shot($0, graphics: 0.95) }).problem == .graphics); #expect(said(steps.map { shot($0) }).problem == nil)
        // Spotlight is named in a sentence, not offered.
        let index = said(steps.map { shot($0, others: [(9, "mds_stores", 2.5)], busy: 0.8) }); #expect(index.problem == .processor && index.culprit == nil && index.upkeep.count == 1 && index.upkeep[0].hasPrefix("Spotlight"))
        // The Mac slept in between.
        #expect(said([shot(0, cpu: [5: 3]), shot(4000, cpu: [5: 3])]).isSettling)
    }
    @Test func timesFromPSAreRead() { #expect(ProcessReader.other("  88 1-02:03:04.50 mds stores")! == .init(pid: 88, name: "mds stores", cpu: 93_784.5)); #expect(ProcessReader.other("1 61:02.5 a")!.cpu == 3662.5); #expect(ProcessReader.other("x") == nil) }
    @Test func editorsSayWhatIsOpen() {
        #expect(Editors.read(Data(#"{"windowsState":{"lastActiveWindow":{"folder":"file:///w/my%20shop"},"openedWindows":[{"folder":"file:///w/b"},{"folder":"vscode-remote://x/y"}]}}"#.utf8)) == ["/w/my shop", "/w/b"]); #expect(Editors.read(Data("{}".utf8)) == nil)
    }
}
