import AppleArchive
import CryptoKit
import Foundation
import System
import Testing
@testable import Core

/// Only ever on projects made here, with a Trash of their own.
private final class Place {
    let root: URL, home: URL, bin: URL, list: ArchiveList
    init() throws {
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("pk-archive-\(UUID().uuidString)")
        for name in ["Home/Code", "Bin"] { try FileManager.default.createDirectory(at: made.appendingPathComponent(name), withIntermediateDirectories: true) }
        root = URL(fileURLWithPath: String(cString: realpath(made.path, nil))); home = root.appendingPathComponent("Home"); bin = root.appendingPathComponent("Bin")
        list = ArchiveList(file: root.appendingPathComponent("archived.json"))
    }
    /// The same place, as another start of the app finds it.
    init(again path: String) {
        root = URL(fileURLWithPath: path); home = root.appendingPathComponent("Home"); bin = root.appendingPathComponent("Bin"); isMine = false
        list = ArchiveList(file: root.appendingPathComponent("archived.json"))
    }
    private var isMine = true
    deinit { guard isMine else { return }; Self.loosen(root); try? FileManager.default.removeItem(at: root) }

    /// The pipes go first, because chmod would open one and wait for ever.
    static func loosen(_ url: URL) { sh("chflags -R nouchg '\(url.path)'; find '\(url.path)' -type d -exec chmod u+rwx {} +; find '\(url.path)' -type p -delete; chmod -R -N '\(url.path)'; chmod -R u+rwx '\(url.path)'") }

    var mac: ArchivePlace { .init(kind: .mac, name: "This Mac", folder: home.appendingPathComponent(Archives.folderName)) }
    func archives(_ extra: [ArchivePlace] = [], open: @escaping @Sendable () -> OpenFiles = { OpenFiles(paths: []) }, trash: (@Sendable (URL) throws -> URL)? = nil) -> Archives {
        let bin = bin, places = [mac] + extra
        return Archives(list: list, limits: Limits(allowed: [home]), places: { places }, open: open, trash: trash ?? { url in
            let to = bin.appendingPathComponent(UUID().uuidString + " " + url.lastPathComponent); try FileManager.default.moveItem(at: url, to: to); return to
        })
    }
    func finder(open: @escaping @Sendable () -> OpenFiles = { OpenFiles(paths: []) }) -> ProjectFinder { ProjectFinder(limits: Limits(allowed: [home]), home: home, least: 100_000, open: open) }
    func look(_ name: String) async throws -> OldProject { try #require(try await finder().look(in: home).projects.first { $0.name == name }) }

    @discardableResult func write(_ path: String, _ text: String = "words", months: Int = 14) throws -> URL {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url); try age(url, months); return url
    }
    func age(_ url: URL, _ months: Int) throws { try FileManager.default.setAttributes([.modificationDate: Calendar.current.date(byAdding: .month, value: -months, to: .now)!], ofItemAtPath: url.path) }

    /// A project with everything awkward in it.
    func shop(_ name: String = "Code/shop", months: Int = 14) throws -> URL {
        let folder = home.appendingPathComponent(name)
        try write("\(name)/package.json", "{}", months: months); try write("\(name)/src/index.js", "let a = 1", months: months); try write("\(name)/src/Ångström ☕️.txt", "é", months: months)
        try write("\(name)/node_modules/lib/big.js", String(repeating: "module.exports = 1;\n", count: 40_000), months: 0)
        try write("\(name)/.git/HEAD", "ref: refs/heads/main", months: months); try write("\(name)/.git/logs/HEAD", "x", months: months); try write("\(name)/.git/FETCH_HEAD", "x", months: 0)
        // Random bytes don't shrink, and there are more than one read's worth.
        var random = Data(count: 2_500_000); random.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
        try random.write(to: folder.appendingPathComponent("photo.raw")); try age(folder.appendingPathComponent("photo.raw"), months)
        sh("""
        cd '\(folder.path)'; mkdir -p empty 'locked dir'; echo r > 'locked dir/read only'; chmod 444 'locked dir/read only'; : > nothing; touch -t 202401010101 nothing 'locked dir/read only'
        chmod 755 src/index.js; ln -s src/index.js main; ln -s ../../nowhere broken; ln -s 'locked dir' folderlink; ln src/index.js twin; mkfifo pipe; touch -t 202401010101 pipe; mkfile -n 3m sparse; touch -t 202401010101 sparse
        xattr -w user.note 'keep me' src/index.js; xattr -w user.note 'folder too' empty; xattr -ws user.note 'a link' main; chmod +a 'everyone deny delete' nothing; echo k > stuck; touch -t 202401010101 stuck; chflags uchg stuck
        chmod 555 'locked dir'; touch -t 202401010101 empty 'locked dir' .
        """)
        return folder
    }
    /// Every name with its kind, permissions, date to the nanosecond, lock, tags and bytes. Worked out apart from the code being tested.
    func picture(_ folder: URL) throws -> [String: String] {
        var all: [String: String] = [:]
        for name in [""] + (try FileManager.default.subpathsOfDirectory(atPath: folder.path)) where name != "pipe" {
            let path = name.isEmpty ? folder.path : folder.path + "/" + name
            var s = stat(); #expect(lstat(path, &s) == 0)
            let kind = s.st_mode & S_IFMT, bytes = kind == S_IFREG ? SHA256.hash(data: try Data(contentsOf: URL(fileURLWithPath: path))).description : kind == S_IFLNK ? try FileManager.default.destinationOfSymbolicLink(atPath: path) : ""
            var tag = [UInt8](repeating: 0, count: 64); let long = getxattr(path, "user.note", &tag, 64, 0, XATTR_NOFOLLOW)
            all[name] = "\(s.st_mode) \(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec) \(s.st_flags) \(long > 0 ? String(decoding: tag.prefix(long), as: UTF8.self) : "-") \(bytes)"
        }
        return all
    }
    func names(_ url: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }
}

@discardableResult private func sh(_ words: String) -> String {
    let run = Process(), out = Pipe(); run.executableURL = URL(fileURLWithPath: "/bin/sh"); run.arguments = ["-c", words]; run.standardOutput = out; run.standardError = FileHandle.nullDevice
    try? run.run(); let said = (try? out.fileHandleForReading.readToEnd()) ?? nil; run.waitUntilExit()
    return String(decoding: said ?? Data(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}
private final class Once: @unchecked Sendable { private let lock = NSLock(); private var done = false; func first() -> Bool { lock.withLock { defer { done = true }; return !done } } }

/// Something to do when a certain step is reached.
private final class Bell: @unchecked Sendable { private let lock = NSLock(); private var kept: (@Sendable () -> Void)?; var act: (@Sendable () -> Void)? { get { lock.withLock { kept } } set { lock.withLock { kept = newValue } } }; func ring() { act?() } }
/// What happened, in order.
private final class Tally: @unchecked Sendable { private let lock = NSLock(); private var kept: [Bool] = []; var all: [Bool] { lock.withLock { kept } }; @discardableResult func add(_ one: Bool) -> Int { lock.withLock { kept.append(one); return kept.count } } }
/// The unfinished pieces that notes of work in progress speak of.
private final class Names: @unchecked Sendable {
    private let lock = NSLock(); private var kept: Set<String> = []; var all: Set<String> { lock.withLock { kept } }
    func add(_ note: URL) { let found = Self.pieces(note); lock.withLock { kept.formUnion(found) } }
    static func pieces(_ note: URL) -> [String] { ((try? String(contentsOf: note, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { try? Archives.reader.decode(JobNote.Entry.self, from: Data($0.utf8)) }.flatMap(\.pieces) }
}
/// Work that stops itself at an exact point, so how busy the Mac is makes no difference.
private enum Stopped {
    static func run<T: Sendable>(_ body: @escaping @Sendable (@escaping @Sendable () -> Void) async throws -> T) async throws -> T {
        let bell = Bell(), ready = AsyncStream<Void>.makeStream()
        let work = Task { for await _ in ready.stream { break }; return try await body { bell.ring() } }
        bell.act = { work.cancel() }; ready.continuation.yield()
        return try await work.value
    }
}

@Suite struct ArchiveTests {
    @Test func findsWhatNobodyHasTouched() async throws {
        let p = try Place()
        _ = try p.shop(); _ = try p.shop("Code/busy", months: 1); _ = try p.shop("Work/deep/older", months: 30)
        try p.write("Code/tiny/Makefile"); try p.write("Notes/letter.txt", String(repeating: "a", count: 300_000))
        // Home itself being a repository, and things in places that aren't looked into.
        try p.write(".git/HEAD"); try p.write("Library/thing/package.json", String(repeating: "a", count: 300_000)); try p.write("Archived Projects/x/package.json", String(repeating: "a", count: 300_000))
        let list = try await p.finder().look(in: p.home)
        #expect(Set(list.projects.map(\.name)) == ["shop", "older"]); #expect(list.small == 1); #expect(list.seen == 4)
        #expect(list.untouched(for: 24).map(\.name) == ["older"]); #expect(list.untouched(for: 6).count == 2)
        let shop = try #require(list.projects.first { $0.name == "shop" })
        // Installing packages or fetching in the background isn't working on it, but the packages are most of what it weighs.
        #expect(shop.weight.madeAgain >= 800_000 && shop.size > shop.weight.madeAgain + 2_500_000); #expect(shop.hold == nil)
        // One made today is offered, but not ticked for anyone.
        #expect(shop.caution?.contains("put here") == true)
        #expect(try await p.finder().look(in: p.home.appendingPathComponent("Code/shop")).projects.map(\.name) == ["shop"])
    }

    @Test func leavesAloneWhatWouldBreak() async throws {
        let p = try Place(), git = "git -c user.name=a -c user.email=a@b.c"
        for name in ["main", "alone"] { _ = try p.shop("Code/\(name)"); sh("cd '\(p.home.path)/Code/\(name)' && rm -rf .git && \(git) init -q && \(git) add package.json && \(git) commit -qm a") }
        sh("cd '\(p.home.path)/Code/main' && \(git) worktree add -q ../branch"); sh("cd '\(p.home.path)/Code' && git clone -qs alone borrower")
        #expect(ProjectFinder.tied(p.home.appendingPathComponent("Code/main"))?.contains("shares") == true)
        #expect(ProjectFinder.tied(p.home.appendingPathComponent("Code/branch"))?.contains("another project") == true)
        #expect(ProjectFinder.tied(p.home.appendingPathComponent("Code/borrower"))?.contains("another project") == true)
        #expect(ProjectFinder.tied(p.home.appendingPathComponent("Code/alone")) == nil)
        // A program working in it, for real.
        let shop = try p.shop(), run = Process(); run.executableURL = URL(fileURLWithPath: "/bin/sleep"); run.arguments = ["30"]; run.currentDirectoryURL = shop.appendingPathComponent("src"); try run.run(); defer { run.terminate() }
        let list = try await p.finder(open: { OpenFiles.now() }).look(in: p.home.appendingPathComponent("Code"))
        #expect(list.projects.first { $0.name == "shop" }?.hold == "sleep is using it right now.")
        let old = try await p.look("shop"), before = try p.picture(shop)
        await #expect(throws: Problem("sleep is using it right now.")) { try await p.archives(open: { OpenFiles.now() }).archive(old, to: p.mac) }
        #expect(try p.picture(shop) == before && p.names(p.home.appendingPathComponent("Archived Projects")).isEmpty)
        // What macOS starts by itself from a project.
        let agents = p.home.appendingPathComponent("Library/LaunchAgents"); try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["ProgramArguments": [shop.path + "/src/index.js"]], format: .binary, options: 0).write(to: agents.appendingPathComponent("a.plist"))
        #expect(try await p.look("shop").caution?.contains("starts by itself") == true)
    }

    @Test func comesBackExactlyAsItWas() async throws {
        let p = try Place(), shop = try p.shop(), before = try p.picture(shop), old = try await p.look("shop"), archives = p.archives()
        let done = try await archives.archive(old, to: p.mac)
        #expect(p.names(p.home.appendingPathComponent("Code")) == ["shop.archived"]); #expect(p.names(p.mac.folder) == ["shop.aar"])
        // The original is whole, in the Trash.
        #expect(done.isInTrash); #expect(try p.picture(done.inTrash) == before)
        #expect(done.project.packed < old.size); #expect(done.project.packed == Int64(try Data(contentsOf: URL(fileURLWithPath: done.project.archive)).count))
        // The small file can be read by a person, a search or an agent, and is only a page long.
        let stub = p.home.appendingPathComponent("Code/shop.archived"), words = try String(contentsOf: stub, encoding: .utf8)
        #expect(words.contains("Open this file to bring it back") && words.contains(done.project.archive) && words.contains("package.json") && words.count < 3_000)
        #expect(ArchiveList(file: p.root.appendingPathComponent("archived.json")).all.map(\.id) == [done.id])
        // Neither one is ever offered for clearing out.
        #expect(Limits(allowed: [p.home]).refusal(stub.path)?.contains("archived") == true && Limits(allowed: [p.home]).refusal(done.project.archive)?.contains("archived") == true && Limits(allowed: [p.home]).refusal(p.mac.folder.path, folders: true) != nil)
        // Apple's own tool opens it too, with nothing of ours.
        let other = p.root.appendingPathComponent("Other"); try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        sh("aa extract -i '\(done.project.archive)' -d '\(other.path)'"); #expect(try p.picture(other) == before)

        Place.loosen(p.bin); sh("rm -rf '\(p.bin.path)'/*")
        #expect(!done.isInTrash)
        let back = try await archives.restore(Archives.read(stub: stub))
        #expect(back.path == shop.path); #expect(try p.picture(back) == before)
        #expect(p.names(p.home.appendingPathComponent("Code")) == ["shop"] && p.names(p.mac.folder).isEmpty && archives.list.all.isEmpty)
        #expect(p.names(p.bin).count == 2, "The archive and the small file are in the Trash, not deleted")
        #expect(try await p.look("shop").caution != nil, "Just brought back, so not ticked again")
    }

    @Test func undoPutsTheOriginalBack() async throws {
        let p = try Place(), shop = try p.shop(), before = try p.picture(shop), old = try await p.look("shop"), archives = p.archives()
        var info = stat(); lstat(shop.path, &info); let inode = info.st_ino
        let done = try await archives.archive(old, to: p.mac)
        // Something new has the name, so nothing is replaced.
        try p.write("Code/shop/new.txt"); #expect(throws: Problem.self) { try archives.undo(done) }; #expect(done.isInTrash && archives.find(done.project) != nil)
        // Restoring then takes a number.
        let copy = try await archives.restore(done.project); #expect(copy.lastPathComponent == "shop 2"); #expect(try p.picture(copy) == before)
        try FileManager.default.removeItem(at: shop); let again = try await archives.archive(OldProject(project: old.project.moved(to: copy), weight: Weight.of(copy, kind: .node)), to: p.mac)
        try archives.undo(again); #expect(try p.picture(copy) == before); #expect(archives.list.all.isEmpty && p.names(p.home.appendingPathComponent("Code")) == ["shop 2"])
        try archives.undoOnlyFolder(done, to: shop); lstat(shop.path, &info); #expect(info.st_ino == inode)
    }

    @Test func aProjectThatChangesStays() async throws {
        let p = try Place(), shop = try p.shop(), old = try await p.look("shop"), file = shop.appendingPathComponent("src/index.js"), archives = p.archives()
        func untouched() -> Bool { p.names(p.mac.folder).isEmpty && p.names(p.home.appendingPathComponent("Code")) == ["shop"] && archives.list.all.isEmpty && p.names(p.bin).isEmpty }
        // While it's being packed, a file is edited, then one is added, then one goes.
        for change in ["echo more >> src/index.js", "echo new > src/new.js", "rm src/new.js"] {
            let now = OldProject(project: old.project, weight: Weight.of(shop, kind: .node)), once = Once()
            await #expect(throws: Problem.self, "\(change)") { try await archives.archive(now, to: p.mac) { step, _ in if step == .checking, once.first() { sh("cd '\(shop.path)'; \(change)") } } }
            #expect(untouched(), "\(change)")
        }
        // Edited between the look and the click.
        try Data("let a = 2".utf8).write(to: file)
        await #expect(throws: Problem("It changed after you looked. Look again first.")) { try await archives.archive(old, to: p.mac) }
        #expect(untouched()); #expect(try String(contentsOf: file, encoding: .utf8) == "let a = 2")
    }

    @Test func stoppingOrFailingLeavesNothingBehind() async throws {
        let p = try Place(), shop = try p.shop(), before = try p.picture(shop), old = try await p.look("shop"), archives = p.archives()
        func untouched() throws -> Bool { try p.names(p.mac.folder).isEmpty && p.names(p.home.appendingPathComponent("Code")) == ["shop"] && archives.list.all.isEmpty && p.picture(shop) == before }
        for step in [Archives.Step.packing, .checking] {
            await #expect(throws: CancellationError.self) { try await Stopped.run { stop in try await archives.archive(old, to: p.mac) { now, _ in if now == step { stop() } } } }; #expect(try untouched(), "\(step)")
        }
        let stuck = p.archives(trash: { _ in throw Problem("no") })
        await #expect(throws: Problem("macOS wouldn’t move the original to the Trash, so nothing was changed.")) { try await stuck.archive(old, to: p.mac) }; #expect(try untouched())
        // No permission to write where it would be kept.
        chmod(p.mac.folder.path, 0o555); await #expect(throws: Problem.self) { try await archives.archive(old, to: p.mac) }; chmod(p.mac.folder.path, 0o755); #expect(try untouched())
        // Restoring can be stopped as well, and the archive stays.
        let done = try await archives.archive(old, to: p.mac)
        for step in [Archives.Step.unpacking, .checking] {
            await #expect(throws: CancellationError.self) { try await Stopped.run { stop in try await archives.restore(done.project) { now, _ in if now == step { stop() } } } }
            #expect(p.names(p.home.appendingPathComponent("Code")) == ["shop.archived"] && archives.find(done.project) != nil && archives.list.all.count == 1, "\(step)")
        }
    }

    /// Whenever the stop comes, the project is either where it was with nothing beside it, or archived whole and reported as that.
    /// Every stop is given from inside the work, so none depends on how busy the Mac is.
    @Test func aStopNeverEndsHalfWay() async throws {
        let p = try Place(), shop = try p.shop(), before = try p.picture(shop), old = try await p.look("shop"), code = p.home.appendingPathComponent("Code"), bin = p.bin, kept = p.mac.folder
        let moving = Bell(), ready = Tally(), archives = p.archives(trash: { url in
            // The original only ever leaves once its archive and its small file are in place.
            if url.lastPathComponent == "shop" { ready.add(FileManager.default.fileExists(atPath: kept.path + "/shop.aar") && FileManager.default.fileExists(atPath: code.path + "/shop.archived")) }
            moving.ring(); let to = bin.appendingPathComponent(UUID().uuidString); try FileManager.default.moveItem(at: url, to: to); return to
        })
        func isWhole(_ done: PutAway) throws -> Bool { try done.isInTrash && p.names(code) == ["shop.archived"] && p.names(kept) == ["shop.aar"] && archives.list.all.map(\.id) == [done.id] && p.picture(done.inTrash) == before }
        func isUntouched() throws -> Bool { try p.names(code) == ["shop"] && p.names(kept).isEmpty && archives.list.all.isEmpty && p.picture(shop) == before }

        // Every point where it says how far it is. A stop there is always in time, so it always counts.
        let points = Tally(); try archives.undo(try await archives.archive(old, to: p.mac) { _, _ in points.add(true) }); #expect(points.all.count > 9)
        for i in points.all.indices {
            let seen = Tally()
            await #expect(throws: CancellationError.self, "\(i)") { try await Stopped.run { stop in try await archives.archive(old, to: p.mac) { _, _ in if seen.add(true) == i + 1 { stop() } } } }
            #expect(try isUntouched(), "\(i)")
        }
        // Too late to turn back: it finishes, and says so.
        let done = try await Stopped.run { stop in moving.act = stop; return try await archives.archive(old, to: p.mac) }
        moving.act = nil; #expect(try isWhole(done))

        // Bringing it back is the same: still archived whole, or back whole. What was unpacked so far goes too, even a file nobody may delete.
        let notes = p.list.notes, spaces = Names()
        for i in 0..<400 {
            let seen = Tally(), wasReached = Tally()
            do {
                _ = try await Stopped.run { stop in try await archives.restore(done.project) { _, _ in for url in (try? FileManager.default.contentsOfDirectory(at: notes, includingPropertiesForKeys: nil)) ?? [] { spaces.add(url) }; if seen.add(true) == i + 1 { wasReached.add(true); stop() } } }
                #expect(wasReached.all.isEmpty, "The stop at \(i) was ignored"); #expect(i > 9); break
            } catch is CancellationError { #expect(try isWhole(done), "\(i)") }
        }
        #expect(p.names(code) == ["shop"] && p.names(kept).isEmpty && archives.list.all.isEmpty); #expect(try p.picture(shop) == before)
        #expect(spaces.all.count > 9 && spaces.all.allSatisfy { !FileManager.default.fileExists(atPath: $0) })
        let again = try await archives.archive(OldProject(project: old.project, weight: Weight.of(shop, kind: .node)), to: p.mac)
        let back = try await Stopped.run { stop in moving.act = stop; return try await archives.restore(again.project) }
        #expect(back.lastPathComponent == "shop" && p.names(code) == ["shop"] && p.names(kept).isEmpty && archives.list.all.isEmpty); #expect(try p.picture(shop) == before)
        #expect(ready.all.count == 3 && ready.all.allSatisfy { $0 })
    }

    /// Stops from outside, whenever they happen to land. How many are in time depends on the Mac, so only the outcome is checked.
    @Test func aStopFromOutsideNeverEndsHalfWay() async throws {
        let p = try Place(), shop = try p.shop(), before = try p.picture(shop), old = try await p.look("shop"), code = p.home.appendingPathComponent("Code"), archives = p.archives()
        for i in 0..<24 {
            let work = Task { try await archives.archive(old, to: p.mac) }
            try await Task.sleep(for: .milliseconds(i * 4)); work.cancel()
            do {
                let done = try await work.value
                #expect(try done.isInTrash && p.names(code) == ["shop.archived"] && p.names(p.mac.folder) == ["shop.aar"] && archives.list.all.map(\.id) == [done.id] && p.picture(done.inTrash) == before, "\(i)")
                try archives.undo(done)
            } catch is CancellationError {}
            #expect(try p.names(code) == ["shop"] && p.names(p.mac.folder).isEmpty && archives.list.all.isEmpty && p.picture(shop) == before, "\(i)")
        }
    }

    /// Runs in a helper of its own, which force quits itself at the chosen moment: at a numbered step, or after so many milliseconds.
    private static func work(_ root: String, _ what: String, step: Int, after: Int) async throws {
        let p = Place(again: root), seen = Tally(), bin = p.bin
        @Sendable func reached() { if seen.add(true) == step { kill(getpid(), SIGKILL); while true { pause() } } }
        var archives = p.archives(trash: { url in
            reached(); let to = bin.appendingPathComponent(UUID().uuidString + " " + url.lastPathComponent); try FileManager.default.moveItem(at: url, to: to); reached(); return to
        })
        archives.reached = reached
        let old = what == "archive" || what == "undo" ? try await p.look("shop") : nil
        let whole = what == "undo" ? try await p.archives().archive(old!, to: p.mac) : nil
        if after >= 0 { Thread.detachNewThread { usleep(UInt32(after) * 1000); kill(getpid(), SIGKILL) } }
        switch what {
        case "archive": _ = try await archives.archive(old!, to: p.mac) { _, _ in reached() }
        case "undo": try archives.undo(whole!)
        case "restore": _ = try await archives.restore(try #require(archives.list.all.first)) { _, _ in reached() }
        default: _ = await archives.finishInterrupted()
        }
        // Past the last step: it says so by ending differently.
        if after < 0 { exit(7) }
        sleep(60)
    }
    /// True if the helper was force quit, false if it got to the end first.
    private static func quit(_ p: Place, _ what: String, step: Int = 0, after: Int = -1) async throws -> Bool {
        let root = p.root.path
        let end = await #expect(processExitsWith: .failure) { [root = root as String, what = what as String, step = step as Int, after = after as Int] in try await ArchiveTests.work(root, what, step: step, after: after) }
        let status = try #require(end).exitStatus
        #expect(status == .signal(SIGKILL) || status == .exitCode(7), "\(what) \(step) \(after): \(status)")
        return status == .signal(SIGKILL)
    }
    private static func notes(_ p: Place) -> [URL] { p.names(p.list.notes).map { p.list.notes.appendingPathComponent($0) } }
    /// Starts again after a force quit, and checks that the project is whole in exactly one place, with nothing left over.
    private static func startAgain(_ p: Place, _ before: [String: String], _ note: Comment) async throws -> (told: [Interrupted], isHome: Bool) {
        let code = p.home.appendingPathComponent("Code"), shop = code.appendingPathComponent("shop"), kept = p.mac.folder
        // Before anything is tidied, it's already whole somewhere: at home, or packed and matching its record.
        let first = Place(again: p.root.path), isHomeFirst = p.names(code).contains("shop")
        if isHomeFirst { #expect(try p.picture(shop) == before, note) } else {
            let project = try #require(first.list.all.first, note)
            #expect(try Packer.hash(URL(fileURLWithPath: project.archive), halt: Halt()) == project.sha256, note)
        }
        let pieces = notes(p).flatMap(Names.pieces)
        let told = await first.archives().finishInterrupted()
        let next = Place(again: p.root.path), isHome = p.names(code).contains("shop")
        if isHome {
            #expect(try p.names(code) == ["shop"] && p.names(kept).isEmpty && next.list.all.isEmpty && p.picture(shop) == before, note)
        } else {
            #expect(p.names(code) == ["shop.archived"] && p.names(kept) == ["shop.aar"] && next.list.all.count == 1, note)
        }
        #expect(notes(p).isEmpty && pieces.allSatisfy { !FileManager.default.fileExists(atPath: $0) }, note)
        #expect(await next.archives().finishInterrupted().isEmpty, note)
        return (told, isHome)
    }
    /// However it was left, archiving and restoring go on working.
    private static func bringHome(_ p: Place, _ before: [String: String], _ note: Comment) async throws {
        let next = Place(again: p.root.path), shop = p.home.appendingPathComponent("Code/shop")
        if let project = next.list.all.first { _ = try await next.archives().restore(project) }
        #expect(try p.names(p.home.appendingPathComponent("Code")) == ["shop"] && p.names(p.mac.folder).isEmpty && p.picture(shop) == before, note)
    }

    /// The app is force quit at every step of archiving, undoing and restoring, and at moments in between.
    @Test(.serialized, arguments: ["archive", "undo", "restore"]) func aForceQuitNeverLosesAProject(_ what: String) async throws {
        let p = try Place(), shop = try p.shop(), before = try p.picture(shop)
        var steps = 0, home = 0, away = 0, said: Set<String> = []
        func ready() async throws { if what == "restore" { _ = try await Place(again: p.root.path).archives().archive(try await p.look("shop"), to: p.mac) } }
        for step in 1..<200 {
            try await ready()
            let wasQuit = try await Self.quit(p, what, step: step), note: Comment = "\(what), step \(step)"
            let (told, isHome) = try await Self.startAgain(p, before, note)
            #expect(told.count == (wasQuit ? 1 : 0), note); #expect(told.allSatisfy { ($0.end == .neverLeft || $0.end == .isBack) == isHome }, note)
            said.formUnion(told.map(\.words)); if isHome { home += 1 } else { away += 1 }
            try await Self.bringHome(p, before, note)
            if !wasQuit { steps = step - 1; break }
        }
        #expect(steps > (what == "undo" ? 5 : 15))
        for i in 0..<8 {
            try await ready()
            #expect(try await Self.quit(p, what, after: i * i * 3))
            _ = try await Self.startAgain(p, before, "\(what), \(i * i * 3) ms"); try await Self.bringHome(p, before, "\(what), \(i * i * 3) ms")
        }
        print("QUITS \(what): \(steps) steps, home \(home), archived \(away), \(said.sorted())")
    }

    /// Clearing up can be force quit too, and never touches work that's still going on.
    @Test func clearingUpIsAsSafe() async throws {
        let p = try Place(), shop = try p.shop(), before = try p.picture(shop)
        // Just before the original leaves is when there's most to clear up.
        let steps = Tally(), bin = p.bin; var counted = p.archives(trash: { url in
            steps.add(url.lastPathComponent == "shop"); let to = bin.appendingPathComponent(UUID().uuidString); try FileManager.default.moveItem(at: url, to: to); return to
        }); counted.reached = { steps.add(false) }
        try counted.undo(try await counted.archive(try await p.look("shop"), to: p.mac) { _, _ in steps.add(false) })
        let last = try #require(steps.all.firstIndex(of: true)) + 1
        for tidy in 1..<20 {
            #expect(try await Self.quit(p, "archive", step: last)); #expect(p.names(p.mac.folder) == ["shop.aar"])
            let wasQuit = try await Self.quit(p, "tidy", step: tidy)
            _ = try await Self.startAgain(p, before, "clearing up, step \(tidy)"); try await Self.bringHome(p, before, "clearing up, step \(tidy)")
            if !wasQuit { #expect(tidy > 3); break }
        }
        let busy = Tally(); var archives = p.archives(); let notes = p.list.notes
        archives.reached = { busy.add(JobNote.left(in: notes).isEmpty) }
        _ = try await archives.restore(try await archives.archive(try await p.look("shop"), to: p.mac).project)
        #expect(busy.all.count > 8 && busy.all.allSatisfy { $0 }); #expect(try p.picture(shop) == before)
    }

    /// With the drive gone, it says what it's waiting for and clears up once the drive is back.
    @Test func aNoteWaitsForItsDrive() async throws {
        let p = try Place(), shop = try p.shop(), inode = Archives.inode(shop.path), gone = "/Volumes/pk-none-\(UUID().uuidString)"
        do { let note = try JobNote(in: p.list.notes, .init(act: .away, name: "shop", folder: shop.path, inode: inode, pieces: [gone + "/.packing-1"])); _ = note }
        let told = await p.archives().finishInterrupted()
        #expect(told.count == 1 && told[0].end == .neverLeft && told[0].waitingFor == String(gone.dropFirst(9)))
        #expect(await p.archives().finishInterrupted().isEmpty); #expect(Self.notes(p).count == 1)
        for url in Self.notes(p) { try FileManager.default.removeItem(at: url) }
        do { let note = try JobNote(in: p.list.notes, .init(act: .away, name: "shop", folder: gone + "/shop", inode: 5)); _ = note }
        #expect(await p.archives().finishInterrupted().isEmpty); #expect(Self.notes(p).count == 1)
    }

    @Test func aDamagedArchiveIsNeverTrusted() async throws {
        let p = try Place(), shop = try p.shop(), old = try await p.look("shop"), archives = p.archives(), tree = try Tree.read(shop), halt = Halt()
        // Every kind of difference is noticed by the check that decides whether the original may go.
        let file = p.root.appendingPathComponent("a.aar"); try Packer.pack(shop, tree, to: file, halt: halt) { _ in }
        try Packer.check(file, against: shop, tree, halt: halt) { _ in }
        for change in ["printf X | dd of=photo.raw bs=1 seek=2000000 conv=notrunc 2>/dev/null; touch -t 202401010101 photo.raw", "xattr -w user.note other src/index.js", "chmod 700 src", "rm broken; ln -s elsewhere broken", "touch src/extra", "rm main"] {
            let copy = p.root.appendingPathComponent("copy \(UUID().uuidString)"); sh("cp -Rpc '\(shop.path)' '\(copy.path)'; cd '\(copy.path)'; \(change)")
            #expect(throws: Problem.self, "\(change)") { try Packer.check(file, against: copy, Tree.read(copy), halt: halt) { _ in } }
        }
        let done = try await archives.archive(old, to: p.mac), archive = URL(fileURLWithPath: done.project.archive), whole = try Data(contentsOf: archive)
        var bad = whole; bad[bad.count / 2] ^= 1; try bad.write(to: archive)
        await #expect(throws: Problem.self) { try await archives.restore(done.project) }
        await #expect(throws: Problem.self) { try await archives.deleteOriginal(done) }
        #expect(done.isInTrash && p.names(p.home.appendingPathComponent("Code")) == ["shop.archived"])
        try whole.dropLast(1_000).write(to: archive)
        await #expect(throws: Problem(Archives.missing(done.project))) { try await archives.restore(done.project) }
        // Moved somewhere else, and pointed at.
        try whole.write(to: p.root.appendingPathComponent("elsewhere.aar")); try FileManager.default.removeItem(at: archive)
        _ = try await archives.restore(done.project, from: p.root.appendingPathComponent("elsewhere.aar")); #expect(p.names(p.home.appendingPathComponent("Code")) == ["shop"])
        // The original goes for good only once the archive has been read through again.
        let last = try await p.look("shop"), next = try await archives.archive(last, to: p.mac); Place.loosen(next.inTrash); try await archives.deleteOriginal(next); #expect(!next.isInTrash)
    }

    @Test func anArchiveCannotReachOutsideItsFolder() throws {
        let p = try Place()
        func made(_ entries: [(String, ArchiveHeader.EntryType, String?)]) throws -> URL {
            let file = p.root.appendingPathComponent("\(UUID().uuidString).aar")
            try ArchiveByteStream.withFileStream(path: FilePath(file.path), mode: .writeOnly, options: [.create], permissions: [.ownerReadWrite]) { out in try ArchiveByteStream.withCompressionStream(using: .lzfse, writingTo: out) { small in try ArchiveStream.withEncodeStream(writingTo: small) { stream in
                for (name, kind, target) in entries {
                    let h = ArchiveHeader(); h.append(.uint(key: .init("TYP"), value: UInt64(kind.rawValue))); h.append(.string(key: .init("PAT"), value: name)); if let target { h.append(.string(key: .init("LNK"), value: target)) }
                    if kind == .regularFile { h.append(.blob(key: .init("DAT"), size: 4)) }
                    try stream.writeHeader(h); if kind == .regularFile { try Data("evil".utf8).withUnsafeBytes { try stream.writeBlob(key: .init("DAT"), from: $0) } }
                }
            } } }
            return file
        }
        let outside = p.root.appendingPathComponent("outside"); try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        for entries: [(String, ArchiveHeader.EntryType, String?)] in [[("../outside/a", .regularFile, nil)], [("/tmp/pk-evil", .regularFile, nil)], [("x/../../outside/a", .regularFile, nil)], [("link", .link, outside.path), ("link/a", .regularFile, nil)], [("Link", .link, outside.path), ("link/a", .regularFile, nil)], [("f", .link, outside.path + "/a"), ("f", .regularFile, nil)]] {
            let to = p.root.appendingPathComponent("to \(UUID().uuidString)")
            #expect(throws: Problem.self, "\(entries)") { try Packer.unpack(made(entries), to: to, expecting: 4, halt: Halt()) { _ in } }
        }
        #expect(p.names(outside).isEmpty)
        // A small file from a stranger can't name a place either.
        let stub = try p.write("x.archived", #"{"about":"","project":{"name":"../../x"}}"#); #expect(throws: Problem.self) { try Archives.read(stub: stub) }
    }

    /// About 1.3 GB in 30,000 files, for the time it takes. PK_BIG=1 runs it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PK_BIG"] != nil)) func aBigOne() async throws {
        let p = try Place(), code = p.home.appendingPathComponent("Code/big")
        for i in 0..<300 {
            let folder = code.appendingPathComponent("node_modules/lib\(i)"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for j in 0..<100 { try Data(String(repeating: "export const n\(j) = \(i &* j);\n", count: 300).utf8).write(to: folder.appendingPathComponent("\(j).js")) }
        }
        var random = Data(count: 50_000_000); random.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
        for i in 0..<20 { random[0] = UInt8(i); let url = code.appendingPathComponent("assets/\(i).raw"); try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try random.write(to: url); try p.age(url, 14) }
        try p.write("Code/big/package.json", "{}")
        let clock = ContinuousClock(), old = try await p.look("big"), archives = p.archives()
        var began = clock.now; let done = try await archives.archive(old, to: p.mac); print("BIG \(old.size) bytes, \(old.weight.files) files, packed \(done.project.packed) in \(clock.now - began)")
        began = clock.now; _ = try await archives.restore(done.project); print("BIG restored in \(clock.now - began)")
    }

    /// A real drive as far as macOS can tell, in the format most of them come in.
    @Test func aDriveCanBeUnpluggedAndComeBack() async throws {
        let p = try Place(), shop = try p.shop(), before = try p.picture(shop), old = try await p.look("shop"), image = p.root.appendingPathComponent("disk.sparseimage").path, name = "PKTEST\(Int.random(in: 1_000...9_999))"
        sh("hdiutil create -type SPARSE -size 400m -fs ExFAT -volname \(name) '\(image)'"); sh("hdiutil attach -nobrowse '\(image)'")
        let volume = "/Volumes/\(name)"; defer { sh("hdiutil detach -force '\(volume)'") }
        try #require(FileManager.default.fileExists(atPath: volume), "The made-up drive didn't open")
        #expect(sh("mount | grep -c '\(volume) (exfat'") == "1")
        let drive = ArchivePlace(kind: .drive, name: name, folder: URL(fileURLWithPath: volume + "/Archived Projects")), archives = p.archives([drive])
        let done = try await archives.archive(old, to: drive)
        #expect(p.names(drive.folder).filter { !$0.hasPrefix("._") } == ["shop.aar"] && p.names(p.home.appendingPathComponent("Code")) == ["shop.archived"])
        sh("hdiutil detach '\(volume)'"); #expect(archives.find(done.project) == nil)
        await #expect(throws: Problem("Connect the drive “\(name)” to restore it.")) { try await archives.restore(done.project) }
        await #expect(throws: Problem.self) { try await archives.deleteOriginal(done) }; #expect(done.isInTrash)
        sh("hdiutil attach -nobrowse '\(image)'")
        let back = try await archives.restore(done.project); #expect(try p.picture(back) == before)
        // One that doesn't fit is left where it is, and so is one whose drive fills up half way. Neither leaves anything on the drive.
        sh("dd if=/dev/urandom of='\(shop.path)/random' bs=1m count=40 2>/dev/null; touch -t 202401010101 '\(shop.path)/random'")
        let big = try await p.look("shop"), once = Once()
        await #expect(throws: Problem.self) { try await archives.archive(big, to: drive) { step, _ in if step == .packing, once.first() { sh("dd if=/dev/zero of='\(volume)/filler' bs=1m 2>/dev/null") } } }
        #expect((Packer.room(at: drive.folder) ?? .max) < 40_000_000, "The drive did fill up")
        await #expect(throws: Problem("There isn’t enough room on “\(name)”.")) { try await archives.archive(big, to: drive) }
        #expect(p.names(drive.folder).filter { !$0.hasPrefix("._") }.isEmpty && p.names(p.home.appendingPathComponent("Code")) == ["shop"] && archives.list.all.isEmpty)
    }
}

private extension Project { func moved(to url: URL) -> Project { Projects.recognize(url)! } }
private extension Archives { func undoOnlyFolder(_ done: PutAway, to: URL) throws { #expect(Mover.rename(done.inTrash, to) == 0) } }
