import Foundation
import Registry

@MainActor
public final class Job: ObservableObject, Identifiable {
    public enum State: Equatable { case waiting, running, done, failed(String), cancelled, undone }

    public let id = UUID()
    public let tool: Tool
    public let inputs: [URL]
    public let settings: SettingValues
    public let destination: Destination
    public let created = Date()
    @Published public internal(set) var state = State.waiting
    @Published public internal(set) var progress = 0.0
    @Published public internal(set) var outputs: [Output] = []
    /// What else changed in each result, when that isn't plain from the file.
    public internal(set) var notes: [String] = []
    /// The smallest target that would work, in megabytes, when the one asked for couldn't be reached.
    public internal(set) var least: Double?
    var task: Task<Void, Never>?

    init(tool: Tool, inputs: [URL], settings: SettingValues, destination: Destination) {
        self.tool = tool; self.inputs = inputs; self.settings = settings; self.destination = destination
    }

    public var isActive: Bool { state == .waiting || state == .running }
    public var canUndo: Bool { state == .done && outputs.contains(where: \.isStillThere) }
}

/// Runs jobs a few at a time. They carry on whatever screen is open.
@MainActor
public final class JobQueue: ObservableObject {
    @Published public private(set) var jobs: [Job] = []
    public var onFinish: ((Job) -> Void)?
    public var onUndo: ((Job) -> Void)?
    #if DEBUG
    /// Seconds each job takes at the least, so a picture can be taken of one under way.
    public static var pace = 0.0
    #endif
    private let limit: Int

    public init(limit: Int = 2) { self.limit = limit }

    @discardableResult
    public func add(_ tool: Tool, inputs: [URL], settings: SettingValues = [:], destination: Destination) throws -> Job {
        let settings = try tool.checked(settings)
        guard Engines.engine(for: tool) != nil else { throw Problem("\(tool.name) isn't ready yet.") }
        // The recorder saves its own recordings, which no other tool or menu should offer to open.
        let fits = tool.engine == .recorder ? inputs.count == 1 && (try? Recording(opening: inputs[0])) != nil : tool.takes(inputs.map(FileKind.init(url:)))
        guard fits else { throw Problem("\(tool.name) can't use these files.") }
        let job = Job(tool: tool, inputs: inputs, settings: settings, destination: destination)
        jobs.insert(job, at: 0)
        startNext()
        return job
    }

    public func cancel(_ job: Job) {
        guard job.isActive else { return }
        job.state = .cancelled
        job.task?.cancel()
        startNext()
    }

    /// Takes back only what the job made. The originals were never touched.
    public func undo(_ job: Job) throws {
        guard job.state == .done else { return }
        for output in job.outputs { try output.trash() }
        job.state = .undone
        onUndo?(job)
    }

    public func clearFinished() { jobs.removeAll { !$0.isActive } }

    private func startNext() {
        while jobs.filter({ $0.state == .running }).count < limit, let job = jobs.last(where: { $0.state == .waiting }) {
            job.state = .running
            job.task = Task { [weak self] in
                await Self.perform(job)
                self?.onFinish?(job)
                self?.startNext()
            }
        }
    }

    private static func perform(_ job: Job) async {
        var workspace: URL?
        defer { if let workspace { try? FileManager.default.removeItem(at: workspace) } }
        do {
            guard let engine = Engines.engine(for: job.tool), let first = job.inputs.first else { throw Problem("There's nothing to work on.") }
            let home: URL = if case .folder(let folder) = job.destination { folder } else { first.deletingLastPathComponent() }
            if case .folder = job.destination { try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true) }
            let space = try Placer.workspace(near: home)
            workspace = space
            let work = Work(inputs: job.inputs, settings: job.settings, workspace: space) { value in
                Task { @MainActor in if job.state == .running { job.progress = max(job.progress, value) } }
            }
            #if DEBUG
            if pace > 0 { for step in 1...24 { job.progress = Double(step) / 26; try await Task.sleep(for: .seconds(pace / 24)) } }
            #endif
            let made = try await engine.run(work)
            try Task.checkCancellation()
            var outputs: [Output] = []
            for item in made {
                let folder: URL = if case .folder(let folder) = job.destination { folder } else { item.original.deletingLastPathComponent() }
                outputs.append(try Output(Placer.place(item.file, in: folder, name: item.name, extension: item.file.pathExtension)))
                job.outputs = outputs
            }
            job.notes = made.compactMap(\.note)
            job.progress = 1
            job.state = .done
        } catch {
            guard job.state != .cancelled else { return }
            job.least = (error as? CantReach)?.least
            job.state = error is CancellationError ? .cancelled : .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }
}
