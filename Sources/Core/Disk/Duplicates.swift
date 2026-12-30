import Foundation

/// Identical files, with one chosen to stay.
public struct DuplicateGroup: Identifiable, Equatable, Sendable {
    public let files: [FoundFile]
    public var keep: String
    /// Why that one, in words people can check.
    public let reason: String
    public var id: String { files[0].path }
    public var extras: [FoundFile] { files.filter { $0.path != keep } }

    public init(_ files: [FoundFile], home: String = URL.homeDirectory.path) {
        let ranked = files.sorted { a, b in
            let (x, y) = (Self.placeRank(a.path, home), Self.placeRank(b.path, home))
            if x != y { return x < y }
            let (m, n) = (Self.looksLikeCopy(a.path), Self.looksLikeCopy(b.path))
            if m != n { return !m }
            if a.modified != b.modified { return a.modified < b.modified }
            return (a.path.count, a.path) < (b.path.count, b.path)
        }
        let best = ranked[0], next = ranked[1]
        self.files = ranked
        keep = best.path
        reason = if Self.placeRank(best.path, home) != Self.placeRank(next.path, home) { "It’s filed away, not in Downloads or on the Desktop." }
            else if Self.looksLikeCopy(best.path) != Self.looksLikeCopy(next.path) { "Its name doesn’t look like a copy." }
            else if best.modified != next.modified { "It’s the oldest." }
            else { "It has the shortest location." }
    }

    /// The least that comes back, going by what macOS says each file has to itself.
    public var frees: Int64 { extras.reduce(0) { $0 + ($1.hardLinks > 1 ? 0 : $1.frees ?? 0) } }
    public var sharesStorage: Bool { extras.contains { $0.hardLinks > 1 || ($0.frees ?? $0.disk) < $0.disk } }

    private static func placeRank(_ path: String, _ home: String) -> Int {
        path.hasPrefix(home + "/Downloads/") ? 2 : path.hasPrefix(home + "/Desktop/") ? 1 : 0
    }
    static func looksLikeCopy(_ path: String) -> Bool {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension.range(of: #"( copy( \d+)?| \(\d+\)| \d)$"#, options: .regularExpression) != nil
    }
}
