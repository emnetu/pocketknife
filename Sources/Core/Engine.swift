import Foundation
import Registry

/// What a tool's engine is given. Engines write into `workspace`; only the job puts files in place.
public struct Work: Sendable {
    public let inputs: [URL]
    public let settings: SettingValues
    public let workspace: URL
    public let progress: @Sendable (Double) -> Void

    public var format: Format? { settings["format"]?.text.flatMap(Format.init) }
    public func scratch(_ ext: String) -> URL { workspace.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext) }
}

public struct Made: Sendable {
    public let file: URL, name: String, original: URL
    public init(_ file: URL, name: String, from original: URL) { self.file = file; self.name = name; self.original = original }
}

public protocol Engine: Sendable {
    func run(_ work: Work) async throws -> [Made]
}

public enum Engines {
    public static func engine(for tool: Tool) -> Engine? {
        switch tool.id {
        case "convert-images": ConvertImages()
        case "convert-video": ConvertVideo()
        case "merge-pdfs": MergePDFs()
        case "record-screen": SaveRecording()
        default: nil
        }
    }
}

extension URL {
    var stem: String { deletingPathExtension().lastPathComponent }
}
