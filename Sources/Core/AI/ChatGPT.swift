import Foundation

public struct ChatGPTProvider: AIProvider {
    public let id = "chatgpt", name = "ChatGPT"
    let cli = CLI(command: "codex")

    public func status() async -> AIStatus {
        guard cli.program != nil else { return .missing }
        guard let run = try? await cli.run(["login", "status"], seconds: 20), run.ok else { return .signedOut }
        return .signedIn(as: nil)
    }

    public func signIn() async throws {
        guard try await cli.run(["login"], seconds: 600).ok else { throw AIFailure.said("ChatGPT sign-in didn’t finish.") }
    }

    public func reply(to prompt: AIPrompt) async throws -> Data {
        let folder = try CLI.emptyFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let schema = folder.appendingPathComponent("schema.json")
        try Data(prompt.schema.utf8).write(to: schema)
        let run = try await cli.run(["exec", "--skip-git-repo-check", "--ephemeral", "--ignore-user-config", "--ignore-rules", "-s", "read-only", "--web-search", "disabled",
                                     "--output-schema", schema.path, "--json", "-"], input: prompt.asOneText, folder: folder)
        return try Self.read(run.output)
    }

    static func read(_ output: String) throws -> Data {
        var answer: String?, problem: String?
        for line in output.split(separator: "\n") {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if let item = event["item"] as? [String: Any], item["type"] as? String == "agent_message", let text = item["text"] as? String { answer = text }
            if event["type"] as? String == "error", let text = event["message"] as? String { problem = text }
            if event["type"] as? String == "turn.failed", let error = event["error"] as? [String: Any], let text = error["message"] as? String { problem = text }
        }
        if let answer { return try JSONText.object(in: answer) }
        guard let problem else { throw AIFailure.unreadable }
        if problem.localizedCaseInsensitiveContains("limit") { throw AIFailure.overLimit("ChatGPT says: \(problem)") }
        if problem.localizedCaseInsensitiveContains("log in") || problem.contains("401") { throw AIFailure.notSignedIn }
        throw AIFailure.said("ChatGPT says: \(problem)")
    }
}
