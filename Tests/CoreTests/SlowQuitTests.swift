import Darwin
import Foundation
import Testing
@testable import Core

/// Real programs, all started here, in made-up projects. Nothing else on this Mac is looked at, and nothing else can be quit.
@Suite(.serialized) struct SlowQuitTests {
    /// Keeps what it started, so it can only ever touch that.
    private final class Stage: @unchecked Sendable {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("slow-\(UUID().uuidString)")
        var pids: [String: Int32] = [:], watch = LoadWatch(), open: Set<String> = []
        init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        deinit { for pid in pids.values { kill(pid, SIGKILL) }; try? FileManager.default.removeItem(at: folder) }

        /// A folder with a build file that nobody has touched for a month.
        func project(_ name: String) throws -> URL {
            let root = folder.appendingPathComponent(name); try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: root.appendingPathComponent("package.json")); return root
        }
        /// Starts a script whose starter then goes away, as when an agent or an editor quits.
        func orphan(_ script: String, _ code: String, in root: URL, arguments: [String] = []) async throws {
            let file = root.appendingPathComponent(script), note = root.appendingPathComponent("\(script).pid")
            // It says it's there once everything before its last line is done, so a slow Mac can't catch it half set up.
            var lines = code.split(separator: "\n").map(String.init); let last = lines.removeLast()
            try Data("import os,signal,socket,time,sys\n\(lines.joined(separator: "\n"))\nopen(\(String(reflecting: note.path)),'w').write(str(os.getpid()))\n\(last)\n".utf8).write(to: file)
            let shell = Process(); shell.executableURL = URL(fileURLWithPath: "/bin/sh"); shell.currentDirectoryURL = root; shell.arguments = ["-c", "\(Self.python) '\(file.path)' \(arguments.joined(separator: " ")) </dev/null >/dev/null 2>&1 &"]
            shell.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(), "XPC_SERVICE_NAME": "0"]
            try shell.run(); shell.waitUntilExit()
            let end = Date.now + 60
            while .now < end { if let pid = (try? String(contentsOf: note, encoding: .utf8)).flatMap(Int32.init) { pids[script] = pid; break }; try await Task.sleep(for: .milliseconds(20)) }
            // The ones that only wait are asleep before anything is concluded from them.
            if last.hasPrefix("time.sleep") { while .now < end, facts(script)?.wantsTurn != false { try await Task.sleep(for: .milliseconds(20)) } }
            try? FileManager.default.removeItem(at: note)
            let old = Date.now - 30 * 86_400
            for path in [file.path, root.appendingPathComponent("package.json").path] { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: path) }
        }
        static let python = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"].first { FileManager.default.isExecutableFile(atPath: $0) }!

        func facts(_ script: String) -> ProcessFacts? { pids[script].flatMap { pid in ProcessReader.read().processes.first { $0.pid == pid } } }
        func isAlive(_ script: String) -> Bool { pids[script].map { kill($0, 0) == 0 } ?? false }
        /// Everything started here and nothing else, seen as if three hours had gone by.
        func sort(_ change: (inout ProcessFacts) -> Void = { _ in }) -> [Running] {
            let mine = Set(pids.values); var seen = ProcessReader.read(); seen.processes = seen.processes.filter { mine.contains($0.pid) }; seen.others = []; for i in seen.processes.indices { change(&seen.processes[i]) }; watch.add(seen)
            var a = Surroundings(); a.watching = .now; a.now = .now + 3 * 3600; a.busy = watch.busy; a.worked = watch.worked; a.seenWorking = watch.seenWorking; a.open = open
            let guarded: [String] = []; a.project = { NearbyProject.around($0, guarded: guarded) }
            return Sorting.sort(seen, parents: ProcessReader.parents(), a)
        }
        var quitter: Quitter { let mine = Set(pids.values); return Quitter(patience: 2, slowPatience: 2) { mine.contains($0) } }
    }
    private let wait = "time.sleep(600)", listen = "s=socket.socket();s.bind(('127.0.0.1',0));s.listen()\ntime.sleep(600)"

    @Test func onlyLeftoversAreQuit() async throws {
        let s = try Stage(), closed = try s.project("old-shop"), open = try s.project("shop"), other = try s.project("hooks")
        async let a: Void = s.orphan("vite.py", listen, in: closed)
        try await a
        try await s.orphan("webpack.py", "signal.signal(signal.SIGTERM, signal.SIG_IGN)\n" + wait, in: closed)
        try await s.orphan("notes-mcp.py", wait, in: closed)
        try await s.orphan("webhook_listener.py", listen, in: other)
        try await s.orphan("train.py", "while True: pass", in: closed)
        try await s.orphan("next.py", listen, in: open); s.open = [open.path]
        #expect(s.pids.count == 6)
        _ = s.sort(); try await Task.sleep(for: .seconds(1.5))
        let list = s.sort(), groups = Dictionary(uniqueKeysWithValues: list.map { ($0.root.pid, $0) })
        func one(_ script: String) -> Running? { s.pids[script].flatMap { groups[$0] } }
        for script in ["vite.py", "webpack.py", "notes-mcp.py"] { #expect(one(script)?.group == .leftover, "\(script): \(String(describing: one(script)?.reason))") }
        #expect(one("webhook_listener.py")?.group == .onPurpose && one("webhook_listener.py")?.reason == "Waiting for webhooks."); #expect(one("train.py")?.group == .onPurpose); #expect(one("next.py")?.group == .inUse)
        #expect(one("vite.py")?.ports.count == 1 && one("vite.py")?.root.parent == 1 && one("vite.py")?.project == "old-shop")

        // One press: what's ticked is what goes.
        let done = await s.quitter.quit(list.filter { $0.group == .leftover }) { s.sort() }
        #expect(done.quit.count == 3 && done.left.isEmpty && done.forced == ["webpack"], "\(done)")
        for script in ["vite.py", "webpack.py", "notes-mcp.py"] { #expect(!s.isAlive(script), "\(script)") }
        for script in ["webhook_listener.py", "train.py", "next.py"] { #expect(s.isAlive(script), "\(script)") }

        // Something in use is refused even if a list says otherwise, and what's on purpose goes only when it was chosen as that.
        var wrong = try #require(one("next.py")); wrong.group = .leftover
        var pushed = try #require(one("webhook_listener.py")); pushed.group = .leftover
        let refused = await s.quitter.quit([wrong, pushed]) { s.sort() }; #expect(refused.quit.isEmpty && refused.left.count == 2); #expect(s.isAlive("next.py") && s.isAlive("webhook_listener.py"))
        let asked = await s.quitter.quit([try #require(one("webhook_listener.py"))]) { s.sort() }; #expect(asked.quit.count == 1); #expect(!s.isAlive("webhook_listener.py") && s.isAlive("next.py") && s.isAlive("train.py"))
    }

    @Test func aProjectOpenedAfterwardsIsLeftAlone() async throws {
        let s = try Stage(), root = try s.project("shop"); try await s.orphan("vite.py", wait, in: root)
        _ = s.sort(); try await Task.sleep(for: .seconds(0.6)); let list = s.sort(); #expect(list.map(\.group) == [.leftover])
        s.open = [root.path]
        let done = await s.quitter.quit(list) { s.sort() }; #expect(done.quit.isEmpty && done.left.first?.why.contains("in use") == true); #expect(s.isAlive("vite.py"))
    }

    /// macOS says a program wants the processor whether it gets it or not, so this holds however busy the Mac is.
    @Test func wantingATurnIsSeenWithoutGettingOne() async throws {
        let s = try Stage(), root = try s.project("shop"); try await s.orphan("train.py", "while True: pass", in: root); try await s.orphan("vite.py", wait, in: root)
        for _ in 0..<10 { #expect(s.facts("train.py")?.wantsTurn == true); #expect(s.facts("vite.py")?.wantsTurn == false); try await Task.sleep(for: .milliseconds(20)) }
        // As on the most overloaded Mac: no processor time at all since the last look.
        let still: (inout ProcessFacts) -> Void = { $0.cpu = 1; $0.wanted = 1 }
        _ = s.sort(still); try await Task.sleep(for: .seconds(0.3)); let list = s.sort(still)
        #expect(list.first { $0.root.pid == s.pids["train.py"] }?.group == .onPurpose); #expect(list.first { $0.root.pid == s.pids["vite.py"] }?.group == .leftover)
        // Even when an older look had it wrong, the last check before quitting doesn't.
        var wrong = try #require(list.first { $0.root.pid == s.pids["train.py"] }); wrong.group = .leftover; wrong.mayGo = true
        let done = await s.quitter.quit([wrong]) { s.sort(still) }; #expect(done.quit.isEmpty && done.left.count == 1); #expect(s.isAlive("train.py"))
    }

    @Test func aNumberUsedAgainIsNotTouched() async throws {
        let s = try Stage(), root = try s.project("shop"); try await s.orphan("vite.py", wait, in: root)
        _ = s.sort(); try await Task.sleep(for: .seconds(0.6)); let real = try #require(s.sort().first)
        // The same number, from a program that started at another time.
        var stale = real; stale.members[0].key = .init(pid: real.root.pid, seconds: real.root.key.seconds - 500, micros: 1); let old = stale
        #expect(ProcessReader.again(stale.root.key) == nil)
        let done = await s.quitter.quit([stale]) { [old] }; #expect(done.left.isEmpty); #expect(s.isAlive("vite.py"))
        // And nothing beyond what this may touch, whatever it's handed.
        let nobody = await Quitter(patience: 0.3) { _ in false }.quit([real]) { [real] }; #expect(nobody.quit.isEmpty); #expect(s.isAlive("vite.py"))
        #expect(await Quitter(patience: 0.3).end(Running(id: "1", name: "launchd", members: [ProcessFacts(key: .init(pid: 1, seconds: 0, micros: 0), parent: 0)], group: .leftover, reason: ""), slow: false) != .quit)
    }

    @Test func aProjectKnowsWhenItLastChanged() throws {
        let s = try Stage(), root = try s.project("shop"), deep = root.appendingPathComponent("node_modules/vite"), old = Date.now - 40 * 86_400
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true); try Data("a".utf8).write(to: deep.appendingPathComponent("index.js"))
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: root.appendingPathComponent("package.json").path)
        let p = try #require(NearbyProject.around(deep.path, guarded: [])); #expect(p.name == "shop" || p.name == "vite"); #expect(abs(try #require(NearbyProject.around(root.path, guarded: [])?.changed).timeIntervalSince(old)) < 2, "packages don't count")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true); try Data("a".utf8).write(to: root.appendingPathComponent("src/a.js"))
        #expect(try #require(NearbyProject.around(root.path, guarded: [])?.changed).timeIntervalSinceNow > -60)
        #expect(NearbyProject.around(root.path, guarded: [s.folder.path])?.changed == nil, "never looked into without asking"); #expect(NearbyProject.around(NSHomeDirectory()) == nil && NearbyProject.around("/") == nil)
    }
}
