import Foundation
import Registry

/// What was made on this Mac over the last three months, kept in one small file here and nowhere else. It holds names and sizes, never what's in a file.
@MainActor public final class History: ObservableObject {
    public struct Record: Codable, Identifiable, Equatable, Sendable {
        public let id: UUID, tool: String, name: String, date: Date, before: Int64, after: Int64
        public let outputs: [Output]
        public init(id: UUID = UUID(), tool: String, name: String, date: Date, before: Int64, after: Int64, outputs: [Output]) { self.id = id; self.tool = tool; self.name = name; self.date = date; self.before = before; self.after = after; self.outputs = outputs }
        public var saved: Int64 { before > 0 ? max(0, before - after) : 0 }
        public var isStillThere: Bool { outputs.contains(where: \.isStillThere) }
    }
    @Published public private(set) var records: [Record]
    private let file: URL?
    static let days = 90.0, most = 1_000

    /// With no file it lasts as long as the app is open.
    public init(file: URL?, now: Date = .now) {
        self.file = file
        let kept = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([Record].self, from: $0) } ?? []
        records = kept.filter { $0.date > now - Self.days * 86_400 }
    }
    public func add(_ job: Job) {
        guard job.state == .done, !job.outputs.isEmpty, !records.contains(where: { $0.id == job.id }) else { return }
        add(Record(id: job.id, tool: job.tool.id, name: job.outputs.count == 1 ? job.outputs[0].url.lastPathComponent : job.inputs.count == 1 ? job.inputs[0].lastPathComponent : "\(job.inputs.count) files", date: .now, before: job.inputs.reduce(0) { $0 + Self.size($1) }, after: job.outputs.reduce(0) { $0 + Self.size($1.url) }, outputs: job.outputs))
    }
    public func add(_ record: Record) { records = Array(([record] + records).sorted { $0.date > $1.date }.prefix(Self.most)); save() }
    /// What was undone wasn't made, so it isn't counted.
    public func forget(_ id: UUID) { records.removeAll { $0.id == id }; save() }
    public func undo(_ record: Record) throws { for output in record.outputs { try output.trash() }; forget(record.id) }
    /// Forgets the list. The files stay where they are.
    public func clear() { records = []; save() }

    public func since(_ date: Date) -> [Record] { records.filter { $0.date >= date } }

    private func save() {
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if records.isEmpty { try? FileManager.default.removeItem(at: file) } else if let data = try? JSONEncoder().encode(records) { try? data.write(to: file, options: .atomic) }
    }
    private static func size(_ url: URL) -> Int64 { Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
}
