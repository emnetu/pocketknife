import CryptoKit
import Foundation
import Testing
@testable import Core

/// Everything about a folder that a move could disturb: names, places, the very same files, their dates, permissions, marks and contents.
func everything(in folder: URL) -> [String: String] {
    var all: [String: String] = [:]
    for path in [""] + ((try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? []) {
        let full = path.isEmpty ? folder.path : folder.path + "/" + path
        var info = stat(); guard lstat(full, &info) == 0 else { continue }
        let kind = info.st_mode & S_IFMT
        let holds = kind == S_IFREG ? (try? Data(contentsOf: URL(fileURLWithPath: full))).map { SHA256.hash(data: $0).description } ?? "unreadable" : kind == S_IFLNK ? (try? FileManager.default.destinationOfSymbolicLink(atPath: full)) ?? "" : ""
        var names = [CChar](repeating: 0, count: 4_096); let length = listxattr(full, &names, names.count, XATTR_NOFOLLOW)
        let marks = String(decoding: names.prefix(max(0, length)).map { UInt8(bitPattern: $0) }, as: UTF8.self).split(separator: "\0").filter { !["com.apple.provenance", "com.apple.macl"].contains($0) }.sorted().joined(separator: ",")
        all[path] = "\(info.st_ino) \(info.st_mode) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec) \(info.st_birthtimespec.tv_sec) \(kind == S_IFREG ? info.st_size : 0) \(marks) \(holds)"
    }
    return all
}
/// What differs, for a message someone can read.
func differences(_ a: [String: String], _ b: [String: String]) -> [String] { Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.sorted().map { "\($0): \(a[$0] ?? "nothing") became \(b[$0] ?? "nothing")" } }

extension Fixture {
    @discardableResult func put(_ path: String, _ words: String = "x", daysAgo: Double = 40) throws -> URL {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(words.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-daysAgo * 86_400)], ofItemAtPath: url.path)
        return url
    }
    func at(_ path: String) -> URL { folder.appendingPathComponent(path) }
}

/// Only ever on folders made here. Emptied folders go to a pretend Trash.
@Suite struct MoveLogTests {
    let f: Fixture, home: URL, logs: URL
    init() throws {
        f = try Fixture(); home = f.at("Home"); logs = f.at("Logs")
        for (i, path) in ["dev/site/index.html", "dev/site/.git/HEAD", "Code/app/main.swift", "Code/.DS_Store", "Notes/a.txt", "Notes/b.txt"].enumerated() { try f.put("Home/" + path, path, daysAgo: Double(30 + i)) }
        for (i, name) in ["dev", "Code", "Notes", ""].enumerated() { try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-Double(100 + i) * 86_400)], ofItemAtPath: home.appendingPathComponent(name).path) }
    }
    func log() throws -> MoveLog {
        let bin = f.at("Trash"); try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        return try MoveLog(tool: "test", title: "Home", in: logs, limits: Limits(allowed: [home])) { url in let to = bin.appendingPathComponent(UUID().uuidString); try FileManager.default.moveItem(at: url, to: to); return to }
    }
    func h(_ path: String) -> URL { home.appendingPathComponent(path) }
    /// Merges two folders into a new one, renames one, and moves a file into the renamed one.
    func shuffle() throws -> MoveRecord {
        let log = try log()
        try log.make(folder: h("Projects"))
        try log.move(h("dev/site"), to: h("Projects/site")); try log.move(h("Code/app"), to: h("Projects/app"))
        try log.putAway(empty: h("dev")); try log.putAway(empty: h("Code"))
        try log.move(h("Notes"), to: h("Writing")); try log.move(h("Writing/a.txt"), to: h("Projects/a.txt")); try log.move(h("Projects"), to: h("projects"))
        return log.finish()
    }

    @Test func undoPutsBackEverythingExactly() async throws {
        let before = everything(in: home), record = try shuffle(), during = everything(in: home)
        #expect(Set(during.keys) == ["", "projects", "projects/site", "projects/site/index.html", "projects/site/.git", "projects/site/.git/HEAD", "projects/app", "projects/app/main.swift", "projects/a.txt", "Writing", "Writing/b.txt"])
        #expect(record.moves.count == 5)
        // Read back from the disk, as after a restart.
        let saved = try #require(MoveRecord.all(tool: "test", in: logs).first); #expect(!saved.isUndone)
        let back = await saved.undo(); #expect(back.back == 5 && back.left.isEmpty && back.kept.isEmpty, "\(back)")
        #expect(differences(before, everything(in: home)).isEmpty, "\(differences(before, everything(in: home)))")
        #expect(MoveRecord.all(in: logs).first?.isUndone == true && MoveRecord.all(tool: "other", in: logs).isEmpty)
        // Doing it twice does no harm.
        _ = await saved.undo(); #expect(Set(everything(in: home).keys) == Set(before.keys))
    }

    @Test func undoWorksAfterACrashAtAnyStep() async throws {
        let before = everything(in: home), record = try shuffle(), whole = try String(contentsOf: record.file, encoding: .utf8)
        // A step written down but never taken, and a line that was cut short.
        let torn = whole.split(separator: "\n").filter { !$0.contains("\"ended\"") }.joined(separator: "\n") + "\n" + #"{"kind":"moved","from":"\#(h("Writing/b.txt").path)","to":"\#(h("b.txt").path)","inode":\#(try inode(h("Writing/b.txt"))),"device":\#(try device(home))}"# + "\n{\"kind\":\"mov"
        try Data(torn.utf8).write(to: record.file)
        let back = await (try #require(MoveRecord(file: record.file))).undo()
        #expect(back.left.isEmpty, "\(back)"); #expect(differences(before, everything(in: home)).isEmpty, "\(differences(before, everything(in: home)))")
    }

    @Test func undoWorksWhenTheTrashWasEmptied() async throws {
        let before = Set(everything(in: home).keys), record = try shuffle()
        try FileManager.default.removeItem(at: f.at("Trash"))
        let back = await record.undo(); #expect(back.left.isEmpty)
        // Only Finder's own note about the folder is gone.
        #expect(Set(everything(in: home).keys) == before.subtracting(["Code/.DS_Store"]))
    }

    @Test func undoLeavesWhatSomeoneDidSince() async throws {
        let record = try shuffle()
        try f.put("Home/projects/new.txt", "new"); try f.put("Home/Code", "a file with the old folder's name"); try FileManager.default.removeItem(at: h("Writing/b.txt")); try FileManager.default.moveItem(at: h("projects/a.txt"), to: h("projects/mine.txt"))
        let back = await record.undo()
        #expect(back.left.map(\.path).contains(h("Projects/a.txt").path) || back.left.contains { $0.path.hasSuffix("a.txt") }, "\(back)")
        #expect(FileManager.default.fileExists(atPath: h("Projects/new.txt").path) && back.kept == [h("Projects").path])
        #expect(try String(contentsOf: h("Code"), encoding: .utf8) == "a file with the old folder's name")
        #expect(FileManager.default.fileExists(atPath: h("dev/site/index.html").path) && MoveRecord.all(in: logs).first?.isUndone == false)
    }

    @Test func nothingIsReplacedAndNothingLeavesTheLimits() throws {
        let log = try log(); try f.put("Home/Library/Preferences/x.plist"); try f.put("Home/Pics/Mine.photoslibrary/db"); try f.put("Home/.hidden/x"); try f.put("Elsewhere/x")
        let before = everything(in: home)
        for (from, to) in [("Notes/a.txt", "Notes/b.txt"), ("Library", "Lib"), ("Library/Preferences", "Preferences"), ("Notes", "Library/Notes"), ("Notes", ".hidden/Notes"), ("Pics/Mine.photoslibrary", "Mine.photoslibrary"), ("Notes", "Pics/Mine.photoslibrary/Notes"), ("Notes", "Notes/Notes"), ("Notes", "../Elsewhere/Notes"), ("../Elsewhere/x", "x"), ("nothing", "something")] {
            #expect(throws: MoveLog.Refused.self, "\(from) to \(to)") { try log.move(h(from), to: h(to)) }
        }
        #expect(throws: MoveLog.Refused.self) { try log.putAway(empty: h("Notes")) }; #expect(throws: MoveLog.Refused.self) { try log.make(folder: h("Library/New")) }; #expect(throws: MoveLog.Refused.self) { try log.make(folder: h("Notes")) }
        #expect(differences(before, everything(in: home)).isEmpty)
    }
    private func inode(_ url: URL) throws -> UInt64 { var i = stat(); try #require(lstat(url.path, &i) == 0); return i.st_ino }
    private func device(_ url: URL) throws -> Int32 { var i = stat(); try #require(lstat(url.path, &i) == 0); return i.st_dev }
}

@Suite struct ProjectTests {
    @Test func projectsAreRecognizedWhole() throws {
        let f = try Fixture()
        for path in ["repo/.git/HEAD", "repo/packages/web/package.json", "worktree/.git", "app/App.xcodeproj/project.pbxproj", "app/Makefile", "swift/Package.swift", "py/requirements.txt", "net/Thing.csproj", "c/Makefile", "game/ProjectSettings/x", "game/Assets/y", "plain/notes.txt", "plain/deep/rusty/Cargo.toml", "node_modules/left-pad/package.json", "Tool.app/Contents/Makefile", ".cache/x/package.json"] { try f.put(path) }
        let found = Projects.find(in: f.folder), kinds = Dictionary(uniqueKeysWithValues: found.map { (String($0.url.path.dropFirst(f.folder.path.count + 1)), $0.kind) })
        #expect(kinds == ["repo": .repository, "worktree": .repository, "app": .xcode, "swift": .swift, "py": .python, "net": .dotnet, "c": .make, "game": .unity, "plain/deep/rusty": .rust], "\(kinds)")
        #expect(found.first { $0.kind == .repository }?.isRepository == true && Projects.recognize(f.at("plain")) == nil && Projects.recognize(f.at("plain/notes.txt")) == nil)
        #expect(Projects.around(f.at("repo/packages/web/package.json"), below: f.folder)?.url.lastPathComponent == "repo")
        #expect(Projects.around(f.at("plain/notes.txt"), below: f.folder) == nil)
        // What Go, Python and Conda downloaded is nobody's project, though every package in there looks like one.
        for path in ["go/pkg/mod/example.com/text@v1/go.mod", "tools/lib/site-packages/thing/setup.py", "conda3/conda-meta/history", "conda3/pkgs/thing/setup.py"] { try f.put(path) }
        #expect(Projects.find(in: f.folder).count == found.count)
        // A stray build file in the home folder doesn't make the whole home folder a project.
        try f.put("package.json"); #expect(Projects.around(f.at("plain/notes.txt"), below: f.folder) == nil && Projects.find(in: f.folder).count == found.count)
    }

    @Test func theDateIsTheWorkNotTheBuild() throws {
        let f = try Fixture()
        try f.put("site/package.json", daysAgo: 400); try f.put("site/src/page.ts", daysAgo: 300); try f.put("site/node_modules/a/index.js", String(repeating: "x", count: 50_000), daysAgo: 1); try f.put("site/dist/out.js", daysAgo: 1); try f.put("site/.git/FETCH_HEAD", daysAgo: 1); try f.put("site/.DS_Store", daysAgo: 0)
        func days(_ w: Weight) -> Double { (Date.now.timeIntervalSince(w.worked) / 86_400).rounded() }
        let site = f.at("site"), old = Weight.of(site, kind: .node); #expect(days(old) == 300 && old.files == 5 && old.madeAgain > 50_000 && old.madeAgain < old.disk && !old.isPartial, "\(old)")
        try f.put("site/.git/logs/HEAD", daysAgo: 200); let now = Weight.of(site, kind: .node); #expect(days(now) == 200)
        #expect(now.mark != old.mark && Weight.of(site, kind: .node).mark == now.mark)
        try f.put("site/.DS_Store", "changed", daysAgo: 0); #expect(Weight.of(site, kind: .node).mark == now.mark)
        // The mark goes with the folder, wherever it is and whatever it's called.
        try FileManager.default.moveItem(at: site, to: f.at("moved")); #expect(Weight.of(f.at("moved"), kind: .node).mark == now.mark)
        #expect(Projects.isMadeAgain("node_modules") && !Projects.isMadeAgain("build") && Projects.isMadeAgain("build", in: .xcode) && !Projects.isMadeAgain("dist", in: .rust))
    }

    @Test func programsUsingAFolderAreSeen() async throws {
        let f = try Fixture(); let file = try f.put("busy/open.txt"); try f.put("calm/x.txt")
        let program = Process(); program.executableURL = URL(fileURLWithPath: "/usr/bin/tail"); program.arguments = ["-f", file.path]; program.standardOutput = FileHandle.nullDevice
        let shell = Process(); shell.executableURL = URL(fileURLWithPath: "/bin/sleep"); shell.arguments = ["30"]; shell.currentDirectoryURL = f.at("calm")
        try program.run(); defer { program.terminate() }
        for _ in 0..<50 where OpenFiles.now().user(of: file) == nil { try await Task.sleep(for: .milliseconds(40)) }
        let open = OpenFiles.now(); #expect(open.user(of: file) == "tail" && open.user(of: f.at("busy")) == "tail" && open.user(of: f.at("calm")) == nil)
        try shell.run(); defer { shell.terminate() }
        for _ in 0..<50 where OpenFiles.now().user(of: f.at("calm")) == nil { try await Task.sleep(for: .milliseconds(40)) }
        #expect(OpenFiles.now().user(of: f.at("calm")) == "sleep")
    }

    /// Two programs move the same file to the same place at once. macOS lets one of them, and the other must not take back what it never did.
    @Test func aMoveThatWasRefusedIsNeverTakenBack() async throws {
        let f = try Fixture(), limits = Limits(allowed: [f.folder]); var wrong = 0, races = 0
        try FileManager.default.createDirectory(at: f.at("A"), withIntermediateDirectories: true); try FileManager.default.createDirectory(at: f.at("B"), withIntermediateDirectories: true)
        for n in 0..<150 {
            let from = f.at("A/\(n).pdf"), to = f.at("B/\(n).pdf"); try f.put("A/\(n).pdf")
            let won = await withTaskGroup(of: Bool.self) { group in
                for _ in 0..<2 { group.addTask {
                    guard let log = try? MoveLog(tool: "t", title: "x", in: f.at("Log"), limits: limits) else { return false }
                    do { try log.move(from, to: to); log.finish(); return true } catch { let record = log.finish(); _ = record.back(); #expect(record.moves.isEmpty); record.forget(); return false }
                } }
                return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
            }
            if won == 1 { races += 1 }; if won > 1 || !MoveLog.exists(to) { wrong += 1 }
        }
        #expect(wrong == 0 && races == 150, "\(wrong) of \(races)")
        // Read again from disk, it's the same.
        try f.put("A/x.pdf"); try f.put("B/x.pdf", "other"); let log = try MoveLog(tool: "late", title: "x", in: f.at("Log"), limits: limits); #expect(throws: (any Error).self) { try log.move(f.at("A/x.pdf"), to: f.at("B/x.pdf")) }; log.finish()
        #expect(MoveRecord.all(tool: "late", in: f.at("Log")).first?.moves.isEmpty == true)
    }
}
