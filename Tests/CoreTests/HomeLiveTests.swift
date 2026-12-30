import AppKit
import Foundation
import Testing
@testable import Core

@Suite(.serialized) struct HomeLiveTests {
    /// What Home would say about this Mac, as counts and sizes only. It reads and changes nothing. PK_HOME=1
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PK_HOME"] != nil)) func look() async throws {
        func gb(_ n: Int64) -> String { String(format: "%.2f GB", Double(n) / 1e9) }
        func since(_ t: Date) -> String { String(format: "%.1f s", -t.timeIntervalSinceNow) }
        let home = URL.homeDirectory, now = Date.now, held = ["Desktop", "Documents", "Downloads"].map { home.appendingPathComponent($0).path + "/" }
        func isHeld(_ path: String) -> Bool { held.contains { path.hasPrefix($0) } }

        var t = Date.now; let login = await StartupReport.look()
        print("login items: \(login.unused.count) may not be needed, \(login.kept.count) kept, \(login.notStarted.count) not started, \(gb((login.unused + login.kept).reduce(0) { $0 + ($1.memory ?? 0) })), \(since(t))")

        t = .now; let all = try await SpotlightFinder().files(for: FileQuery(minMegabytes: 1)); print("space: \(all.count) files over 1 MB from the index, \(all.filter { isHeld($0.path) }.count) in folders macOS guards, \(since(t))")
        for (name, files) in [("everything allowed", all), ("guarded folders not allowed", all.filter { !isHeld($0.path) })] {
            t = .now; let found = FreeUp.candidates(files), plan = FreeUp.localPlan(found, target: .max), rest = plan.others.reduce(Int64(0)) { $0 + $1.file.size }
            print("space, \(name): \(plan.picked.count) can be got back, \(gb(plan.total)). \(plan.others.count) to look through, \(gb(rest)). \(since(t))")
            print("   picked still there: \(plan.picked.filter { FileManager.default.fileExists(atPath: $0.file.path) }.count), in a project: \(plan.picked.filter { Projects.around($0.file.url, below: home) != nil }.count), others in a project: \(plan.others.filter { Projects.around($0.file.url, below: home) != nil }.count), biggest other \(gb(plan.others.first?.file.size ?? 0))")
            print("   reasons: \(Dictionary(grouping: plan.others) { $0.reason.split(separator: " ").prefix(3).joined(separator: " ") }.mapValues(\.count))")
        }

        // The way the app does it, one folder at a time to see where the time goes.
        t = .now; var old: [OldProject] = [], small = 0, seen = 0
        for folder in try FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles).sorted(by: { $0.path < $1.path }) where !["Library", "Applications", "Music", "Pictures"].contains(folder.lastPathComponent) && (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            let start = Date.now, list = try await ProjectFinder().look(in: folder); old += list.projects; small += list.small; seen += list.seen
            if -start.timeIntervalSinceNow > 1 { print("   one folder took \(since(start)): \(list.seen) projects, guarded: \(isHeld(folder.path + "/"))") }
        }
        print("projects: \(seen) seen, \(old.count) old, \(small) old but small, \(since(t))")
        for months in [3, 6, 12] {
            let limit = Calendar.current.date(byAdding: .month, value: -months, to: now)!, shown = old.filter { $0.weight.worked < limit }
            print("projects, \(months) months: \(shown.count), \(gb(shown.reduce(0) { $0 + $1.size })), \(shown.filter { $0.hold != nil }.count) held, \(shown.filter { $0.caution != nil }.count) with a caution, biggest \(gb(shown.map(\.size).max() ?? 0)), guarded \(shown.filter { isHeld($0.id) }.count)")
            // Git's own date is a second opinion.
            var newer = 0, told = 0
            for one in shown where one.project.isRepository {
                let git = Process(), out = Pipe(); git.executableURL = URL(fileURLWithPath: "/usr/bin/git"); git.arguments = ["--no-optional-locks", "-C", one.id, "log", "-1", "--all", "--format=%ct"]; git.standardOutput = out; git.standardError = FileHandle.nullDevice
                try? git.run(); let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); git.waitUntilExit()
                if let when = Double(said.trimmingCharacters(in: .whitespacesAndNewlines)) { told += 1; if Date(timeIntervalSince1970: when) > limit { newer += 1 } }
            }
            print("   git agrees on \(told - newer) of \(told)")
        }

        var around = Surroundings(); around.apps = await Surroundings.running(); around.front = await MainActor.run { NSWorkspace.shared.frontmostApplication?.bundleURL?.path }
        var watch = LoadWatch(), list: [Running] = []
        for i in 0..<3 { t = .now; (list, watch) = await Surroundings.look(around, watch); print("programs, look \(i): \(since(t))"); if i < 2 { try await Task.sleep(for: .seconds(8)) } }
        let left = list.filter { $0.group == .leftover }, said = watch.diagnose(list)
        print("programs: \(list.count), leftovers \(left.count) using \(gb(left.reduce(0) { $0 + $1.memory })), quiet \(list.filter { $0.group == .idle }.count), problem \(said.problem?.rawValue ?? "none"), settling \(said.isSettling)")
    }
}
