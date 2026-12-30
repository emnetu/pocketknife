import Foundation

/// Talks to the Copilot CLI over the Agent Client Protocol: JSON lines through a private pipe.
/// It gets its own home folder, or it would load every MCP server and skill the person has set up.
public struct CopilotProvider: AIProvider {
    public let id = "copilot", name = "GitHub Copilot"

    private var cli: CLI {
        let home = CLI.support.appendingPathComponent("Copilot", isDirectory: true)
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return CLI(command: "copilot", extra: ["COPILOT_HOME": home.path, "COPILOT_PLUGIN_DIR_ONLY": "true", "COPILOT_AUTO_UPDATE": "false", "COPILOT_DISABLE_LOGIN_SHELL_ENV": "1"])
    }

    /// Opening a session needs an account but spends nothing.
    public func status() async -> AIStatus {
        guard cli.program != nil else { return .missing }
        return (try? await talk(nil, seconds: 25)) == nil ? .signedOut : .signedIn(as: nil)
    }

    public func signIn() async throws {
        guard try await cli.run(["login", "--web-flow"], seconds: 600).ok else { throw AIFailure.said("Copilot sign-in didn’t finish.") }
    }

    public func reply(to prompt: AIPrompt) async throws -> Data { try JSONText.object(in: try await talk(prompt.asOneText, seconds: 120)) }

    private func talk(_ text: String?, seconds: Double) async throws -> String {
        let cli = cli
        guard let program = cli.program else { throw AIFailure.said("copilot isn’t installed.") }
        let folder = try CLI.emptyFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            // It keeps a history of sessions. This app's hold file names, so they go once the answer is in.
            if let home = cli.extra["COPILOT_HOME"].map({ URL(fileURLWithPath: $0) }) {
                for name in ["session-state", "logs", "session-store.db", "session-store.db-shm", "session-store.db-wal"] { try? FileManager.default.removeItem(at: home.appendingPathComponent(name)) }
            }
        }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = program
        process.arguments = ["--acp", "--available-tools", "", "--disable-builtin-mcps", "--no-custom-instructions"]
        process.environment = cli.environment
        process.currentDirectoryURL = folder
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        let timer = Task { try await Task.sleep(for: .seconds(seconds)); process.terminate() }
        defer {
            timer.cancel()
            // It writes its history on the way out, so wait for that before clearing it.
            if process.isRunning { process.terminate() }
            let end = Date.now + 3
            while process.isRunning, .now < end { usleep(20_000) }
            if process.isRunning { kill(process.processIdentifier, SIGKILL); process.waitUntilExit() }
        }
        return try await withTaskCancellationHandler {
            try await Task.detached {
                var chat = ACP(input: input.fileHandleForWriting, output: output.fileHandleForReading)
                _ = try chat.ask("initialize", ["protocolVersion": 1, "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false]])
                let session = try chat.ask("session/new", ["cwd": folder.path, "mcpServers": [Any]()])
                guard let id = session["sessionId"] as? String else { throw AIFailure.notSignedIn }
                guard let text else { return "" }
                _ = try chat.ask("session/prompt", ["sessionId": id, "prompt": [["type": "text", "text": text]]])
                return chat.text
            }.value
        } onCancel: { process.terminate() }
    }
}

struct ACP {
    let input: FileHandle, output: FileHandle
    var text = ""
    private var next = 0, buffer = Data()

    init(input: FileHandle, output: FileHandle) { self.input = input; self.output = output }

    private func send(_ message: [String: Any]) throws { try input.write(contentsOf: JSONSerialization.data(withJSONObject: message) + [10]) }

    mutating func ask(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        next += 1
        try send(["jsonrpc": "2.0", "id": next, "method": method, "params": params])
        while let message = try receive() {
            if let result = try handle(message, waitingFor: next) { return result }
        }
        throw AIFailure.said("GitHub Copilot stopped before it answered. Try again.")
    }

    /// The result, once it's the one being waited for.
    mutating func handle(_ message: [String: Any], waitingFor id: Int) throws -> [String: Any]? {
        if let method = message["method"] as? String {
            // Copilot asking to use a tool, read a file or run something. The answer is always no.
            if let request = message["id"] { try send(["jsonrpc": "2.0", "id": request, "error": ["code": -32601, "message": "Not available"]]) }
            if method == "session/update", let params = message["params"] as? [String: Any], let update = params["update"] as? [String: Any],
               update["sessionUpdate"] as? String == "agent_message_chunk", let content = update["content"] as? [String: Any] { text += content["text"] as? String ?? "" }
            return nil
        }
        guard message["id"] as? Int == id else { return nil }
        if let error = message["error"] as? [String: Any] {
            let words = error["message"] as? String ?? "Something went wrong."
            if error["code"] as? Int == -32000 || words.localizedCaseInsensitiveContains("auth") { throw AIFailure.notSignedIn }
            throw words.localizedCaseInsensitiveContains("limit") || words.localizedCaseInsensitiveContains("quota") ? AIFailure.overLimit("GitHub Copilot says: \(words)") : AIFailure.said("GitHub Copilot says: \(words)")
        }
        return message["result"] as? [String: Any] ?? [:]
    }

    private mutating func receive() throws -> [String: Any]? {
        while true {
            if let end = buffer.firstIndex(of: 10) {
                let line = buffer[buffer.startIndex..<end]
                buffer = Data(buffer[(end + 1)...])
                if let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { return message }
                continue
            }
            let more = output.availableData
            if more.isEmpty { return nil }
            buffer.append(more)
        }
    }
}
