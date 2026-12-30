import CryptoKit
import Foundation

/// The same job in plain Swift, for builds without the Blood helper and as its yardstick.
public struct SwiftScanner: DiskScanner {
    public init() {}

    public func scan(_ folders: [URL], _ options: ScanOptions) -> AsyncThrowingStream<DiskEvent, Error> {
        stream { send in
            var walk = Walk(options: options, send: send)
            try walk.run(folders)
            send(.done(walk.totals))
        }
    }

    public func copies(in folders: [URL], _ options: ScanOptions) -> AsyncThrowingStream<DiskEvent, Error> {
        stream { send in
            var options = options
            options.smallestFile = max(1, options.smallestFile)
            var seen = Set<Walk.Identity>(), found: [FoundFile] = []
            var walk = Walk(options: options) { event in if case .skipped = event { send(event) } else if case .progress = event { send(event) } }
            walk.onFile = { file, identity in if !file.inCloud, seen.insert(identity).inserted { found.append(file) } }
            try walk.run(folders)
            var groups = Array(Dictionary(grouping: found, by: \.size).values).filter { $0.count > 1 }
            for (stage, full) in [("ends", false), ("whole", true)] {
                send(.stage(stage, files: groups.reduce(0) { $0 + $1.count }))
                groups = try groups.flatMap { group in
                    var byHash: [Data: [FoundFile]] = [:]
                    for file in group {
                        try Task.checkCancellation()
                        if let hash = Self.hash(file, full: full) { byHash[hash, default: []].append(file) } else { send(.skipped(path: file.path, why: "changed")) }
                    }
                    return byHash.values.filter { $0.count > 1 }
                }
            }
            send(.stage("compare", files: groups.reduce(0) { $0 + $1.count }))
            for group in groups.sorted(by: { $0[0].size * Int64($0.count) > $1[0].size * Int64($1.count) }) {
                try Task.checkCancellation()
                let same = group.filter { $0 == group[0] || Bytes.same($0.path, group[0].path) }
                if same.count > 1 {
                    send(.copies(same.map { var f = $0; if let s = Disk.storage(f.path) { f.frees = s.frees; f.family = s.family }; return f }))
                }
            }
            send(.done(walk.totals))
        }
    }

    private func stream(_ body: @escaping @Sendable (@escaping (DiskEvent) -> Void) throws -> Void) -> AsyncThrowingStream<DiskEvent, Error> {
        AsyncThrowingStream { stream in
            let task = Task.detached {
                // For this thread only: never download iCloud files, never touch access times.
                // IOPOL_SCOPE_THREAD is 1; types 3 and 2 are materialising and access times.
                let before = (getiopolicy_np(3, 1), getiopolicy_np(2, 1))
                setiopolicy_np(3, 1, 1); setiopolicy_np(2, 1, 1)
                defer { setiopolicy_np(3, 1, before.0); setiopolicy_np(2, 1, before.1) }
                do { try body { stream.yield($0) }; stream.finish() } catch { stream.finish(throwing: error) }
            }
            stream.onTermination = { _ in task.cancel() }
        }
    }

    private static func hash(_ file: FoundFile, full: Bool) -> Data? {
        guard let handle = Bytes.open(file.path) else { return nil }
        defer { close(handle) }
        guard Bytes.isUnchanged(handle, file) else { return nil }
        var sha = SHA256()
        let edge: Int64 = 16_384
        let ranges = full || file.size <= edge * 2 ? [0..<file.size] : [0..<edge, (file.size - edge)..<file.size]
        for range in ranges {
            var at = range.lowerBound
            while at < range.upperBound {
                guard let part = Bytes.read(handle, at: at, count: Int(min(1 << 20, range.upperBound - at))) else { return nil }
                sha.update(data: part); at += Int64(part.count)
            }
        }
        return Bytes.isUnchanged(handle, file) ? Data(sha.finalize()) : nil
    }
}

private struct Walk {
    struct Identity: Hashable { let device: Int32, inode: UInt64 }
    let options: ScanOptions
    let send: (DiskEvent) -> Void
    var onFile: ((FoundFile, Identity) -> Void)?
    var totals = ScanTotals()
    private var linked = Set<Identity>()

    init(options: ScanOptions, send: @escaping (DiskEvent) -> Void) { self.options = options; self.send = send }

    mutating func run(_ folders: [URL]) throws {
        for folder in folders {
            var info = stat()
            guard lstat(folder.path, &info) == 0 else { skip(folder.path, errno); continue }
            _ = try visit(folder.path, device: info.st_dev, inPackage: Disk.isPackage(folder.lastPathComponent))
        }
    }

    private mutating func skip(_ path: String, _ code: Int32) {
        totals.skipped += 1
        send(.skipped(path: path, why: code == EACCES || code == EPERM ? "permission" : code == ENOENT ? "gone" : "unreadable"))
    }

    private mutating func visit(_ path: String, device: Int32, inPackage: Bool) throws -> (disk: Int64, files: Int) {
        try Task.checkCancellation()
        guard let folder = opendir(path) else { skip(path, errno); return (0, 0) }
        defer { closedir(folder) }
        totals.folders += 1
        if totals.folders % 500 == 0 { send(.progress(totals)) }
        var disk: Int64 = 0, files = 0
        while let entry = readdir(folder) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(validatingCString: $0) } }
            guard let name, name != ".", name != ".." else { continue }
            if options.skipHidden, name.hasPrefix(".") { continue }
            let child = path.hasSuffix("/") ? path + name : path + "/" + name
            if options.exclude.contains(child) { continue }
            var info = stat()
            guard lstat(child, &info) == 0 else { skip(child, errno); continue }
            switch info.st_mode & S_IFMT {
            case S_IFDIR where info.st_dev == device:
                let inside = try visit(child, device: device, inPackage: inPackage || Disk.isPackage(name))
                disk += inside.disk; files += inside.files
            case S_IFREG:
                let identity = Identity(device: info.st_dev, inode: info.st_ino), used = Int64(info.st_blocks) * 512
                let cloud = info.st_flags & 0x4000_0000 != 0
                files += 1; totals.files += 1
                if cloud { totals.inCloud += 1 }
                if info.st_nlink < 2 || linked.insert(identity).inserted { disk += used; totals.disk += used }
                if !inPackage, info.st_size >= options.smallestFile {
                    let file = FoundFile(path: child, size: info.st_size, disk: used, modified: Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)),
                                         opened: Date(timeIntervalSince1970: Double(info.st_atimespec.tv_sec)), hardLinks: Int(info.st_nlink), inCloud: cloud)
                    if let onFile { onFile(file, identity) } else { send(.file(file)) }
                }
            default: break
            }
        }
        let packaged = Disk.isPackage((path as NSString).lastPathComponent)
        if onFile == nil, disk >= options.smallestFolder, !inPackage || packaged { send(.folder(.init(path: path, disk: disk, files: files, isPackage: packaged))) }
        return (disk, files)
    }
}

enum Bytes {
    static func open(_ path: String) -> Int32? {
        let handle = Darwin.open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        return handle < 0 ? nil : handle
    }
    static func isUnchanged(_ handle: Int32, _ file: FoundFile) -> Bool {
        var info = stat()
        return fstat(handle, &info) == 0 && info.st_size == file.size && info.st_mtimespec.tv_sec == Int(file.modified.timeIntervalSince1970)
    }
    static func read(_ handle: Int32, at offset: Int64, count: Int) -> Data? {
        var data = Data(count: count)
        var got = 0
        while got < count {
            let n = data.withUnsafeMutableBytes { pread(handle, $0.baseAddress! + got, count - got, offset + Int64(got)) }
            if n <= 0 { return nil }
            got += n
        }
        return data
    }
    /// Compares two files from end to end. Anything unreadable, or a size that differs, counts as not the same.
    static func same(_ a: String, _ b: String) -> Bool {
        guard let one = open(a) else { return false }
        defer { close(one) }
        guard let two = open(b) else { return false }
        defer { close(two) }
        var x = stat(), y = stat()
        guard fstat(one, &x) == 0, fstat(two, &y) == 0, x.st_mode & S_IFMT == S_IFREG, y.st_mode & S_IFMT == S_IFREG, x.st_size == y.st_size else { return false }
        var at: Int64 = 0
        while at < x.st_size {
            let count = Int(min(1 << 20, x.st_size - at))
            guard let p = read(one, at: at, count: count), let q = read(two, at: at, count: count), p == q else { return false }
            at += Int64(count)
        }
        return true
    }
}
