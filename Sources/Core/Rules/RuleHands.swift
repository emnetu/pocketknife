import Foundation
import Registry

/// One thing a rule did, and how to take it back.
public struct RuleDeed: Identifiable, Sendable {
    let record: MoveRecord
    public var id: UUID { record.id }
    public var date: Date { record.date }
    public var isUndone: Bool { record.isUndone }
    /// The provider that chose the place, saved when it did. Nil for fixed rules, for this Mac's own choices and for the person's.
    public var by: String? { record.lines.first?.by }
    /// What it was called before.
    public var name: String { record.title }
    /// Where the result is, as far as this knows.
    public var result: URL? { record.moves.last?.to ?? record.added.first }
    /// Whether only the name changed.
    public var isRename: Bool { record.moves.last.map { $0.from.deletingLastPathComponent().path == $0.to.deletingLastPathComponent().path } ?? false }
    /// "lease.pdf moved to Documents"
    public var text: String {
        if let move = record.moves.last {
            let folder = move.to.deletingLastPathComponent().lastPathComponent, name = move.to.lastPathComponent
            if isRename { return "\(self.name) is now \(name)" }
            return "\(self.name) moved to \(folder)" + (name == self.name ? "" : " as \(name)")
        }
        let made = record.added
        guard let first = made.first else { return name }
        let what = made.count == 1 ? first.lastPathComponent : "\(made.count) files"
        return record.replaced.isEmpty ? "\(what) made from \(name)" : "\(name) became \(what)"
    }
}

extension MoveRecord {
    /// The originals that went to the Trash.
    var replaced: [String] { lines.filter { $0.kind == .replaced }.compactMap(\.from) }
    /// What it was done to, by path.
    var sources: [String] { moves.map(\.from.path) + replaced }
    /// Where everything it touched is now, so it can be recognized once it's back.
    var whereabouts: [URL] { moves.map(\.to) + added + lines.filter { $0.kind == .trashed }.compactMap { $0.to.map { URL(fileURLWithPath: $0) } } }
}

/// Does what a rule says to one thing. Every step is written down first, and nothing is ever overwritten.
struct RuleHands: Sendable {
    static let tool = "rules"
    let logs: URL, home: URL, limits: Limits, trash: (@Sendable (URL) throws -> URL)?

    /// There was nothing to do, which isn't a failure: the file is already small enough, say.
    struct Nothing: Error {}
    /// Nothing this rule tries can work until someone changes something.
    struct Stuck: LocalizedError { let errorDescription: String? }

    func move(_ item: Arrival, to folder: URL, makes: Bool = false, by: String? = nil) throws -> MoveRecord {
        guard folder.resolvingSymlinksInPath().path != item.url.deletingLastPathComponent().resolvingSymlinksInPath().path else { throw Nothing() }
        if !MoveLog.exists(folder), !makes { throw Stuck(errorDescription: "The folder “\(folder.lastPathComponent)” isn’t there any more.") }
        return try logged(item, by: by) { log in
            if !MoveLog.exists(folder) { try log.make(folder: folder) }
            try log.move(item.url, to: Self.free(item.name, isFolder: item.isFolder, in: folder))
        }
    }

    /// Reads the file here and gives it a name, unless its own already says something or what's in it isn't clear.
    static func idea(for item: Arrival) async throws -> String? {
        guard !NameIdeas.says(item.url.stem) else { return nil }
        if let why = Writer.macProblem { throw Problem(why) }
        do { return try await NameIdeas.name(for: item.url) } catch is CancellationError { throw CancellationError() } catch { return nil }
    }
    func rename(_ item: Arrival, to stem: String) throws -> MoveRecord {
        let folder = item.url.deletingLastPathComponent(), ext = item.url.pathExtension
        guard stem.caseInsensitiveCompare(item.url.stem) != .orderedSame else { throw Nothing() }
        guard Self.project(around: folder, home: home) == nil else { throw Stuck(errorDescription: "“\(folder.lastPathComponent)” is part of a project now, and names in a project matter to it.") }
        guard let now = Arrival(item.url), now.mark == item.mark, now.fingerprint() == item.fingerprint() else { throw Problem("It changed while it was being read.") }
        return try logged(item) { log in try log.move(item.url, to: Self.free(ext.isEmpty ? stem : "\(stem).\(ext)", isFolder: false, in: folder)) }
    }
    /// The project a folder is, or is somewhere inside of.
    /// Downloads and its neighbours aren't one, even with a loose package.json in them. Nor is a home folder kept in Git.
    static func project(around folder: URL, home: URL) -> Project? {
        var at = folder.resolvingSymlinksInPath(); let home = home.resolvingSymlinksInPath().path, usual = Set(["Desktop", "Downloads", "Documents", "Pictures", "Movies", "Music"].map { home + "/" + $0 })
        for _ in 0..<12 where at.path.count > 1 && at.path != home && !usual.contains(at.path) { if let found = Projects.recognize(at) { return found }; at.deleteLastPathComponent() }
        return nil
    }

    func run(_ tool: Tool, _ settings: SettingValues, on item: Arrival, replaces: Bool) async throws -> MoveRecord {
        let folder = item.url.deletingLastPathComponent()
        if let why = limits.refusal(item.url.path) ?? limits.refusal(into: folder) { throw MoveLog.Refused(why) }
        let space = try Placer.workspace(near: folder)
        defer { try? FileManager.default.removeItem(at: space) }
        let before = item.fingerprint(), made: [Made]
        do { made = try await Rehearsal.results(tool, [item.url], settings, in: space) }
        // The tools say "already" when there was nothing for them to do, as with a file that's under its size.
        catch let problem as Problem where problem.message.contains(" already ") { throw Nothing() }
        guard !made.isEmpty, made.allSatisfy({ MoveLog.exists($0.file) && $0.file.weight != 0 }) else { throw Problem("\(tool.name) made nothing from it.") }
        guard let now = Arrival(item.url), now.mark == item.mark, now.fingerprint() == before else { throw Problem("It changed while \(tool.name) was working on it.") }
        return try logged(item) { log in
            for one in made { try log.add(one.file, in: folder, name: one.name, extension: one.file.pathExtension) }
            if replaces { try log.putAway(replaced: item.url) }
        }
    }

    /// If any step is refused, the ones before it are taken back.
    private func logged(_ item: Arrival, by: String? = nil, _ steps: (MoveLog) throws -> Void) throws -> MoveRecord {
        let log = try MoveLog(tool: Self.tool, title: item.name, by: by, in: logs, limits: limits, trash: trash)
        do { try steps(log) } catch {
            let record = log.finish(); _ = record.back(trash); record.forget()
            throw error
        }
        return log.finish()
    }

    /// The same name, or with a number when that's taken: "lease 2.pdf".
    static func free(_ name: String, isFolder: Bool, in folder: URL) -> URL {
        let ext = isFolder ? "" : (name as NSString).pathExtension, stem = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        for n in 1...9_999 {
            let to = folder.appendingPathComponent((n == 1 ? stem : "\(stem) \(n)") + (ext.isEmpty ? "" : ".\(ext)"), isDirectory: isFolder)
            if !MoveLog.exists(to) { return to }
        }
        return folder.appendingPathComponent(name)
    }
}
