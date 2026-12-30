import Foundation

/// The programs shipped inside the app: ffmpeg, ffprobe, pkscan and pkupscale.
public enum Helper {
    nonisolated(unsafe) public static var folder = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers")
    /// The upscaler looks for its GPU programs beside itself, so it has its own folder, with the model that ships with the app.
    nonisolated(unsafe) public static var upscaler = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Upscaler")

    public static func url(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        guard FileManager.default.isExecutableFile(atPath: url.path) else { throw Problem("\(name) is missing from the app. Download it again.") }
        return url
    }

    /// Runs a program, handing over each line it prints. Cancelling the task stops the program.
    /// Returns the end of its error output.
    @discardableResult
    public static func run(_ program: URL, _ arguments: [String], input: Data? = nil, environment: [String: String]? = nil, folder: URL? = nil, limit: Double? = nil, onLine: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        let process = Process(), out = Pipe(), err = Pipe()
        process.executableURL = program
        process.arguments = arguments
        let into = input.map { _ in Pipe() }
        if let into { process.standardInput = into } else { process.standardInput = FileHandle.nullDevice }
        if let environment { process.environment = environment }
        if let folder { process.currentDirectoryURL = folder }
        process.standardOutput = out
        process.standardError = err
        try Task.checkCancellation()

        return try await withTaskCancellationHandler {
            let ended = AsyncStream<Int32> { stream in
                process.terminationHandler = { stream.yield($0.terminationStatus); stream.finish() }
            }
            try process.run()
            if Task.isCancelled { process.terminate() }
            let watchdog = limit.map { limit in Task { try await Task.sleep(for: .seconds(limit)); if process.isRunning { process.terminate() } } }
            defer { watchdog?.cancel() }
            if let into, let input {
                // Off to the side: a full pipe would block, and a program that quits early mustn't take the app with it.
                _ = fcntl(into.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                Task.detached { try? into.fileHandleForWriting.write(contentsOf: input); try? into.fileHandleForWriting.close() }
            }
            async let errors: String = Task.detached {
                String(decoding: ((try? err.fileHandleForReading.readToEnd()) ?? Data()).suffix(4_000), as: UTF8.self)
            }.value
            await Task.detached {
                var buffer = Data()
                while case let chunk = out.fileHandleForReading.availableData, !chunk.isEmpty {
                    buffer.append(chunk)
                    var start = buffer.startIndex
                    while let end = buffer[start...].firstIndex(of: 10) {
                        onLine(String(decoding: buffer[start..<end], as: UTF8.self))
                        start = end + 1
                    }
                    buffer.removeSubrange(..<start)
                }
                if !buffer.isEmpty { onLine(String(decoding: buffer, as: UTF8.self)) }
            }.value
            var status: Int32 = -1
            for await code in ended { status = code }
            let message = await errors
            try Task.checkCancellation()
            guard status == 0 else { throw HelperFailed(status: status, message: message) }
            return message
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}

public struct HelperFailed: Error, Sendable { public let status: Int32, message: String }
