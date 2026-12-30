import Foundation
import Registry

/// Runs a tool without keeping the result, so people can see what they'd get before they ask for it.
public enum Rehearsal {
    /// Makes the real files in `space`, which belongs to whoever called. Originals are only read.
    public static func run(_ tool: Tool, _ inputs: [URL], _ settings: SettingValues, in space: URL) async throws -> [URL] { try await results(tool, inputs, settings, in: space).map(\.file) }

    public static func results(_ tool: Tool, _ inputs: [URL], _ settings: SettingValues, in space: URL) async throws -> [Made] {
        guard let engine = Engines.engine(for: tool) else { throw Problem("\(tool.name) isn't ready yet.") }
        try FileManager.default.createDirectory(at: space, withIntermediateDirectories: true)
        return try await engine.run(Work(inputs: inputs, settings: tool.checked(settings), workspace: space) { _ in })
    }

    /// What a film or a recording would become, worked out from its length without making it. Nil for tools that can't tell.
    public static func forecast(_ tool: Tool, _ input: URL, _ settings: SettingValues) async throws -> (size: Int64, note: String?)? {
        guard ["compress-video", "compress-audio"].contains(tool.id), let target = tool.target(in: try tool.checked(settings)), input.weight >= TargetSize.bytes(target) else { return nil }
        let aim = Aim(name: input.lastPathComponent, target: target, limit: TargetSize.bytes(target) - 1, automatic: false), media = try await Media.read(input)
        if tool.id == "compress-video" {
            let plan = try FilmPlan(media, aim: aim, compatible: settings["compatible"]?.flag ?? false)
            guard plan.fits else { throw aim.tooFar(plan.least) }
            return (aim.limit, plan.note)
        }
        let plan = try SoundPlan(media, aim: aim, ext: input.pathExtension.lowercased())
        return (plan.rate == plan.most ? min(aim.limit, Int64(plan.most * media.duration / 8)) : aim.limit, plan.note)
    }
}
