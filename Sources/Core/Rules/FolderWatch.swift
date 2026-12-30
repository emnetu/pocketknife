import CoreServices
import Foundation

/// Hears from macOS when something lands in a folder or leaves it. Nothing is polled, and nothing in the folder is opened.
final class FolderWatch: @unchecked Sendable {
    private let changed: @Sendable () -> Void, queue = DispatchQueue(label: "folder-watch", qos: .utility), lock = NSLock()
    private var stream: FSEventStreamRef?, folders: [String] = []
    init(_ changed: @escaping @Sendable () -> Void) { self.changed = changed }
    deinit { end() }

    /// Watches exactly these from now on. An empty list stops it.
    func watch(_ urls: [URL]) {
        let paths = Set(urls.map { Self.real($0.path) }).sorted()
        lock.lock(); defer { lock.unlock() }
        guard paths != folders else { return }
        end(); folders = paths
        guard !paths.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let heard: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watch = Unmanaged<FolderWatch>.fromOpaque(info).takeUnretainedValue()
            let names = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            let unsure = (0..<count).contains { flags[$0] & UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged) != 0 }
            watch.hear(names, unsure)
        }
        // A second of quiet, so a folder that fills up is one event and not a thousand.
        guard let made = FSEventStreamCreate(nil, heard, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1, FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)) else { folders = []; return }
        FSEventStreamSetDispatchQueue(made, queue); FSEventStreamStart(made); stream = made
    }
    func stop() { watch([]) }

    /// Work deep inside a project isn't an arrival. Only the folder's own list of names counts.
    private func hear(_ paths: [String], _ unsure: Bool) {
        let mine = lock.withLock { folders }
        if unsure || paths.contains(where: { path in mine.contains(path.hasSuffix("/") ? String(path.dropLast()) : path) }) { changed() }
    }
    private func end() { if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }; stream = nil }
    private static func real(_ path: String) -> String { guard let found = realpath(path, nil) else { return path }; defer { free(found) }; return String(cString: found) }
}
