import Foundation
import Synchronization

/// The app's own copy of yt-dlp, and of Deno, which yt-dlp needs for some sites. Both are fetched from their makers' release pages,
/// only when someone presses the button for it. A copy the person installed themselves is never touched.
public enum Downloader {
    public struct Program: Sendable {
        /// `latest` leads to a page whose address ends in the newest version. `files` holds a folder for each version.
        let id: String, latest: URL, files: URL, file: String, sums: String, name: String
        init(id: String, latest: URL, files: URL, file: String, sums: String, name: String) { self.id = id; self.latest = latest; self.files = files; self.file = file; self.sums = sums; self.name = name }
        init(id: String, project: String, file: String, sums: String, name: String) {
            let home = URL(string: "https://github.com/\(project)/releases")!
            self.init(id: id, latest: home.appendingPathComponent("latest"), files: home.appendingPathComponent("download"), file: file, sums: sums, name: name)
        }
    }
    public struct Copy: Equatable, Sendable { public let program: URL, version: String }

    #if arch(arm64)
    private static let denoFile = "deno-aarch64-apple-darwin.zip"
    #else
    private static let denoFile = "deno-x86_64-apple-darwin.zip"
    #endif
    /// Checks point these somewhere else.
    nonisolated(unsafe) public static var ytdlp = Program(id: "yt-dlp", project: "yt-dlp/yt-dlp", file: "yt-dlp_macos.zip", sums: "SHA2-256SUMS", name: "yt-dlp_macos")
    nonisolated(unsafe) public static var deno = Program(id: "deno", project: "denoland/deno", file: denoFile, sums: denoFile + ".sha256sum", name: "deno")
    nonisolated(unsafe) public static var place: URL = CLI.support.appendingPathComponent("Downloader", isDirectory: true)
    /// Where people's own copy of yt-dlp usually is.
    nonisolated(unsafe) public static var installed = ["/opt/homebrew/bin", "/usr/local/bin", URL.homeDirectory.path + "/.local/bin", "/opt/local/bin"].map { URL(fileURLWithPath: $0 + "/yt-dlp") }

    /// For checks: programs that come from a site on this Mac.
    public static func standIn(_ id: String, at site: URL, version: String) -> Program {
        let files = site.appendingPathComponent(id)
        return Program(id: id, latest: files.appendingPathComponent(version), files: files, file: id + ".zip", sums: "SUMS", name: id)
    }

    /// The app's own copy, if it has one.
    public static func own(_ program: Program) -> Copy? {
        let folders = (try? FileManager.default.contentsOfDirectory(at: home(program), includingPropertiesForKeys: nil)) ?? []
        return folders.map { Copy(program: $0.appendingPathComponent(program.name), version: $0.lastPathComponent) }
            .filter { isVersion($0.version) && FileManager.default.isExecutableFile(atPath: $0.program.path) }
            .max { $0.version.compare($1.version, options: .numeric) == .orderedAscending }
    }

    /// Fetches whatever is newer than the app's own copy. False if there was nothing newer.
    public static func update(progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Bool {
        var fetched = false
        // Deno first, so there's never a yt-dlp here without it.
        for (program, from, share) in [(deno, 0.0, 0.42), (ytdlp, 0.42, 0.58)] {
            let version = try await newest(program)
            if own(program)?.version != version { try await fetch(program, version) { progress(from + share * $0) }; fetched = true }
            progress(from + share)
        }
        return fetched
    }

    private static func home(_ program: Program) -> URL { place.appendingPathComponent(program.id, isDirectory: true) }
    private static func isVersion(_ text: String) -> Bool { text.wholeMatch(of: #/v?[0-9]+(\.[0-9]+)+/#) != nil }
    private static let unreachable = Problem("The newest downloader couldn't be fetched. Check your connection and try again.")

    private static func newest(_ program: Program) async throws -> String {
        var request = URLRequest(url: program.latest, timeoutInterval: 30); request.httpMethod = "HEAD"
        let (_, answer) = try await ask(request)
        guard let version = answer.url?.lastPathComponent, isVersion(version) else { throw unreachable }
        return version
    }

    private static func ask(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let session = URLSession(configuration: .ephemeral); defer { session.finishTasksAndInvalidate() }
        do {
            let (data, answer) = try await session.data(for: request)
            guard let answer = answer as? HTTPURLResponse, answer.statusCode == 200, answer.url?.scheme == request.url?.scheme else { throw unreachable }
            return (data, answer)
        } catch let error as URLError { throw error.code == .cancelled ? CancellationError() : unreachable }
    }

    private static func fetch(_ program: Program, _ version: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        let files = FileManager.default, home = home(program), release = program.files.appendingPathComponent(version), space = home.appendingPathComponent(".new-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: space, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: space) }
        let (list, _) = try await ask(URLRequest(url: release.appendingPathComponent(program.sums), timeoutInterval: 30))
        guard let sum = sum(of: program.file, in: String(decoding: list, as: UTF8.self)) else { throw Problem("The newest downloader came without a checksum, so it wasn't used.") }
        let zip = space.appendingPathComponent("download.zip"), folder = space.appendingPathComponent("unpacked", isDirectory: true)
        do { try await WebFile.save(release.appendingPathComponent(program.file), to: zip, progress: progress) } catch is CancellationError { throw CancellationError() } catch { throw unreachable }
        // Nothing is unpacked or started before this.
        guard try await ModelStore.checksum(zip) == sum else { throw Problem("The downloader arrived damaged, so it wasn't used. Try again.") }
        do { try await Helper.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-xk", zip.path, folder.path]) } catch is HelperFailed { throw Problem("The downloader couldn't be unpacked. Check that this Mac has some free space.") }
        let new = folder.appendingPathComponent(program.name)
        guard await Self.version(of: new)?.contains(version.trimmingPrefix("v")) == true else { try Task.checkCancellation(); throw Problem("The newest downloader doesn't run on this Mac.") }
        let old = (try? files.contentsOfDirectory(at: home, includingPropertiesForKeys: nil))?.filter { isVersion($0.lastPathComponent) } ?? []
        let end = home.appendingPathComponent(version, isDirectory: true)
        // A broken copy of this same version would be in the way.
        if files.fileExists(atPath: end.path) { try files.removeItem(at: end) }
        try files.moveItem(at: folder, to: end)
        // The app's own older copy. It can be fetched again.
        for folder in old where folder.lastPathComponent != version { try? files.removeItem(at: folder) }
    }

    static func sum(of file: String, in list: String) -> String? {
        for line in list.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 2, parts[1].trimmingPrefix("*") == file, parts[0].count == 64, parts[0].allSatisfy(\.isHexDigit) else { continue }
            return parts[0].lowercased()
        }
        return nil
    }

    /// What a program says its version is.
    static func version(of program: URL) async -> String? {
        let said = Said()
        do { try await Helper.run(program, ["--version"], environment: ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8"], limit: 90) { said.add($0) } } catch { return nil }
        return said.first
    }
    private final class Said: Sendable {
        private let line = Mutex<String?>(nil)
        var first: String? { line.withLock { $0 } }
        func add(_ text: String) { line.withLock { if $0 == nil { $0 = text } } }
    }

    /// yt-dlp's versions are dates. "2025.09.05" is from September 2025.
    static func month(_ version: String) -> String? {
        let parts = version.split(separator: ".").prefix(3).compactMap { Int($0) }
        guard parts.count == 3, (2021...2100).contains(parts[0]), (1...12).contains(parts[1]), let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: 15)) else { return nil }
        return date.formatted(.dateTime.month(.wide).year().locale(Locale(identifier: "en_US")))
    }
}

/// Fetches a file straight to the disk, however large it is.
enum WebFile {
    static func save(_ address: URL, to place: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let session = URLSession(configuration: .ephemeral), holder = Holder()
        defer { session.finishTasksAndInvalidate() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                let task = session.downloadTask(with: address) { file, answer, error in
                    guard let file, (answer as? HTTPURLResponse)?.statusCode == 200 else { done.resume(throwing: error.map { ($0 as? URLError)?.code == .cancelled ? CancellationError() : $0 } ?? Problem("The download stopped early.")); return }
                    done.resume(with: Result { try FileManager.default.moveItem(at: file, to: place) })
                }
                holder.watch = task.progress.observe(\.fractionCompleted) { now, _ in progress(now.fractionCompleted) }
                holder.task = task; task.resume()
                if Task.isCancelled { task.cancel() }
            }
        } onCancel: { holder.task?.cancel() }
    }
    private final class Holder: @unchecked Sendable { var task: URLSessionDownloadTask?, watch: NSKeyValueObservation? }
}
