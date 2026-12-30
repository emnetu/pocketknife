import Foundation
import ImageIO
import Registry

/// One file and where it would go. Nothing happens until a person has seen the list and confirmed it.
public struct Move: Equatable, Sendable, Identifiable {
    public let from: URL, to: URL
    /// Why it would stay where it is.
    public internal(set) var problem: String?
    let inode: UInt64, device: Int32
    public var id: String { from.path }
    public var changes: Bool { from.path != to.path }

    init?(_ from: URL, to: URL) {
        var info = stat()
        guard lstat(from.path, &info) == 0 else { return nil }
        self.from = from; self.to = to; inode = info.st_ino; device = info.st_dev
    }
}

/// What was really moved, so it can all go back.
public struct Moved: Equatable, Sendable {
    public internal(set) var done: [Move] = []
    public internal(set) var refused: [(path: String, why: String)] = []
    var made: [URL] = []
    public static func == (a: Moved, b: Moved) -> Bool { a.done == b.done && a.refused.map(\.path) == b.refused.map(\.path) }
}

/// Renames and moves for Batch Rename and Organize Downloads. Never replaces a file.
public struct Mover: Sendable {
    let limits: Limits
    public init(limits: Limits = .standard) { self.limits = limits }

    /// How macOS compares names on most disks: capitals and accents written two ways count as the same.
    private static func key(_ url: URL) -> String { url.path.precomposedStringWithCanonicalMapping.lowercased() }

    /// Marks what can't go ahead. A file that stays keeps its name, which can stop another, so this repeats until nothing changes.
    public func checked(_ moves: [Move]) -> [Move] {
        var moves = moves
        for i in moves.indices where moves[i].problem == nil && moves[i].changes { moves[i].problem = limits.refusal(moves[i].from.path, folders: true) }
        while true {
            let going = moves.indices.filter { moves[$0].changes && moves[$0].problem == nil }
            let leaving = Set(going.map { Self.key(moves[$0].from) }), wanted = Dictionary(grouping: going) { Self.key(moves[$0].to) }
            var found = false
            for i in going {
                let target = Self.key(moves[i].to)
                if wanted[target]!.count > 1 { moves[i].problem = "Another file here would get the same name."; found = true }
                else if !leaving.contains(target), exists(moves[i].to) { moves[i].problem = "That name is taken."; found = true }
            }
            if !found { return moves }
        }
    }
    private func exists(_ url: URL) -> Bool { var info = stat(); return lstat(url.path, &info) == 0 }

    public func perform(_ plan: [Move]) async -> Moved {
        await Task.detached(priority: .userInitiated) {
            var result = Moved()
            // The deepest first, so a folder's new name doesn't lose the files inside it.
            var left = checked(plan).filter(\.changes).sorted { $0.from.pathComponents.count > $1.from.pathComponents.count }
            for move in left { if let why = move.problem { result.refused.append((move.from.path, why)) } }
            left.removeAll { $0.problem != nil }
            for folder in Set(left.map { $0.to.deletingLastPathComponent() }) where !exists(folder) {
                if (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)) != nil { result.made.append(folder) }
            }
            /// Files in a ring, such as A to B and B to A, step aside under a name nobody else uses.
            var aside: [String: URL] = [:]
            while !left.isEmpty {
                var later: [Move] = [], moved = false
                for move in left {
                    let now = aside[move.id] ?? move.from
                    // A folder waits for the files inside it.
                    if later.contains(where: { $0.from.path.hasPrefix(move.from.path + "/") }) { later.append(move); continue }
                    guard same(now, move) else { result.refused.append((move.from.path, "It changed after you reviewed it.")); moved = true; continue }
                    switch Self.rename(now, move.to) {
                    case 0: result.done.append(move); aside[move.id] = nil; moved = true
                    case EEXIST where left.contains { $0.id != move.id && Self.key(aside[$0.id] ?? $0.from) == Self.key(move.to) }: later.append(move)
                    case let code:
                        if let spot = aside[move.id] { _ = Self.rename(spot, move.from); aside[move.id] = nil }
                        result.refused.append((move.from.path, code == EEXIST ? "That name is taken." : "macOS wouldn’t move it.")); moved = true
                    }
                }
                if !moved, let first = later.first(where: { aside[$0.id] == nil }) {
                    let spot = first.from.deletingLastPathComponent().appendingPathComponent("Moving \(UUID().uuidString)")
                    if Self.rename(first.from, spot) == 0 { aside[first.id] = spot }
                    else { result.refused.append((first.from.path, "macOS wouldn’t move it.")); later.removeAll { $0.id == first.id } }
                } else if !moved { for move in later { if let spot = aside[move.id] { _ = Self.rename(spot, move.from) }; result.refused.append((move.from.path, "That name is taken.")) }; later = [] }
                left = later
            }
            return result
        }.value
    }

    /// Puts everything back, the last move first.
    public func undo(_ moved: Moved) async -> Moved {
        await Task.detached(priority: .userInitiated) {
            var result = Moved(), back = Moved(), rest: [Move] = []
            for move in moved.done.reversed() {
                if same(move.to, move), Self.rename(move.to, move.from) == 0 { result.done.append(move) } else { rest.append(move) }
            }
            // What's left is mostly names that were swapped around.
            let again = rest.compactMap { Move($0.to, to: $0.from) }.filter { move in rest.contains { $0.to == move.from && $0.inode == move.inode } }
            if !again.isEmpty { back = await perform(again) }
            result.done += back.done
            for move in rest where !back.done.contains(where: { $0.from == move.to }) { result.refused.append((move.to.path, back.refused.first { $0.path == move.to.path }?.why ?? "It has moved since.")) }
            // Only folders this made, and only while they're empty.
            for folder in moved.made { rmdir(folder.path) }
            return result
        }.value
    }

    private func same(_ url: URL, _ move: Move) -> Bool { var info = stat(); return lstat(url.path, &info) == 0 && info.st_ino == move.inode && info.st_dev == move.device }
    /// Never replaces anything. Gives back 0, or why not.
    static func rename(_ from: URL, _ to: URL) -> Int32 {
        if renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) == 0 { return 0 }
        let code = errno
        var a = stat(), b = stat()
        if code == EEXIST, lstat(from.path, &a) == 0, lstat(to.path, &b) == 0, a.st_ino == b.st_ino, a.st_dev == b.st_dev {
            // Only the capitals change, so the name that's taken is its own. A second name for the same file is left alone.
            if key(from) == key(to), a.st_nlink == 1 || a.st_mode & S_IFMT == S_IFDIR { return Darwin.rename(from.path, to.path) == 0 ? 0 : errno }
            return EEXIST
        }
        if [ENOTSUP, EINVAL].contains(code) {
            // Some drives can't refuse a taken name in the same step. moveItem looks first.
            do { try FileManager.default.moveItem(at: from, to: to); return 0 } catch { return lstat(to.path, &b) == 0 ? EEXIST : EIO }
        }
        return code
    }
}

/// How Batch Rename makes each new name. The part after the last dot never changes.
public struct NameRule: Equatable, Sendable {
    public enum Letters: String, CaseIterable, Sendable { case same, lower, upper, title }
    /// Any words, with {name}, {number} and {date} filled in.
    public var pattern = "{name}", find = "", replace = "", letters = Letters.same, start = 1
    /// Better words for {name}, by path, when the person asked for suggestions.
    public var ideas: [String: String] = [:]
    public init() {}

    public func plan(_ files: [URL], mover: Mover = Mover()) -> [Move] {
        let digits = max(2, String(start + files.count - 1).count), needsDate = pattern.contains("{date}")
        return mover.checked(files.enumerated().compactMap { i, file in
            let folder = Self.isFolder(file), stem = ideas[file.path] ?? (folder ? file.lastPathComponent : file.stem), ext = folder ? "" : file.pathExtension
            let made = name(stem, number: start + i, digits: digits, date: needsDate ? Self.date(file) : nil)
            let full = made + (ext.isEmpty ? "" : "." + ext)
            guard var move = Move(file, to: file.deletingLastPathComponent().appendingPathComponent(full, isDirectory: folder)) else { return nil }
            if made.isEmpty { move = Move(file, to: file.deletingLastPathComponent().appendingPathComponent("Untitled"))!; move.problem = "The new name would be empty." }
            else if made.hasPrefix(".") { move.problem = "A name can’t start with a full stop, or the file disappears from view." }
            else if full.utf8.count > 255 { move.problem = "The new name is too long." }
            return move
        })
    }

    func name(_ stem: String, number: Int, digits: Int, date: Date?) -> String {
        var old = find.isEmpty ? stem : stem.replacingOccurrences(of: find, with: replace, options: .caseInsensitive)
        switch letters { case .same: break; case .lower: old = old.lowercased(); case .upper: old = old.uppercased(); case .title: old = old.localizedCapitalized }
        // Filled in one pass, so a file that's really called "{date}" isn't filled in again.
        var made = "", rest = pattern[...]
        while let open = rest.firstIndex(of: "{") {
            made += rest[..<open]; rest = rest[open...]
            if rest.hasPrefix("{name}") { made += old; rest = rest.dropFirst(6) }
            else if rest.hasPrefix("{number}") { made += String(format: "%0\(digits)d", number); rest = rest.dropFirst(8) }
            else if rest.hasPrefix("{date}") { made += date.map { $0.formatted(.iso8601.year().month().day().timeZoneIdentifierless) } ?? ""; rest = rest.dropFirst(6) }
            else { made += "{"; rest = rest.dropFirst() }
        }
        made += rest
        return made.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").filter { !$0.unicodeScalars.contains { $0.value < 32 } }.trimmingCharacters(in: .whitespaces)
    }

    /// When a photo was taken, or when the file was made.
    static func date(_ file: URL) -> Date? {
        if FileKind(url: file) == .image, let source = CGImageSourceCreateWithURL(file as CFURL, nil), let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any], let taken = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let reader = DateFormatter(); reader.locale = Locale(identifier: "en_US_POSIX"); reader.dateFormat = "yyyy:MM:dd HH:mm:ss"
            if let date = reader.date(from: taken) { return date }
        }
        let values = try? file.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return values?.creationDate ?? values?.contentModificationDate
    }
    private static func isFolder(_ url: URL) -> Bool { var info = stat(); return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR }
}

/// Sorts the loose files in one folder into folders inside it.
public enum Tidy {
    public enum By: String, CaseIterable, Sendable { case kind, month }

    static func folder(_ file: URL, _ by: By, _ date: Date) -> String {
        if by == .month { return date.formatted(.iso8601.year().month().timeZoneIdentifierless) }
        if ["dmg", "pkg", "mpkg", "iso"].contains(file.pathExtension.lowercased()) { return "Installers" }
        return switch FileKind(url: file) { case .image: "Pictures"; case .video: "Videos"; case .audio: "Audio"; case .pdf: "PDFs"; case .document, .subtitle: "Documents"; case .office: "Slides and Sheets"; case .archive: "Archives"; default: "Other" }
    }

    /// Folders, apps, hidden files and unfinished downloads stay where they are.
    public static func plan(_ folder: URL, by: By, mover: Mover = Mover()) throws -> [Move] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .addedToDirectoryDateKey]
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        var taken: [String: Set<String>] = [:], moves: [Move] = []
        for file in files.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            guard let info = try? file.resourceValues(forKeys: keys), info.isRegularFile == true, !["crdownload", "download", "part", "partial", "opdownload"].contains(file.pathExtension.lowercased()) else { continue }
            let into = Self.folder(file, by, info.addedToDirectoryDate ?? info.contentModificationDate ?? .now), target = folder.appendingPathComponent(into, isDirectory: true)
            if taken[into] == nil { taken[into] = Set(((try? FileManager.default.contentsOfDirectory(atPath: target.path)) ?? []).map { $0.precomposedStringWithCanonicalMapping.lowercased() }) }
            // A name that's taken in there gets a number, like everywhere else in the app.
            var name = file.lastPathComponent, n = 2
            while !taken[into]!.insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted { name = "\(file.stem) \(n)" + (file.pathExtension.isEmpty ? "" : ".\(file.pathExtension)"); n += 1 }
            if let move = Move(file, to: target.appendingPathComponent(name)) { moves.append(move) }
        }
        return mover.checked(moves)
    }
}

private extension Date.ISO8601FormatStyle {
    /// The day as it was here, not in Greenwich.
    var timeZoneIdentifierless: Self { var style = self; style.timeZone = .current; return style }
}
