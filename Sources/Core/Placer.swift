import Foundation

public struct Problem: LocalizedError, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum Destination: Equatable, Sendable {
    /// Next to each original, which is what Finder does.
    case besideOriginal
    case folder(URL)
}

/// Puts finished files in place. It never replaces anything: a taken name gets a number.
public enum Placer {
    /// A private folder on the same volume as `folder`, so the final move is a rename.
    public static func workspace(near folder: URL) throws -> URL {
        try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
    }

    /// Saves words as a new text file.
    public static func write(_ text: String, in folder: URL, name: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let space = try workspace(near: folder)
        defer { try? FileManager.default.removeItem(at: space) }
        let file = space.appendingPathComponent("words.txt")
        try Data(text.utf8).write(to: file)
        return try place(file, in: folder, name: name, extension: "txt")
    }

    public static func place(_ file: URL, in folder: URL, name: String, extension ext: String) throws -> URL {
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder)
        for n in 1...9_999 {
            // Built in one go: adding the extension afterwards turns "Trip" into a folder address if a folder "Trip" exists.
            let target = folder.appendingPathComponent((n == 1 ? name : "\(name) \(n)") + (ext.isEmpty ? "" : ".\(ext)"), isDirectory: isFolder.boolValue)
            // RENAME_EXCL refuses an existing name in one step, so nothing can slip in between a check and the move.
            if renamex_np(file.path, target.path, UInt32(RENAME_EXCL)) == 0 { return target }
            switch errno {
            case EEXIST: continue
            case ENOTSUP, EXDEV, EINVAL:
                // Some drives can't do that. moveItem still refuses a name that's taken.
                if FileManager.default.fileExists(atPath: target.path) { continue }
                do { try FileManager.default.moveItem(at: file, to: target); return target }
                catch CocoaError.fileWriteFileExists { continue }
            case EACCES, EPERM, EROFS: throw Problem("“\(folder.lastPathComponent)” can't be written to. Choose another folder in Settings.")
            case ENOSPC: throw Problem("There isn't enough space on the disk.")
            default: throw Problem("The new file couldn't be saved: \(String(cString: strerror(errno))).")
            }
        }
        throw Problem("Too many files are already called “\(name)”.")
    }
}

/// A file this app made, remembered well enough to be sure Undo takes back that file and no other.
public struct Output: Equatable, Sendable, Codable {
    public let url: URL
    let inode: UInt64, device: Int32
    /// For a folder of results: what was in it when it was made.
    private let contents: [String]?

    public init(_ url: URL) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw Problem("“\(url.lastPathComponent)” couldn't be found after it was saved.") }
        self.url = url; inode = info.st_ino; device = info.st_dev
        contents = try? FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }

    public var isStillThere: Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_ino == inode && info.st_dev == device
    }

    /// Moves the file to the Trash. Leaves whatever is at that path alone if it's no longer ours.
    @discardableResult public func trash() throws -> URL? {
        guard isStillThere else { return nil }
        // Someone may have put their own files in our folder since.
        if let contents, let now = try? FileManager.default.contentsOfDirectory(atPath: url.path), !Set(now).subtracting(contents).subtracting([".DS_Store"]).isEmpty {
            throw Problem("“\(url.lastPathComponent)” has other files in it now, so it was left alone.")
        }
        var place: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &place)
        return place as URL?
    }
}
