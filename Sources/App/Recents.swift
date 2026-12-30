import AppKit
import Core
import Registry
import SwiftUI

/// The newest things on the Desktop and in Downloads. It only looks once someone has asked it to.
@MainActor final class Recents: ObservableObject {
    enum Access { case unasked, allowed, refused }
    struct Item: Identifiable, Equatable { let url: URL, what: String, date: Date; var id: URL { url } }
    static let shared = Recents()

    @Published var access: Access
    @Published var items: [Item] = []
    /// Real counts from the same two folders.
    @Published var screenshots: (count: Int, size: Int64) = (0, 0)
    @Published var stale: (count: Int, size: Int64) = (0, 0)
    /// The largest of the old downloads.
    @Published var biggest: [URL] = []
    private var looking = false, stepping = false
    /// What arrived while the last look was still going.
    private var later: [NextSteps.Arrival]?

    /// What the newest files would very likely need next. One card each, and at most one of a kind.
    @Published private(set) var steps: [NextStep] = []
    @AppStorage("suggest.steps", store: Kept.store) private(set) var suggests = true
    /// Files whose card was waved away or acted on. Numbers macOS gives a file, never its name.
    @AppStorage("suggest.done", store: Kept.store) private var doneList = ""
    private var done: Set<String> { Set(doneList.split(separator: " ").map(String.init)) }
    private func finish(_ marks: [String]) {
        doneList = (doneList.split(separator: " ").map(String.init).filter { !marks.contains($0) } + marks).suffix(1_000).joined(separator: " ")
        steps.removeAll { !Set($0.marks).isDisjoint(with: marks) }
    }
    /// Never again for these files.
    func dismiss(_ step: NextStep) { finish(step.marks) }
    /// Whichever way a file got there, once the tool has run on it there's nothing left to suggest.
    func finished(_ job: Job) { if job.state == .done, NextSteps.tools.contains(job.tool.id) { finish(job.inputs.compactMap(NextSteps.mark)) } }
    func suggest(_ on: Bool) { suggests = on; if !on { steps = [] } else if access == .unasked { allow() } else { refresh() } }
    /// Leaves out files that are being worked on right now.
    func waiting(_ queue: JobQueue) -> [NextStep] {
        guard access == .allowed, suggests else { return [] }
        let busy = Set(queue.jobs.filter(\.isActive).flatMap(\.inputs).map(\.path))
        return steps.filter { $0.files.allSatisfy { !busy.contains($0.path) } }
    }
    private func work(out arrivals: [NextSteps.Arrival]) {
        guard suggests else { return }
        guard !stepping else { later = arrivals; return }
        stepping = true
        let done = done
        Task {
            // The files show first. This follows a moment later.
            let found = await Task.detached(priority: .utility) { await NextSteps.look(arrivals, done: done) }.value
            stepping = false
            // Something may have been waved away while it looked.
            let since = self.done, now = suggests ? found.filter { since.isDisjoint(with: $0.marks) } : []
            if steps != now { steps = now }
            if let more = later { later = nil; work(out: more) }
        }
    }

    init() { access = Kept.store.bool(forKey: "showsLatest") || Finders.fixture != nil ? .allowed : .unasked }

    func allow() { Kept.store.set(true, forKey: "showsLatest"); access = .allowed; refresh() }

    func refresh() {
        guard access != .unasked, !looking else { return }
        looking = true
        let places = Self.places
        Task {
            let found = await Task.detached(priority: .userInitiated) { Self.look(places) }.value
            looking = false
            guard let found else { access = .refused; return }
            access = .allowed
            if items != found.items { items = found.items }
            screenshots = found.shots; stale = found.stale; biggest = found.biggest
            work(out: found.arrivals)
        }
    }

    private struct Found: Sendable { var items: [Item], shots: (Int, Int64), stale: (Int, Int64), biggest: [URL], arrivals: [NextSteps.Arrival] }
    private static var places: (shots: URL, downloads: URL) {
        if let root = Finders.fixture { return (root.appendingPathComponent("Desktop"), root.appendingPathComponent("Downloads")) }
        let set = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location").map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
        return (set ?? .desktopDirectory, .downloadsDirectory)
    }
    nonisolated private static func look(_ places: (shots: URL, downloads: URL)) -> Found? {
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .contentModificationDateKey, .fileSizeKey, .isDirectoryKey, .isHiddenKey]
        func list(_ folder: URL) -> [(url: URL, date: Date, size: Int64)]? {
            guard let all = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles) else { return nil }
            return all.compactMap { url in
                guard let v = try? url.resourceValues(forKeys: Set(keys)), !["download", "crdownload", "part"].contains(url.pathExtension.lowercased()) else { return nil }
                return (url, v.addedToDirectoryDate ?? v.contentModificationDate ?? .distantPast, v.isDirectory == true ? 0 : Int64(v.fileSize ?? 0))
            }.sorted { $0.1 > $1.1 }
        }
        let desk = list(places.shots), down = list(places.downloads)
        guard desk != nil || down != nil else { return nil }
        let shots = (desk ?? []).filter { isShot($0.url) && FileKind(url: $0.url) == .image }, films = (desk ?? []).filter { isShot($0.url) && FileKind(url: $0.url) == .video }
        let loads = down ?? [], old = loads.filter { $0.date < .now - 90 * 86_400 }
        var items: [Item] = []
        if let s = shots.first { items.append(.init(url: s.url, what: "Screenshot", date: s.date)) }
        if let d = loads.first { items.append(.init(url: d.url, what: "Download", date: d.date)) }
        if let f = films.first { items.append(.init(url: f.url, what: "Recording", date: f.date)) }
        let rest = (shots.dropFirst().prefix(4).map { Item(url: $0.url, what: "Screenshot", date: $0.date) } + loads.dropFirst().prefix(6).map { Item(url: $0.url, what: "Download", date: $0.date) }).filter { FileKind(url: $0.url) != .other && FileKind(url: $0.url) != .folder }.sorted { $0.date > $1.date }
        items = (items + rest.prefix(max(0, 5 - items.count))).sorted { $0.date > $1.date }
        // The one shown large is the newest there's something to do with.
        if let i = items.firstIndex(where: { FileKind(url: $0.url) != .other && FileKind(url: $0.url) != .folder }), i > 0 { items.insert(items.remove(at: i), at: 0) }
        // One folder can be both, when screenshots are saved to Downloads.
        let filmed = Set(films.map(\.url)), arrivals = (desk ?? []).map { NextSteps.Arrival(url: $0.url, date: $0.date, isRecording: filmed.contains($0.url)) } + (places.shots.path == places.downloads.path ? [] : loads.map { .init(url: $0.url, date: $0.date) })
        return Found(items: items, shots: (shots.count, shots.reduce(0) { $0 + $1.size }), stale: (old.count, old.reduce(0) { $0 + $1.size }), biggest: old.sorted { $0.size > $1.size }.prefix(3).map(\.url), arrivals: arrivals)
    }
    /// The newest few files of one format, from the two folders someone has let the app look in.
    static func newest(_ ext: String) async -> [URL] {
        let places = Self.places, same = Format.allCases.first { $0.matches(ext) }
        return await Task.detached(priority: .userInitiated) {
            var found: [(url: URL, date: Date)] = []
            for folder in [places.shots, places.downloads] {
                for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.addedToDirectoryDateKey], options: .skipsHiddenFiles)) ?? [] {
                    let ending = url.pathExtension.lowercased()
                    guard same?.matches(ending) ?? (ending == ext) else { continue }
                    found.append((url, (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate ?? .distantPast))
                }
            }
            return found.sorted { $0.date > $1.date }.prefix(3).map(\.url)
        }.value
    }
    /// The newest files a tool could start on.
    static func fitting(_ tool: Tool) async -> [Item] {
        let places = Self.places, wanted = tool.accepts.subtracting([.folder, .other])
        let all = await Task.detached(priority: .userInitiated) {
            var found: [Item] = []
            for (folder, what) in [(places.shots, "Desktop"), (places.downloads, "Download")] {
                for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.addedToDirectoryDateKey], options: .skipsHiddenFiles)) ?? [] where wanted.contains(FileKind(url: url)) {
                    found.append(Item(url: url, what: what, date: (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate ?? .distantPast))
                }
            }
            return found.sorted { $0.date > $1.date }
        }.value
        // Two tools only make sense on some pictures, so theirs are looked at first. If none fits, none is offered.
        guard ["blur-faces", "extract-text"].contains(tool.id) else { return Array(all.prefix(5)) }
        var fits: [Item] = []
        for item in all.prefix(24) where fits.count < 5 && !Task.isCancelled {
            if FileKind(url: item.url) == .pdf { fits.append(item) }
            else if let look = await FileLook.quick(item.url)?.full(), tool.id == "blur-faces" ? !look.faces.isEmpty : look.words >= 6 { fits.append(item) }
        }
        return fits
    }
    /// macOS marks its own captures, whatever language their names are in.
    nonisolated private static func isShot(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0 || ["Screenshot", "Screen Shot", "Screen Recording"].contains { url.lastPathComponent.hasPrefix($0) }
    }
}

/// The one or two things someone is likeliest to want done to a file.
struct Likely: Identifiable {
    let title: String, symbol: String
    var tool: String?
    let act: @MainActor (AppModel) -> Void
    var id: String { title }

    /// `card` is the next step already offered for this file nearby, which isn't said twice.
    @MainActor static func with(_ url: URL, _ look: FileLook?, card: NextStep? = nil) -> [Likely] {
        func tool(_ id: String, _ title: String) -> Likely? { Tools.find(id).map { t in Likely(title: title, symbol: t.symbol, tool: id) { $0.begin(t, [url]) } } }
        func turn(_ format: Format) -> Likely? {
            guard !format.matches(url.pathExtension), let t = Tools.converter(for: FileKind(url: url)) else { return nil }
            return Likely(title: "Make \(format.title)", symbol: t.symbol, tool: t.id) { $0.begin(t, [url], ["format": .text(format.rawValue)], now: true) }
        }
        let all: [Likely?] = switch FileKind(url: url) {
        case .image: [look.map { $0.words >= 6 } == true ? Likely(title: "Copy Text", symbol: "text.viewfinder") { $0.copyText(url) } : nil, turn(.jpeg), look.map { $0.faces.count == 1 && $0.cutout != nil } == true ? tool("remove-background", "Remove Background") : nil, tool("convert-images", "Convert"), tool("compress-images", "Compress")]
        case .video: [tool("compress-video", "Compress"), card?.kind == .shrink ? tool("trim-video", "Trim") : nil, tool("video-to-gif", "Make GIF")]
        case .audio: [turn(.mp3), tool("clean-audio", "Clean Up")]
        case .pdf: [tool("compress-pdf", "Compress"), tool("split-pdf", "Split")]
        case .document: [tool("word-to-pdf", "Make PDF")]
        case .archive: [tool("unzip", "Unzip")]
        case .office, .subtitle, .folder, .other: [Likely(title: "Open", symbol: "arrow.up.forward.app") { _ in NSWorkspace.shared.open(url) }, Likely(title: "Show in Finder", symbol: "folder") { _ in NSWorkspace.shared.activateFileViewerSelecting([url]) }]
        }
        let some = all.compactMap { $0 }
        // "Make JPEG" already says convert.
        let said = some.contains { $0.title.hasPrefix("Make ") } ? some.filter { $0.title != "Convert" } : some, rest = said.filter { $0.tool == nil || $0.tool != card?.tool }
        return Array((rest.isEmpty ? said : rest).prefix(2))
    }
}

extension AppModel {
    /// Sets the step's tool up with its files and settings, in the window.
    func take(_ step: NextStep) {
        guard let tool = Tools.find(step.tool) else { return }
        attachedFromClipboard = false
        begin(tool, step.files, step.settings.filter { id, _ in tool.settings.contains { $0.id == id } }, now: step.startsAtOnce)
        showTool(tool)
    }
    /// Opens a tool with files in it, and starts it if there's nothing left to choose.
    func begin(_ tool: Tool, _ files: [URL], _ settings: SettingValues = [:], now: Bool = false) {
        attached = files; presets = settings; startsAtOnce = now; openTool = tool
    }
    /// The words in a picture, straight to the clipboard, with no file left behind.
    func copyText(_ url: URL) {
        guard let tool = Tools.find("extract-text") else { return }
        Task {
            let space = FileManager.default.temporaryDirectory.appendingPathComponent("words-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: space) }
            do {
                let made = try await Rehearsal.run(tool, [url], tool.defaults, in: space)
                let text = try made.first.map { try String(contentsOf: $0, encoding: .utf8) } ?? ""
                Board.current.clearContents(); Board.current.setString(text, forType: .string)
                notice = "Copied \(text.split(whereSeparator: \.isWhitespace).count.of("word")) from “\(url.lastPathComponent)”."
            } catch { notice = error.localizedDescription }
        }
    }
}
