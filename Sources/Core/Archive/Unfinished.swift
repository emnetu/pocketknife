import Foundation

/// A note about one job in progress, kept on disk until the job is over. If the app is force quit, the note stays, and the next start knows what to finish or take back.
///
/// The file is locked for as long as the job runs. macOS lets go of the lock however the app ends, so a note that can be locked is one nobody is working on.
final class JobNote {
    struct Entry: Codable {
        enum Act: String, Codable { case away, back }
        let act: Act, name: String
        /// The folder on its way out, or the folder it's coming back into.
        let folder: String
        /// The project's folder itself, by the number the disk gives it, which stays the same when it's moved or renamed.
        var inode: UInt64?
        /// Unfinished pieces that are no use to anyone.
        var pieces: [String] = []
        /// Known once the packed file has been checked.
        var project: ArchivedProject?
        var wasTold = false
    }
    private(set) var entry: Entry
    private let file: URL, handle: Int32

    init(in folder: URL, _ entry: Entry) throws {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("\(UUID().uuidString).json"); self.entry = entry
        handle = Darwin.open(file.path, O_CREAT | O_EXCL | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard handle >= 0 else { throw Problem("There’s no room to note down what’s being done, so nothing was started.") }
        do { try write() } catch { finish(); throw error }
    }
    /// Takes over a note whose job isn't running any more.
    private init?(_ file: URL) {
        let handle = Darwin.open(file.path, O_RDWR | O_CLOEXEC | O_NOFOLLOW)
        guard handle >= 0 else { return nil }
        var info = stat()
        guard flock(handle, LOCK_EX | LOCK_NB) == 0, fstat(handle, &info) == 0, info.st_nlink > 0, info.st_size < 4_000_000 else { close(handle); return nil }
        // A line that was cut short is passed over. The one before it still holds.
        let entry = (try? Data(contentsOf: file))?.split(separator: 10).reversed().lazy.compactMap { try? Archives.reader.decode(Entry.self, from: Data($0)) }.first
        guard let entry else { unlink(file.path); close(handle); return nil }
        self.file = file; self.handle = handle; self.entry = entry
        lseek(handle, 0, SEEK_END)
    }
    deinit { close(handle) }

    static func left(in folder: URL) -> [JobNote] { ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }.compactMap { JobNote($0) } }

    func change(_ edit: (inout Entry) -> Void) throws { edit(&entry); try write() }
    /// The job is over, one way or the other.
    func finish() { unlink(file.path) }
    private func write() throws {
        let line = try [10] + Self.writer.encode(entry) + [10]
        guard line.withUnsafeBytes({ Darwin.write(handle, $0.baseAddress, $0.count) }) == line.count, fsync(handle) == 0 else { throw Problem("There’s no room to note down what’s being done.") }
    }
    private static let writer: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
}

/// What became of a job the app was closed in the middle of.
public struct Interrupted: Equatable, Sendable {
    public enum End: Sendable { case neverLeft, archived, stillArchived, isBack }
    public let name: String, end: End
    /// A finished copy nobody needs went to the Trash.
    public let spare: Bool
    /// A drive that has to be connected before the last of it can be cleared away.
    public let waitingFor: String?
    public var words: String {
        let what = switch end {
        case .neverLeft: "Pocketknife was closed while it was archiving “\(name)”. The project is where it was, and \(spare ? "the spare copy is in the Trash" : "nothing else was kept")."
        case .archived: "Pocketknife was closed just as it finished archiving “\(name)”. The project is archived, and the original went to the Trash."
        case .stillArchived: "Pocketknife was closed while it was bringing back “\(name)”. The project is still archived, and you can restore it again."
        case .isBack: "Pocketknife was closed just as it finished bringing back “\(name)”. The project is back where it belongs."
        }
        return what + (waitingFor.map { " Connect “\($0)” to clear away what’s left there." } ?? "")
    }
}

extension Archives {
    /// Finishes or takes back whatever the app was doing when it was last closed. Does nothing about work that's still running.
    public func finishInterrupted() async -> [Interrupted] {
        await Task.detached(priority: .utility) { JobNote.left(in: list.notes).compactMap { settle($0) } }.value
    }

    private func settle(_ note: JobNote) -> Interrupted? {
        let entry = note.entry
        // Without the drive the project itself was on, there's no telling what happened. The note stays until it's back.
        guard Self.missingDrive(entry.folder) == nil else { return nil }
        // Pieces and archives on a drive that isn't here have to wait, but the rest needn't.
        let missing = (entry.pieces + [entry.project?.archive ?? ""]).lazy.compactMap { Self.missingDrive($0) }.first
        for piece in entry.pieces { Self.clear(piece: piece) }
        var end: Interrupted.End?, spare = false
        switch entry.act {
        case .away:
            var isStill = entry.inode != nil && Self.inode(entry.folder) == entry.inode
            if let project = entry.project {
                let packed = packedFile(of: project), beside = URL(fileURLWithPath: entry.folder).deletingLastPathComponent()
                // Some drives number their folders anew each time they're connected. Then it's the same folder if everything in it is the same.
                if !isStill, let packed, Self.inode(entry.folder) != nil { isStill = (try? Packer.check(packed, against: URL(fileURLWithPath: entry.folder), Tree.read(URL(fileURLWithPath: entry.folder)), halt: Halt()) { _ in }) != nil }
                if isStill {
                    // It never left, so the copy is one too many.
                    if let packed { spare = (try? trash(packed)) != nil }
                    if let stub = stub(of: project, in: beside) { _ = try? trash(stub) }
                    try? list.remove(project.id)
                } else if packed != nil || missing != nil {
                    if !list.all.contains(where: { $0.id == project.id }), let packed { try? list.add(project.kept(at: packed, stub: stub(of: project, in: beside))) }
                    end = .archived
                }
            }
            if isStill { end = .neverLeft }
        case .back:
            guard let project = entry.project else { break }
            if let inode = entry.inode, Self.names(entry.folder).contains(where: { ($0 == project.name || $0.hasPrefix(project.name + " ")) && Self.inode(entry.folder + "/" + $0) == inode }) {
                putAwayCopies(project, archive: URL(fileURLWithPath: project.archive)); end = .isBack
            } else { end = .stillArchived }
        }
        let wasTold = entry.wasTold
        if missing == nil { note.finish() } else { try? note.change { $0.wasTold = true } }
        return wasTold ? nil : end.map { Interrupted(name: entry.name, end: $0, spare: spare, waitingFor: missing) }
    }

    /// The packed file is known by what's in it, because its name may have been given a number after the note was written.
    private func packedFile(of project: ArchivedProject) -> URL? {
        let folder = URL(fileURLWithPath: project.archive).deletingLastPathComponent(), others = Set(list.all.filter { $0.id != project.id }.map(\.archive))
        return Self.names(folder.path).filter { $0.hasPrefix(project.name) && $0.hasSuffix("." + Packer.ending) }.map { folder.appendingPathComponent($0) }
            .first { !others.contains($0.path) && Self.size($0) == project.packed && (try? Packer.hash($0, halt: Halt())) == project.sha256 }
    }
    private func stub(of project: ArchivedProject, in folder: URL) -> URL? {
        Self.names(folder.path).filter { $0.hasPrefix(project.name) && $0.hasSuffix("." + Self.stubEnding) }.map { folder.appendingPathComponent($0) }.first { (try? Self.read(stub: $0))?.id == project.id }
    }
    /// The name of the drive a path is on, if it isn't connected.
    private static func missingDrive(_ path: String) -> String? {
        let parts = path.split(separator: "/")
        return parts.count > 1 && parts[0] == "Volumes" && !FileManager.default.fileExists(atPath: "/Volumes/" + parts[1]) ? String(parts[1]) : nil
    }
    private static func names(_ folder: String) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] }
    static func inode(_ path: String) -> UInt64? { var info = stat(); return lstat(path, &info) == 0 ? info.st_ino : nil }
    /// Only ever one of this app's own hidden files, or a folder macOS gave it to work in.
    private static func clear(piece path: String) {
        var info = stat(); let url = URL(fileURLWithPath: path)
        guard lstat(path, &info) == 0 else { return }
        if info.st_mode & S_IFMT == S_IFREG, url.lastPathComponent.hasPrefix(".") { unlink(path) } else if info.st_mode & S_IFMT == S_IFDIR, url.pathComponents.dropLast().contains("TemporaryItems") { clear(url) }
    }
}
extension ArchivedProject {
    func kept(at file: URL) -> ArchivedProject { kept(at: file, stub: stub.isEmpty ? nil : URL(fileURLWithPath: stub)) }
    func kept(at file: URL, stub: URL?) -> ArchivedProject { ArchivedProject(id: id, name: name, kind: kind, folder: folder, worked: worked, archived: archived, size: size, files: files, place: place, placeName: placeName, archive: file.path, packed: packed, sha256: sha256, holds: holds, stub: stub?.path ?? "") }
}
