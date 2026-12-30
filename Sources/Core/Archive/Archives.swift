import Foundation

/// Somewhere archived projects can be kept.
public struct ArchivePlace: Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case mac, drive, cloud }
    public let kind: Kind, name: String
    /// The folder the archives go in. It's made when the first one arrives.
    public let folder: URL
    public var id: String { folder.path }
    public init(kind: Kind, name: String, folder: URL) { self.kind = kind; self.name = name; self.folder = folder }

    /// This Mac, iCloud Drive when it's on, and every drive that's plugged in and can be written to.
    public static func all(home: URL = .homeDirectory) -> [ArchivePlace] {
        let files = FileManager.default, cloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        var places = [ArchivePlace(kind: .mac, name: "This Mac", folder: home.appendingPathComponent(Archives.folderName, isDirectory: true))]
        if files.ubiquityIdentityToken != nil, files.fileExists(atPath: cloud.path) { places.append(.init(kind: .cloud, name: "iCloud Drive", folder: cloud.appendingPathComponent(Archives.folderName, isDirectory: true))) }
        let keys: Set<URLResourceKey> = [.volumeIsInternalKey, .volumeIsLocalKey, .volumeIsReadOnlyKey, .volumeLocalizedNameKey, .volumeIsRootFileSystemKey]
        for volume in files.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes) ?? [] {
            guard volume.path.hasPrefix("/Volumes/"), let about = try? volume.resourceValues(forKeys: keys), about.volumeIsRootFileSystem != true, about.volumeIsInternal != true, about.volumeIsLocal == true, about.volumeIsReadOnly != true,
                  // Time Machine looks after its own drives.
                  !["Backups.backupdb", ".com.apple.timemachine.donotpresent"].contains(where: { files.fileExists(atPath: volume.path + "/" + $0) }), access(volume.path, W_OK) == 0 else { continue }
            places.append(.init(kind: .drive, name: about.volumeLocalizedName ?? volume.lastPathComponent, folder: volume.appendingPathComponent(Archives.folderName, isDirectory: true)))
        }
        return places
    }
}

/// One project that has been put away. The small file left in its place holds the same words.
public struct ArchivedProject: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID, name: String, kind: Project.Kind
    /// Where it was.
    public let folder: String
    public let worked: Date, archived: Date
    public let size: Int64, files: Int
    public let place: ArchivePlace.Kind, placeName: String
    /// The packed file, its size, and a sum that changes if a single byte does.
    public let archive: String, packed: Int64, sha256: String
    /// The first names in it, so a search can find it.
    public let holds: [String]
    /// Where its small file was put.
    public var stub: String
}

/// What was just archived, for as long as it can simply be undone.
public struct PutAway: Identifiable, Equatable, Sendable {
    public let project: ArchivedProject
    /// The original, now in the Trash.
    public let inTrash: URL
    let inode: UInt64, device: Int32
    public var id: UUID { project.id }
    public var isInTrash: Bool { var info = stat(); return lstat(inTrash.path, &info) == 0 && info.st_ino == inode && info.st_dev == device }
}

/// The list of what's been archived, in one small file on this Mac.
public final class ArchiveList: @unchecked Sendable {
    private let file: URL, lock = NSLock()
    private var kept: [ArchivedProject]
    public init(file: URL = URL.applicationSupportDirectory.appending(path: "Pocketknife/archived.json")) {
        self.file = file
        kept = (try? Data(contentsOf: file)).flatMap { try? Archives.reader.decode([ArchivedProject].self, from: $0) } ?? []
    }
    /// Where jobs in progress are noted.
    var notes: URL { file.deletingLastPathComponent().appendingPathComponent("Archiving", isDirectory: true) }
    /// Newest first.
    public var all: [ArchivedProject] { lock.withLock { kept }.sorted { $0.archived > $1.archived } }
    func add(_ project: ArchivedProject) throws { try change { $0.removeAll { $0.id == project.id }; $0.append(project) } }
    func remove(_ id: UUID) throws { try change { $0.removeAll { $0.id == id } } }
    private func change(_ edit: (inout [ArchivedProject]) -> Void) throws {
        try lock.withLock {
            var next = kept; edit(&next)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Archives.writer.encode(next).write(to: file, options: .atomic)
            kept = next
        }
    }
}

/// Puts whole projects away and brings them back.
///
/// The order is what keeps them safe: pack, read the whole archive back against the original, make sure nothing changed meanwhile,
/// write the stub and the list, and only then move the original to the Trash. Stopping anywhere before the end leaves the project where it was.
/// Being force quit is no different: the note each job keeps lets the next start finish it or take it back.
public struct Archives: Sendable {
    public static let folderName = "Archived Projects", stubEnding = "archived"
    public enum Step: Sendable { case packing, checking, fetching, unpacking }

    public let list: ArchiveList
    /// Told each time a step is over. Only tests listen, to force quit there.
    var reached: @Sendable () -> Void = {}
    let limits: Limits, trash: @Sendable (URL) throws -> URL, open: @Sendable () -> OpenFiles, places: @Sendable () -> [ArchivePlace]
    public init(list: ArchiveList = ArchiveList(), limits: Limits = .standard) { self.init(list: list, limits: limits, places: { ArchivePlace.all() }, trash: { try Self.toTrash($0) }) }
    /// - Parameter trash: only checks change this, so that nothing of theirs ends up in the real Trash.
    public init(list: ArchiveList, limits: Limits, places: @escaping @Sendable () -> [ArchivePlace], open: @escaping @Sendable () -> OpenFiles = { OpenFiles.now() }, trash: @escaping @Sendable (URL) throws -> URL) {
        self.list = list; self.limits = limits; self.places = places; self.open = open; self.trash = trash
    }
    static func toTrash(_ url: URL) throws -> URL {
        var place: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &place)
        guard let place = place as URL? else { throw Problem("macOS wouldn’t move “\(url.lastPathComponent)” to the Trash.") }
        return place
    }
    static let writer: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; return e }()
    static let reader: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    // MARK: Putting away

    public func archive(_ old: OldProject, to place: ArchivePlace, progress: @escaping @Sendable (Step, Double) -> Void = { _, _ in }) async throws -> PutAway {
        let busy = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .suddenTerminationDisabled], reason: "Archiving a project")
        defer { ProcessInfo.processInfo.endActivity(busy) }
        return try await Halt.watching { halt in try put(old, to: place, halt, progress) }
    }

    private func put(_ old: OldProject, to place: ArchivePlace, _ halt: Halt, _ progress: @escaping @Sendable (Step, Double) -> Void) throws -> PutAway {
        let files = FileManager.default, folder = old.url, beside = folder.deletingLastPathComponent()
        try stillFree(folder)
        guard Weight.of(folder, kind: old.project.kind).mark == old.weight.mark else { throw Problem("It changed after you looked. Look again first.") }
        guard !(place.folder.path + "/").hasPrefix(folder.path + "/") else { throw Problem("The archives are kept inside this project, so it can’t go in with them.") }
        let tree = try Tree.read(folder)
        try halt.check()
        do { try files.createDirectory(at: place.folder, withIntermediateDirectories: true) } catch { throw Problem("“\(place.name)” can’t be written to.") }
        let part = place.folder.appendingPathComponent(".packing-\(UUID().uuidString)")
        // Half an archive is this app's own, and no use to anyone. The project hasn't moved.
        defer { unlink(part.path) }
        let id = UUID(), half = beside.appendingPathComponent(".\(id.uuidString).\(Self.stubEnding)")
        let note = try JobNote(in: list.notes, .init(act: .away, name: folder.lastPathComponent, folder: folder.path, inode: tree.items[""]?.inode, pieces: [part.path, half.path]))
        defer { note.finish() }
        Self.sweep(place.folder); reached()
        try Packer.pack(folder, tree, to: part, halt: halt) { progress(.packing, $0) }
        try Packer.check(part, against: folder, tree, halt: halt) { progress(.checking, $0) }
        let sum = try Packer.hash(part, halt: halt), packed = Self.size(part)
        guard try Tree.read(folder) == tree else { throw Problem("Something in it changed while it was being archived, so it was left where it is.") }
        try halt.check()

        // From here on it's a few quick steps, and each is taken back if a later one fails.
        func record(_ archive: URL) -> ArchivedProject {
            ArchivedProject(id: id, name: folder.lastPathComponent, kind: old.project.kind, folder: folder.path, worked: old.weight.worked, archived: .now, size: old.size, files: tree.files,
                            place: place.kind, placeName: place.name, archive: archive.path, packed: packed, sha256: sum, holds: Self.names(tree), stub: "")
        }
        try note.change { $0.project = record(place.folder.appendingPathComponent("\(folder.lastPathComponent).\(Packer.ending)")) }; reached()
        let archive = try Placer.place(part, in: place.folder, name: folder.lastPathComponent, extension: Packer.ending)
        var stub: URL?, listed: UUID?
        func takeBack() { unlink(archive.path); if let stub { unlink(stub.path) }; if let listed { try? list.remove(listed) } }
        do {
            reached()
            var project = record(archive)
            let left = try leave(project, in: beside); stub = left; reached()
            project.stub = left.path
            try list.add(project); listed = project.id; reached()
            try stillFree(folder)
            var info = stat()
            guard lstat(folder.path, &info) == 0, info.st_ino == tree.items[""]?.inode else { throw Problem("It changed while it was being archived, so it was left where it is.") }
            let inTrash: URL
            do { inTrash = try trash(folder) } catch { throw Problem("macOS wouldn’t move the original to the Trash, so nothing was changed.") }
            reached()
            return PutAway(project: project, inTrash: inTrash, inode: info.st_ino, device: info.st_dev)
        } catch { takeBack(); throw error }
    }

    private func stillFree(_ folder: URL) throws {
        if let why = limits.refusal(folder.path, folders: true) ?? ProjectFinder.tied(folder) { throw Problem(why) }
        if let program = open().user(of: folder) { throw Problem("\(program) is using it right now.") }
    }
    /// The names at the top, the ones people would remember. A search for any of them finds the small file.
    private static func names(_ tree: Tree) -> [String] { Array(tree.items.keys.filter { !$0.isEmpty && !$0.contains("/") && !$0.hasPrefix(".") && !Projects.isMadeAgain($0) }.sorted().prefix(60)) }
    static func size(_ url: URL) -> Int64 { var info = stat(); return lstat(url.path, &info) == 0 ? info.st_size : 0 }
    /// Pieces of archives that a crash or a power cut left behind.
    private static func sweep(_ folder: URL) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(".packing-") {
            var info = stat(); let path = folder.path + "/" + name
            if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, Date.now.timeIntervalSince1970 - Double(info.st_mtimespec.tv_sec) > 86_400 { unlink(path) }
        }
    }

    // MARK: The small file left behind

    private struct Stub: Codable { let about: String, project: ArchivedProject }
    private func leave(_ project: ArchivedProject, in folder: URL) throws -> URL {
        let place = switch project.place { case .mac: "on this Mac"; case .cloud: "in iCloud Drive"; case .drive: "on the drive “\(project.placeName)”" }
        let words = "The folder “\(project.name)” was archived by Pocketknife on \(project.archived.formatted(date: .long, time: .omitted)). Open this file to bring it back. Everything in it is packed in one file \(place): \(project.archive). Finder can open that file too, without Pocketknife."
        let part = folder.appendingPathComponent(".\(project.id.uuidString).\(Self.stubEnding)")
        defer { unlink(part.path) }
        do { try Self.writer.encode(Stub(about: words, project: project)).write(to: part, options: .withoutOverwriting) } catch { throw Problem("“\(folder.lastPathComponent)” can’t be written to, so there’d be nothing to find the project by.") }
        reached()
        return try Placer.place(part, in: folder, name: project.name, extension: Self.stubEnding)
    }
    /// Reads a small file someone opened. It may have come from anywhere, so it only ever says what to look for.
    public static func read(stub: URL) throws -> ArchivedProject {
        guard stub.pathExtension.lowercased() == stubEnding, size(stub) < 1_000_000, let data = try? Data(contentsOf: stub), var project = try? reader.decode(Stub.self, from: data).project,
              !project.name.isEmpty, !project.name.contains("/"), ![".", ".."].contains(project.name) else { throw Problem("“\(stub.lastPathComponent)” isn’t an archived project.") }
        project.stub = stub.path
        return project
    }

    // MARK: Taking it back

    /// Right after archiving: the original comes back from the Trash, and the packed copy goes there instead.
    public func undo(_ done: PutAway) throws {
        let folder = URL(fileURLWithPath: done.project.folder, isDirectory: true)
        guard done.isInTrash else { throw Problem("The original has left the Trash. Use Restore instead.") }
        // Without a note it can still be undone, only not tidied up after being force quit.
        let note = try? JobNote(in: list.notes, .init(act: .back, name: done.project.name, folder: folder.deletingLastPathComponent().path, inode: done.inode, project: done.project))
        defer { note?.finish() }
        reached()
        guard Mover.rename(done.inTrash, folder) == 0 else { throw Problem("Something else is called “\(folder.lastPathComponent)” there now, so the original stays in the Trash. The archive is untouched.") }
        reached()
        putAwayCopies(done.project, archive: URL(fileURLWithPath: done.project.archive))
    }

    /// Deletes originals that this put in the Trash. The app asks separately before calling it. The archive is read through once more first, because from then on it's the only copy.
    public func deleteOriginal(_ done: PutAway) async throws {
        try await Halt.watching { halt in
            guard done.isInTrash else { throw Problem("The original has already left the Trash.") }
            guard let archive = find(done.project), try Packer.hash(archive, halt: halt) == done.project.sha256 else { throw Problem("The archive of “\(done.project.name)” can’t be read just now, so the original stays in the Trash.") }
            do { try FileManager.default.removeItem(at: done.inTrash) } catch { throw Problem("macOS wouldn’t delete all of “\(done.project.name)”. What’s left is in the Trash.") }
        }
    }

    /// Where the packed file is now, if it can be reached.
    public func find(_ project: ArchivedProject) -> URL? {
        let was = URL(fileURLWithPath: project.archive)
        return ([was] + places().map { $0.folder.appendingPathComponent(was.lastPathComponent) }).first { Self.size($0) == project.packed }
    }
    /// What to do when it can't be.
    public static func missing(_ project: ArchivedProject) -> String {
        switch project.place {
        case .drive: "Connect the drive “\(project.placeName)” to restore it."
        case .cloud: "It isn’t in iCloud Drive where it was put. If you moved it, choose it yourself."
        case .mac: "The packed file isn’t where it was put. If you moved it, choose it yourself."
        }
    }

    /// Unpacks a project beside its small file, or where it used to be, and checks every byte before calling it done.
    /// The archive and the small file then go to the Trash.
    public func restore(_ project: ArchivedProject, from chosen: URL? = nil, progress: @escaping @Sendable (Step, Double) -> Void = { _, _ in }) async throws -> URL {
        let busy = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .suddenTerminationDisabled], reason: "Restoring a project")
        defer { ProcessInfo.processInfo.endActivity(busy) }
        guard let archive = chosen ?? find(project) else { throw Problem(Self.missing(project)) }
        try await Self.fetch(archive) { progress(.fetching, $0) }
        return try await Halt.watching { halt in try bring(project, archive, halt, progress) }
    }

    private func bring(_ project: ArchivedProject, _ archive: URL, _ halt: Halt, _ progress: @escaping @Sendable (Step, Double) -> Void) throws -> URL {
        let files = FileManager.default, home = files.fileExists(atPath: project.stub) ? URL(fileURLWithPath: project.stub).deletingLastPathComponent() : URL(fileURLWithPath: project.folder).deletingLastPathComponent()
        if !files.fileExists(atPath: home.path) {
            guard limits.refusal(into: Self.nearest(home)) == nil, (try? files.createDirectory(at: home, withIntermediateDirectories: true)) != nil else { throw Problem("The folder it was in is gone. Move its “.\(Self.stubEnding)” file where you want the project, and open that.") }
        }
        if let why = limits.refusal(into: home) { throw Problem(why) }
        guard try Packer.hash(archive, halt: halt) == project.sha256 else { throw Problem(archive.path == project.archive ? "The archive isn’t the same as when it was made, so it may be damaged. It was left as it is." : "That isn’t the archive of “\(project.name)”, or it’s damaged.") }
        if let room = Packer.room(at: home), room < project.size + Packer.spare { throw Problem("It needs \(project.size.formatted(.byteCount(style: .file))), and there isn’t enough room on this disk.") }
        let space = try Placer.workspace(near: home)
        defer { Self.clear(space) }
        let made = space.appendingPathComponent("project", isDirectory: true)
        let note = try JobNote(in: list.notes, .init(act: .back, name: project.name, folder: home.path, pieces: [space.path], project: project.kept(at: archive)))
        defer { note.finish() }
        reached()
        try Packer.unpack(archive, to: made, expecting: project.size, halt: halt) { progress(.unpacking, $0) }
        try Packer.check(archive, against: made, Tree.read(made), details: false, halt: halt) { progress(.checking, $0) }
        // An archive that was downloaded keeps macOS's warning on what comes out of it.
        try Unzip.passOnWarning(from: archive, to: made)
        try halt.check()
        try note.change { $0.inode = Self.inode(made.path) }; reached()
        let back = try Placer.place(made, in: home, name: project.name, extension: ""); reached()
        putAwayCopies(project, archive: archive)
        return back
    }

    /// Nothing is lost if one of these stays behind, so that isn't an error.
    func putAwayCopies(_ project: ArchivedProject, archive: URL) {
        if Self.size(archive) == project.packed { _ = try? trash(archive) }
        reached()
        let stub = URL(fileURLWithPath: project.stub)
        if (try? Self.read(stub: stub))?.id == project.id { _ = try? trash(stub) }
        reached()
        try? list.remove(project.id); reached()
    }
    private static func nearest(_ folder: URL) -> URL { var at = folder; while at.path != "/", !FileManager.default.fileExists(atPath: at.path) { at.deleteLastPathComponent() }; return at }
    /// Half an unpacked project can hold locked files, read-only folders and access rules against deleting, so those come off first.
    static func clear(_ space: URL) {
        if (try? FileManager.default.removeItem(at: space)) != nil { return }
        func loosen(_ path: String) {
            lchflags(path, 0)
            if let none = acl_init(0) { acl_set_link_np(path, ACL_TYPE_EXTENDED, none); acl_free(UnsafeMutableRawPointer(none)) }
            var info = stat(); if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { chmod(path, 0o700) }
        }
        loosen(space.path)
        // Each folder is opened up before what's in it is looked at.
        var folders = [space.path]
        while let folder = folders.popLast() {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
                let path = folder + "/" + name; loosen(path)
                var info = stat(); if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { folders.append(path) }
            }
        }
        try? FileManager.default.removeItem(at: space)
    }

    // MARK: iCloud

    /// Waits for a file that's only in iCloud to arrive.
    private static func fetch(_ file: URL, _ progress: @Sendable (Double) -> Void) async throws {
        func isHere() -> Bool { var info = stat(); return lstat(file.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) == 0 }
        if isHere() { return }
        progress(0)
        do { try FileManager.default.startDownloadingUbiquitousItem(at: file) } catch { throw Problem("iCloud couldn’t start the download. Check the connection and try again.") }
        while !isHere() { try await Task.sleep(for: .milliseconds(500)) }
    }
    /// Whether the packed file is safely in iCloud and still takes up room here too.
    public func canLeaveThisMac(_ project: ArchivedProject) -> Bool {
        guard project.place == .cloud, let file = find(project) else { return false }
        var info = stat()
        let about = try? file.resourceValues(forKeys: [.ubiquitousItemIsUploadedKey, .ubiquitousItemIsUploadingKey])
        return lstat(file.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) == 0 && about?.ubiquitousItemIsUploaded == true && about?.ubiquitousItemIsUploading != true
    }
    /// The same as Remove Download in Finder: it stays in iCloud and gives its room here back.
    public func leaveThisMac(_ project: ArchivedProject) throws {
        guard canLeaveThisMac(project), let file = find(project) else { throw Problem("It hasn’t finished going to iCloud yet.") }
        do { try FileManager.default.evictUbiquitousItem(at: file) } catch { throw Problem("macOS wouldn’t remove the copy on this Mac. Try Remove Download in Finder.") }
    }
}
