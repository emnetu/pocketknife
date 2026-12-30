import AppleArchive
import CryptoKit
import Foundation
import System

/// Everything in a folder as it is on the disk, so two looks at it can be compared.
struct Tree: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case file, folder, link }
    struct Item: Equatable, Sendable {
        let kind: Kind, size: Int64, mode: UInt16, flags: UInt32, inode: UInt64
        let seconds: Int, nanoseconds: Int, changed: Int, changedNanoseconds: Int
    }
    /// By path from the folder, which is itself the empty path.
    private(set) var items: [String: Item] = [:]
    private(set) var bytes: Int64 = 0
    var files: Int { items.values.reduce(0) { $0 + ($1.kind == .folder ? 0 : 1) } }

    /// Refuses a folder that can't be put away whole. Pipes and sockets are left out: they're meeting points for running programs and hold nothing.
    static func read(_ folder: URL) throws -> Tree {
        var tree = Tree(), device: Int32?
        let root = strdup(folder.path); defer { free(root) }
        var paths: [UnsafeMutablePointer<CChar>?] = [root, nil]
        guard let walk = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { throw Problem("“\(folder.lastPathComponent)” couldn’t be read.") }
        defer { fts_close(walk) }
        while let entry = fts_read(walk) {
            try Task.checkCancellation()
            let e = entry.pointee, info = Int32(e.fts_info)
            if info == FTS_DP { continue }
            let path = String(cString: e.fts_path), name = String(path.dropFirst(folder.path.count).drop { $0 == "/" })
            guard info != FTS_DNR, info != FTS_ERR, info != FTS_NS, let s = e.fts_statp?.pointee else { throw Problem("macOS wouldn’t let \((name as NSString).lastPathComponent.isEmpty ? "it" : "“\(name)”") be read, so the project can’t be archived whole.") }
            if device == nil { device = s.st_dev }
            guard s.st_dev == device else { throw Problem("“\(name)” is on another disk, so the project can’t be archived whole.") }
            let kind: Kind
            switch s.st_mode & S_IFMT {
            case S_IFREG: kind = .file
            case S_IFDIR: kind = .folder
            case S_IFLNK: kind = .link
            case S_IFIFO, S_IFSOCK: continue
            default: throw Problem("“\(name)” isn’t an ordinary file, so the project can’t be archived whole.")
            }
            guard s.st_flags & UInt32(SF_DATALESS) == 0 else { throw Problem("Some of it is only in iCloud. Download it in Finder first.") }
            // These two flags are macOS's own notes about how a file is stored, not something anyone set.
            tree.items[name] = Item(kind: kind, size: kind == .folder ? 0 : s.st_size, mode: s.st_mode & 0o7777, flags: s.st_flags & ~UInt32(UF_COMPRESSED | UF_TRACKED), inode: s.st_ino,
                                    seconds: s.st_mtimespec.tv_sec, nanoseconds: s.st_mtimespec.tv_nsec, changed: s.st_ctimespec.tv_sec, changedNanoseconds: s.st_ctimespec.tv_nsec)
            if kind == .file { tree.bytes += s.st_size }
        }
        guard tree.items[""]?.kind == .folder else { throw Problem("“\(folder.lastPathComponent)” can’t be found.") }
        return tree
    }
}

/// Stops work that runs on other threads, and remembers why.
final class Halt: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false, reason: Problem?
    var isStopped: Bool { lock.withLock { stopped } }
    func stop(_ why: Problem? = nil) { lock.withLock { stopped = true; if reason == nil { reason = why } } }
    /// Throws the reason it stopped, if it did.
    func check() throws { try lock.withLock { if let reason { throw reason }; if stopped { throw CancellationError() } } }

    /// Runs slow work away from the main thread, and stops it when the task is cancelled.
    static func watching<T: Sendable>(_ work: @escaping @Sendable (Halt) throws -> T) async throws -> T {
        let halt = Halt()
        return try await withTaskCancellationHandler { try await Task.detached(priority: .userInitiated) { try work(halt) }.value } onCancel: { halt.stop() }
    }
}

/// Packs a folder into one Apple Archive file, which Finder can open by itself, and proves what's in it.
enum Packer {
    static let ending = "aar"
    private static let keys = ArchiveHeader.FieldKeySet("TYP,PAT,LNK,DAT,UID,GID,MOD,FLG,MTM,XAT,ACL")!
    private static let chunk = 1 << 20
    /// A disk is never filled past this.
    static let spare: Int64 = 300_000_000

    static func room(at url: URL) -> Int64? {
        var info = statfs()
        return statfs(url.path, &info) == 0 ? Int64(info.f_bavail) * Int64(info.f_bsize) : nil
    }

    /// `file` must not exist yet. Only what's in the tree goes in.
    static func pack(_ folder: URL, _ tree: Tree, to file: URL, halt: Halt, progress: @escaping @Sendable (Double) -> Void) throws {
        let handle = Darwin.open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard handle >= 0 else { throw Problem("“\(file.deletingLastPathComponent().lastPathComponent)” can’t be written to.") }
        defer { close(handle) }
        let done = Counter(of: tree.bytes, progress), place = file.deletingLastPathComponent()
        try translating("The archive couldn’t be written.", at: place, halt) {
            try ArchiveByteStream.withFileStream(fd: FileDescriptor(rawValue: handle), automaticClose: false) { out in
                try ArchiveByteStream.withCompressionStream(using: .lzfse, writingTo: out) { small in
                    try ArchiveStream.withEncodeStream(writingTo: small) { stream in
                        try stream.writeDirectoryContents(archiveFrom: FilePath(folder.path), path: nil, keySet: keys) { message, path, _ in
                            if halt.isStopped { return .cancel }
                            // Anything that wasn't there a moment ago stays out, and the check afterwards says so. Opening a pipe would wait forever.
                            guard let item = tree.items[path.string] else { return .skip }
                            if message == .encodeScanning, done.add(item.size), let room = room(at: place), room < spare { halt.stop(full(place)); return .cancel }
                            return .ok
                        }
                    }
                }
            }
        }
        try halt.check()
        // A drive may be unplugged a second from now, so this waits until the file is really on it.
        guard fcntl(handle, F_FULLFSYNC) == 0 || fsync(handle) == 0 else { throw Problem("The archive couldn’t be written.") }
    }

    /// Reads the whole archive back and compares it with the folder: every name, every byte, every link, and nothing extra.
    /// With `details`, also dates, permissions, locks and tags.
    static func check(_ file: URL, against folder: URL, _ tree: Tree, details: Bool = true, halt: Halt, progress: @escaping @Sendable (Double) -> Void) throws {
        var left = tree.items
        let done = Counter(of: tree.bytes, progress), wrong = { (name: String) in Problem("The archive doesn’t match the original at “\(name.isEmpty ? folder.lastPathComponent : name)”.") }
        let mine = UnsafeMutableRawBufferPointer.allocate(byteCount: chunk, alignment: 16), theirs = UnsafeMutableRawBufferPointer.allocate(byteCount: chunk, alignment: 16)
        defer { mine.deallocate(); theirs.deallocate() }
        try reading(file, halt) { stream in
            while let header = try stream.readHeader() {
                try halt.check()
                guard let name = header.entryPath?.string, let item = left.removeValue(forKey: name) else { throw wrong(header.entryPath?.string ?? "") }
                let place = folder.path + (name.isEmpty ? "" : "/" + name)
                switch header.entryType {
                case .regularFile?: guard item.kind == .file else { throw wrong(name) }
                case .directory?: guard item.kind == .folder else { throw wrong(name) }
                case .link?:
                    guard item.kind == .link, case .string(_, let target)? = header.field(forKey: .init("LNK")), target == (try? FileManager.default.destinationOfSymbolicLink(atPath: place)) else { throw wrong(name) }
                default: throw wrong(name)
                }
                if details {
                    guard case .uint(_, let mode)? = header.field(forKey: .init("MOD")), UInt16(truncatingIfNeeded: mode) & 0o7777 == item.mode,
                          case .uint(_, let flags)? = header.field(forKey: .init("FLG")), UInt32(truncatingIfNeeded: flags) & ~UInt32(UF_COMPRESSED | UF_TRACKED) == item.flags,
                          case .timespec(_, let date)? = header.field(forKey: .init("MTM")), date.tv_sec == item.seconds, date.tv_nsec == item.nanoseconds else { throw wrong(name) }
                }
                var packed: [UInt8] = [], held = item.kind != .file
                for field in header {
                    guard case .blob(let key, let size, _) = field else { continue }
                    if key == .init("DAT") {
                        guard Int64(size) == item.size, let original = Bytes.open(place) else { throw wrong(name) }
                        defer { close(original) }
                        var at: Int64 = 0
                        while at < item.size {
                            try halt.check()
                            let count = Int(min(Int64(chunk), item.size - at))
                            try stream.readBlob(key: key, into: .init(rebasing: mine[..<count]))
                            guard fill(theirs, count, from: original, at: at), memcmp(mine.baseAddress!, theirs.baseAddress!, count) == 0 else { throw wrong(name) }
                            at += Int64(count)
                            _ = done.add(Int64(count))
                        }
                        held = true
                    } else {
                        var data = [UInt8](repeating: 0, count: Int(size))
                        try data.withUnsafeMutableBytes { try stream.readBlob(key: key, into: $0) }
                        if key == .init("XAT") { packed = data }
                    }
                }
                guard held else { throw wrong(name) }
                if details { guard let inside = tags(in: packed), inside == tags(of: place) else { throw wrong(name) } }
            }
        }
        if let missing = left.keys.min() { throw wrong(missing) }
    }

    /// Unpacks into a new folder. Nothing in the archive can land outside it, whoever made the archive.
    static func unpack(_ file: URL, to folder: URL, expecting bytes: Int64, halt: Halt, progress: @escaping @Sendable (Double) -> Void) throws {
        guard mkdir(folder.path, 0o755) == 0 else { throw Problem("“\(folder.deletingLastPathComponent().lastPathComponent)” can’t be written to.") }
        let done = Counter(of: bytes, progress), buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: chunk, alignment: 16)
        defer { buffer.deallocate() }
        var links = Set<String>()
        try translating("The archive couldn’t be unpacked.", at: folder, halt) {
            try reading(file, halt) { stream in
                try ArchiveStream.withExtractStream(extractingTo: FilePath(folder.path), flags: [.ignoreOperationNotPermitted]) { out in
                    while let header = try stream.readHeader() {
                        try halt.check()
                        guard let name = header.entryPath?.string, let kind = header.entryType, [.regularFile, .directory, .link].contains(kind) else { throw Problem("The archive holds something that isn’t a file, so nothing was unpacked.") }
                        var parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                        guard name.isEmpty || !parts.contains(where: { ["", ".", ".."].contains($0) }) else { throw Problem("The archive tries to put files somewhere else, so nothing was unpacked.") }
                        if kind == .link { guard !name.isEmpty else { throw Problem("The archive tries to put files somewhere else, so nothing was unpacked.") }; links.insert(name.lowercased()) } else if links.contains(name.lowercased()) { throw Problem("The archive tries to put files somewhere else, so nothing was unpacked.") }
                        while parts.count > 1 { parts.removeLast(); if links.contains(parts.joined(separator: "/").lowercased()) { throw Problem("The archive tries to put files somewhere else, so nothing was unpacked.") } }
                        try out.writeHeader(header)
                        for field in header {
                            guard case .blob(let key, let size, _) = field else { continue }
                            var left = Int(size)
                            while left > 0 {
                                try halt.check()
                                let part = UnsafeMutableRawBufferPointer(rebasing: buffer[..<min(left, chunk)])
                                try stream.readBlob(key: key, into: part); try out.writeBlob(key: key, from: .init(part))
                                left -= part.count
                                if key == .init("DAT"), done.add(Int64(part.count)), let room = room(at: folder), room < spare { throw full(folder) }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Read from the disk itself, not from what macOS still has in memory of writing it.
    static func hash(_ file: URL, halt: Halt) throws -> String {
        guard let handle = Bytes.open(file.path) else { throw Problem("“\(file.lastPathComponent)” can’t be read.") }
        defer { close(handle) }
        _ = fcntl(handle, F_NOCACHE, 1)
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 4 << 20, alignment: 16_384)
        defer { buffer.deallocate() }
        var sum = SHA256()
        while true {
            try halt.check()
            let count = Darwin.read(handle, buffer.baseAddress!, buffer.count)
            guard count >= 0 else { throw Problem("“\(file.lastPathComponent)” can’t be read. The disk may be damaged or unplugged.") }
            if count == 0 { break }
            sum.update(bufferPointer: .init(rebasing: buffer[..<count]))
        }
        return sum.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Parts

    private static func reading(_ file: URL, _ halt: Halt, _ body: (ArchiveStream) throws -> Void) throws {
        guard let handle = Bytes.open(file.path) else { throw Problem("“\(file.lastPathComponent)” can’t be read.") }
        defer { close(handle) }
        _ = fcntl(handle, F_NOCACHE, 1)
        try translating("The archive is damaged or incomplete.", at: file, halt) {
            try ArchiveByteStream.withFileStream(fd: FileDescriptor(rawValue: handle), automaticClose: false) { packed in
                try ArchiveByteStream.withDecompressionStream(readingFrom: packed) { full in try ArchiveStream.withDecodeStream(readingFrom: full) { try body($0) } }
            }
        }
    }
    /// Apple's own errors only say "io error", so they're put in words here.
    private static func translating(_ words: String, at place: URL, _ halt: Halt, _ body: () throws -> Void) throws {
        do { try body() } catch let problem as Problem { throw problem } catch is CancellationError { throw CancellationError() } catch {
            try halt.check()
            if let room = room(at: place), room < spare { throw full(place) }
            throw Problem(words)
        }
    }
    private static func full(_ place: URL) -> Problem {
        let disk = (try? place.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName ?? "the disk"
        return Problem("There isn’t enough room on “\(disk)”.")
    }
    private static func fill(_ buffer: UnsafeMutableRawBufferPointer, _ count: Int, from handle: Int32, at offset: Int64) -> Bool {
        var got = 0
        while got < count { let n = pread(handle, buffer.baseAddress! + got, count - got, offset + Int64(got)); if n <= 0 { return false }; got += n }
        return true
    }
    /// macOS adds this one by itself to whatever a program writes, and nobody can set it.
    private static let ownTag = "com.apple.provenance"
    /// A file's tags as Apple Archive writes them: a length, a name that ends in a zero, then the value.
    private static func tags(in packed: [UInt8]) -> [String: [UInt8]]? {
        var all: [String: [UInt8]] = [:], at = 0
        while at < packed.count {
            guard at + 4 <= packed.count else { return nil }
            let long = (0..<4).reduce(0) { $0 | Int(packed[at + $1]) << (8 * $1) }
            guard long > 4, at + long <= packed.count, let end = packed[(at + 4)..<(at + long)].firstIndex(of: 0) else { return nil }
            all[String(decoding: packed[(at + 4)..<end], as: UTF8.self)] = Array(packed[(end + 1)..<(at + long)])
            at += long
        }
        all[ownTag] = nil
        return all
    }
    private static func tags(of path: String) -> [String: [UInt8]]? {
        let long = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard long > 0 else { return long == 0 ? [:] : nil }
        var names = [CChar](repeating: 0, count: long), all: [String: [UInt8]] = [:]
        guard listxattr(path, &names, long, XATTR_NOFOLLOW) == long else { return nil }
        for name in names.split(separator: 0).map({ String(decoding: $0.map(UInt8.init(bitPattern:)), as: UTF8.self) }) where name != ownTag {
            let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
            guard size >= 0 else { return nil }
            var value = [UInt8](repeating: 0, count: size)
            guard getxattr(path, name, &value, size, 0, XATTR_NOFOLLOW) == size else { return nil }
            all[name] = value
        }
        return all
    }

    /// Adds up bytes from several threads, and speaks up about a hundred times in all.
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock(), all: Int64, tell: @Sendable (Double) -> Void
        private var sum: Int64 = 0, told = -1
        init(of all: Int64, _ tell: @escaping @Sendable (Double) -> Void) { self.all = max(1, all); self.tell = tell }
        /// True each time another hundredth is done.
        func add(_ bytes: Int64) -> Bool {
            let now: Int? = lock.withLock { sum += bytes; let part = Int(min(100, sum * 100 / all)); guard part > told else { return nil }; told = part; return part }
            if let now { tell(Double(now) / 100) }
            return now != nil
        }
    }
}
