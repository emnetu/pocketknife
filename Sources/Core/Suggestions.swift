import Foundation
import Registry

/// Something worth tidying, found on this Mac without any AI. It only points at a tool: nothing is ever moved from here.
public struct Suggestion: Identifiable, Equatable, Codable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case duplicates, installers, screenshots, loose }
    public let kind: Kind, text: String, bytes: Int64, tool: String
    /// What the tool should open with.
    public let folder: URL?
    public var id: String { kind.rawValue }
}

public enum Suggestions {
    /// Small things aren't worth interrupting anyone for.
    static let worthIt: Int64 = 100_000_000, manyScreenshots = 20, manyLoose = 40

    public static func look(downloads: URL, desktop: URL, scanner: DiskScanner = Disk.scanner, limits: Limits = .standard, now: Date = .now) async throws -> [Suggestion] {
        var made: [Suggestion] = []
        // Copies are compared byte for byte, the same way Find Duplicates does it.
        var options = ScanOptions(); options.skipHidden = true
        var extra: Int64 = 0
        for try await event in scanner.copies(in: [downloads], options) {
            try Task.checkCancellation()
            if case .copies(let files) = event {
                let mine = files.filter { limits.refusal($0.path) == nil }
                if mine.count > 1 { extra += DuplicateGroup(mine).frees }
            }
        }
        if extra >= worthIt { made.append(.init(kind: .duplicates, text: "\(size(extra)) of exact duplicates in \(downloads.lastPathComponent)", bytes: extra, tool: "find-duplicates", folder: downloads)) }

        var files: [IndexedFile] = []
        for folder in [downloads, desktop] { files += try await FolderFinder(folder, limits: limits).files(for: FileQuery()) }
        try Task.checkCancellation()
        func old(_ file: IndexedFile, _ days: Double) -> Bool { now.timeIntervalSince(file.modified) > days * 86_400 }
        let installers = files.filter { FileQuery.kinds(of: $0.path).contains(.installer) && old($0, 14) }, weight = installers.reduce(0) { $0 + $1.size }
        if weight >= worthIt { made.append(.init(kind: .installers, text: "\(installers.count) old installer\(installers.count == 1 ? "" : "s"), \(size(weight))", bytes: weight, tool: "free-up-space", folder: nil)) }
        let shots = files.filter { FileQuery.kinds(of: $0.path).contains(.screenshot) && old($0, 30) }
        if shots.count >= manyScreenshots { made.append(.init(kind: .screenshots, text: "\(shots.count) screenshots older than a month", bytes: shots.reduce(0) { $0 + $1.size }, tool: "screenshot-sweep", folder: nil)) }
        let loose = files.filter { $0.url.deletingLastPathComponent().path == downloads.path }.count
        if loose >= manyLoose { made.append(.init(kind: .loose, text: "\(loose) loose files in \(downloads.lastPathComponent)", bytes: 0, tool: "organize-downloads", folder: downloads)) }
        return made.sorted { $0.bytes > $1.bytes }
    }
    private static func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }
}
