#if DEBUG
import Core
import Foundation

/// A made-up home folder after years of use, and a stand-in for the AI. Checks and pictures use these, never someone's own files.
enum PretendHome {
    static func make(at home: URL) throws {
        let files: [(String, Double)] = [
            ("dev-projects/website/.git/HEAD", 400), ("dev-projects/website/package.json", 400), ("dev-projects/website/src/index.ts", 390), ("dev-projects/website/node_modules/left-pad/index.js", 390), ("dev-projects/api/go.mod", 300), ("dev-projects/api/main.go", 300), ("dev-projects/ideas.txt", 310),
            ("Code/Harbour/Harbour.xcodeproj/project.pbxproj", 150), ("Code/Harbour/Harbour/App.swift", 150), ("Code/api/Cargo.toml", 200), ("Code/api/src/main.rs", 200),
            ("Projects/blog/.git/config", 50), ("Projects/blog/post.md", 40), ("UW Capstone Project/report.pdf", 700), ("UW Capstone Project/code/Makefile", 710), ("UW Capstone Project/data/run 1/a.csv", 720),
            ("Desktop/old-site/.git/HEAD", 900), ("Desktop/old-site/index.html", 900), ("Desktop/Tax 2023/w2.pdf", 500), ("Desktop/thesis draft.docx", 800), ("Documents/taxes-2023/return.pdf", 480), ("Documents/Clients/Acme/1.pdf", 90), ("Documents/Clients/Birch/1.pdf", 80), ("Documents/lease.pdf", 100),
            ("Downloads/script-tool/requirements.txt", 60), ("Downloads/script-tool/run.py", 60), ("Downloads/setup.dmg", 5), ("Downloads/Lisbon 1.jpg", 210), ("Downloads/Lisbon 2.jpg", 210), ("Pictures/garden.jpg", 600), ("Pictures/Photos Library.photoslibrary/database/Photos.sqlite", 1), ("budget.xlsx", 44),
            ("Library/Preferences/com.example.plist", 3), ("Applications/Mine.app/Contents/Info.plist", 3), (".ssh/config", 3), ("go/pkg/go.mod", 3), ("Music/Music/Media/song.m4a", 3),
        ]
        let disk = FileManager.default
        for (path, days) in files {
            let url = home.appendingPathComponent(path); try disk.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: UInt8(path.utf8.count), count: 2_000 * path.utf8.count).write(to: url); try disk.setAttributes([.modificationDate: Date.now.addingTimeInterval(-days * 86_400)], ofItemAtPath: url.path)
        }
        try Data("alias web='cd ~/dev-projects/website'\n".utf8).write(to: home.appendingPathComponent(".zshrc"))
        try disk.createSymbolicLink(atPath: home.appendingPathComponent("site-link").path, withDestinationPath: home.appendingPathComponent("dev-projects/website").path)
    }

    /// Every name with its dates, number on the disk and contents, so nothing can change without showing.
    static func everything(in home: URL) -> [String: String] {
        var all: [String: String] = [:]
        for path in (try? FileManager.default.subpathsOfDirectory(atPath: home.path)) ?? [] {
            var info = stat(); let full = home.appendingPathComponent(path).path; lstat(full, &info)
            all[path] = "\(info.st_ino) \(info.st_mode) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec) " + (info.st_mode & S_IFMT == S_IFREG ? "\(FileManager.default.contents(atPath: full)?.hashValue ?? 0)" : "")
        }
        return all
    }

    /// Answers the way a provider does: with the numbers it was sent, found by name.
    static func provider(_ heard: @escaping @Sendable (AIPrompt) -> Void = { _ in }) -> AIProvider {
        MockProvider { prompt in
            heard(prompt)
            if prompt.schema.contains("answer") { return #"{"answer":"It’s a small website you last changed over a year ago. It sat in one of three folders for code, so it goes with the other projects."}"# }
            struct Item: Decodable { let id: Int, `in`: Int, name: String }; struct Sent: Decodable { let items: [Item] }
            let items = try JSONDecoder().decode(Sent.self, from: Data(prompt.data.utf8)).items
            func id(_ name: String, in parent: String? = nil) -> Int { items.first { i in i.name == name && (parent == nil || items.first { $0.id == i.in }?.name == parent) }?.id ?? -99 }
            func change(_ id: Int, _ into: Int?, _ why: String, name: String? = nil, merge: Bool = false) -> String { #"{"id":\#(id),"into":\#(into.map(String.init) ?? "null"),"name":\#(name.map { "\"\($0)\"" } ?? "null"),"merge":\#(merge),"reason":"\#(why)"}"# }
            let few = prompt.instructions.contains("fewer folders"), projects = id("Projects")
            var changes = [
                change(id("dev-projects"), projects, "Three folders held your code. Now one does.", merge: true), change(id("Code"), projects, "Same kind of thing as Projects.", merge: true),
                change(id("old-site"), projects, "A project that was left on the Desktop."), change(id("script-tool"), projects, "A project, not a download."),
                change(id("Tax 2023"), id("taxes-2023"), "The same tax year, in two places.", merge: true), change(id("taxes-2023"), nil, "Spelled the way you spell your other folders.", name: "Taxes 2023"),
                change(id("budget.xlsx"), id("Documents"), "It was loose in your home folder."),
            ]
            if !few { changes += [change(id("Lisbon 1.jpg"), -1, "Both pictures are from Lisbon."), change(id("Lisbon 2.jpg"), -1, "Both pictures are from Lisbon.")] }
            return #"{"folders":[\#(few ? "" : #"{"id":-1,"name":"Lisbon","in":\#(id("Pictures"))}"#)],"changes":[\#(changes.joined(separator: ","))]}"#
        }
    }

    /// Points the screen at the pretend home, its own log and its own Trash.
    @MainActor static func use(_ root: URL) throws -> URL {
        let home = root.appendingPathComponent("Home", isDirectory: true), bin = root.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true); try make(at: home)
        let organize = OrganizeModel.shared
        organize.home = home; organize.limits = Limits(allowed: [home]); organize.logs = root.appendingPathComponent("Moves", isDirectory: true); organize.folder = nil
        organize.trash = { url in let to = bin.appendingPathComponent(UUID().uuidString); try FileManager.default.moveItem(at: url, to: to); return to }
        organize.startOver(); return home
    }
    @MainActor static func putBack() { let organize = OrganizeModel.shared; organize.startOver(); organize.home = .homeDirectory; organize.limits = .standard; organize.logs = MoveLog.place; organize.trash = nil; organize.folder = nil }
}
#endif
