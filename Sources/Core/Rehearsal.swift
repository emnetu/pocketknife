import Foundation
import Registry

/// Runs a tool without keeping the result, so people can see what they'd get before they ask for it.
public enum Rehearsal {
    /// Makes the real files in `space`, which belongs to whoever called. Originals are only read.
    public static func run(_ tool: Tool, _ inputs: [URL], _ settings: SettingValues, in space: URL) async throws -> [URL] {
        guard let engine = Engines.engine(for: tool) else { throw Problem("\(tool.name) isn't ready yet.") }
        try FileManager.default.createDirectory(at: space, withIntermediateDirectories: true)
        return try await engine.run(Work(inputs: inputs, settings: tool.checked(settings), workspace: space) { _ in }).map(\.file)
    }
}
