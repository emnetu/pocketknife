import Foundation

/// Carries out a plan someone has seen and confirmed. Every step is checked again right before it happens, and written down so it can be undone.
public struct Organizer: Sendable {
    public struct Skipped: Identifiable, Equatable, Sendable { public let id: Int, name: String, why: String }
    public struct Result: Sendable {
        public internal(set) var moved = 0, made = 0, emptied = 0
        public internal(set) var skipped: [Skipped] = []
        /// Nil when nothing was moved at all.
        public internal(set) var record: MoveRecord?
    }
    public static let tool = "organize-mac"

    let map: FolderMap, logs: URL, open: @Sendable () -> OpenFiles, trash: (@Sendable (URL) throws -> URL)?
    /// - Parameter open: who has files open. Only tests change this, and the Trash.
    public init(_ map: FolderMap, logs: URL = MoveLog.place, open: @escaping @Sendable () -> OpenFiles = { OpenFiles.now() }, trash: (@Sendable (URL) throws -> URL)? = nil) { self.map = map; self.logs = logs; self.open = open; self.trash = trash }

    public func apply(_ settled: Settled, progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }, stop: @escaping @Sendable () -> Bool = { false }) async throws -> Result {
        try await Task.detached(priority: .userInitiated) {
            var result = Result(), live = LiveTree(map), looked = Date.distantPast, users = open(), didStop = false
            let log = try MoveLog(tool: Self.tool, title: map.isHome ? "Home" : map.root.lastPathComponent, in: logs, limits: map.limits, trash: trash)
            func skip(_ id: Int, _ why: String) { result.skipped.append(.init(id: id, name: settled.nodes[id]?.name ?? "", why: why)) }
            for (i, step) in settled.steps.enumerated() {
                progress(i, settled.steps.count)
                if !didStop, stop() { didStop = true }
                switch step {
                case .make(let id):
                    guard !didStop, let node = settled.nodes[id], let parent = node.parent, let folder = live.url(parent) else { continue }
                    let url = folder.appendingPathComponent(node.name)
                    do { try log.make(folder: url); _ = live.make(id, node.name, in: parent); result.made += 1 } catch { skip(id, error.localizedDescription) }
                case .move(let id):
                    if didStop { skip(id, "You stopped before its turn."); continue }
                    guard let node = settled.nodes[id], let parent = node.parent, let from = live.url(id) else { skip(id, "It can’t be found."); continue }
                    guard let folder = live.url(parent) else { skip(id, "The folder it would go to couldn’t be made."); continue }
                    // Something that stayed behind can still hold the name.
                    guard live.isFree(node.name, in: parent, for: id) else { skip(id, "That name is taken."); continue }
                    // A folder this plan already changed no longer looks the way it was read, and that's fine. Anything else has to.
                    if !live.touched.contains(id), !map.isUnchanged(id, at: from) { skip(id, "It changed after you looked at the plan."); continue }
                    if -looked.timeIntervalSinceNow > 0.5 { users = open(); looked = .now }
                    if let program = users.user(of: from) { skip(id, "\(program) is using it."); continue }
                    do { try log.move(from, to: folder.appendingPathComponent(node.name)); _ = live.move(id, node.name, to: parent); result.moved += 1 } catch { skip(id, error.localizedDescription) }
                case .empty(let id):
                    guard !didStop, let url = live.url(id) else { continue }
                    // If something in it had to stay, so does the folder. That was already said about the thing itself.
                    guard MoveLog.isEmpty(url) else { continue }
                    do { try log.putAway(empty: url); _ = live.empty(id); result.emptied += 1 } catch { skip(id, error.localizedDescription) }
                }
            }
            progress(settled.steps.count, settled.steps.count)
            let record = log.finish()
            if result.moved + result.made + result.emptied == 0 { record.forget() } else { result.record = record }
            return result
        }.value
    }

    /// The last time this was done and not undone, from the last 90 days. Older lists are forgotten.
    public static func last(in logs: URL = MoveLog.place, now: Date = .now) -> MoveRecord? {
        let all = MoveRecord.all(tool: tool, in: logs)
        for old in all where now.timeIntervalSince(old.date) > 90 * 86_400 { old.forget() }
        return all.first { !$0.isUndone && now.timeIntervalSince($0.date) <= 90 * 86_400 }
    }
}
