import CryptoKit
import Foundation
import Registry

/// Models on this Mac: downloading, checking, and removing them. Nothing is fetched until someone presses Download.
@MainActor
public final class ModelStore: ObservableObject {
    public enum State: Equatable, Sendable {
        case absent, downloading(Double), paused(Double), checking, ready, failed(String)
    }
    public static let shared = ModelStore()
    /// Where downloaded models live. Checks point it somewhere else.
    nonisolated(unsafe) public static var place: URL?
    nonisolated static var usual: URL { place ?? CLI.support.appendingPathComponent("Models", isDirectory: true) }

    @Published public private(set) var states: [String: State] = [:]
    /// Models from links people pasted.
    @Published public private(set) var added: [UpscaleModel] = []
    public var all: [UpscaleModel] { UpscaleModel.curated + added }
    private var tasks: [String: Task<Void, Never>] = [:]
    private let folder: URL, configuration: URLSessionConfiguration

    public init(folder: URL? = nil, configuration: URLSessionConfiguration = .ephemeral) {
        self.folder = folder ?? Self.usual; self.configuration = configuration
        added = AddedModels.saved(in: self.folder)
        for model in all { states[model.id] = found(model) }
    }

    public func state(_ model: UpscaleModel) -> State { states[model.id] ?? found(model) }

    /// Puts a model someone found on the list. Downloading it is a separate step.
    public func add(_ model: UpscaleModel) throws {
        guard model.isAdded, !added.contains(where: { $0.id == model.id }) else { return }
        try AddedModels.save(added + [model], in: folder); added.append(model); states[model.id] = found(model)
    }

    /// Where a model's files are, for the helper. Throws if it isn't here yet.
    public nonisolated static func files(_ model: UpscaleModel, in folder: URL? = nil) throws -> [String: [String]] {
        var result: [String: [String]] = [:]
        for file in model.files {
            let url = file.address == nil ? Helper.upscaler.appendingPathComponent(file.name) : (folder ?? usual).appendingPathComponent(model.id).appendingPathComponent(file.name)
            guard size(url) == file.bytes else {
                throw Problem(file.address == nil ? "The Fast model is missing from the app. Download the app again." : "\(model.name) isn't on this Mac yet. Open Upscale Image to download it.")
            }
            result[file.role, default: []].append(url.path)
        }
        return result
    }

    public func download(_ model: UpscaleModel) {
        guard tasks[model.id] == nil, state(model) != .ready, !model.isBuiltIn else { return }
        let home = home(model), had = have(model)
        let free = (try? folder.deletingLastPathComponent().deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        guard free > model.bytes - had + 1_000_000_000 else {
            states[model.id] = .failed("\(model.name) needs \(Self.text(model.bytes - had)) and this Mac has \(Self.text(free)) free. Make some room first."); return
        }
        states[model.id] = .downloading(Double(had) / Double(model.bytes))
        let configuration = configuration
        tasks[model.id] = Task { [weak self] in
            var end: State
            do {
                try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
                var done: Int64 = 0
                for file in model.files {
                    let place = home.appendingPathComponent(file.name), part = place.appendingPathExtension("part"), before = done
                    if Self.size(place) != file.bytes {
                        try await Fetch(file, to: part, configuration: configuration) { got in
                            Task { @MainActor in if case .downloading(let old) = self?.states[model.id] { self?.states[model.id] = .downloading(max(old, Double(before + got) / Double(model.bytes))) } }
                        }.run()
                        self?.states[model.id] = .checking
                        guard try await Self.checksum(part) == file.sha256 else {
                            try? FileManager.default.removeItem(at: part)
                            throw Problem("A file arrived damaged, so it wasn't kept. Try the download again.")
                        }
                        try Task.checkCancellation()
                        try? FileManager.default.removeItem(at: place)
                        try FileManager.default.moveItem(at: part, to: place)
                    }
                    done += file.bytes
                    self?.states[model.id] = .downloading(Double(done) / Double(model.bytes))
                }
                // What was promised before the download has to be what arrived.
                if model.isAdded { try AddedModels.check(model, in: home) }
                end = .ready
            } catch {
                let stopped = error is CancellationError || (error as? URLError)?.code == .cancelled
                end = stopped ? .paused(0) : .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
            guard let self else { return }
            self.tasks[model.id] = nil
            if case .paused = end { end = self.found(model) }
            self.states[model.id] = end
        }
    }

    /// Stops a download and keeps what has arrived, so it can carry on later, even after a restart.
    public func cancel(_ model: UpscaleModel) { tasks[model.id]?.cancel() }

    /// Moves a model to the Trash, or clears what is left of a stopped download.
    public func delete(_ model: UpscaleModel) async throws {
        guard !model.isBuiltIn else { return }
        if let task = tasks[model.id] { task.cancel(); await task.value }
        let home = home(model), files = (try? FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)) ?? []
        // Half a download is no use to anyone. It is the app's own, and can be fetched again.
        for file in files where file.pathExtension == "part" { try FileManager.default.removeItem(at: file) }
        if files.contains(where: { $0.pathExtension != "part" }) { try FileManager.default.trashItem(at: home, resultingItemURL: nil) }
        states[model.id] = .absent
        if model.isAdded { added.removeAll { $0.id == model.id }; try AddedModels.save(added, in: folder) }
    }

    /// Waits for a download to end. Used by tests.
    func settle(_ model: UpscaleModel) async { await tasks[model.id]?.value }

    private func home(_ model: UpscaleModel) -> URL { folder.appendingPathComponent(model.id, isDirectory: true) }
    private func have(_ model: UpscaleModel) -> Int64 {
        model.files.reduce(0) { sum, file in
            let place = home(model).appendingPathComponent(file.name)
            return sum + (Self.size(place) ?? min(Self.size(place.appendingPathExtension("part")) ?? 0, file.bytes))
        }
    }
    private func found(_ model: UpscaleModel) -> State {
        if (try? Self.files(model, in: folder)) != nil { return .ready }
        if model.isBuiltIn { return .failed("The Fast model is missing from the app. Download the app again.") }
        let had = have(model)
        return had > 0 ? .paused(Double(had) / Double(model.bytes)) : .absent
    }
    nonisolated static func size(_ url: URL) -> Int64? { (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value }
    nonisolated static func text(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    nonisolated static func checksum(_ url: URL) async throws -> String {
        try await Task.detached {
            let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
            var sum = SHA256()
            while let piece = try file.read(upToCount: 8_000_000), !piece.isEmpty { sum.update(data: piece) }
            return sum.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }
}

/// Fetches one file, carrying on from whatever is already there.
private final class Fetch: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let file: UpscaleModel.File, part: URL, configuration: URLSessionConfiguration, progress: @Sendable (Int64) -> Void
    private var have: Int64 = 0, told: Int64 = 0, out: FileHandle?, problem: Error?
    private var done: CheckedContinuation<Void, Error>?

    init(_ file: UpscaleModel.File, to part: URL, configuration: URLSessionConfiguration, progress: @escaping @Sendable (Int64) -> Void) {
        self.file = file; self.part = part; self.configuration = configuration; self.progress = progress
    }

    func run() async throws {
        have = ModelStore.size(part) ?? 0
        if have > file.bytes { try FileManager.default.removeItem(at: part); have = 0 }
        if have == file.bytes { return }
        if have == 0 { FileManager.default.createFile(atPath: part.path, contents: nil) }
        out = try FileHandle(forWritingTo: part)
        try out?.seekToEnd()
        defer { try? out?.close() }
        guard let address = file.address, address.scheme == "https" else { throw Problem("This model has no safe address to download from.") }
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: request(address))
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done = $0; task.resume() }
        } onCancel: { task.cancel() }
        guard have == file.bytes else { throw Problem("The download stopped early. Press Resume to carry on.") }
    }

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 60)
        // Compressed on the way, the byte counts wouldn't match the file.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if have > 0 { request.setValue("bytes=\(have)-", forHTTPHeaderField: "Range") }
        return request
    }

    /// The model site hands over to a storage server, which has to be told where to carry on from too.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = newRequest.url, url.scheme == "https" else { return completionHandler(nil) }
        completionHandler(request(url))
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let http = response as? HTTPURLResponse
        do {
            switch http?.statusCode ?? 0 {
            case 206 where http?.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes \(have)-") == true: break
            // It sent the whole file, so start over.
            case 200: try out?.truncate(atOffset: 0); have = 0; told = 0
            case 404: throw Problem("This model is no longer at its address.")
            case let code: throw Problem("The download server answered with an error (\(code)). Try again later.")
            }
            completionHandler(.allow)
        } catch { problem = error; completionHandler(.cancel) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            // The start of the wrong file is no use, however much of it there is.
            guard have + Int64(data.count) <= file.bytes else { try out?.truncate(atOffset: 0); throw Problem("The file at this address isn't the one expected, so it wasn't kept.") }
            try out?.write(contentsOf: data)
            have += Int64(data.count)
            if have - told > file.bytes / 500 || have == file.bytes { told = have; progress(have) }
        } catch { problem = error; dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = problem ?? error { done?.resume(throwing: error) } else { done?.resume() }
        done = nil
    }
}
