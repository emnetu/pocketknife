import Foundation
import zlib

/// Whether everything in a zip is really there beside it. Clean Up calls a zip safe to remove on this alone, so anything it can't prove is a no.
enum Unpacked {
    struct Entry: Equatable { let name: String, size: UInt64, crc: UInt32 }

    /// More than this isn't read through, so it isn't proven either.
    static let most: UInt64 = 4_000_000_000

    static func isBeside(_ path: String, most: UInt64 = most) -> Bool {
        guard (path as NSString).pathExtension.lowercased() == "zip", let entries = entries(of: path), !entries.isEmpty else { return false }
        var sum: UInt64 = 0
        for entry in entries { sum += entry.size; if sum > most { return false } }
        // A zip of one folder unpacks as that folder. Anything else gets a folder named after the zip.
        let beside = (path as NSString).deletingLastPathComponent, own = (path as NSString).deletingPathExtension
        let tops = Set(entries.compactMap { $0.name.split(separator: "/").first })
        return ([own] + (tops.count == 1 ? [beside] : [])).contains { holds(entries, $0) }
    }

    /// Names and sizes first, because they're quick. Contents only when all of those match.
    private static func holds(_ entries: [Entry], _ folder: String) -> Bool {
        let files = entries.map { ($0, folder + "/" + $0.name) }
        return files.allSatisfy { entry, path in
            var info = stat()
            // A file that's only in iCloud would have to be downloaded to be checked.
            return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG && UInt64(info.st_size) == entry.size && info.st_flags & UInt32(SF_DATALESS) == 0
        } && files.allSatisfy { entry, path in crc(of: path) == entry.crc }
    }

    private static func crc(of path: String) -> UInt32? {
        guard !Task.isCancelled, let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        var sum = crc32(0, nil, 0)
        while true {
            guard !Task.isCancelled, let more = try? autoreleasepool(invoking: { () -> Bool in
                guard let data = try file.read(upToCount: 1 << 20), !data.isEmpty else { return false }
                sum = data.withUnsafeBytes { crc32(sum, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
                return true
            }) else { return nil }
            if !more { return UInt32(truncatingIfNeeded: sum) }
        }
    }

    /// The list at the end of every zip. Nil when it's damaged, over 4 GB, or holds anything but plain files and folders.
    static func entries(of path: String) -> [Entry]? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        guard let length = try? file.seekToEnd(), length >= 22 else { return nil }
        let tail = min(length, 65_557)
        guard (try? file.seek(toOffset: length - tail)) != nil, let end = (try? file.readToEnd()).map({ [UInt8]($0) }), end.count == Int(tail) else { return nil }
        func two(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func four(_ b: [UInt8], _ i: Int) -> UInt32 { UInt32(two(b, i)) | UInt32(two(b, i + 2)) << 16 }
        guard let at = (0...(end.count - 22)).last(where: { four(end, $0) == 0x0605_4b50 && $0 + 22 + two(end, $0 + 20) == end.count }) else { return nil }
        let count = two(end, at + 10), size = four(end, at + 12), start = four(end, at + 16)
        guard two(end, at + 4) == 0, count == two(end, at + 8), count < 0xFFFF, start != .max, size < 64_000_000, UInt64(start) + UInt64(size) <= length,
              (try? file.seek(toOffset: UInt64(start))) != nil, let list = (try? file.read(upToCount: Int(size))).map({ [UInt8]($0) }), list.count == Int(size) else { return nil }
        var i = 0, made: [Entry] = [], names: Set<String> = [], extras: [Entry] = []
        for _ in 0..<count {
            guard i + 46 <= list.count, four(list, i) == 0x0201_4b50 else { return nil }
            let long = two(list, i + 28), next = i + 46 + long + two(list, i + 30) + two(list, i + 32), full = four(list, i + 24)
            guard next <= list.count, full != .max, let name = String(bytes: list[(i + 46)..<(i + 46 + long)], encoding: .utf8) else { return nil }
            let kind = list[i + 5] == 3 ? (four(list, i + 38) >> 16) & 0o170000 : 0, parts = name.split(separator: "/", omittingEmptySubsequences: false)
            let sum = four(list, i + 16)
            i = next
            guard !name.hasPrefix("/"), !parts.contains(".."), kind == 0 || kind == 0o100000 || kind == 0o040000 else { return nil }
            names.insert(name.hasSuffix("/") ? String(name.dropLast()) : name)
            if name.hasSuffix("/") || parts.first == "__MACOSX" || parts.last == ".DS_Store" { continue }
            let entry = Entry(name: name, size: UInt64(full), crc: sum)
            if parts.last?.hasPrefix("._") == true { extras.append(entry) } else { made.append(entry) }
        }
        // macOS keeps a file's tags in a small companion, and puts them back on the file. A big one can hold what an old font or document is made of.
        for extra in extras {
            let cut = extra.name.lastIndex(of: "/").map { extra.name.index(after: $0) } ?? extra.name.startIndex
            guard extra.size <= 4_096, names.contains(String(extra.name[..<cut]) + String(extra.name[cut...].dropFirst(2))) else { return nil }
        }
        return made
    }
}
