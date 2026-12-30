#if DEBUG
import AppKit
import Core
import Foundation
import ImageIO

/// Rules on a made-up home folder, with a Trash, a log and rules of their own. Never someone's real Desktop or Downloads.
enum PretendRules {
    @MainActor static func use(_ root: URL) async throws -> (home: URL, bin: URL) {
        let home = root.appendingPathComponent("Home", isDirectory: true).resolvingSymlinksInPath(), bin = root.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true); try PretendHome.make(at: home)
        await RulesModel.shared.use(home, place: root.appendingPathComponent("Rules", isDirectory: true)) { url in
            let folder = bin.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let to = folder.appendingPathComponent(url.lastPathComponent); try FileManager.default.moveItem(at: url, to: to); return to
        }
        RulesModel.shared.start(); return (home, bin)
    }
    static func drop(_ name: String, in folder: URL) throws -> URL { let url = folder.appendingPathComponent(name); try Data("\(name), made up".utf8).write(to: url); return url }
    static func photo(_ name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name), size = 320
        guard let paint = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
        paint.setFillColor(.init(red: 0.2, green: 0.6, blue: 0.5, alpha: 1)); paint.fill(.init(x: 0, y: 0, width: size, height: size)); paint.setFillColor(.init(red: 1, green: 0.8, blue: 0.3, alpha: 1)); paint.fillEllipse(in: .init(x: 90, y: 90, width: 140, height: 140))
        guard let image = paint.makeImage(), let file = CGImageDestinationCreateWithURL(url as CFURL, "public.heic" as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(file, image, nil); guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }; return url
    }

    /// Reads "tidy" as judging, and picks by name: leases to Documents, code to Projects, scans it can't tell.
    static func provider(_ heard: @escaping @Sendable (AIPrompt) -> Void = { _ in }) -> AIProvider {
        MockProvider { prompt in
            heard(prompt)
            struct Folder: Decodable { let id: Int, path: String }; struct Item: Decodable { let id: Int, name: String }
            struct Sent: Decodable { let folders: [Folder], items: [Item]? }
            let sent = try JSONDecoder().decode(Sent.self, from: Data(prompt.data.utf8))
            func id(_ path: String) -> String { sent.folders.first { $0.path == path }.map { "\($0.id)" } ?? "null" }
            guard let items = sent.items else {
                return #"{"do":"sort","name":"Tidy Downloads","reason":"Each file goes where it belongs.","watch":[\#(id("Downloads"))],"what":"anything","endings":[],"kinds":[],"words":[],"into":null,"newFolder":null,"tool":null,"settings":[],"replaces":null}"#
            }
            return #"{"picks":["# + items.map { item in
                let name = item.name.lowercased()
                let (into, sure, others, why): (String, Bool, String, String) = name.contains("lease") ? (id("Documents"), true, "", "Your other lease is there.") : name.contains("lisbon") ? (id("Pictures"), true, "", "It’s a picture from Lisbon.")
                    : name.contains("script") ? (id("Projects"), true, "", "It’s a project.") : name.contains("scan") ? (id("Documents"), false, id("Documents/taxes-2023"), "The name doesn’t say what was scanned.") : ("null", true, "", "It’s fine where it is.")
                return #"{"id":\#(item.id),"into":\#(into),"sure":\#(sure),"others":[\#(others)],"reason":"\#(why)"}"#
            }.joined(separator: ",") + "]}"
        }
    }
}
#endif
