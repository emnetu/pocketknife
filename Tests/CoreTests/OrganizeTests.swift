import Foundation
import Testing
@testable import Core

/// A home folder after years of use: three dev folders, repositories in odd places, copies of names, deep nesting, and everything that must be left alone.
/// All of it is made here. The logs and the Trash are pretend ones beside it.
struct MessyHome {
    let f: Fixture, home: URL, limits: Limits, logs: URL, bin: URL
    init() throws {
        f = try Fixture(); home = f.at("Home"); logs = f.at("Logs"); bin = f.at("Trash")
        for folder in [bin, home] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        limits = Limits(allowed: [home])
        let files: [String: Double] = [
            "dev-projects/website/.git/HEAD": 400, "dev-projects/website/package.json": 400, "dev-projects/website/src/app/pages/home/index.ts": 390, "dev-projects/website/node_modules/left-pad/index.js": 390, "dev-projects/website/node_modules/left-pad/package.json": 390,
            "dev-projects/api/go.mod": 300, "dev-projects/api/main.go": 300, "dev-projects/ideas.txt": 310, "dev-projects/.DS_Store": 1,
            "Code/api/Cargo.toml": 200, "Code/api/src/main.rs": 200, "Code/Harbour/Harbour.xcodeproj/project.pbxproj": 150, "Code/Harbour/Harbour/App.swift": 150,
            "Projects/blog/.git/config": 50, "Projects/blog/post.md": 40,
            "UW Capstone Project/report.pdf": 700, "UW Capstone Project/code/Makefile": 710, "UW Capstone Project/data/run 1/a.csv": 720,
            "Desktop/old-site/.git/HEAD": 900, "Desktop/old-site/index.html": 900, "Desktop/Tax 2023/w2.pdf": 500, "Desktop/Screenshot 2024-01-02.png": 360, "Desktop/new/new/new/deep/thesis.docx": 800,
            "Documents/tax-2023/return.pdf": 480, "Documents/tax-2023/w2.pdf": 480, "Documents/Clients/Acme/Invoices/1.pdf": 90, "Documents/Clients/Birch/Invoices/1.pdf": 80, "Documents/lease.pdf": 100,
            "Downloads/script-tool/requirements.txt": 60, "Downloads/script-tool/run.py": 60, "Downloads/setup.dmg": 5,
            "Pictures/trip.jpg": 600, "Pictures/Photos Library.photoslibrary/database/Photos.sqlite": 1, "photo.jpg": 33, "budget.xlsx": 44,
            // Never touched.
            "Library/Preferences/com.example.plist": 3, "Library/Application Support/Thing/package.json": 3, "Applications/Mine.app/Contents/Info.plist": 3, "Dropbox/shared/package.json": 3, ".ssh/config": 3, ".config/tool/package.json": 3, "Music/Music/Media/song.m4a": 3, "go/pkg/x/go.mod": 3, "package.json": 9, "node_modules/x/index.js": 9,
            "Old Photos/Family.photoslibrary/database/x": 1000, "Desktop/Tool.app/Contents/Info.plist": 10,
        ]
        for (path, days) in files { try f.put("Home/" + path, path, daysAgo: days) }
        try Data("export PATH=$PATH:~/dev-projects/bin\nalias web='cd ~/dev-projects/website'\n".utf8).write(to: h(".zshrc"))
        try FileManager.default.createSymbolicLink(atPath: h("site-link").path, withDestinationPath: h("dev-projects/website").path)
        for (i, name) in ((try? FileManager.default.subpathsOfDirectory(atPath: home.path)) ?? []).sorted(by: { $0.count > $1.count }).enumerated() {
            var info = stat(); if lstat(h(name).path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-Double(i + 60) * 7_000)], ofItemAtPath: h(name).path) }
        }
    }
    func h(_ path: String) -> URL { home.appendingPathComponent(path) }
    func read(_ from: URL? = nil) async throws -> FolderMap { try await FolderMap.read(from ?? home, home: home, limits: limits) }
    /// Nobody has anything open unless a test says so.
    func organizer(_ map: FolderMap, open: @escaping @Sendable () -> OpenFiles = { OpenFiles(paths: []) }) -> Organizer {
        Organizer(map, logs: logs, open: open) { [bin] url in let to = bin.appendingPathComponent(UUID().uuidString); try FileManager.default.moveItem(at: url, to: to); return to }
    }
    static func id(_ map: FolderMap, _ path: String) throws -> Int { try #require(map.items.first { map.path($0.id) == path }?.id, "\(path) isn't in the map") }
    /// Everything in system folders, app folders and libraries.
    static let sacred = ["Library", "Applications", "Dropbox", ".ssh", ".config", "Music/Music", "go", "node_modules", "package.json", "Pictures/Photos Library.photoslibrary", "Old Photos", "Desktop/Tool.app", ".zshrc", "site-link"]
    static func isSacred(_ path: String) -> Bool { sacred.contains { path == $0 || path.hasPrefix($0 + "/") } }
    /// Every project by what's in it, wherever it is: the names, contents and inode of each file.
    static func projects(_ all: [String: String]) -> Set<[String]> {
        let tops = all.keys.filter { path in all.keys.contains { $0.hasPrefix(path + "/") && Projects.isMarker(String($0.dropFirst(path.count + 1)).split(separator: "/").first.map(String.init) ?? "") } && !path.isEmpty && (path.hasPrefix("Old Photos") || !isSacred(path)) }
        let outer = tops.filter { t in !tops.contains { t.hasPrefix($0 + "/") } }
        return Set(outer.map { top in all.filter { $0.key.hasPrefix(top + "/") }.map { "\($0.key.dropFirst(top.count)) \($0.value)" }.sorted() })
    }
}

@Suite struct OrganizeTests {
    let m: MessyHome
    init() throws { m = try MessyHome() }

    @Test func systemAndAppFoldersAreNeverInTheMap() async throws {
        let map = try await m.read(), paths = map.items.dropFirst().map { map.path($0.id) }
        #expect(!paths.contains { path in MessyHome.isSacred(path) && path != "Old Photos" }, "\(paths.filter(MessyHome.isSacred))")
        #expect(try map[MessyHome.id(map, "Old Photos")].stays != nil && map[MessyHome.id(map, "Desktop")].stays != nil && map[MessyHome.id(map, "Code")].stays == nil)
        // Projects are one thing each, and what's in them isn't listed.
        #expect(Set(map.items.filter(\.isProject).map { map.path($0.id) }) == ["dev-projects/website", "dev-projects/api", "Code/api", "Code/Harbour", "Projects/blog", "UW Capstone Project/code", "Desktop/old-site", "Downloads/script-tool"])
        #expect(!paths.contains { $0.hasPrefix("dev-projects/website/") })
        // Starting above the home folder means the home folder. Inside a system folder or a project is refused.
        #expect(try FolderMap.start(m.f.folder, home: m.home).path == FolderMap.start(m.home, home: m.home).path)
        for bad in ["Library", "Library/Preferences", "Applications", ".config", "dev-projects/website", "dev-projects/website/src", "Desktop/Tool.app"] { #expect(throws: FolderMap.Problem.self, "\(bad)") { try FolderMap.start(m.h(bad), home: m.home) } }
        #expect(throws: FolderMap.Problem.self) { try FolderMap.start(URL(fileURLWithPath: "/System/Library"), home: m.home) }
    }

    @Test func localRulesJoinWhatIsPlainlyTheSame() async throws {
        let map = try await m.read(), plan = LocalPlan.make(for: map), settled = plan.settled(on: map)
        #expect(settled.problems.isEmpty && plan.refused.isEmpty, "\(settled.problems) \(plan.refused)")
        let after = Set(settled.nodes.keys.filter { $0 > 0 && !settled.gone.contains($0) }.map { settled.path($0) })
        #expect(["Projects/website", "Projects/api", "Projects/api 2", "Projects/Harbour", "Projects/blog", "Projects/old-site", "Projects/script-tool", "Projects/ideas.txt", "UW Capstone Project/code", "Documents/tax-2023/return.pdf", "Pictures/photo.jpg", "Documents/budget.xlsx", "Documents/Clients/Acme/Invoices", "Documents/Clients/Birch/Invoices"].allSatisfy(after.contains), "\(after.sorted())")
        #expect(!after.contains("dev-projects") && !after.contains("Code") && after.contains("UW Capstone Project"))
        #expect(plan.changes.allSatisfy { !$0.reason.isEmpty })
    }

    @Test func applyingKeepsProjectsWholeAndUndoRestoresTheOriginalExactly() async throws {
        let before = everything(in: m.home), map = try await m.read(), settled = LocalPlan.make(for: map).settled(on: map)
        #expect(differences(before, everything(in: m.home)).isEmpty, "Looking changes nothing")
        let result = try await m.organizer(map).apply(settled), during = everything(in: m.home)
        #expect(result.skipped.isEmpty && result.moved == settled.count && result.emptied == settled.gone.count, "\(result.skipped)")
        // What's on the disk is what the preview showed.
        let shown = Set(settled.nodes.keys.filter { $0 != 0 && !settled.gone.contains($0) }.map { settled.path($0) }); #expect(shown.isSubset(of: during.keys), "\(shown.subtracting(during.keys))")
        #expect(MessyHome.projects(before) == MessyHome.projects(during) && MessyHome.projects(before).count == 8, "Every project has the very same files")
        // The home folder's own things may change date, but nothing in a system folder does.
        let sacred = { (all: [String: String]) in all.filter { MessyHome.isSacred($0.key) } }; #expect(differences(sacred(before), sacred(during)).isEmpty, "\(differences(sacred(before), sacred(during)))")
        #expect(before.values.filter { $0.contains("SHA256") }.count - 1 <= during.values.filter { $0.contains("SHA256") }.count, "No file is lost")
        let last = try #require(Organizer.last(in: m.logs)), back = await last.undo(); #expect(back.left.isEmpty && back.kept.isEmpty, "\(back)")
        #expect(differences(before, everything(in: m.home)).isEmpty, "\(differences(before, everything(in: m.home)))")
        #expect(Organizer.last(in: m.logs) == nil)
    }

    /// Random plans, most of them nonsense: whatever passes the checks has to be safe, match its preview, and come back.
    @Test func anyPlanThatPassesTheChecksIsSafe() async throws {
        let before = everything(in: m.home), map = try await m.read(), whole = MessyHome.projects(before), sacred = before.filter { MessyHome.isSacred($0.key) && $0.key != "Old Photos" }
        var dice = Dice(seed: ProcessInfo.processInfo.environment["PK_SEED"].flatMap(UInt64.init) ?? 7), moved = 0, dropped = 0
        for round in 0..<(ProcessInfo.processInfo.environment["PK_SEED"] == nil ? 60 : 500) {
            let names = ["Projects", "Work", "projects", "Misc", "../up", "Archive 2020", "Tax", "node_modules", "Library", "Code", ".x", "Thesis"], count = map.items.count
            let folders = (1...4).map { NewFolder(id: -$0, name: names.randomElement(using: &dice)!, parent: Int.random(in: -4...6, using: &dice)) }
            let changes = (0..<14).map { _ in FolderChange(id: Int.random(in: -2..<count + 2, using: &dice), into: Bool.random(using: &dice) ? Int.random(in: -5..<count, using: &dice) : Int.random(in: -3...8, using: &dice), name: Int.random(in: 0...3, using: &dice) == 0 ? names.randomElement(using: &dice) : nil, merges: Int.random(in: 0...2, using: &dice) == 0, reason: "r") }
            let plan = PlanCheck.checked(FolderPlan(folders: folders, changes: changes, by: "Random"), on: map), settled = plan.settled(on: map); dropped += plan.refused.count + settled.problems.count
            let result = try await m.organizer(map).apply(settled); moved += result.moved
            let during = everything(in: m.home)
            #expect(result.skipped.isEmpty, "Round \(round): \(result.skipped)")
            let shown = Set(settled.nodes.keys.filter { $0 != 0 && !settled.gone.contains($0) && (settled.nodes[$0]?.parent != nil) }.map { settled.path($0) }); #expect(shown.isSubset(of: during.keys), "Round \(round): \(shown.subtracting(during.keys))")
            #expect(MessyHome.projects(during).isSuperset(of: whole) || MessyHome.projects(during) == whole, "Round \(round): a project was split: \(whole.subtracting(MessyHome.projects(during)).map(\.first)) \(settled.steps)")
            #expect(sacred.allSatisfy { during[$0.key] == $0.value }, "Round \(round): \(sacred.filter { during[$0.key] != $0.value }.keys)")
            if let record = result.record { let back = await record.undo(); #expect(back.left.isEmpty && back.kept.isEmpty, "Round \(round): \(back)") }
            let now = everything(in: m.home); #expect(differences(before, now).isEmpty, "Round \(round): \(differences(before, now))"); if now != before { break }
        }
        #expect(moved > 100 && dropped > 100, "\(moved) moved, \(dropped) dropped")
    }
    private struct Dice: RandomNumberGenerator { var seed: UInt64; mutating func next() -> UInt64 { seed &+= 0x9E37_79B9_7F4A_7C15; var z = seed; z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB; return z ^ (z >> 31) } }

    @Test func whatIsInUseOrChangedIsSkippedAndSaidSo() async throws {
        let map = try await m.read(), settled = LocalPlan.make(for: map).settled(on: map), before = everything(in: m.home)
        // After the preview: one project gets a new file deep inside, one file is edited, one is replaced, and one project is open.
        try m.f.put("Home/Code/Harbour/Harbour/New.swift", "new", daysAgo: 0); try Data("edited".utf8).write(to: m.h("budget.xlsx")); try FileManager.default.removeItem(at: m.h("photo.jpg")); try m.f.put("Home/photo.jpg", "another", daysAgo: 0)
        let real = m.h("dev-projects/website/src").resolvingSymlinksInPath().path.replacingOccurrences(of: "/var/", with: "/private/var/", options: .anchored)
        let result = try await m.organizer(map) { OpenFiles(paths: [(real, "Cursor")]) }.apply(settled), why = Dictionary(uniqueKeysWithValues: result.skipped.map { ($0.name, $0.why) })
        #expect(why == ["Harbour": "It changed after you looked at the plan.", "budget.xlsx": "It changed after you looked at the plan.", "photo.jpg": "It changed after you looked at the plan.", "website": "Cursor is using it."], "\(why)")
        let now = Set(everything(in: m.home).keys); #expect(["Code/Harbour/Harbour/New.swift", "dev-projects/website/package.json", "budget.xlsx"].allSatisfy(now.contains))
        #expect(!now.contains("dev-projects/api") && ["Projects/api/go.mod", "Projects/api 2/go.mod"].contains(where: now.contains), "What wasn't in use still moved")
        _ = await result.record?.undo(); #expect(Set(everything(in: m.home).keys) == Set(before.keys).union(["Code/Harbour/Harbour/New.swift"]))
        // Nothing at all moves when it's stopped at once.
        let stopped = try await m.organizer(try await m.read()).apply(settled, stop: { true }); #expect(stopped.moved == 0 && stopped.record == nil)
    }

    @Test func repliesAreCheckedAndOnlyNumbersCount() async throws {
        let map = try await m.read(); func id(_ p: String) throws -> Int { try MessyHome.id(map, p) }
        let dev = try id("dev-projects"), code = try id("Code"), blog = try id("Projects/blog"), projects = try id("Projects"), uw = try id("UW Capstone Project"), desktop = try id("Desktop"), site = try id("Desktop/old-site")
        func plan(_ changes: [String], _ folders: [String] = [], wishes: [String] = []) throws -> FolderPlan { try FolderPlanner.check(Data(#"{"folders":[\#(folders.joined(separator: ","))],"changes":[\#(changes.joined(separator: ","))]}"#.utf8), map, wishes: wishes, by: "Claude") }
        func change(_ id: Int, _ into: String, _ name: String = "null", merge: Bool = false) -> String { #"{"id":\#(id),"into":\#(into),"name":\#(name),"merge":\#(merge),"reason":"Because."}"# }
        // Three folders into a new "Projects" where one exists already: that one is used.
        let good = try plan([change(dev, "-1", merge: true), change(code, "-1", merge: true), change(site, "-1")], [#"{"id":-1,"name":"projects","in":0}"#])
        #expect(good.folders.isEmpty && good.changes.map(\.into) == [projects, projects, projects] && good.refused.isEmpty && good.by == "Claude")
        // With no such folder, the fullest of them is renamed instead of making a new one.
        let named = try plan([change(dev, "-1", merge: true), change(code, "-1", merge: true)], [#"{"id":-1,"name":"Software","in":0}"#]); #expect(named.folders.isEmpty && named.changes.count == 2 && named.changes.first { $0.id == dev }?.name == "Software" && named.changes.first { $0.id == code }?.into == dev, "\(named)")
        // None of these survive.
        for (what, bad) in [("a project renamed", change(blog, "null", "\"Weblog\"")), ("a project emptied", change(blog, "\(code)", merge: true)), ("into a project", change(uw, "\(blog)")), ("the Desktop", change(desktop, "\(code)")), ("a name lost", change(uw, "null", "\"School\"")), ("a generic name", change(uw, "null", "\"Misc\"")), ("nothing real", change(9_999, "0")), ("into nothing real", change(uw, "-7")), ("into itself", change(uw, "\(uw)", merge: true)), ("a path", change(uw, "null", "\"../UW\"")), ("the start", change(0, "\(uw)"))] { #expect(try plan([bad]).changes.isEmpty, "\(what)") }
        #expect(try plan([change(uw, "null", "\"UW Capstone\"")]).changes.count == 1)
        // What someone asked to keep is kept, whatever the answer says.
        let kept = try plan([change(site, "\(projects)"), change(dev, "\(projects)", merge: true)], wishes: ["Keep my Desktop as it is, and fewer folders"]); #expect(kept.changes.map(\.id) == [dev])
        #expect(PlanCheck.pinned(by: ["keep everything in Projects"], on: map).isEmpty && PlanCheck.pinned(by: ["please don’t touch Code."], on: map).contains(code))
        #expect(throws: AIFailure.unreadable) { try FolderPlanner.check(Data("{}".utf8), map, by: "Claude") }
        // Unticking one leaves the rest.
        let some = good.settled(on: map, without: [dev]); #expect(try some.path(id("dev-projects/website")) == "dev-projects/website" && some.path(id("Code/Harbour")) == "Projects/Harbour")
    }

    @Test func onlyNamesPlacesSizesAndDatesAreSent() async throws {
        try m.f.put("Home/Documents/letter.txt", "SECRET CONTENTS")
        let map = try await m.read(), prompt = try FolderPlanner.prompt(map, wishes: ["fewer folders"], earlier: nil)
        #expect(prompt.data.contains("UW Capstone Project") && prompt.data.contains("letter.txt") && !prompt.data.contains("SECRET") && !prompt.data.contains(m.home.path) && !prompt.data.contains("left-pad"))
        #expect(prompt.instructions.contains("fewer folders") && !prompt.instructions.contains("UW Capstone Project/") && (try? JSONSerialization.jsonObject(with: Data(prompt.schema.utf8))) != nil)
        #expect(!MessyHome.sacred.contains { !["go", "Old Photos", "package.json"].contains($0) && prompt.data.contains("\"\($0)\"") })
        let plan = LocalPlan.make(for: map), settled = plan.settled(on: map), id = try MessyHome.id(map, "Documents/lease.pdf"), question = try FolderPlanner.question("What’s in here?", about: id, map, plan, settled)
        #expect(!question.data.contains(m.home.path) && !question.data.contains("SECRET") && question.data.contains("lease.pdf"))
        let said = try await FolderPlanner.answer("Why?", about: id, map, plan, settled, provider: MockProvider { _ in #"{"answer":"It stays."}"# }); #expect(said == "It stays.")
        #expect(FolderPlanner.answer(about: try MessyHome.id(map, "Desktop/old-site"), map, plan, settled).contains("on its own in Desktop"))
    }

    @Test func oldPathsAreFound() async throws {
        let agents = "Home/Library/LaunchAgents/com.example.sync.plist"; try m.f.put(agents, "<string>\(m.h("Code/api").path)/run</string>"); try m.f.put("Home/bin/go.sh", "cd \"$HOME/Code\"\n"); try m.f.put("Home/dev-projects/api/venv/pyvenv.cfg"); try m.f.put("Home/.claude/projects/" + String(m.h("Desktop/old-site").path.map { $0.isLetter || $0.isNumber ? $0 : "-" }) + "/x.jsonl")
        let map = try await m.read(), settled = LocalPlan.make(for: map).settled(on: map), found = await OldPaths.find(map, settled, home: m.home), said = Set(found.map { "\(map.path($0.item)) \($0.source)" })
        #expect(said.isSuperset(of: ["dev-projects/website .zshrc", "Code/api com.example.sync.plist", "dev-projects/website site-link", "dev-projects/api api", "Desktop/old-site Claude Code", "Code go.sh"]), "\(said)")
        for (text, yes) in [("cd ~/dev", true), ("cd ~/dev-old", false), ("cd ~/dev/x", true), ("\"$HOME/dev\"", true), ("/tmp/dev", false), ("~/developer", false)] { #expect(OldPaths.mentions(text, m.h("dev"), home: m.home) == yes, "\(text)") }
    }

    /// The small file an archived project leaves behind stays, and so does the folder it's in.
    @Test func archivedProjectsStayPut() async throws {
        try m.f.put("Home/dev-projects/old-app.archived"); try m.f.put("Home/Documents/Archived Projects/old-app.aar"); let map = try await m.read(), paths = map.items.map { map.path($0.id) }
        #expect(!paths.contains { $0.hasSuffix(".archived") || $0.contains("Archived Projects") }, "\(paths)")
        let dev = try MessyHome.id(map, "dev-projects"), plan = PlanCheck.checked(FolderPlan(changes: [FolderChange(id: dev, into: try MessyHome.id(map, "Projects"), merges: true, reason: "r")], by: "Claude"), on: map)
        #expect(plan.changes.isEmpty && plan.refused.first?.why.contains("archived projects") == true); #expect(LocalPlan.make(for: map).changes.allSatisfy { $0.id != dev })
    }

    /// "new/new/new" becomes one "new", whether the plan names every level or only one.
    @Test func foldersInsideFoldersOfTheSameNameAreFlattened() async throws {
        let map = try await m.read(), before = everything(in: m.home), a = try MessyHome.id(map, "Desktop/new"), b = try MessyHome.id(map, "Desktop/new/new"), c = try MessyHome.id(map, "Desktop/new/new/new")
        for (what, changes, place) in [("each level", [FolderChange(id: b, into: a, merges: true, reason: "r"), FolderChange(id: c, into: b, merges: true, reason: "r")], "Desktop/new/deep/thesis.docx"), ("the other way round", [FolderChange(id: c, into: b, merges: true, reason: "r"), FolderChange(id: b, into: a, merges: true, reason: "r")], "Desktop/new/deep/thesis.docx"), ("one level", [FolderChange(id: b, into: a, merges: true, reason: "r")], "Desktop/new/new/deep/thesis.docx")] {
            let plan = PlanCheck.checked(FolderPlan(changes: changes, by: "Claude"), on: map), settled = plan.settled(on: map); #expect(plan.refused.isEmpty && settled.problems.isEmpty, "\(what): \(plan.refused)")
            let result = try await m.organizer(map).apply(settled); #expect(result.skipped.isEmpty && everything(in: m.home)[place] != nil, "\(what): \(result.skipped)")
            _ = await result.record?.undo(); #expect(differences(before, everything(in: m.home)).isEmpty, "\(what)")
        }
    }

    /// One real answer about the made-up home folder. It uses someone's own subscription, so it only runs when asked: PK_LIVE_ORGANIZE=claude
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PK_LIVE_ORGANIZE"] != nil)) func aRealProviderMakesAPlan() async throws {
        let provider = try #require(Providers.all.first { $0.id == ProcessInfo.processInfo.environment["PK_LIVE_ORGANIZE"] }), map = try await m.read(), before = everything(in: m.home), start = Date.now
        let plan = try await FolderPlanner.plan(map, provider: provider), settled = plan.settled(on: map)
        print("LIVE \(plan.changes.count) changes in \(Int(-start.timeIntervalSinceNow)) s, refused:", plan.refused.map { "\($0.id.map { map.holds($0) ? map.path($0) : "\($0)" } ?? "new"): \($0.why)" }, "problems:", settled.problems)
        for change in plan.changes { print("LIVE", map.path(change.id), settled.gone.contains(change.id) ? "is emptied into \(change.into.map { settled.path($0) } ?? "?")" : "-> \(settled.path(change.id))", "|", change.reason) }
        #expect(!plan.changes.isEmpty)
        let site = try MessyHome.id(map, "Desktop/old-site"), said = try await FolderPlanner.answer("What’s in here?", about: site, map, plan, settled, provider: provider); print("LIVE answer:", said); #expect(said.count < 401)
        let result = try await m.organizer(map).apply(settled); #expect(result.skipped.isEmpty && MessyHome.projects(everything(in: m.home)) == MessyHome.projects(before), "\(result.skipped)")
        _ = await result.record?.undo(); #expect(differences(before, everything(in: m.home)).isEmpty)
    }

    /// How long a big home folder takes. PK_SCALE=1
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PK_SCALE"] != nil)) func aBigHomeFolderStaysQuick() async throws {
        for a in 0..<30 { for b in 0..<20 { for c in 0..<25 { try m.f.put("Home/Documents/Topic \(a)/Part \(b)/Note \(c).txt", "x") } } }
        for p in 0..<60 { try m.f.put("Home/work-\(p % 3)/app-\(p)/package.json"); for i in 0..<60 { try m.f.put("Home/work-\(p % 3)/app-\(p)/src/f\(i).ts") } }
        func time<T>(_ what: String, _ work: () async throws -> T) async rethrows -> T { let start = Date.now; let made = try await work(); print("LIVE \(what): \((-start.timeIntervalSinceNow * 1000).rounded()) ms"); return made }
        let map = try await time("read") { try await m.read() }, plan = await time("plan") { LocalPlan.make(for: map) }, settled = await time("settle") { plan.settled(on: map) }
        print("LIVE \(map.items.count) items, \(settled.count) moves, \(try FolderPlanner.prompt(map, wishes: [], earlier: nil).data.utf8.count) bytes sent")
        _ = await time("old paths") { await OldPaths.find(map, settled, home: m.home) }
        let result = try await time("apply") { try await m.organizer(map) { OpenFiles.now() }.apply(settled) }; #expect(result.skipped.isEmpty, "\(result.skipped.prefix(3))")
        _ = await time("undo") { await result.record?.undo() }
    }
}
