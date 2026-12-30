import CoreServices
import Foundation
import Registry

/// What to look for on this Mac. The AI may fill this in, but the looking happens here.
public struct FileQuery: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case image, video, audio, pdf, document, installer, archive, screenshot }
    public enum Place: String, Codable, CaseIterable, Sendable { case anywhere, downloads, desktop, documents, pictures, movies, music }
    public enum Order: String, Codable, CaseIterable, Sendable { case newest, oldest, biggest }

    public var words: [String] = []
    public var kinds: [Kind] = []
    public var place = Place.anywhere
    public var addedWithinDays: Int?, olderThanDays: Int?, unopenedDays: Int?
    public var minMegabytes: Double?
    public var order = Order.newest

    public init(words: [String] = [], kinds: [Kind] = [], place: Place = .anywhere, addedWithinDays: Int? = nil, olderThanDays: Int? = nil, unopenedDays: Int? = nil, minMegabytes: Double? = nil, order: Order = .newest) {
        self.words = words; self.kinds = kinds; self.place = place; self.addedWithinDays = addedWithinDays
        self.olderThanDays = olderThanDays; self.unopenedDays = unopenedDays; self.minMegabytes = minMegabytes; self.order = order
    }

    public var folder: URL {
        switch place {
        case .anywhere: .homeDirectory
        case .downloads: .downloadsDirectory
        case .desktop: .desktopDirectory
        case .documents: .documentsDirectory
        case .pictures: .picturesDirectory
        case .movies: .moviesDirectory
        case .music: .musicDirectory
        }
    }

    public static func kinds(of path: String, isScreenshot: Bool = false) -> Set<Kind> {
        let ext = (path as NSString).pathExtension.lowercased()
        var result = Set<Kind>()
        switch FileKind(fileExtension: ext) {
        case .image: result.insert(.image)
        case .video: result.insert(.video)
        case .audio: result.insert(.audio)
        case .pdf: result.insert(.pdf)
        case .document: result.insert(.document)
        case .office, .archive, .subtitle, .folder, .other: break
        }
        if ["pages", "numbers", "key", "xlsx", "xls", "pptx", "ppt", "csv"].contains(ext) { result.insert(.document) }
        if ["dmg", "pkg", "mpkg", "iso", "xip"].contains(ext) { result.insert(.installer) }
        if ["zip", "tar", "gz", "tgz", "7z", "rar", "bz2", "xz"].contains(ext) { result.insert(.archive) }
        if isScreenshot || Self.looksLikeScreenshot(path) { result.insert(.screenshot) }
        return result
    }

    static func looksLikeScreenshot(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        guard FileKind(fileExtension: (name as NSString).pathExtension) == .image else { return false }
        return name.range(of: #"^(Screenshot|Screen Shot|CleanShot|SCR-)[ \-_\d]"#, options: .regularExpression) != nil
    }

    public func matches(_ file: IndexedFile, now: Date = .now) -> Bool {
        func days(_ date: Date) -> Double { now.timeIntervalSince(date) / 86_400 }
        if !kinds.isEmpty, FileQuery.kinds(of: file.path, isScreenshot: file.isScreenshot).isDisjoint(with: kinds) { return false }
        if let limit = addedWithinDays, days(file.added) > Double(limit) { return false }
        if let limit = olderThanDays, days(max(file.added, file.modified)) < Double(limit) { return false }
        if let limit = unopenedDays, days(file.lastUsed) < Double(limit) { return false }
        if let least = minMegabytes, Double(file.size) < least * 1_000_000 { return false }
        return true
    }

    /// "lease" is a word in "Lease_2025.pdf" but only part of one in "Release notes.txt".
    static func hasWord(_ word: String, in name: String) -> Bool {
        name.range(of: "(?<![\\p{L}])" + NSRegularExpression.escapedPattern(for: word) + "(?![\\p{L}])", options: [.regularExpression, .caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// How many of the words are in the name or, for less, in the folder names.
    func score(_ file: IndexedFile) -> Double {
        let fold: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let name = (file.path as NSString).lastPathComponent
        return words.reduce(0) { sum, word in
            sum + (Self.hasWord(word, in: name) ? 1 : name.range(of: word, options: fold) != nil ? 0.6 : file.path.range(of: word, options: fold) != nil ? 0.4 : file.textMatches ? 0.3 : 0)
        }
    }

    /// The matching files, best first.
    public func pick(from files: [IndexedFile], limit: Int = 60, now: Date = .now) -> [IndexedFile] {
        files.filter { matches($0, now: now) }
            .map { (file: $0, score: score($0)) }
            .filter { words.isEmpty || $0.score > 0 }
            .sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                switch order {
                case .newest: return a.file.added > b.file.added
                case .oldest: return a.file.added < b.file.added
                case .biggest: return a.file.size > b.file.size
                }
            }
            .prefix(limit).map(\.file)
    }
}

public struct IndexedFile: Equatable, Hashable, Sendable, Identifiable {
    public let path: String, size: Int64
    public let added: Date, modified: Date, lastUsed: Date
    public var isScreenshot = false
    /// Spotlight found the words inside the file, not in its name.
    public var textMatches = false
    public var id: String { path }
    public var url: URL { URL(fileURLWithPath: path) }

    public init(path: String, size: Int64, added: Date, modified: Date, lastUsed: Date, isScreenshot: Bool = false, textMatches: Bool = false) {
        self.path = path; self.size = size; self.added = added; self.modified = modified; self.lastUsed = lastUsed
        self.isScreenshot = isScreenshot; self.textMatches = textMatches
    }

    /// Read again right before review, so what's confirmed is what's there. Nil when it can't be offered.
    public func fresh(_ limits: Limits = .standard) -> FoundFile? {
        var info = stat()
        guard limits.refusal(path) == nil, lstat(path, &info) == 0, info.st_flags & 0x4000_0000 == 0 else { return nil }
        return FoundFile(path: path, size: info.st_size, disk: Int64(info.st_blocks) * 512, modified: Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)),
                         opened: lastUsed, hardLinks: Int(info.st_nlink), inCloud: false, frees: Disk.storage(path)?.frees)
    }
}

public protocol FileFinder: Sendable {
    func files(for query: FileQuery) async throws -> [IndexedFile]
}

/// Asks macOS's own index, which stays on this Mac.
public struct SpotlightFinder: FileFinder {
    public init() {}
    public func files(for query: FileQuery) async throws -> [IndexedFile] {
        try await Task.detached { try Self.search(query) }.value
    }

    /// In Spotlight's own query language. Anything typed is quoted, so it can only ever be text to look for.
    static func text(_ query: FileQuery) -> String {
        func quoted(_ word: String) -> String { word.replacingOccurrences(of: #"([\\"'*?])"#, with: #"\\$1"#, options: .regularExpression) }
        var parts = ["kMDItemFSSize >= \(max(1, Int64((query.minMegabytes ?? 0) * 1_000_000)))"]
        let words = query.words.prefix(6).map(quoted)
        if !words.isEmpty {
            // Any word in the name, or every word inside the file.
            let names = words.map { "kMDItemFSName == \"*\($0)*\"cd" }, contents = words.map { "kMDItemTextContent == \"\($0)*\"cdw" }
            parts.append("(" + names.joined(separator: " || ") + " || (" + contents.joined(separator: " && ") + "))")
        }
        if query.kinds == [.screenshot] {
            parts.append("(kMDItemIsScreenCapture == 1 || " + ["Screenshot", "Screen Shot", "CleanShot", "SCR-"].map { "kMDItemFSName == \"\($0)*\"" }.joined(separator: " || ") + ")")
        }
        return parts.joined(separator: " && ")
    }

    private static let wanted = [kMDItemFSSize, kMDItemFSContentChangeDate, kMDItemDateAdded, kMDItemLastUsedDate, "kMDItemIsScreenCapture" as CFString] as [CFString?]

    private static func search(_ query: FileQuery) throws -> [IndexedFile] {
        // Fetching the attributes with the query, not one by one afterwards, is what makes this quick.
        guard let search = MDQueryCreate(nil, text(query) as CFString, wanted.compactMap { $0 } as CFArray, nil) else { throw Problem("That search couldn’t be understood.") }
        MDQuerySetSearchScope(search, [query.folder.path] as CFArray, 0)
        MDQuerySetMaxCount(search, 50_000)
        guard MDQueryExecute(search, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { throw Problem("Spotlight isn’t available, so files can’t be searched.") }
        func value<T>(_ name: CFString, _ i: CFIndex, _: T.Type) -> T? {
            MDQueryGetAttributeValueOfResultAtIndex(search, name, i).map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() } as? T
        }
        let limits = Limits.standard
        return (0..<MDQueryGetResultCount(search)).compactMap { i in
            // The path is the one thing Spotlight won't hand over in bulk.
            guard let raw = MDQueryGetResultAtIndex(search, i), let path = MDItemCopyAttribute(Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue(), kMDItemPath) as? String, limits.refusal(path) == nil, let size = value(kMDItemFSSize, i, NSNumber.self)?.int64Value else { return nil }
            let modified = value(kMDItemFSContentChangeDate, i, Date.self) ?? .distantPast
            let added = value(kMDItemDateAdded, i, Date.self) ?? modified
            let name = (path as NSString).lastPathComponent
            return IndexedFile(path: path, size: size, added: added, modified: modified, lastUsed: value(kMDItemLastUsedDate, i, Date.self) ?? max(added, modified),
                               isScreenshot: value("kMDItemIsScreenCapture" as CFString, i, NSNumber.self)?.boolValue ?? false,
                               textMatches: !query.words.isEmpty && !query.words.contains { name.localizedCaseInsensitiveContains($0) })
        }
    }
}

/// Walks one folder instead. Used when Spotlight is off, and in development to stay inside a folder of made-up files.
public struct FolderFinder: FileFinder {
    let root: URL?
    let limits: Limits
    public init(_ root: URL? = nil, limits: Limits = .standard) { self.root = root; self.limits = limits }

    public func files(for query: FileQuery) async throws -> [IndexedFile] {
        let folder = root ?? query.folder, limits = limits
        return try await Task.detached {
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .addedToDirectoryDateKey, .creationDateKey, .contentAccessDateKey]
            guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { throw Problem("That folder can’t be read.") }
            var found: [IndexedFile] = []
            while let url = walk.nextObject() as? URL {
                guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true, let size = values.fileSize, size > 0, limits.refusal(url.path) == nil else { continue }
                if let least = query.minMegabytes, Double(size) < least * 1_000_000 { continue }
                let modified = values.contentModificationDate ?? .distantPast
                let added = root == nil ? values.addedToDirectoryDate ?? modified : modified
                found.append(IndexedFile(path: url.path, size: Int64(size), added: added, modified: modified, lastUsed: root == nil ? values.contentAccessDate ?? modified : modified))
            }
            return found
        }.value
    }
}

public enum Finders {
    /// Spotlight, unless PK_FIXTURE names a folder to pretend is the whole Mac. That only works in debug builds.
    public static let standard: FileFinder = fixture.map { FolderFinder($0) } ?? SpotlightFinder()
    public static let fixture: URL? = {
        #if DEBUG
        ProcessInfo.processInfo.environment["PK_FIXTURE"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        #else
        nil
        #endif
    }()
}

/// Where the app remembers things. A check run gets a place of its own that goes when it ends, so it never touches the person's settings.
public enum Kept {
    nonisolated(unsafe) public static let store: UserDefaults = {
        guard Finders.fixture != nil else { return .standard }
        let name = "pk-checks-\(ProcessInfo.processInfo.processIdentifier)"
        atexit { let name = "pk-checks-\(ProcessInfo.processInfo.processIdentifier)"; Kept.store.removePersistentDomain(forName: name); Kept.store.synchronize(); unlink(NSHomeDirectory() + "/Library/Preferences/\(name).plist") }
        return UserDefaults(suiteName: name) ?? .standard
    }()
}
