import Foundation

/// Something that turned up in a watched folder, looked at from the outside only.
public struct Arrival: Equatable, Sendable {
    public let url: URL
    public let isFolder: Bool
    /// The file itself, whatever it's called and wherever it goes. It changes when something else takes the name.
    let mark: String
    let size: Int64, changed: Date, isInCloud: Bool, isBusy: Bool
    public var project: Project?
    public var name: String { url.lastPathComponent }

    /// Nil for what rules never act on: hidden files, links, apps and other packages, and anything a program is still writing under a temporary name.
    init?(_ url: URL, recognizing: Bool = true) {
        var info = stat()
        guard !Self.isLeftOut(url.lastPathComponent), lstat(url.path, &info) == 0 else { return nil }
        let kind = info.st_mode & S_IFMT
        guard kind == S_IFREG || kind == S_IFDIR else { return nil }
        isFolder = kind == S_IFDIR
        if isFolder, Disk.isPackage(url.lastPathComponent) { return nil }
        self.url = URL(fileURLWithPath: url.path, isDirectory: isFolder)
        mark = Self.mark(info); size = Int64(info.st_size); changed = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
        isInCloud = info.st_flags & UInt32(SF_DATALESS) != 0
        // Finder gives a copy one of these dates until the last byte is there.
        isBusy = info.st_birthtimespec.tv_sec < 0 || info.st_birthtimespec.tv_sec / 86_400 == 5_136
        project = isFolder && recognizing ? Projects.recognize(self.url) : nil
    }

    static func mark(_ info: stat) -> String { "\(info.st_dev).\(info.st_ino).\(info.st_birthtimespec.tv_sec).\(info.st_birthtimespec.tv_nsec)" }
    static func mark(of url: URL) -> String? { var info = stat(); return lstat(url.path, &info) == 0 ? mark(info) : nil }

    /// Endings browsers and other programs use until a download is whole.
    static let unfinished: Set<String> = ["crdownload", "download", "part", "partial", "opdownload", "tmp", "temp", "aria2", "filepart", "!ut", "icloud"]
    static func isUnfinished(_ name: String) -> Bool { unfinished.contains((name as NSString).pathExtension.lowercased()) || name.hasPrefix("~$") || name.hasPrefix(".~") }
    static func isLeftOut(_ name: String) -> Bool { name.hasPrefix(".") || name == "Icon\r" || isUnfinished(name) }

    /// What would change if anything were still being written to it.
    func fingerprint() -> UInt64 {
        guard isFolder else { return UInt64(bitPattern: size) &* 1_000_003 &+ changed.timeIntervalSince1970.bitPattern }
        return Weight.of(url, kind: project?.kind).mark
    }

    /// Why it can't be touched yet, judged by what's beside it and in it. Nil when nothing says it's unfinished.
    func unfinishedWork(beside names: Set<String>, inUse: OpenFiles) -> String? {
        if isBusy { return "Still copying" }
        if !isFolder {
            // Firefox keeps an empty file under the real name, and the download beside it. One left over from long ago says nothing about a file that's there.
            let beside = Self.unfinished.lazy.map { "\(name).\($0)" }.first { names.contains($0) }.map { url.deletingLastPathComponent().appendingPathComponent($0) }
            if let beside { var info = stat(); if size == 0 || lstat(beside.path, &info) == 0 && Date.now.timeIntervalSince1970 - Double(info.st_mtimespec.tv_sec) < 600 { return "Still downloading" } }
            if size == 0 { return "Still empty" }
        } else {
            let git = url.appendingPathComponent(".git")
            // Git keeps these while it works, and takes them away when it's done.
            if ["index.lock", "HEAD.lock", "config.lock", "shallow.lock", "packed-refs.lock"].contains(where: { MoveLog.exists(git.appendingPathComponent($0)) }) { return "Git is still working on it" }
            if ((try? FileManager.default.contentsOfDirectory(atPath: git.appendingPathComponent("objects/pack").path)) ?? []).contains(where: { $0.hasPrefix("tmp_") }) { return "Still cloning" }
            if project?.isRepository == true, inUse.isRunning("git", in: url.deletingLastPathComponent()) { return "Still cloning" }
            if ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).contains(where: Self.isUnfinished) { return "Something in it is still downloading" }
        }
        return inUse.user(of: url).map { "\($0) is using it" }
    }
}

extension OpenFiles {
    /// Whether a program with this name is working in exactly this folder, as Git does while it clones into it.
    func isRunning(_ program: String, in folder: URL) -> Bool {
        let path = folder.resolvingSymlinksInPath().path, real = path.hasPrefix("/private") ? path : "/private" + path
        return paths.contains { ($0.program == program || $0.program.hasPrefix(program + "-")) && ($0.path == path || $0.path == real) }
    }
}
