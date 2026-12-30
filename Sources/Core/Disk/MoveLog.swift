import Foundation

/// Moves things one at a time and writes each step down before it happens, so everything can be put back exactly,
/// even after a restart or a crash halfway. Nothing is ever copied or deleted, and nothing takes a name that's in use.
///
///     let log = try MoveLog(tool: "organize-mac", title: "Home")
///     try log.make(folder: projects)
///     try log.move(website, to: projects.appending(path: "website"))
///     try log.putAway(empty: oldFolder)
///     let record = log.finish()
///     ...
///     let back = await record.undo()
public final class MoveLog: @unchecked Sendable {
    public struct Refused: LocalizedError, Equatable, Sendable {
        public let why: String
        public init(_ why: String) { self.why = why }
        public var errorDescription: String? { why }
    }

    /// One line of the log. Every field after `kind` is only there when that kind needs it, so new kinds can be added.
    struct Line: Codable, Equatable, Sendable {
        enum Kind: String, Codable { case began, made, moved, emptied, trashed, dated, ended, undone, added, replaced, refused }
        var kind: Kind
        var id: UUID?, tool: String?, title: String?, date: Date?
        /// Where it was, and where it went.
        var from: String?, to: String?
        /// Which file or folder it really is, whatever it's called by then.
        var inode: UInt64?, device: Int32?, mode: UInt16?
        /// When the folder last changed, before this touched it, and after.
        var seconds: Int?, nanoseconds: Int?
        /// For the end of an undo: how many couldn't be put back.
        var left: Int?
        /// The provider that decided this, if one did.
        var by: String?
    }

    public static var place: URL { URL.applicationSupportDirectory.appending(path: "Pocketknife/Moves", directoryHint: .isDirectory) }

    private let limits: Limits, file: URL, handle: FileHandle, trash: (URL) throws -> URL
    private var lines: [Line] = [], dated = Set<String>()

    /// - Parameter folder: where the log itself is kept.
    /// - Parameter trash: only tests change this, so that nothing of theirs ends up in the real Trash.
    public init(tool: String, title: String, by: String? = nil, in folder: URL = MoveLog.place, limits: Limits = .standard, trash: ((URL) throws -> URL)? = nil) throws {
        let id = UUID()
        self.limits = limits; self.trash = trash ?? Self.toTrash
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("\(id.uuidString).jsonl")
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw Refused("The list of moves couldn’t be saved, so nothing was moved.") }
        handle = try FileHandle(forWritingTo: file)
        try write(Line(kind: .began, id: id, tool: tool, title: title, date: .now, by: by))
    }
    static func toTrash(_ url: URL) throws -> URL {
        var place: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &place)
        guard let place = place as URL? else { throw Refused("macOS wouldn’t move it.") }
        return place
    }

    /// If this can't be written, the step it describes doesn't happen.
    private func write(_ line: Line) throws {
        do { try handle.write(contentsOf: JSONEncoder().encode(line) + Data("\n".utf8)); try handle.synchronize() }
        catch { throw Refused("The list of moves couldn’t be saved, so this wasn’t moved.") }
        lines.append(line)
    }
    /// The last move was written down and then didn't happen. Taking it back could undo someone else's, if they moved the same file to the same place.
    private func refused() { try? write(Line(kind: .refused)); lines = MoveRecord.happened(lines) }
    /// Remembers when a folder last changed, before something goes in or out of it.
    private func date(_ folder: URL) throws {
        var info = stat()
        guard dated.insert(folder.path).inserted, lstat(folder.path, &info) == 0 else { return }
        try write(Line(kind: .dated, from: folder.path, inode: info.st_ino, device: info.st_dev, seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec))
    }

    /// Makes one new folder. Its parent has to be there.
    public func make(folder: URL) throws {
        let parent = folder.deletingLastPathComponent()
        if let why = limits.refusal(into: parent) { throw Refused(why) }
        guard !Self.exists(folder) else { throw Refused("That name is taken.") }
        try date(parent)
        try write(Line(kind: .made, to: folder.path))
        guard mkdir(folder.path, 0o755) == 0 else { throw Refused("macOS wouldn’t make the folder “\(folder.lastPathComponent)”.") }
    }

    /// Moves or renames one file or folder, in a single step that can't leave it half moved.
    public func move(_ from: URL, to: URL) throws {
        if let why = limits.refusal(from.path, folders: true) ?? limits.refusal(into: to.deletingLastPathComponent()) { throw Refused(why) }
        var info = stat(), there = stat()
        guard lstat(from.path, &info) == 0 else { throw Refused("It can’t be found.") }
        guard stat(to.deletingLastPathComponent().path, &there) == 0, there.st_dev == info.st_dev else { throw Refused("That folder is on another disk.") }
        guard !to.path.hasPrefix(from.path + "/") else { throw Refused("A folder can’t go inside itself.") }
        try date(from.deletingLastPathComponent()); try date(to.deletingLastPathComponent())
        try write(Line(kind: .moved, from: from.path, to: to.path, inode: info.st_ino, device: info.st_dev))
        let error = Mover.rename(from, to); if error != 0 { refused() }
        switch error {
        case 0: break
        case EEXIST: throw Refused("That name is taken.")
        case EACCES, EPERM: throw Refused("macOS didn’t allow it.")
        default: throw Refused("macOS wouldn’t move it.")
        }
    }

    /// Puts a folder in the Trash once everything in it has moved out. If anything is left in it, it stays.
    public func putAway(empty folder: URL) throws {
        if let why = limits.refusal(folder.path, folders: true) { throw Refused(why) }
        guard Self.isEmpty(folder) else { throw Refused("There’s still something in it, so it was left.") }
        var info = stat()
        guard lstat(folder.path, &info) == 0 else { throw Refused("It can’t be found.") }
        try date(folder); try date(folder.deletingLastPathComponent())
        try write(Line(kind: .emptied, from: folder.path, inode: info.st_ino, device: info.st_dev, mode: info.st_mode & 0o7777))
        let place: URL
        do { place = try trash(folder) } catch { throw Refused("macOS wouldn’t move it.") }
        try write(Line(kind: .trashed, from: folder.path, to: place.path, inode: info.st_ino))
    }

    /// Puts a file the app just made in its place. It has to be on the same disk. Undo sends it to the Trash.
    /// Returns where it went: a name that's taken gets a number.
    @discardableResult public func add(_ file: URL, in folder: URL, name: String, extension ext: String) throws -> URL {
        if let why = limits.refusal(into: folder) { throw Refused(why) }
        var info = stat(), there = stat()
        guard lstat(file.path, &info) == 0, stat(folder.path, &there) == 0 else { throw Refused("The new file can’t be found.") }
        guard info.st_dev == there.st_dev else { throw Refused("That folder is on another disk.") }
        try date(folder)
        for n in 1...9_999 {
            let to = folder.appendingPathComponent((n == 1 ? name : "\(name) \(n)") + (ext.isEmpty ? "" : ".\(ext)"))
            if Self.exists(to) { continue }
            try write(Line(kind: .added, to: to.path, inode: info.st_ino, device: info.st_dev))
            switch Mover.rename(file, to) {
            case 0: return to
            case EEXIST: continue
            case EACCES, EPERM, EROFS: throw Refused("macOS didn’t allow it.")
            default: throw Refused("The new file couldn’t be saved.")
            }
        }
        throw Refused("Too many files are already called “\(name)”.")
    }

    /// Puts a file in the Trash because a new one took its place. Undo brings back that very file.
    public func putAway(replaced original: URL) throws {
        if let why = limits.refusal(original.path) { throw Refused(why) }
        var info = stat()
        guard lstat(original.path, &info) == 0 else { throw Refused("It can’t be found.") }
        try date(original.deletingLastPathComponent())
        try write(Line(kind: .replaced, from: original.path, inode: info.st_ino, device: info.st_dev))
        let place: URL
        do { place = try trash(original) } catch { throw Refused("macOS wouldn’t move the original to the Trash.") }
        try write(Line(kind: .trashed, from: original.path, to: place.path, inode: info.st_ino, device: info.st_dev))
    }

    /// Finder's own notes about how a folder looks don't count as something in it.
    static func isEmpty(_ folder: URL) -> Bool { (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.allSatisfy { [".DS_Store", ".localized"].contains($0) } ?? false }
    static func exists(_ url: URL) -> Bool { var info = stat(); return lstat(url.path, &info) == 0 }
    static func exists(path: String) -> Bool { exists(URL(fileURLWithPath: path)) }
    static func `is`(_ path: String, _ line: Line) -> Bool { var info = stat(); return lstat(path, &info) == 0 && info.st_ino == line.inode && info.st_dev == line.device }

    /// Closes the log. A log that was never closed can still be undone.
    @discardableResult public func finish() -> MoveRecord {
        for line in lines.filter({ $0.kind == .dated }) {
            // The folder may have been moved itself since, so its date is read where it is now.
            let now = MoveRecord.follow(line, in: lines)
            var info = stat()
            if lstat(now, &info) == 0, info.st_ino == line.inode { try? write(Line(kind: .ended, from: line.from, to: now, inode: info.st_ino, seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec)) }
        }
        try? handle.close()
        return MoveRecord(file: file, lines: lines)!
    }
}

/// What one run moved, and how to put it back.
public struct MoveRecord: Identifiable, Sendable {
    public let id: UUID, tool: String, title: String, date: Date
    let file: URL, lines: [MoveLog.Line]

    /// What went where, in the order it happened.
    public var moves: [(from: URL, to: URL)] { lines.compactMap { line in line.kind == .moved ? line.from.flatMap { a in line.to.map { (URL(fileURLWithPath: a), URL(fileURLWithPath: $0)) } } : nil } }
    /// The files it made, where they were put.
    public var added: [URL] { Dictionary(lines.filter { $0.kind == .added }.map { ($0.inode, $0) }, uniquingKeysWith: { $1 }).values.compactMap { $0.to.map { URL(fileURLWithPath: $0) } }.sorted { $0.path < $1.path } }
    /// Whether everything went back.
    public var isUndone: Bool { lines.last { $0.kind == .undone }?.left == 0 }

    init?(file: URL, lines: [MoveLog.Line]) {
        guard let first = lines.first, first.kind == .began, let id = first.id, let tool = first.tool, let title = first.title, let date = first.date else { return nil }
        let lines = Self.happened(lines)
        self.id = id; self.tool = tool; self.title = title; self.date = date; self.file = file; self.lines = lines
    }
    /// Leaves out each move that macOS refused, with the note that says so.
    static func happened(_ lines: [MoveLog.Line]) -> [MoveLog.Line] {
        var kept: [MoveLog.Line] = []
        for line in lines { if line.kind == .refused { if kept.last?.kind == .moved { kept.removeLast() } } else { kept.append(line) } }
        return kept
    }
    init?(file: URL) {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        // A line that was cut off by a crash was never acted on.
        self.init(file: file, lines: text.split(separator: "\n").compactMap { try? JSONDecoder().decode(MoveLog.Line.self, from: Data($0.utf8)) })
    }

    /// Newest first.
    public static func all(tool: String? = nil, in folder: URL = MoveLog.place) -> [MoveRecord] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "jsonl" }
            .compactMap { MoveRecord(file: $0) }.filter { tool == nil || $0.tool == tool }.sorted { $0.date > $1.date }
    }
    /// Forgets the list of moves. The files stay where they are, and can't be put back from here any more.
    public func forget() { try? FileManager.default.removeItem(at: file) }

    /// Where something is now, after every step that came later.
    static func follow(_ line: MoveLog.Line, in lines: [MoveLog.Line]) -> String {
        var path = line.from ?? ""
        for next in lines.drop(while: { $0 != line }).dropFirst() where next.kind == .moved || next.kind == .trashed {
            guard let from = next.from, let to = next.to else { continue }
            if path == from { path = to } else if path.hasPrefix(from + "/") { path = to + path.dropFirst(from.count) }
        }
        return path
    }

    public struct Undone: Equatable, Sendable {
        /// How many moves were reversed.
        public internal(set) var back = 0
        public internal(set) var left: [Left] = []
        /// Folders this made that hold something new, so they stay.
        public internal(set) var kept: [String] = []
        public struct Left: Equatable, Sendable { public let path: String, why: String }
    }

    /// Takes every step back, the last one first. It can be run again if something was in the way.
    /// - Parameter trash: where files the app made go. Only tests change this.
    public func undo(trash: (@Sendable (URL) throws -> URL)? = nil) async -> Undone {
        await Task.detached(priority: .userInitiated) { reverse(trash ?? MoveLog.toTrash) }.value
    }
    /// The same, right away.
    @discardableResult func back(_ trash: (@Sendable (URL) throws -> URL)? = nil) -> Undone { reverse(trash ?? MoveLog.toTrash) }
    private func reverse(_ trash: (URL) throws -> URL) -> Undone {
        var result = Undone(), taken = Set<UInt64>()
        // Someone may have used a folder since. Then its new date is the true one, and it stays.
        let used = Set(lines.compactMap { line -> String? in
            guard line.kind == .ended, let path = line.to, let from = line.from else { return nil }
            var info = stat()
            return lstat(path, &info) == 0 && info.st_ino == line.inode && (info.st_mtimespec.tv_sec != line.seconds || info.st_mtimespec.tv_nsec != line.nanoseconds) ? from : nil
        })
        let inTrash = Dictionary(lines.filter { $0.kind == .trashed }.compactMap { line in line.inode.flatMap { i in line.to.map { (i, $0) } } }, uniquingKeysWith: { $1 })
        for line in lines.reversed() {
            switch line.kind {
            case .moved:
                guard let from = line.from, let to = line.to, !(MoveLog.is(from, line) && !(from != to && MoveLog.is(to, line))) else { continue }
                guard MoveLog.is(to, line) else { result.left.append(.init(path: to, why: "It has been moved or deleted since.")); continue }
                let home = URL(fileURLWithPath: from).deletingLastPathComponent()
                if !MoveLog.exists(home) { try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true) }
                switch Mover.rename(URL(fileURLWithPath: to), URL(fileURLWithPath: from)) {
                case 0: result.back += 1
                case EEXIST: result.left.append(.init(path: to, why: "Something else now has its old name."))
                default: result.left.append(.init(path: to, why: "macOS wouldn’t move it."))
                }
            case .made:
                guard let to = line.to, MoveLog.exists(URL(fileURLWithPath: to)) else { continue }
                if MoveLog.isEmpty(URL(fileURLWithPath: to)) { for name in [".DS_Store", ".localized"] { unlink(to + "/" + name) } }
                if rmdir(to) != 0 { result.kept.append(to) }
            case .emptied:
                guard let from = line.from, !MoveLog.exists(URL(fileURLWithPath: from)) else { continue }
                if let i = line.inode, let place = inTrash[i], MoveLog.is(place, line), Mover.rename(URL(fileURLWithPath: place), URL(fileURLWithPath: from)) == 0 { continue }
                // The Trash has been emptied since, so an empty folder is made again.
                try? FileManager.default.createDirectory(atPath: from, withIntermediateDirectories: true); if let mode = line.mode { chmod(from, mode) }
            case .replaced:
                guard let from = line.from, !MoveLog.is(from, line) else { continue }
                // If it stopped between the move and writing it down, it's in the usual place under its own name.
                let usual = (try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false))?.appendingPathComponent((from as NSString).lastPathComponent).path
                guard let place = [line.inode.flatMap { inTrash[$0] }, usual].compactMap({ $0 }).first(where: { MoveLog.is($0, line) }) else { result.left.append(.init(path: from, why: "The original isn’t in the Trash any more.")); continue }
                let home = URL(fileURLWithPath: from).deletingLastPathComponent()
                if !MoveLog.exists(home) { try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true) }
                switch Mover.rename(URL(fileURLWithPath: place), URL(fileURLWithPath: from)) {
                case 0: result.back += 1
                case EEXIST: result.left.append(.init(path: from, why: "Something else now has its old name."))
                default: result.left.append(.init(path: from, why: "macOS wouldn’t bring it back from the Trash."))
                }
            case .added:
                // Only the last place it was given counts. The ones before were taken.
                guard let to = line.to, let i = line.inode, taken.insert(i).inserted, !isUndone else { continue }
                // Without the original back, the new file is the only copy, so it stays.
                guard !lines.contains(where: { $0.kind == .replaced && !($0.from.map(MoveLog.exists(path:)) ?? false) }) else { result.kept.append(to); continue }
                guard MoveLog.is(to, line) else { if MoveLog.exists(path: to) || !lines.contains(where: { $0.kind == .ended }) { continue }; result.left.append(.init(path: to, why: "The new file has been moved or deleted since.")); continue }
                if (try? trash(URL(fileURLWithPath: to))) == nil { result.left.append(.init(path: to, why: "macOS wouldn’t move the new file to the Trash.")) }
            case .dated:
                guard let from = line.from, let s = line.seconds, let n = line.nanoseconds, !used.contains(from) else { continue }
                var info = stat()
                guard lstat(from, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { continue }
                let times = [timespec(tv_sec: info.st_atimespec.tv_sec, tv_nsec: info.st_atimespec.tv_nsec), timespec(tv_sec: s, tv_nsec: n)]
                utimensat(AT_FDCWD, from, times, AT_SYMLINK_NOFOLLOW)
            case .refused, .began, .trashed, .ended, .undone: break
            }
        }
        if let handle = try? FileHandle(forWritingTo: file), let line = try? JSONEncoder().encode(MoveLog.Line(kind: .undone, date: .now, left: result.left.count)) {
            _ = try? handle.seekToEnd(); try? handle.write(contentsOf: line + Data("\n".utf8)); try? handle.close()
        }
        return result
    }
}
