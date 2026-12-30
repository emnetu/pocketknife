import Foundation
import Registry

/// One line in the list: an app with its helpers, or a program with the ones it started.
public struct Running: Identifiable, Equatable, Sendable {
    public enum Group: Int, Sendable, CaseIterable { case leftover, idle, onPurpose, inUse }
    public let id: String
    public var name: String
    /// The program the rest belong to comes first.
    public var members: [ProcessFacts]
    /// The app it is, or came from.
    public var app: URL?
    public var bundleID: String?
    public var project: String?
    public var group: Group
    public var reason: String
    /// It's an app with windows, so it's asked to quit the way the Dock asks.
    public var isApp = false
    /// Nothing on this Mac speaks against it being a leftover. An AI can only call something a leftover when this is true.
    public var mayGo = false
    public var idle: TimeInterval?
    public var root: ProcessFacts { members[0] }
    public var memory: Int64 { members.reduce(0) { $0 + $1.memory } }
    public var ports: [UInt16] { Array(Set(members.flatMap(\.ports))).sorted() }
    /// Its command line, with anything private taken out.
    public var command: String { Secrets.hide(root.arguments.isEmpty ? [root.path] : root.arguments) }
    public init(id: String, name: String, members: [ProcessFacts], group: Group, reason: String) { self.id = id; self.name = name; self.members = members; self.group = group; self.reason = reason }
}

/// What someone is doing, worked out from what's in front of them and what changed lately.
public struct Surroundings: Sendable {
    public struct App: Equatable, Sendable {
        public var pid: Int32, place: String, bundleID: String?, name: String
        /// It has a Dock icon and windows, rather than living in the menu bar or out of sight.
        public var hasWindows: Bool, launched: Date?
        public init(pid: Int32, place: String, bundleID: String?, name: String, hasWindows: Bool = true, launched: Date? = nil) { self.pid = pid; self.place = place; self.bundleID = bundleID; self.name = name; self.hasWindows = hasWindows; self.launched = launched }
    }
    public var now = Date.now
    /// When the app started paying attention. Nothing before that is known.
    public var watching = Date.now
    public var front: String?
    public var apps: [App] = []
    /// When each app was last in front, and when it was seen to quit.
    public var used: [String: Date] = [:], quit: [String: Date] = [:]
    /// False when macOS didn't say in time what it runs by itself. Then nothing can be called left over.
    public var knowsJobs = true
    public var jobs: [Int32: String] = [:], scheduled: Set<String> = [], awake: Set<Int32> = []
    /// Folders open in an editor.
    public var open: Set<String> = []
    /// An editor is running that doesn't say what it has open.
    public var quietEditor = false
    /// The last time each program did any real work, and whether it's doing some now. Nil until it's been seen twice.
    public var worked: [ProcessFacts.Key: Date] = [:], busy: [ProcessFacts.Key: Bool] = [:]
    /// When each program was last seen at work, for the ones that were.
    public var seenWorking: [ProcessFacts.Key: Date] = [:]
    public var me = getpid()
    /// Finds the project a folder belongs to.
    public var project: @Sendable (String) -> NearbyProject? = { NearbyProject.around($0) }
    public init() {}
}

public enum Sorting {
    /// In use for this long after it was last touched.
    static let recent: TimeInterval = 30 * 60
    /// A project counts as closed, and a program as left behind, only after this long.
    static let cold: TimeInterval = 2 * 3600, settled: TimeInterval = 3600

    public static func sort(_ snapshot: Snapshot, parents: [Int32: Int32], _ around: Surroundings) -> [Running] {
        var units = units(snapshot, parents: parents, around)
        // A project is open while an editor has it, a terminal in it is in use, or its files are changing.
        var projects: [String: NearbyProject?] = [:]
        func project(_ folder: String?) -> NearbyProject? {
            guard let folder else { return nil }
            if let known = projects[folder] { return known }
            let found = around.project(folder); projects[folder] = .some(found); return found
        }
        var active = around.open
        for unit in units { for f in unit.members {
            guard let used = f.terminalUsed, around.now.timeIntervalSince(used) < cold, let folder = f.folder, let root = project(folder)?.root else { continue }
            active.insert(root)
        } }
        func isOpen(_ p: NearbyProject) -> Bool {
            if active.contains(where: { $0 == p.root || p.root.hasPrefix($0 + "/") || $0.hasPrefix(p.root + "/") }) { return true }
            guard let changed = p.changed else { return true }
            return around.now.timeIntervalSince(changed) < (around.quietEditor ? 24 * 3600 : cold)
        }
        for i in units.indices {
            let p = units[i].members.lazy.compactMap { project($0.folder) }.first
            units[i].project = p?.name
            judge(&units[i], project: p, isOpen: p.map(isOpen) ?? false, around)
        }
        // An app stays as long as anything inside it does.
        for i in units.indices where units[i].isApp && units[i].group == .idle {
            let inside = units.filter { $0.host == units[i].running.id }
            if let one = inside.first(where: { $0.group == .inUse || $0.group == .onPurpose }) { units[i].group = .inUse; units[i].reason = "“\(one.name)” is still running in it." }
            else if !inside.isEmpty { units[i].reason += " Quitting it also ends \(inside.count == 1 ? "“\(inside[0].name)”" : "\(inside.count) programs") inside it." }
        }
        return units.map(\.running).sorted { ($0.group.rawValue, -$0.memory, $0.id) < ($1.group.rawValue, -$1.memory, $1.id) }
    }

    // MARK: What belongs together

    /// A line in the making, with where it runs.
    @dynamicMemberLookup struct Unit {
        var running: Running, host: String?
        subscript<T>(dynamicMember path: WritableKeyPath<Running, T>) -> T { get { running[keyPath: path] } set { running[keyPath: path] = newValue } }
        subscript<T>(dynamicMember path: KeyPath<Running, T>) -> T { running[keyPath: path] }
    }

    /// The app a program lives inside. Runtimes that happen to be packed as an app, the ones in Xcode, and tools an app keeps in its own data belong to whoever started them.
    static func bundle(_ path: String) -> String? {
        guard let end = path.range(of: ".app/") else { return nil }
        let place = String(path[..<end.lowerBound]) + ".app"
        return place.hasSuffix("/Python.app") || path.contains(".app/Contents/Developer/") || place.contains("/Library/Application Support/") || place.contains("/.") ? nil : place
    }

    private static func units(_ snapshot: Snapshot, parents: [Int32: Int32], _ around: Surroundings) -> [Unit] {
        let mine = Dictionary(snapshot.processes.filter { !ProcessReader.isSystem($0) && $0.user == getuid() && !(around.jobs[$0.pid] ?? "").hasPrefix("com.apple.") }.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let apps = Dictionary(around.apps.filter { !ProcessReader.isSystem($0.place) }.map { ($0.place, $0) }, uniquingKeysWith: { a, b in a.hasWindows ? a : b })
        // Each program gets the id of the line it's on. An app's line is its place on disk, anything else the program that started it.
        var lines: [Int32: String] = [:], hosts: [String: String] = [:]
        func line(_ pid: Int32, _ depth: Int) -> String? {
            if let known = lines[pid] { return known }
            guard depth < 64, let f = mine[pid] else {
                // Something of macOS's own, such as `login`, can stand between a terminal and its shell.
                guard depth < 64, pid > 1, let up = parents[pid], up != pid else { return nil }
                return line(up, depth + 1)
            }
            let up = parents[pid].flatMap { $0 > 1 ? line($0, depth + 1) : nil }, own = "\(f.key.pid)-\(f.key.seconds)-\(f.key.micros)"
            let result: String
            if let place = bundle(f.path) { result = place }
            else if let up {
                let parent = parents[pid].flatMap { mine[$0] }
                let typed = parent.map(Known.isPrompt) ?? false, isAgent: Bool = if case .agent? = Known.kind(f) { true } else { false }
                if Known.isPrompt(f) { result = up }
                // Started from a prompt, or an agent some app keeps: it can be judged without its host.
                else if typed || isAgent && up.hasSuffix(".app") { result = own; hosts[own] = up }
                else { result = up }
            } else { result = own }
            lines[pid] = result
            return result
        }
        var together: [String: [ProcessFacts]] = [:]
        for f in mine.values { if let id = line(f.pid, 0) { together[id, default: []].append(f) } }
        return together.compactMap { id, all in
            let place = id.hasSuffix(".app") ? id : nil, app = place.flatMap { apps[$0] }
            // The app itself, or the oldest, leads.
            let sorted = all.sorted { a, b in (a.pid == app?.pid ? 0 : 1, depth(a.pid, parents), a.key.seconds, a.pid) < (b.pid == app?.pid ? 0 : 1, depth(b.pid, parents), b.key.seconds, b.pid) }
            // A prompt nobody hosts has nothing to say.
            if place == nil, Known.isPrompt(sorted[0]), sorted.count == 1 { return nil }
            var one = Running(id: id, name: app?.name ?? place.map { String(($0 as NSString).lastPathComponent.dropLast(4)) } ?? Known.title(sorted[0]), members: sorted, group: .onPurpose, reason: "")
            one.app = place.map { URL(fileURLWithPath: $0) }; one.bundleID = app?.bundleID; one.isApp = app != nil
            return Unit(running: one, host: hosts[id])
        }
    }
    private static func depth(_ pid: Int32, _ parents: [Int32: Int32]) -> Int { var n = 0, at = pid; while n < 64, at > 1, let up = parents[at] { n += 1; at = up }; return n }

    // MARK: What to do with it

    private static func judge(_ u: inout Unit, project: NearbyProject?, isOpen: Bool, _ around: Surroundings) {
        func say(_ group: Running.Group, _ reason: String) { u.group = group; u.reason = reason }
        let all = u.members, now = around.now
        if all.contains(where: { $0.pid == around.me }) { return say(.inUse, "This is the app you’re looking at.") }
        let busy = all.contains { around.busy[$0.key] == true }, unseen = !around.knowsJobs || all.contains { $0.isPartial || around.busy[$0.key] == nil }
        // A pause isn't the end. What worked within the hour may only be between two rounds, or waiting on an overloaded Mac.
        let lately = all.compactMap { around.seenWorking[$0.key] }.max().map { now.timeIntervalSince($0) }.flatMap { $0 < settled ? $0 : nil }
        let rest = all.map { around.worked[$0.key] ?? $0.key.started }.max().map { now.timeIntervalSince($0) } ?? 0
        let job = all.lazy.compactMap { around.jobs[$0.pid] ?? $0.job }.first ?? (all.contains { f in around.scheduled.contains(f.path) || f.arguments.contains(where: around.scheduled.contains) } ? "" : nil)

        if let place = u.app?.path, u.isApp {
            let app = around.apps.first { $0.place == place }!, last = around.used[place]
            if around.front == place { u.idle = 0; return say(.inUse, "You’re using it now.") }
            if let last, now.timeIntervalSince(last) < recent { return say(.inUse, "You used it \(ago(now.timeIntervalSince(last))) ago.") }
            if let opened = app.launched, now.timeIntervalSince(opened) < recent { return say(.inUse, "You opened it \(ago(now.timeIntervalSince(opened))) ago.") }
            if all.contains(where: { around.awake.contains($0.pid) }) { return say(.inUse, "It asked macOS to stay awake, as apps do for a call, music or an export.") }
            if let id = app.bundleID, Known.syncApps.contains(id) { return say(.onPurpose, "Keeps your files in sync.") }
            if let id = app.bundleID, Known.containerApps.contains(id) { return say(.onPurpose, "Runs your containers.") }
            if !app.hasWindows { return say(.onPurpose, "Works in the menu bar or in the background.") }
            u.idle = now.timeIntervalSince(last ?? around.watching)
            return say(.idle, (last.map { "Open, but not used for \(ago(now.timeIntervalSince($0)))." } ?? "Open, but not used since \(AppInfo.name) began watching \(ago(now.timeIntervalSince(around.watching))) ago.") + (busy ? " It may be working on something." : ""))
        }

        let own = Known.kind(u.root), here = project.map { " in “\($0.name)”" } ?? ""
        if all.contains(where: { around.awake.contains($0.pid) }) { return say(.inUse, "It asked macOS to stay awake, so it’s busy with something.") }
        for f in all { if case .waits(let why)? = Known.kind(f) { return say(.onPurpose, why) } }
        if let job { return say(.onPurpose, job.isEmpty ? "Set up to start by itself." : "Set up to start by itself, as “\(Secrets.hide(job))”.") }
        if let place = u.app?.path {
            // Helpers whose app isn't running.
            let gone = now.timeIntervalSince(around.quit[place] ?? around.watching)
            if !u.ports.isEmpty { return say(.onPurpose, "Other programs can connect to it\(port(u.ports)).") }
            if busy || all.contains(where: \.reachesOut) { return say(.onPurpose, "\(u.name) isn’t open, but this part of it is still working.") }
            if let lately { return say(.onPurpose, "\(u.name) isn’t open, but this part of it worked \(ago(lately)) ago.") }
            guard gone >= settled, !unseen, all.allSatisfy({ now.timeIntervalSince($0.key.started) >= settled }) else { return say(.onPurpose, "Part of \(u.name), which isn’t open. It may still be closing.") }
            u.mayGo = true; u.idle = rest
            return say(.leftover, "Left behind by \(u.name), which quit \(around.quit[place] == nil ? "over " : "")\(ago(gone)) ago.")
        }
        if isOpen, let project { return say(.inUse, "Part of “\(project.name)”, which is open.") }
        if let host = u.host {
            // It still has a terminal or an app around it.
            let inside = host.hasSuffix(".app") ? String((host as NSString).lastPathComponent.dropLast(4)) : "a terminal"
            let quiet = min(rest, all.compactMap(\.terminalUsed).max().map { now.timeIntervalSince($0) } ?? rest)
            guard !busy, !unseen, quiet >= settled else { return say(.inUse, "Running in \(inside)\(here).") }
            if !u.ports.isEmpty, own != .devServer { return say(.onPurpose, "Waiting for connections\(port(u.ports)).") }
            u.idle = quiet
            return say(.idle, "Quiet in \(inside)\(here) for \(ago(quiet)).")
        }

        // Nothing around it any more: whoever started it is gone.
        let age = now.timeIntervalSince(u.root.key.started), old = age >= settled
        if all.contains(where: \.hasVisitors) { return say(.inUse, "Something is connected to it\(port(u.ports)).") }
        if !u.ports.isEmpty, own != .devServer { return say(.onPurpose, "Waiting for connections\(port(u.ports)).") }
        if all.contains(where: \.reachesOut) { return say(.onPurpose, "It’s connected to another computer.") }
        guard old else { return say(.onPurpose, "Started \(ago(age)) ago, so it may still be needed.") }
        if own == .devServer {
            guard project != nil else { return say(.onPurpose, "A development server, but its project can’t be seen from here.") }
            guard !unseen else { return say(.onPurpose, "Still finding out what it does.") }
            u.mayGo = true; u.idle = rest
            return say(.leftover, "A development server for “\(project!.name)”, which nobody has open.")
        }
        if busy { return say(.onPurpose, "It’s working on something.") }
        if let lately { return say(.onPurpose, "It worked \(ago(lately)) ago, so it may not be finished.") }
        guard !unseen else { return say(.onPurpose, "Still finding out what it does.") }
        if all.contains(where: { $0.keepsLog || $0.outlivesTerminal }) { return say(.onPurpose, "Started so that it keeps going by itself.") }
        // A script that has worked hard for its age may only be resting between two rounds.
        guard all.reduce(0, { $0 + max($1.cpu, $1.wanted) + $1.gpu }) < age * 0.02 else { return say(.onPurpose, "It has done a lot of work, so it may not be finished.") }
        u.mayGo = true; u.idle = rest
        switch own {
        case .agentHelper: return say(.leftover, "Helped an AI agent that has since finished.")
        case .agent: return say(.leftover, "An agent whose window is gone, quiet for \(ago(rest)).")
        case .script where project != nil && all.contains(where: \.byAgent): return say(.leftover, "Started by an AI agent for “\(project!.name)”, and quiet since.")
        case .script where project != nil: return say(.leftover, "Left over from “\(project!.name)”, which nobody has open.")
        default: return say(.onPurpose, "Not sure what this is for, so it stays.")
        }
    }
    private static func port(_ ports: [UInt16]) -> String { ports.first.map { " on port \($0)" } ?? "" }

    static func ago(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        func say(_ n: Int, _ what: String) -> String { n == 1 ? (what == "hour" ? "an hour" : "a \(what)") : "\(n) \(what)s" }
        return minutes < 1 ? "a moment" : minutes < 60 ? say(minutes, "minute") : minutes < 48 * 60 ? say(minutes / 60, "hour") : say(minutes / 1440, "day")
    }

    /// "You’re working in Cursor and Blender, so those are protected."
    public static func opening(_ around: Surroundings) -> String {
        let names = around.apps.filter { $0.hasWindows && $0.pid != around.me && $0.bundleID != "com.apple.finder" }
            .compactMap { app -> (String, Date)? in
                let last = around.front == app.place ? around.now : around.used[app.place]
                return last.flatMap { around.now.timeIntervalSince($0) < recent ? (app.name, $0) : nil }
            }.sorted { $0.1 > $1.1 }.prefix(3).map(\.0)
        guard !names.isEmpty else { return "Anything you’ve used in the last half hour is protected." }
        return "You’re working in \(names.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))), so \(names.count == 1 ? "that’s" : "those are") protected."
    }
}

/// The folder a program works for: the nearest one that holds a repository or a build file.
public struct NearbyProject: Equatable, Sendable {
    public let root: String, name: String
    /// The last time anything near its top changed. Nil when it can't be looked at, which counts as open.
    public let changed: Date?
    public init(root: String, name: String, changed: Date?) { self.root = root; self.name = name; self.changed = changed }

    static let signs = [".git", "package.json", "pyproject.toml", "requirements.txt", "Cargo.toml", "go.mod", "Gemfile", "Package.swift", "composer.json", "pom.xml", "build.gradle", "docker-compose.yml", "docker-compose.yaml", "compose.yml", "compose.yaml", "deno.json", "manage.py"]
    /// Places macOS asks about before an app may look in them. Tidying up is no reason to bring up that question.
    public static let guarded = ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage"].map { NSHomeDirectory() + "/" + $0 }

    public static func around(_ folder: String, home: String = NSHomeDirectory(), guarded: [String] = guarded) -> NearbyProject? {
        var place = URL(fileURLWithPath: folder).standardizedFileURL
        guard folder != "/", folder != home, !folder.hasPrefix("/Volumes/") else { return nil }
        if guarded.contains(where: { folder == $0 || folder.hasPrefix($0 + "/") }) { return NearbyProject(root: folder, name: place.lastPathComponent, changed: nil) }
        var found: URL?
        for _ in 0..<12 where place.path != "/" && place.path != home {
            if let sign = signs.first(where: { FileManager.default.fileExists(atPath: place.appendingPathComponent($0).path) }) { found = place; if sign == ".git" { break } }
            place.deleteLastPathComponent()
        }
        return found.map { NearbyProject(root: $0.path, name: $0.lastPathComponent, changed: lastChange($0)) }
    }

    /// Looks two levels down, and at what Git writes when someone commits, switches or stages. Builds and packages don't count: programs write those by themselves.
    static func lastChange(_ root: URL) -> Date? {
        var last: Date?, looked = 0
        func note(_ url: URL) { if let date = try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date, date > last ?? .distantPast { last = date } }
        for name in ["index", "HEAD", "logs/HEAD", "FETCH_HEAD", "COMMIT_EDITMSG"] { note(root.appendingPathComponent(".git/\(name)")) }
        func look(_ folder: URL, _ depth: Int) {
            for item in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey])) ?? [] where looked < 1_500 {
                let name = item.lastPathComponent
                guard !name.hasPrefix(".") || name.hasPrefix(".env"), !["node_modules", "build", "dist", "target", "out", "venv", "__pycache__", "DerivedData", "Pods", "vendor", "coverage", "logs", "tmp"].contains(name), !name.hasSuffix(".log") else { continue }
                looked += 1
                let v = try? item.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
                if v?.isDirectory == true { if depth < 3 { look(item, depth + 1) } } else if let date = v?.contentModificationDate, date > last ?? .distantPast { last = date }
            }
        }
        look(root, 0)
        return last
    }
}
