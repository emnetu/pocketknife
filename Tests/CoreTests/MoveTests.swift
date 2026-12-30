import Foundation
import Registry
import Testing
@testable import Core

/// Only ever on files made here.
@Suite struct MoveTests {
    let f: Fixture, mover: Mover
    init() throws { f = try Fixture(); mover = Mover(limits: Limits(allowed: [f.folder])) }
    func files(_ names: String...) throws -> [URL] { try names.map { try f.text($0, $0) } }
    func there(_ at: String = "") throws -> [String] { try FileManager.default.subpathsOfDirectory(atPath: f.folder.appendingPathComponent(at).path).sorted() }
    func holds(_ name: String) throws -> String { try String(contentsOf: f.folder.appendingPathComponent(name), encoding: .utf8) }
    func move(_ from: String, _ to: String) throws -> Move { try #require(Move(f.folder.appendingPathComponent(from), to: f.folder.appendingPathComponent(to))) }

    @Test func namesAreMadeFromThePattern() throws {
        var rule = NameRule(); rule.pattern = "Trip {number} {name}"; rule.find = "img_"; rule.letters = .title; rule.start = 9
        let plan = rule.plan(try files("IMG_beach.txt", "img_old harbour.txt"), mover: mover)
        #expect(plan.map(\.to.lastPathComponent) == ["Trip 09 Beach.txt", "Trip 10 Old Harbour.txt"]); #expect(plan.allSatisfy { $0.problem == nil })
        rule = NameRule(); rule.pattern = "{name}/{x}:"; #expect(rule.name("{date}", number: 1, digits: 2, date: .now) == "{date}-{x}-")
        rule.pattern = ".{name}"; #expect(rule.plan(try files("a.txt"), mover: mover)[0].problem?.contains("full stop") == true)
        rule.pattern = " "; #expect(rule.plan(try files("a.txt"), mover: mover)[0].problem?.contains("empty") == true)
        rule.pattern = String(repeating: "å", count: 200); #expect(rule.plan(try files("a.txt"), mover: mover)[0].problem?.contains("too long") == true)
    }

    @Test func nothingIsEverReplaced() async throws {
        let two = try files("a.txt", "b.txt"); _ = try files("Taken.txt")
        var rule = NameRule(); rule.pattern = "same"
        #expect(rule.plan(two, mover: mover).allSatisfy { $0.problem != nil })
        rule.pattern = "taken"; let plan = rule.plan([two[0]], mover: mover); #expect(plan[0].problem == "That name is taken.")
        let result = await mover.perform(plan); #expect(result.done.isEmpty && result.refused.count == 1); #expect(try holds("Taken.txt") == "Taken.txt")
        // Someone takes the name between the preview and the click.
        rule.pattern = "free"; let late = rule.plan([two[0]], mover: mover); #expect(late[0].problem == nil); _ = try f.text("free.txt", "theirs")
        let refused = await mover.perform(late); #expect(refused.done.isEmpty); #expect(try holds("free.txt") == "theirs" && holds("a.txt") == "a.txt")
        // The file was replaced by another one after the preview.
        rule.pattern = "new"; let old = rule.plan([two[1]], mover: mover); let spare = try f.text("spare", "other"); #expect(rename(spare.path, two[1].path) == 0)
        let changed = await mover.perform(old); #expect(changed.refused.first?.why.contains("changed") == true); #expect(try holds("b.txt") == "other")
    }

    @Test func namesCanSwapAndComeBack() async throws {
        _ = try files("a.txt", "b.txt", "c.txt", "Case.txt")
        let result = await mover.perform([try move("a.txt", "b.txt"), try move("b.txt", "c.txt"), try move("c.txt", "a.txt"), try move("Case.txt", "case.txt")])
        #expect(result.done.count == 4 && result.refused.isEmpty, "\(result)")
        #expect(try there() == ["a.txt", "b.txt", "c.txt", "case.txt"] && holds("b.txt") == "a.txt" && holds("c.txt") == "b.txt" && holds("a.txt") == "c.txt")
        let back = await mover.undo(result); #expect(back.done.count == 4 && back.refused.isEmpty, "\(back)")
        for name in ["a.txt", "b.txt", "c.txt", "Case.txt"] { #expect(try holds(name) == name) }; #expect(try there() == ["Case.txt", "a.txt", "b.txt", "c.txt"])
    }

    @Test func foldersAndWhatIsInThemGoTogether() async throws {
        let inside = f.folder.appendingPathComponent("Old"); try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        for name in ["x.txt", "y.txt"] { try Data(name.utf8).write(to: inside.appendingPathComponent(name)) }
        let result = await mover.perform([try move("Old", "New"), try move("Old/x.txt", "Old/y.txt"), try move("Old/y.txt", "Old/x.txt")])
        #expect(result.done.count == 3, "\(result)"); #expect(try there("New") == ["x.txt", "y.txt"] && holds("New/x.txt") == "y.txt")
        let back = await mover.undo(result); #expect(back.done.count == 3, "\(back)"); #expect(try holds("Old/x.txt") == "x.txt")
    }

    @Test func someThingsAreNeverRenamed() throws {
        let app = f.folder.appendingPathComponent("Real.app/Contents"); try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true); try Data().write(to: app.appendingPathComponent("a"))
        _ = try files(".hidden"); try FileManager.default.createSymbolicLink(at: f.folder.appendingPathComponent("link"), withDestinationURL: app)
        for (from, to) in [("Real.app", "B.app"), ("Real.app/Contents/a", "Real.app/Contents/b"), (".hidden", "seen"), ("link", "chain")] { #expect(try mover.checked([move(from, to)])[0].problem != nil, "\(from)") }
        for place in ["/System/Library", "/Applications/Safari.app", "/etc/hosts", URL.homeDirectory.path + "/Documents", URL.homeDirectory.path + "/Library/Preferences", URL.homeDirectory.path] { #expect(Limits.standard.refusal(place, folders: true) != nil, "\(place)") }
        // Moving to the Trash still never takes a folder.
        #expect(Limits(allowed: [f.folder]).refusal(f.folder.appendingPathComponent("Real.app/Contents").path) != nil)
    }

    @Test func looseFilesAreSortedAndPutBack() async throws {
        _ = try files("Cat.png", "Song.mp3", "Talk.pptx", "Setup.dmg", "Paper.pdf", "Notes.txt", "Half.crdownload", ".hidden", "odd.xyz")
        for name in ["Pictures", "Trip", "Tool.app"] { try FileManager.default.createDirectory(at: f.folder.appendingPathComponent(name), withIntermediateDirectories: true) }
        try Data("older".utf8).write(to: f.folder.appendingPathComponent("Pictures/cat.PNG"))
        let before = try there(), plan = try Tidy.plan(f.folder, by: .kind, mover: mover); #expect(try there() == before)
        let into = Dictionary(uniqueKeysWithValues: plan.map { ($0.from.lastPathComponent, $0.to.path.dropFirst(f.folder.path.count + 1)) })
        #expect(into == ["Cat.png": "Pictures/Cat 2.png", "Song.mp3": "Audio/Song.mp3", "Talk.pptx": "Slides and Sheets/Talk.pptx", "Setup.dmg": "Installers/Setup.dmg", "Paper.pdf": "PDFs/Paper.pdf", "Notes.txt": "Documents/Notes.txt", "odd.xyz": "Other/odd.xyz"], "\(into)")
        let result = await mover.perform(plan); #expect(result.done.count == 7); #expect(try holds("Pictures/cat.PNG") == "older" && holds("Pictures/Cat 2.png") == "Cat.png")
        let back = await mover.undo(result); #expect(back.done.count == 7); #expect(try there() == before)
        #expect(try Tidy.plan(f.folder, by: .month, mover: mover).allSatisfy { $0.to.deletingLastPathComponent().lastPathComponent.wholeMatch(of: #/\d{4}-\d{2}/#) != nil })
    }
}
