import Darwin
import Foundation

/// Which of this person's programs have a file open, or are working inside a folder, right now.
public struct OpenFiles: Sendable {
    /// Path, then the program.
    let paths: [(path: String, program: String)]

    /// These look at everything in passing, and nothing of theirs breaks when a file moves.
    private static let passing: Set<String> = ["mds", "mds_stores", "mdworker", "mdworker_shared", "mdbulkimport", "Finder", "QuickLookUIService", "quicklookd", "com.apple.quicklook.ThumbnailsAgent", "fseventsd", "bird", "cloudd", "fileproviderd", "backupd", "revisiond", "photoanalysisd", "mediaanalysisd", "corespotlightd"]

    public static func now() -> OpenFiles {
        var found: [(String, String)] = [], ids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = Int(proc_listallpids(&ids, Int32(ids.count * MemoryLayout<pid_t>.stride)))
        for id in ids.prefix(max(0, count)) where id > 0 && id != getpid() {
            var name = [CChar](repeating: 0, count: 256); proc_name(id, &name, 256)
            let program = String(cString: name)
            if passing.contains(program) { continue }
            // Where it's working, as with a shell or a development server.
            var place = proc_vnodepathinfo(), size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
            if proc_pidinfo(id, PROC_PIDVNODEPATHINFO, 0, &place, size) == size { found.append((text(place.pvi_cdir.vip_path), program)) }
            let room = proc_pidinfo(id, PROC_PIDLISTFDS, 0, nil, 0)
            guard room > 0 else { continue }
            var files = [proc_fdinfo](repeating: .init(), count: Int(room) / MemoryLayout<proc_fdinfo>.stride + 8)
            let got = proc_pidinfo(id, PROC_PIDLISTFDS, 0, &files, Int32(files.count * MemoryLayout<proc_fdinfo>.stride))
            for file in files.prefix(max(0, Int(got)) / MemoryLayout<proc_fdinfo>.stride) where file.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var info = vnode_fdinfowithpath()
                size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
                if proc_pidfdinfo(id, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size { found.append((text(info.pvip.vip_path), program)) }
            }
        }
        return OpenFiles(paths: found.filter { !$0.0.isEmpty })
    }

    /// The program using this file, or anything in this folder.
    public func user(of url: URL) -> String? {
        let path = Self.real(url.path)
        return paths.first { $0.path == path || $0.path.hasPrefix(path + "/") }?.program
    }

    private static func real(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
    private static func text<T>(_ letters: T) -> String { withUnsafeBytes(of: letters) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
}
