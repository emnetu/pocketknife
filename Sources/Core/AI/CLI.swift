import Foundation

/// Runs a provider's own command-line tool: unmodified, in an empty folder, with a bare environment.
struct CLI: Sendable {
    let command: String
    var extra: [String: String] = [:]

    /// Apps don't get the shell's PATH, so look where these tools install themselves.
    static let places = [".local/bin", ".claude/local", ".npm-global/bin", ".volta/bin", ".bun/bin"].map { URL.homeDirectory.appendingPathComponent($0).path } + ["/opt/homebrew/bin", "/usr/local/bin"]

    var program: URL? {
        Self.places.map { URL(fileURLWithPath: $0).appendingPathComponent(command) }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Only what the tool needs. Keys and settings in the person's own environment stay out of it.
    var environment: [String: String] {
        let mine = ProcessInfo.processInfo.environment
        var result = ["HOME": NSHomeDirectory(), "USER": NSUserName(), "TMPDIR": NSTemporaryDirectory(), "LANG": mine["LANG"] ?? "en_US.UTF-8",
                      "PATH": (Self.places + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")]
        result.merge(extra) { $1 }
        return result
    }

    static var support: URL { URL.applicationSupportDirectory.appendingPathComponent("Pocketknife", isDirectory: true) }

    /// A new empty folder for each run, so there's nothing in it to find.
    static func emptyFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pocketknife-ai-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Everything it printed, and how it ended.
    func run(_ arguments: [String], input: String? = nil, folder: URL? = nil, seconds: Double = 120) async throws -> (output: String, errors: String, ok: Bool) {
        guard let program else { throw AIFailure.said("\(command) isn’t installed.") }
        let lines = Lines(), place = try folder ?? Self.emptyFolder(), environment = environment
        defer { if folder == nil { try? FileManager.default.removeItem(at: place) } }
        return try await withThrowingTaskGroup(of: (String, String, Bool).self) { group in
            group.addTask {
                do {
                    let errors = try await Helper.run(program, arguments, input: input.map { Data($0.utf8) }, environment: environment, folder: place) { lines.add($0) }
                    return (lines.all, errors, true)
                } catch let failure as HelperFailed { return (lines.all, failure.message, false) }
            }
            group.addTask { try await Task.sleep(for: .seconds(seconds)); throw AIFailure.said("There was no answer in time. Try again.") }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }
}

/// Finds the JSON object in a reply that may have words or a code fence around it.
enum JSONText {
    static func object(in text: String) throws -> Data {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { throw AIFailure.unreadable }
        let data = Data(text[start...end].utf8)
        guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else { throw AIFailure.unreadable }
        return data
    }
}
