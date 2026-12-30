import Foundation

/// A whole project nobody has worked on for a while, and what putting it away would mean.
public struct OldProject: Identifiable, Equatable, Sendable {
    public let project: Project, weight: Weight
    /// Why it can't be archived.
    public let hold: String?
    /// Why it's worth a second look first. It isn't ticked for anyone.
    public let caution: String?
    public var id: String { project.url.path }
    public var url: URL { project.url }
    public var name: String { project.url.lastPathComponent }
    public var size: Int64 { weight.disk }
    public init(project: Project, weight: Weight, hold: String? = nil, caution: String? = nil) { self.project = project; self.weight = weight; self.hold = hold; self.caution = caution }
}

public struct OldProjectList: Equatable, Sendable {
    /// Biggest first.
    public internal(set) var projects: [OldProject] = []
    /// Old too, but too small for archiving to gain anything.
    public internal(set) var small = 0
    /// Every project it came across.
    public internal(set) var seen = 0
    public init(_ projects: [OldProject] = [], small: Int = 0) { self.projects = projects; self.small = small; seen = projects.count + small }
    /// Every one found is kept, so choosing another age needs no second look.
    public func untouched(for months: Int, now: Date = .now) -> [OldProject] {
        guard let limit = Calendar.current.date(byAdding: .month, value: -months, to: now) else { return [] }
        return projects.filter { $0.weight.worked < limit }
    }
}

/// Finds old projects from names, sizes and dates. No file is opened, and nothing is changed.
public struct ProjectFinder: Sendable {
    /// Under this, archiving gains nothing worth the trouble.
    public static let least: Int64 = 5_000_000
    /// The shortest age offered.
    public static let months = 3

    let limits: Limits, home: URL, least: Int64
    let open: @Sendable () -> OpenFiles
    public init(limits: Limits = .standard, home: URL = .homeDirectory, least: Int64 = ProjectFinder.least) { self.init(limits: limits, home: home, least: least) { OpenFiles.now() } }
    init(limits: Limits, home: URL, least: Int64, open: @escaping @Sendable () -> OpenFiles) { self.limits = limits; self.home = home; self.least = least; self.open = open }

    /// `progress` is told how many projects have been weighed, out of how many.
    public func look(in top: URL, now: Date = .now, progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> OldProjectList {
        let home = home.standardizedFileURL.path, chosen = top.standardizedFileURL
        // Home is never a project itself, though plenty of people keep a repository of settings there. A folder someone chose can be.
        let all = chosen.path != home ? Projects.recognize(chosen).map { [$0] } : nil
        let found = all ?? Projects.find(in: chosen) { folder in
            // Music and photos aren't projects, and macOS has questions of its own about those folders.
            ["/Library", "/Applications", "/Music", "/Pictures"].contains { home + $0 == folder.path } || folder.lastPathComponent == Archives.folderName
        }
        try Task.checkCancellation()
        progress(0, found.count)
        let open = open(), scheduled = scheduled(), limit = Calendar.current.date(byAdding: .month, value: -Self.months, to: now)!
        var list = OldProjectList(), next = 0, done = 0
        list.seen = found.count
        await withTaskGroup(of: (Project, Weight).self) { group in
            func start() { guard next < found.count, !Task.isCancelled else { return }; let project = found[next]; next += 1; group.addTask { (project, Weight.of(project.url, kind: project.kind)) } }
            for _ in 0..<4 { start() }
            while let (project, weight) = await group.next() {
                done += 1; progress(done, found.count); start()
                // A date in the future, or none at all, says nothing about when it was used.
                guard weight.worked > .distantPast, weight.worked < limit else { continue }
                if weight.disk < least { list.small += 1; continue }
                list.projects.append(OldProject(project: project, weight: weight, hold: hold(project, weight, open), caution: caution(project, scheduled, now)))
            }
        }
        try Task.checkCancellation()
        list.projects.sort { ($0.size, $1.id) > ($1.size, $0.id) }
        return list
    }

    func hold(_ project: Project, _ weight: Weight, _ open: OpenFiles) -> String? {
        if let why = limits.refusal(project.url.path, folders: true) { return why }
        if weight.isPartial { return "macOS wouldn’t let all of it be read." }
        if !weight.libraries.isEmpty { return "There’s a photo or music library in it." }
        if let program = open.user(of: project.url) { return "\(program) is using it right now." }
        return Self.tied(project.url)
    }

    /// Git lets folders in different places share one history. Moving one of them breaks the others.
    static func tied(_ folder: URL) -> String? {
        let git = folder.appendingPathComponent(".git"), inside = realpath(folder.path) + "/"
        var info = stat()
        guard lstat(git.path, &info) == 0 else { return nil }
        if info.st_mode & S_IFMT == S_IFREG {
            guard let text = try? String(contentsOf: git, encoding: .utf8), text.hasPrefix("gitdir:") else { return nil }
            let place = URL(fileURLWithPath: text.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: folder).standardizedFileURL.path
            return realpath(place).hasPrefix(inside) ? nil : "Its history is kept in another project."
        }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: git.path + "/worktrees")) ?? [] {
            guard let text = try? String(contentsOfFile: git.path + "/worktrees/\(name)/gitdir", encoding: .utf8) else { continue }
            let place = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if FileManager.default.fileExists(atPath: place), !realpath(place).hasPrefix(inside) { return "Another folder shares its Git history." }
        }
        let borrowed = (try? String(contentsOfFile: git.path + "/objects/info/alternates", encoding: .utf8))?.split(separator: "\n") ?? []
        return borrowed.contains { !realpath(URL(fileURLWithPath: String($0), relativeTo: git.appendingPathComponent("objects", isDirectory: true)).standardizedFileURL.path).hasPrefix(inside) } ? "Its history is kept in another project." : nil
    }
    private static func realpath(_ path: String) -> String {
        guard let real = Darwin.realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }

    private func caution(_ project: Project, _ scheduled: [String], _ now: Date) -> String? {
        if scheduled.contains(where: { $0.contains(project.url.path + "/") || $0.contains(project.url.path + "<") }) { return "Something on this Mac starts by itself from it." }
        if let added = (try? project.url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate, now.timeIntervalSince(added) < 30 * 86_400 {
            return "It was put here \(added.formatted(.relative(presentation: .named)))."
        }
        return nil
    }
    /// What macOS starts for this person by itself.
    private func scheduled() -> [String] {
        let folder = home.appendingPathComponent("Library/LaunchAgents")
        return ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "plist" }.compactMap { file in
            guard let data = try? Data(contentsOf: file), let list = try? PropertyListSerialization.propertyList(from: data, format: nil), let xml = try? PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0) else { return nil }
            return String(decoding: xml, as: UTF8.self)
        }
    }
}
extension OldProjectList { public mutating func drop(_ gone: Set<String>) { projects.removeAll { gone.contains($0.id) } } }
