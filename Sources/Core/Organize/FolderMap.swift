import Foundation

/// One thing in someone's folders: a plain folder, a project that moves whole, or a file.
public struct FolderItem: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case folder, project(Project.Kind), file }
    /// Its place in the map. The AI only ever names things by this.
    public let id: Int
    public let url: URL, kind: Kind
    public let parent: Int?
    public internal(set) var children: [Int] = []
    public internal(set) var weight = Weight()
    /// Why it can't be moved or renamed.
    public internal(set) var stays: String?
    /// What's inside wasn't listed one by one, so it can only move whole.
    public internal(set) var isWhole = false
    /// Names in it that aren't in the map: hidden files, links, apps, and whatever is in a folder that wasn't listed.
    var fixed: [String] = []
    /// A folder things get dropped in without much thought, such as the Desktop.
    public internal(set) var isLoose = false
    var isCloud = false, isReadable = true, holdsFixed = false
    var inode: UInt64 = 0, device: Int32 = 0

    public var name: String { url.lastPathComponent }
    public var isFolder: Bool { kind != .file }
    public var isProject: Bool { if case .project = kind { true } else { false } }
    /// Whether something else may be put in it.
    var canHold: Bool { kind == .folder && isReadable }
    /// Whether everything in it can move out, so the folder itself can go.
    var canEmpty: Bool { kind == .folder && isReadable && !isWhole && fixed.isEmpty && !holdsFixed && stays == nil }
}

/// What's in someone's folders, read once and changed never. System folders, app folders and libraries aren't in it at all.
public struct FolderMap: Sendable {
    public let root: URL, items: [FolderItem]
    /// Whether this starts at the home folder.
    public let isHome: Bool
    let limits: Limits
    public subscript(_ id: Int) -> FolderItem { items[id] }
    public func holds(_ id: Int) -> Bool { items.indices.contains(id) }

    /// Where it is, starting from the folder that was picked.
    public func path(_ id: Int) -> String {
        var parts: [String] = [], at: Int? = id
        while let i = at, i != 0 { parts.append(items[i].name); at = items[i].parent }
        return parts.reversed().joined(separator: "/")
    }
    func isInside(_ id: Int, _ folder: Int) -> Bool { var at: Int? = id; while let i = at { if i == folder { return true }; at = items[i].parent }; return false }

    /// What's in a folder that isn't in the map on purpose, by name. Hidden files aren't worth a word.
    public func leftAlone(in id: Int = 0) -> [String] { items[id].isWhole ? [] : items[id].fixed.filter { !$0.hasPrefix(".") } }
    /// The names right inside something that moves whole, straight from the disk. Nothing in it is opened.
    public func names(in id: Int, most: Int = 60) -> [String] {
        let all = ((try? FileManager.default.contentsOfDirectory(atPath: items[id].url.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return all.count > most ? all.prefix(most) + ["and \(all.count - most) more"] : all
    }

    static let standard: Set<String> = ["desktop", "documents", "downloads", "movies", "music", "pictures", "public", "sites"]
    /// Folders in the home folder that belong to an app or a sync service, which looks for them by name.
    static let apps: Set<String> = ["library", "applications", "public", "sites", "dropbox", "onedrive", "google drive", "box", "box sync", "creative cloud files", "icloud drive", "icloud drive (archive)", "nextcloud", "syncthing", "sync", "pcloud drive", "mega", "proton drive",
        "parallels", "virtualbox vms", "virtual machines", "virtual machines.localized", "zotero", "calibre library", "calibre bibliothek", "postman", "go", "sdk", "flutter", "fvm", "miniconda3", "anaconda3", "miniforge3", "mambaforge", "opt", "bin", "perl5", "nltk_data", "scikit_learn_data", "node_modules", "eclipse", "steam", "games library", "lm studio", "ollama", "arduino", "r", "texmf", "adobe", "orbstack"]
    /// The same, one level down.
    static let deeper: Set<String> = ["music/music", "music/itunes", "music/garageband", "music/logic", "music/audio music apps", "music/ableton", "movies/tv", "movies/capcut", "movies/imovie", "pictures/photo booth library", "pictures/lightroom", "documents/adobe", "documents/arduino", "documents/zoom", "documents/processing", "documents/max 8", "documents/max 9", "documents/native instruments", "documents/microsoft user data", "documents/parallels", "documents/virtual machines.localized", "documents/webex", "downloads/telegram desktop"]
    /// Anything in here is sorted out by someone else, or by nobody.
    private static let system: Set<String> = ["system", "library", "applications", "users", "private", "usr", "bin", "sbin", "cores", "opt", "dev", "etc", "var", "tmp", "volumes"]

    public struct Problem: LocalizedError, Equatable, Sendable { public let errorDescription: String? }

    /// The folder to really start at. Above the home folder there's only the system, so that means the home folder.
    public static func start(_ picked: URL, home: URL = .homeDirectory) throws -> URL {
        let picked = picked.resolvingSymlinksInPath().standardizedFileURL, home = home.resolvingSymlinksInPath().standardizedFileURL
        if picked.path == home.path || picked.path == "/" || home.path.hasPrefix(picked.path + "/") { return home }
        let inHome = picked.path.hasPrefix(home.path + "/"), parts = inHome ? picked.path.dropFirst(home.path.count + 1).split(separator: "/").map { $0.lowercased() } : picked.path.split(separator: "/").map { $0.lowercased() }
        if parts.contains(where: { $0.hasPrefix(".") || Disk.isPackage($0) }) || (inHome ? ["library", "applications"].contains(parts[0]) && !picked.path.contains("/Mobile Documents/com~apple~CloudDocs") : parts[0] != "volumes" || parts.count < 2 || parts.count > 2 && system.contains(parts[2])) {
            throw Problem(errorDescription: "“\(picked.lastPathComponent)” belongs to macOS or an app, so it’s left alone. Pick a folder of your own.")
        }
        let top = inHome ? home : URL(fileURLWithPath: "/Volumes/" + picked.path.split(separator: "/")[1])
        if let project = inHome && parts.count == 1 && standard.contains(parts[0]) ? nil : Projects.around(picked, below: top) {
            throw Problem(errorDescription: "“\(project.url.lastPathComponent)” is one project (\(project.kind.title)), and projects stay whole. Pick the folder around it.")
        }
        return picked
    }

    static let deepest = 5, most = 20_000, crowded = 800

    /// Reads names, sizes and dates. Nothing is opened, downloaded or changed.
    /// - Parameter weighing: whether to add up what's inside projects and other whole folders. Rules only need to know the folders, and look often.
    public static func read(_ picked: URL, home: URL = .homeDirectory, limits: Limits = .standard, weighing: Bool = true, progress: @escaping @Sendable (Int) -> Void = { _ in }) async throws -> FolderMap {
        let task = Task.detached(priority: .userInitiated) { () throws -> FolderMap in
            let before = getiopolicy_np(3, 1); setiopolicy_np(3, 1, 1); defer { setiopolicy_np(3, 1, before) }
            let home = home.resolvingSymlinksInPath().standardizedFileURL, root = try start(picked, home: home), isHome = root.path == home.path
            var items = [FolderItem(id: 0, url: root, kind: .folder, parent: nil)], left = [(0, 0)], next = 0
            items[0].stays = "This is the folder you started from."; items[0].isLoose = true
            items[0].isCloud = isCloud(root)
            while next < left.count {
                try Task.checkCancellation()
                let (id, depth) = left[next]; next += 1
                let folder = items[id].url
                guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { items[id].isReadable = false; items[id].isWhole = true; items[id].stays = items[id].stays ?? "macOS didn’t let the app look inside."; continue }
                let seen = names.filter { ![".DS_Store", ".localized"].contains($0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                // Too deep or too full to go through one by one. It keeps everything it has, and can move as it is.
                if depth > deepest || depth > 0 && seen.count > crowded || items.count + seen.count > most { items[id].isWhole = true; items[id].fixed = seen; continue }
                let inHome = folder.path == home.path, here = folder.path.hasPrefix(home.path + "/") ? String(folder.path.dropFirst(home.path.count + 1)).lowercased() + "/" : ""
                let isDisk = folder.path.hasPrefix("/Volumes/") && folder.pathComponents.count == 3
                for name in seen {
                    let url = folder.appendingPathComponent(name), low = name.lowercased(); var info = stat()
                    guard !name.hasPrefix("."), lstat(url.path, &info) == 0 else { items[id].fixed.append(name); continue }
                    let kind = info.st_mode & S_IFMT, isFolder = kind == S_IFDIR
                    let skipped = kind != S_IFDIR && kind != S_IFREG || Disk.isPackage(name) && isFolder || info.st_dev != items[0].device && items[0].device != 0
                        || isFolder && (inHome && apps.contains(low) || isDisk && system.contains(low) || deeper.contains(here + low) || Projects.isMadeAgain(name))
                        // A build file beside other things, in a folder that isn't one project, belongs right where it is.
                        || !isFolder && Projects.isMarker(name) || ["package-lock.json", "yarn.lock", "pnpm-lock.yaml"].contains(low)
                    if skipped { items[id].fixed.append(name); continue }
                    let isStandard = inHome && standard.contains(low)
                    let project = isFolder && !isStandard ? Projects.recognize(url) : nil
                    // What the app never moves, such as the small file an archived project leaves behind, keeps its folder where it is too.
                    let refused = limits.refusal(url.path, folders: true)
                    if refused != nil, !isStandard { items[id].fixed.append(name); continue }
                    var item = FolderItem(id: items.count, url: url, kind: project.map { .project($0.kind) } ?? (isFolder ? .folder : .file), parent: id)
                    item.inode = info.st_ino; item.device = info.st_dev; item.isWhole = project != nil
                    item.isCloud = items[id].isCloud || isStandard && isCloud(url)
                    item.isLoose = isStandard && ["desktop", "documents", "downloads"].contains(low)
                    item.stays = refused
                    // An app's own notes, kept in a hidden folder beside the pages, tie the folder together.
                    if isFolder, project == nil, LocalNotes.isVault(url) { item.isWhole = true; item.fixed = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? [] }
                    if kind == S_IFREG {
                        item.weight.files = 1; item.weight.disk = Int64(info.st_blocks) * 512; item.weight.worked = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec))
                        item.weight.endings = [url.pathExtension.lowercased(): 1]; item.weight.mark = mark(info)
                    }
                    items[id].children.append(item.id); items.append(item)
                    if item.kind == .folder, !item.isWhole { left.append((item.id, depth + 1)) }
                }
                progress(items.count)
            }
            // What's whole is weighed side by side. Folders then add up what's in them.
            let heavy = !weighing ? [] : items.indices.filter { items[$0].isWhole && items[$0].isReadable && $0 != 0 }, sums = Sums(count: items.count)
            let list = items
            await withTaskGroup(of: Void.self) { group in
                var queue = heavy.makeIterator()
                func add() { if let i = queue.next() { group.addTask { let kind: Project.Kind? = if case .project(let k) = list[i].kind { k } else { nil }; sums.set(i, Weight.of(list[i].url, kind: kind)) } } }
                for _ in 0..<max(2, ProcessInfo.processInfo.activeProcessorCount) { add() }
                for await _ in group { add() }
            }
            try Task.checkCancellation()
            for i in heavy { items[i].weight = sums.get(i) }
            for i in items.indices.reversed() where i != 0 {
                if !items[i].weight.libraries.isEmpty, items[i].isFolder { items[i].stays = items[i].stays ?? "It holds a library that its app looks for right here." }
                guard let up = items[i].parent else { continue }
                items[up].weight.add(items[i].weight)
                if items[i].isFolder { items[up].weight.folders += 1 }
            }
            // A library lying loose in a folder isn't in the map, but it still pins the folder.
            for i in items.indices.reversed() where i != 0 && items[i].isFolder {
                if items[i].fixed.contains(where: { Weight.libraryEndings.contains(($0 as NSString).pathExtension.lowercased()) }) || items[i].children.contains(where: { items[$0].isFolder && items[$0].stays?.hasPrefix("It holds a library") == true }) { items[i].stays = items[i].stays ?? "It holds a library that its app looks for right here." }
            }
            // A folder can only be emptied if everything in it may go.
            for i in items.indices where items[i].children.contains(where: { items[$0].stays != nil }) { items[i].holdsFixed = true }
            return FolderMap(root: root, items: items, isHome: isHome, limits: limits)
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private static func isCloud(_ url: URL) -> Bool { FileManager.default.isUbiquitousItem(at: url) }
    static func mark(_ info: stat) -> UInt64 { UInt64(bitPattern: Int64(info.st_size)) &* 31 &+ UInt64(bitPattern: Int64(info.st_mtimespec.tv_sec)) &* 1_000_003 &+ UInt64(bitPattern: Int64(info.st_mtimespec.tv_nsec)) &+ info.st_ino &* 7 }

    /// Whether it's still exactly what was read, down to every file in it.
    func isUnchanged(_ id: Int, at url: URL) -> Bool {
        let item = items[id]; var info = stat()
        guard lstat(url.path, &info) == 0, info.st_ino == item.inode, info.st_dev == item.device else { return false }
        if item.kind == .file { return Self.mark(info) == item.weight.mark }
        if item.isWhole { let kind: Project.Kind? = if case .project(let k) = item.kind { k } else { nil }; return Weight.of(url, kind: kind).mark == item.weight.mark }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return false }
        guard Set(names).subtracting([".DS_Store", ".localized"]) == Set(item.fixed + item.children.map { items[$0].name }) else { return false }
        return item.children.allSatisfy { isUnchanged($0, at: url.appendingPathComponent(items[$0].name)) }
    }
}

/// Filled in from several threads at once.
private final class Sums: @unchecked Sendable {
    private var all: [Weight]; private let lock = NSLock()
    init(count: Int) { all = Array(repeating: Weight(), count: count) }
    func set(_ i: Int, _ w: Weight) { lock.withLock { all[i] = w } }
    func get(_ i: Int) -> Weight { lock.withLock { all[i] } }
}
enum LocalNotes { static func isVault(_ url: URL) -> Bool { [".obsidian", ".logseq", "logseq"].contains { MoveLog.exists(url.appendingPathComponent($0)) } } }

extension Weight {
    mutating func add(_ more: Weight) {
        disk += more.disk; madeAgain += more.madeAgain; files += more.files; folders += more.folders; worked = max(worked, more.worked)
        endings.merge(more.endings, uniquingKeysWith: +); links.merge(more.links) { $1 }; libraries += more.libraries; isPartial = isPartial || more.isPartial
    }
    /// "12 jpg, 3 pdf", most first.
    func kinds(_ most: Int = 4) -> String { endings.filter { !$0.key.isEmpty }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(most).map { "\($0.value) \($0.key)" }.joined(separator: ", ") }
}
