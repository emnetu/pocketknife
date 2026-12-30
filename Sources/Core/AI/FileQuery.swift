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
        case .folder, .other: break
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

    /// How many of the words are in the name or, for less, in the folder names.
    func score(_ file: IndexedFile) -> Double {
        let fold: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let name = (file.path as NSString).lastPathComponent
        return words.reduce(0) { sum, word in
            sum + (name.range(of: word, options: fold) != nil ? 1 : file.path.range(of: word, options: fold) != nil ? 0.4 : file.textMatches ? 0.3 : 0)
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
    public func files(for query: FileQuery) async throws -> [IndexedFile] { try await Search(query).run() }

    @MainActor private final class Search {
        private let search = NSMetadataQuery()
        private let query: FileQuery
        private var watcher: NSObjectProtocol?
        private var done: CheckedContinuation<[IndexedFile], Error>?

        init(_ query: FileQuery) { self.query = query }

        func run() async throws -> [IndexedFile] {
            var parts = [NSPredicate(format: "kMDItemFSSize > 0")]
            if !query.words.isEmpty {
                parts.append(NSCompoundPredicate(orPredicateWithSubpredicates: query.words.prefix(6).flatMap {
                    [NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", $0), NSPredicate(format: "kMDItemTextContent CONTAINS[cd] %@", $0)]
                }))
            }
            if let least = query.minMegabytes { parts.append(NSPredicate(format: "kMDItemFSSize >= %f", least * 1_000_000)) }
            if query.kinds == [.screenshot] { parts.append(NSPredicate(format: "kMDItemIsScreenCapture == 1 OR kMDItemFSName BEGINSWITH 'Screenshot' OR kMDItemFSName BEGINSWITH 'Screen Shot' OR kMDItemFSName BEGINSWITH 'CleanShot'")) }
            search.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: parts)
            search.searchScopes = [query.folder]
            return try await withCheckedThrowingContinuation { next in
                done = next
                watcher = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: search, queue: .main) { [self] _ in MainActor.assumeIsolated { self.finish() } }
                if !search.start() { end(.failure(Problem("Spotlight isn’t available, so files can’t be searched."))) }
                Task { try? await Task.sleep(for: .seconds(20)); self.finish() }
            }
        }

        private func end(_ result: Result<[IndexedFile], Error>) {
            if let watcher { NotificationCenter.default.removeObserver(watcher) }
            watcher = nil
            done?.resume(with: result); done = nil
        }

        private func finish() {
            guard done != nil else { return }
            search.stop()
            let limits = Limits.standard
            var found: [IndexedFile] = []
            for case let item as NSMetadataItem in search.results.prefix(20_000) {
                guard let path = item.value(forAttribute: NSMetadataItemPathKey) as? String, limits.refusal(path) == nil, let size = item.value(forAttribute: NSMetadataItemFSSizeKey) as? Int64 else { continue }
                let modified = item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date ?? .distantPast
                let added = item.value(forAttribute: "kMDItemDateAdded") as? Date ?? item.value(forAttribute: NSMetadataItemFSCreationDateKey) as? Date ?? modified
                let used = item.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date ?? max(added, modified)
                let name = (path as NSString).lastPathComponent
                found.append(IndexedFile(path: path, size: size, added: added, modified: modified, lastUsed: used, isScreenshot: item.value(forAttribute: "kMDItemIsScreenCapture") as? Bool ?? false,
                                         textMatches: !query.words.isEmpty && !query.words.contains { name.localizedCaseInsensitiveContains($0) }))
            }
            end(.success(found))
        }
    }
}
