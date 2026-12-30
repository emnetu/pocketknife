import Foundation

/// What may be offered for removal at all. Everything that proposes files asks here, and so does the move itself.
public struct Limits: Sendable {
    /// Folders people keep their own files in. Tests point this at a fixture.
    let allowed: [String]
    public init(allowed: [URL]) { self.allowed = allowed.compactMap { Self.real($0.path) } }

    public static let standard = Limits(allowed: [URL.homeDirectory, URL(fileURLWithPath: "/Volumes"), URL(fileURLWithPath: "/Users/Shared")])

    private static func real(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Why this can't be removed, or nil if it can.
    /// Renaming takes whole folders too, except the ones macOS keeps in place.
    public func refusal(_ path: String, folders: Bool = false) -> String? {
        let url = URL(fileURLWithPath: path)
        // The folder is resolved so a link can't lead out of bounds. The last part isn't, so a link is judged as a link.
        guard let parent = Self.real(url.deletingLastPathComponent().path) else { return "It can’t be found." }
        let full = parent + "/" + url.lastPathComponent
        var info = stat()
        guard lstat(full, &info) == 0 else { return "It can’t be found." }
        let isFolder = folders && info.st_mode & S_IFMT == S_IFDIR
        guard isFolder || info.st_mode & S_IFMT == S_IFREG else { return folders ? "It’s a link or something else that isn’t a file." : "Only single files can be removed here." }
        guard let root = allowed.filter({ full.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) else { return "It’s outside your own folders." }
        let parts = full.dropFirst(root.count + 1).split(separator: "/").map(String.init)
        if parts.dropLast().contains(where: Disk.isPackage) { return "It’s part of an app or library." }
        if isFolder, Disk.isPackage(url.lastPathComponent) { return "It’s an app or library." }
        if isFolder, parts.count == 1, root == "/Volumes" || ["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public", "Sites"].contains(parts[0]) { return "macOS needs it to stay as it is." }
        if parts.contains(where: { $0.hasPrefix(".") }) { return "It’s hidden, so something else probably needs it." }
        // Once the original has gone, these are all that's left of a project.
        if !isFolder, url.pathExtension.lowercased() == Archives.stubEnding || parts.dropLast().last == Archives.folderName && url.pathExtension.lowercased() == Packer.ending { return "It’s a project you archived." }
        if isFolder, parts.last == Archives.folderName { return "Your archived projects are kept there." }
        if parts.first == "Library", !(parts.count > 3 && parts[1] == "Mobile Documents" && parts[2] == "com~apple~CloudDocs") { return "Apps keep their own data there." }
        if parts.first == "Applications" { return "It belongs to an app." }
        if info.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE | 0x80000) != 0 { return "It’s locked." } // 0x80000 is SF_RESTRICTED
        return nil
    }

    /// Why nothing may be put in this folder, or nil if it can. It has to exist.
    public func refusal(into folder: URL) -> String? {
        var info = stat()
        guard let full = Self.real(folder.path), stat(full, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return "The folder it would go to can’t be found." }
        guard let root = allowed.filter({ full == $0 || full.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }), !(full == root && root == "/Volumes") else { return "It would end up outside your own folders." }
        let parts = full.dropFirst(root.count).split(separator: "/").map(String.init)
        if parts.contains(where: Disk.isPackage) { return "It would end up inside an app or library." }
        if parts.contains(where: { $0.hasPrefix(".") }) { return "It would end up in a hidden folder." }
        if ["Library", "Applications"].contains(parts.first), !(parts.count > 2 && parts[1] == "Mobile Documents" && parts[2] == "com~apple~CloudDocs") { return "Apps keep their own files there." }
        return nil
    }
}

/// One file that went to the Trash, and how to bring it back.
public struct TrashedFile: Equatable, Sendable {
    public let original: URL, inTrash: URL
    public let size: Int64
    /// What macOS said this would give back, counted before the move.
    public let frees: Int64
    let inode: UInt64, device: Int32
}

public struct Removal: Equatable, Sendable {
    public internal(set) var moved: [TrashedFile] = []
    public internal(set) var refused: [(path: String, why: String)] = []
    public var inTrash: Int64 { moved.reduce(0) { $0 + $1.size } }
    public static func == (a: Removal, b: Removal) -> Bool { a.moved == b.moved && a.refused.map(\.path) == b.refused.map(\.path) }
}

public struct Remover: Sendable {
    let limits: Limits
    public init(limits: Limits = .standard) { self.limits = limits }

    /// Moves reviewed files to the Trash. A file that isn't the one the person saw stays where it is.
    /// `keeping` gives the copy that has to still exist, byte for byte, before its duplicate goes.
    public func trash(_ files: [FoundFile], keeping: [String: String] = [:]) async -> Removal {
        await Task.detached(priority: .userInitiated) {
            var result = Removal()
            for file in files {
                if let why = limits.refusal(file.path) { result.refused.append((file.path, why)); continue }
                var before = stat()
                guard lstat(file.path, &before) == 0, before.st_size == file.size, before.st_mtimespec.tv_sec == Int(file.modified.timeIntervalSince1970) else {
                    result.refused.append((file.path, "It changed after you reviewed it.")); continue
                }
                if let kept = keeping[file.path] {
                    var other = stat()
                    guard kept != file.path, lstat(kept, &other) == 0, !(other.st_ino == before.st_ino && other.st_dev == before.st_dev), Bytes.same(file.path, kept) else {
                        result.refused.append((file.path, "The copy being kept no longer matches it.")); continue
                    }
                }
                let frees = before.st_nlink > 1 ? 0 : Disk.storage(file.path)?.frees ?? file.disk
                do {
                    var place: NSURL?
                    try FileManager.default.trashItem(at: file.url, resultingItemURL: &place)
                    guard let place = place as URL? else { continue }
                    result.moved.append(.init(original: file.url, inTrash: place, size: file.size, frees: frees, inode: before.st_ino, device: before.st_dev))
                } catch { result.refused.append((file.path, "macOS wouldn’t move it.")) }
            }
            return result
        }.value
    }

    /// Puts files back where they were. Never replaces something that has since taken the name.
    public func restore(_ removal: Removal) -> (restored: [URL], failed: [URL]) {
        var restored: [URL] = [], failed: [URL] = []
        for file in removal.moved {
            var info = stat()
            guard lstat(file.inTrash.path, &info) == 0, info.st_ino == file.inode,
                  let place = try? Placer.place(file.inTrash, in: file.original.deletingLastPathComponent(), name: file.original.stem, extension: file.original.pathExtension)
            else { failed.append(file.original); continue }
            restored.append(place)
        }
        return (restored, failed)
    }

    /// Deletes for good, and only what this removal put in the Trash. The app asks separately before calling it.
    public func emptyFromTrash(_ removal: Removal) -> (freed: Int64, left: Int) {
        var freed: Int64 = 0, left = 0
        for file in removal.moved {
            var info = stat()
            guard lstat(file.inTrash.path, &info) == 0, info.st_ino == file.inode, info.st_dev == file.device else { left += 1; continue }
            let frees = info.st_nlink > 1 ? 0 : Disk.storage(file.inTrash.path)?.frees ?? file.frees
            let isFolder = info.st_mode & S_IFMT == S_IFDIR
            if isFolder ? (try? FileManager.default.removeItem(at: file.inTrash)) != nil : unlink(file.inTrash.path) == 0 { freed += frees } else { left += 1 }
        }
        return (freed, left)
    }
}
