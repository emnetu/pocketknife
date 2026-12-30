import AppKit
import Foundation

/// Pictures of the screen, taken by macOS's own screenshot program.
public enum Shot {
    public enum What: String, CaseIterable, Sendable { case area, window, screen }
    nonisolated(unsafe) public static var program = URL(fileURLWithPath: "/usr/sbin/screencapture")
    /// Tests use a program that hands back a picture made for them.
    public static var isStandIn: Bool { program.path != "/usr/sbin/screencapture" }

    static func arguments(_ what: What, shadow: Bool, to file: URL) -> [String] {
        let how = switch what { case .area: ["-i", "-x"]; case .window: ["-i", "-W", "-x"] + (shadow ? [] : ["-o"]); case .screen: ["-m", "-x"] }
        return how + ["-t", "png", file.path]
    }

    /// Nil when the person pressed Esc.
    public static func take(_ what: What, shadow: Bool = true, in folder: URL) async throws -> URL? {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let space = try Placer.workspace(near: folder)
        defer { try? FileManager.default.removeItem(at: space) }
        guard let file = try await picture(what, shadow: shadow, in: space) else { return nil }
        let now = Date.now
        return try Placer.place(file, in: folder, name: "Screenshot \(now.formatted(.iso8601.year().month().day())) at \(now.formatted(Date.VerbatimFormatStyle(format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .current)))", extension: "png")
    }
    private static func picture(_ what: What, shadow: Bool, in space: URL) async throws -> URL? {
        let file = space.appendingPathComponent("shot.png")
        do { try await Helper.run(program, arguments(what, shadow: shadow, to: file)) } catch let failed as HelperFailed {
            if failed.message.contains("could not create image") { throw Problem("macOS didn't allow a picture of the screen. Allow it in System Settings, under Privacy & Security, Screen & System Audio Recording.") }
        }
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    /// The words inside a part of the screen. The picture itself isn't kept.
    public static func words() async throws -> String? {
        let space = FileManager.default.temporaryDirectory.appendingPathComponent("words-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: space, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: space) }
        guard let file = try await picture(.area, shadow: false, in: space) else { return nil }
        let text = try Reader.text(in: Pictures.upright(Pictures.open(file), name: "the picture")).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Problem("No words were found in that part of the screen.") }
        return text
    }
}

/// One colour, written the ways designers and developers ask for.
public struct Tint: Equatable, Hashable, Sendable, Codable, Identifiable {
    public let r: Double, g: Double, b: Double
    public init?(_ color: NSColor) {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        // A screen can show colours sRGB can't write down, so those go to the nearest one it can.
        (r, g, b) = (min(1, max(0, c.redComponent)), min(1, max(0, c.greenComponent)), min(1, max(0, c.blueComponent)))
    }
    public var id: String { hex }
    private var bytes: [Int] { [r, g, b].map { Int(($0 * 255).rounded()) } }
    public var hex: String { "#" + bytes.map { String(format: "%02X", $0) }.joined() }
    public var ways: [TextResult] {
        let c = bytes, high = max(r, g, b), low = min(r, g, b), span = high - low, light = (high + low) / 2
        let strength = span == 0 ? 0 : span / (1 - abs(2 * light - 1))
        var turn = span == 0 ? 0 : high == r ? (g - b) / span : high == g ? (b - r) / span + 2 : (r - g) / span + 4
        if turn < 0 { turn += 6 }
        func part(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...3)).locale(Locale(identifier: "en_US_POSIX"))) }
        return [TextResult("Hex", hex), TextResult("RGB", "rgb(\(c[0]), \(c[1]), \(c[2]))"), TextResult("HSL", "hsl(\(Int((turn * 60).rounded()) % 360), \(Int((strength * 100).rounded()))%, \(Int((light * 100).rounded()))%)"),
                TextResult("SwiftUI", "Color(red: \(part(r)), green: \(part(g)), blue: \(part(b)))")]
    }
}

/// Places on the screen, counted from the top left of the main one like most programs do. macOS counts from the bottom.
public enum Spot {
    public static func point(_ p: CGPoint, mainHeight: Double) -> CGPoint { CGPoint(x: p.x.rounded(.down), y: (mainHeight - p.y).rounded(.down)) }
    public static func rect(from a: CGPoint, to b: CGPoint) -> CGRect { CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }
    public static func text(_ p: CGPoint) -> String { "\(Int(p.x)), \(Int(p.y))" }
    public static func text(_ r: CGRect) -> String { "\(Int(r.minX)), \(Int(r.minY)), \(Int(r.width)), \(Int(r.height))" }
}
