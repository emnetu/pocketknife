import Foundation

/// Everything the pointer did, in the recorded picture's own terms: 0 to 1 from the top left. Kept apart from the video, so zooms stay editable.
public struct PointerLog: Codable, Equatable, Sendable {
    public struct Point: Codable, Equatable, Sendable {
        public var t: Double, x: Double, y: Double
        public init(t: Double, x: Double, y: Double) { self.t = t; self.x = x; self.y = y }
    }
    public var moves: [Point] = [], clicks: [Point] = []
    public init(moves: [Point] = [], clicks: [Point] = []) { self.moves = moves; self.clicks = clicks }
}

public struct Zoom: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var start: Double, end: Double, scale: Double
    /// Where to look, and when to look somewhere else.
    public var stops: [PointerLog.Point]
    public init(start: Double, end: Double, scale: Double, stops: [PointerLog.Point]) { self.start = start; self.end = end; self.scale = scale; self.stops = stops }
}

public struct Edit: Codable, Equatable, Sendable {
    public enum Backdrop: String, Codable, CaseIterable, Sendable { case foam, night, orange, pink, green, amber, blue, none }
    public enum Shape: String, Codable, CaseIterable, Sendable { case original, wide, square, tall }
    public enum Corner: String, Codable, CaseIterable, Sendable { case bottomRight, bottomLeft, topRight, topLeft }

    public var start = 0.0, end = 0.0
    public var zooms: [Zoom] = []
    public var backdrop = Backdrop.foam, shape = Shape.original
    public var padding = 0.06, corners = 0.018
    public var pointerSize = 1.6
    public var showCamera = true, cameraSize = 0.24, cameraCorner = Corner.bottomRight, cameraIsRound = true
    public init() {}

    /// A zoom for each burst of clicks: in just before the first, out once nothing has happened for a moment.
    public static func zooms(for log: PointerLog, length: Double, scale: Double = 1.9) -> [Zoom] {
        var zooms: [Zoom] = []
        for click in log.clicks.sorted(by: { $0.t < $1.t }) where (0...1).contains(click.x) && (0...1).contains(click.y) {
            let start = max(0, click.t - 0.6), end = min(length, click.t + 1.8)
            if let last = zooms.last, start <= last.end + 0.7 { zooms[zooms.count - 1].end = max(last.end, end); zooms[zooms.count - 1].stops.append(click) }
            else if end - start > 0.6 { zooms.append(Zoom(start: start, end: end, scale: scale, stops: [click])) }
        }
        return zooms
    }
}

/// A recording on disk: one folder with the screen, camera and sound apart, the pointer log, and the edit.
public struct Recording: Sendable, Equatable {
    public struct Info: Codable, Equatable, Sendable {
        public var width: Int, height: Int, length: Double
        /// Pixels for each point on the screen that was recorded.
        public var scale: Double
        /// Seconds after the first screen frame that each other file starts.
        public var camera: Double?, microphone: Double?, sound: Double?
        public init(width: Int, height: Int, length: Double, scale: Double, camera: Double? = nil, microphone: Double? = nil, sound: Double? = nil) {
            self.width = width; self.height = height; self.length = length; self.scale = scale; self.camera = camera; self.microphone = microphone; self.sound = sound
        }
    }
    public let folder: URL
    public var info: Info, log: PointerLog, edit: Edit

    public static func screen(_ folder: URL) -> URL { folder.appendingPathComponent("screen.mov") }
    public static func camera(_ folder: URL) -> URL { folder.appendingPathComponent("camera.mov") }
    public static func microphone(_ folder: URL) -> URL { folder.appendingPathComponent("microphone.m4a") }
    public static func sound(_ folder: URL) -> URL { folder.appendingPathComponent("sound.m4a") }

    public init(folder: URL, info: Info, log: PointerLog, edit: Edit? = nil) {
        self.folder = folder; self.info = info; self.log = log
        if let edit { self.edit = edit } else {
            self.edit = Edit()
            self.edit.end = info.length; self.edit.zooms = Edit.zooms(for: log, length: info.length)
        }
    }

    public init(opening folder: URL) throws {
        func read<T: Decodable>(_ name: String, _: T.Type) throws -> T { try JSONDecoder().decode(T.self, from: Data(contentsOf: folder.appendingPathComponent(name))) }
        self.init(folder: folder, info: try read("info.json", Info.self), log: try read("pointer.json", PointerLog.self), edit: try? read("edit.json", Edit.self))
    }

    public func save() throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(info).write(to: folder.appendingPathComponent("info.json"), options: .atomic)
        try encoder.encode(log).write(to: folder.appendingPathComponent("pointer.json"), options: .atomic)
        try encoder.encode(edit).write(to: folder.appendingPathComponent("edit.json"), options: .atomic)
    }

    public static var home: URL { URL.moviesDirectory.appendingPathComponent("Pocketknife Recordings", isDirectory: true) }
}
