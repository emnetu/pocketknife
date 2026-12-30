import Foundation

/// A folder that only makes sense whole: a repository, an Xcode project, or anything with a build file in it.
/// Organize My Mac moves these in one piece, and Archive Old Projects puts them away in one piece.
public struct Project: Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case xcode, swift, node, python, rust, go, java, ruby, php, dotnet, flutter, elixir, unity, unreal, arduino, docker, make, repository
        public var title: String {
            switch self {
            case .xcode: "Xcode project"
            case .swift: "Swift package"
            case .node: "Node project"
            case .python: "Python project"
            case .rust: "Rust project"
            case .go: "Go project"
            case .java: "Java project"
            case .ruby: "Ruby project"
            case .php: "PHP project"
            case .dotnet: ".NET project"
            case .flutter: "Flutter project"
            case .elixir: "Elixir project"
            case .unity: "Unity project"
            case .unreal: "Unreal project"
            case .arduino: "Arduino sketch"
            case .docker: "Docker project"
            case .make: "Project with a build file"
            case .repository: "Git repository"
            }
        }
    }
    public let url: URL, kind: Kind
    /// Whether its history is in the folder too.
    public let isRepository: Bool
    /// The files that gave it away, such as "package.json".
    public let markers: [String]
    public var id: String { url.path }
}
extension Project {
    /// For pictures of the app, which show projects that don't exist.
    public init(url: URL, kind: Kind) { self.init(url: url, kind: kind, isRepository: false, markers: []) }
}

public enum Projects {
    private static let files: [String: Project.Kind] = [
        "package.swift": .swift, "package.json": .node, "deno.json": .node, "deno.jsonc": .node,
        "pyproject.toml": .python, "setup.py": .python, "requirements.txt": .python, "pipfile": .python, "environment.yml": .python, "manage.py": .python,
        "cargo.toml": .rust, "go.mod": .go, "go.work": .go, "pom.xml": .java, "build.gradle": .java, "build.gradle.kts": .java, "settings.gradle": .java, "settings.gradle.kts": .java, "build.xml": .java,
        "gemfile": .ruby, "composer.json": .php, "pubspec.yaml": .flutter, "mix.exs": .elixir,
        "dockerfile": .docker, "docker-compose.yml": .docker, "docker-compose.yaml": .docker, "compose.yml": .docker, "compose.yaml": .docker,
        "makefile": .make, "gnumakefile": .make, "cmakelists.txt": .make, "meson.build": .make, "justfile": .make, "rakefile": .ruby, "build.zig": .make, "build.sbt": .java, "module.bazel": .make, "workspace.bazel": .make, "build.bazel": .make,
    ]
    private static let endings: [String: Project.Kind] = [
        "xcodeproj": .xcode, "xcworkspace": .xcode, "sln": .dotnet, "slnx": .dotnet, "csproj": .dotnet, "fsproj": .dotnet, "vbproj": .dotnet, "uproject": .unreal, "ino": .arduino, "gemspec": .ruby, "cabal": .make,
    ]
    /// Which kind is named when a folder has several of these. An app's own project says more than the Makefile beside it.
    private static let order: [Project.Kind] = [.xcode, .unity, .unreal, .flutter, .swift, .rust, .go, .dotnet, .java, .node, .python, .php, .ruby, .elixir, .arduino, .docker, .make, .repository]
    private static let histories: Set<String> = [".git", ".hg", ".svn", ".jj"]

    /// Whether one name, by itself, makes the folder it's in a project.
    public static func isMarker(_ name: String) -> Bool {
        let low = name.lowercased()
        return files[low] != nil || histories.contains(low) || endings[(low as NSString).pathExtension] != nil
    }

    /// Whether this folder is a project. Only names are looked at, and only the ones right inside it.
    public static func recognize(_ folder: URL) -> Project? {
        var info = stat()
        guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return nil }
        return recognize(folder, holding: names)
    }
    static func recognize(_ folder: URL, holding names: [String]) -> Project? {
        var kinds = Set<Project.Kind>(), found: [String] = [], repository = false
        for name in names {
            let low = name.lowercased()
            if histories.contains(low) { repository = true; kinds.insert(.repository); found.append(name) }
            else if let kind = files[low] ?? endings[(low as NSString).pathExtension] { kinds.insert(kind); found.append(name) }
        }
        if names.contains("ProjectSettings"), names.contains("Assets") { kinds.insert(.unity); found.append("ProjectSettings") }
        guard let kind = order.first(where: kinds.contains) else { return nil }
        return Project(url: folder, kind: kind, isRepository: repository, markers: found.sorted())
    }

    /// The outermost project that holds this place, or is it. Looks no higher than `top`, which is never itself a project:
    /// plenty of people keep a repository of settings, or a stray package.json, in their home folder.
    public static func around(_ url: URL, below top: URL) -> Project? {
        let top = top.standardizedFileURL.path, parts = url.standardizedFileURL.path
        guard parts.hasPrefix(top + "/") else { return nil }
        var at = URL(fileURLWithPath: top, isDirectory: true)
        for part in parts.dropFirst(top.count + 1).split(separator: "/") {
            at.appendPathComponent(String(part), isDirectory: true)
            if let project = recognize(at) { return project }
        }
        return nil
    }

    /// Every project under a folder, outermost only. Skips hidden folders, app bundles, folders other tools fill, and what `skip` says.
    public static func find(in top: URL, deepest: Int = 8, skip: (URL) -> Bool = { _ in false }) -> [Project] {
        var found: [Project] = [], left: [(URL, Int)] = [(top, 0)]
        while let (folder, depth) = left.popLast() {
            if Task.isCancelled { break }
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { continue }
            if isStore(folder, holding: names) { continue }
            if depth > 0, let project = recognize(folder, holding: names) { found.append(project); continue }
            guard depth < deepest else { continue }
            for name in names where !name.hasPrefix(".") && !Disk.isPackage(name) && !isMadeAgain(name) {
                let url = folder.appendingPathComponent(name, isDirectory: true)
                var info = stat()
                if lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, !skip(url) { left.append((url, depth + 1)) }
            }
        }
        return found.sorted { $0.url.path < $1.url.path }
    }

    /// Where a language keeps what it downloaded for others. Every package in it looks like a project, and none is anyone's work.
    static func isStore(_ folder: URL, holding names: [String]) -> Bool {
        let path = folder.path.lowercased()
        return path.hasSuffix("/pkg/mod") || path.hasSuffix("/site-packages") || names.contains("conda-meta")
    }

    // MARK: What a build makes

    /// Folders with one of these names are always made by a tool, which can make them again.
    private static let made: Set<String> = ["node_modules", ".next", ".nuxt", ".turbo", ".parcel-cache", ".svelte-kit", ".build", "deriveddata", "pods", "venv", ".venv", "__pycache__", ".tox", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".gradle", ".dart_tool", ".terraform", "bower_components"]
    /// These are ordinary words, so they only count inside a project that uses them.
    private static let sometimes: [String: Set<Project.Kind>] = [
        "build": [.xcode, .swift, .node, .java, .flutter, .make, .python], "dist": [.node, .python], "target": [.rust, .java], "bin": [.dotnet], "obj": [.dotnet], "library": [.unity], "temp": [.unity], "_build": [.elixir], "deps": [.elixir], "intermediate": [.unreal], "saved": [.unreal], "out": [.node, .java],
    ]
    /// Whether a folder with this name holds only what a build made. With no project given, only names that can't mean anything else.
    public static func isMadeAgain(_ name: String, in kind: Project.Kind? = nil) -> Bool {
        let low = name.lowercased()
        return made.contains(low) || kind.map { sometimes[low]?.contains($0) == true } ?? false
    }
}

/// What a walk through a folder adds up to. Nothing in it is opened or read.
public struct Weight: Equatable, Sendable {
    /// Room on the disk, and how much of that a build could make again.
    public internal(set) var disk: Int64 = 0, madeAgain: Int64 = 0
    public internal(set) var files = 0, folders = 0
    /// The last time someone's own work in it changed. Build files, and history that was only fetched, don't count.
    public internal(set) var worked = Date.distantPast
    /// How many files of each ending, in lower case.
    public internal(set) var endings: [String: Int] = [:]
    /// Links in it, by path, with where each one points.
    public internal(set) var links: [String: String] = [:]
    /// Libraries inside that an app finds by where they are, such as a Photos library.
    public internal(set) var libraries: [String] = []
    /// Whether some of it couldn't be read, so the rest of this may be short.
    public internal(set) var isPartial = false
    /// Two walks with the same mark saw the same files, sizes and dates.
    public internal(set) var mark: UInt64 = 0

    init() {}
    /// For pictures of the app, which show projects that don't exist.
    public init(disk: Int64, madeAgain: Int64, files: Int, worked: Date) { self.disk = disk; self.madeAgain = madeAgain; self.files = files; self.worked = worked }

    static let libraryEndings: Set<String> = ["photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "aplibrary", "migratedphotolibrary", "photolibrary"]

    /// Doesn't download anything from iCloud, follow links or leave the disk it started on.
    public static func of(_ url: URL, kind: Project.Kind? = nil) -> Weight {
        // For this thread only, as in the scanner: never download from iCloud, never touch the dates files were last opened.
        let before = (getiopolicy_np(3, 1), getiopolicy_np(2, 1))
        setiopolicy_np(3, 1, 1); setiopolicy_np(2, 1, 1)
        defer { setiopolicy_np(3, 1, before.0); setiopolicy_np(2, 1, before.1) }
        var sum = Weight(), linked = Set<UInt64>(), madeDepth: Int32?, historyDepth: Int32?
        let root = strdup(url.path); defer { free(root) }
        var paths: [UnsafeMutablePointer<CChar>?] = [root, nil]
        guard let walk = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { sum.isPartial = true; return sum }
        defer { fts_close(walk) }
        while let entry = fts_read(walk) {
            if Task.isCancelled { sum.isPartial = true; break }
            let e = entry.pointee, level = Int32(e.fts_level), info = Int32(e.fts_info)
            if info == FTS_DP { if madeDepth == level { madeDepth = nil }; if historyDepth == level { historyDepth = nil }; continue }
            if info == FTS_DNR || info == FTS_ERR || info == FTS_NS { sum.isPartial = true; continue }
            let path = String(cString: e.fts_path), name = (path as NSString).lastPathComponent
            if name == ".DS_Store" { continue }
            guard let s = e.fts_statp?.pointee else { continue }
            // The folder itself isn't in its own mark, since moving something beside it can't matter and its name may change.
            if level > 0 {
                var one: UInt64 = 0xcbf2_9ce4_8422_2325
                for byte in path.utf8.dropFirst(url.path.utf8.count) { one = (one ^ UInt64(byte)) &* 0x100_0000_01b3 }
                if info != FTS_D { for part in [UInt64(bitPattern: Int64(s.st_size)), UInt64(bitPattern: Int64(s.st_mtimespec.tv_sec)), UInt64(bitPattern: Int64(s.st_mtimespec.tv_nsec)), s.st_ino] { one = (one ^ part) &* 0x100_0000_01b3 } }
                sum.mark = sum.mark &+ one
            }
            switch info {
            case FTS_D:
                if level > 0 { sum.folders += 1 }
                if level > 0, madeDepth == nil, Projects.isMadeAgain(name, in: kind) { madeDepth = level }
                if level > 0, historyDepth == nil, name == ".git" || name == ".hg" || name == ".svn" { historyDepth = level }
                if libraryEndings.contains((name as NSString).pathExtension.lowercased()) { sum.libraries.append(path) }
            case FTS_SL, FTS_SLNONE:
                sum.links[path] = (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? ""
            default:
                sum.files += 1
                let disk = s.st_nlink > 1 && !linked.insert(s.st_ino).inserted ? 0 : Int64(s.st_blocks) * 512
                sum.disk += disk
                if madeDepth != nil { sum.madeAgain += disk; continue }
                let changed = Date(timeIntervalSince1970: Double(s.st_mtimespec.tv_sec))
                // A commit or a checkout writes here. A fetch in the background doesn't.
                if historyDepth != nil { if path.hasSuffix("/.git/logs/HEAD") { sum.worked = max(sum.worked, changed) }; continue }
                sum.worked = max(sum.worked, changed)
                sum.endings[(name as NSString).pathExtension.lowercased(), default: 0] += 1
            }
        }
        return sum
    }
}
