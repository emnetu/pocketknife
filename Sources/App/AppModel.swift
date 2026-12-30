import AppKit
import Core
import FinderSync
import Registry
import ServiceManagement
import SwiftUI

enum Place: Hashable { case home, cleanUp, activity, category(ToolCategory), tool(String) }

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let queue = JobQueue()
    /// Snapshots set this to judge the design with every planned tool. People only ever see finished ones.
    var tools = Tools.ready

    @Published var openTool: Tool?
    /// Someone asked, on Home, for the connected AI to do the picking. Clean Up reads it once.
    var letChoose = false
    @Published var attached: [URL] = []
    @Published var attachedFromClipboard = false
    /// Settings the next tool opens with, when Ask has already chosen them.
    var presets: SettingValues = [:]
    /// Set when the choice has already been made, so the tool starts as it opens.
    var startsAtOnce = false
    /// How often each tool has been used, on this Mac only.
    @AppStorage("toolUses", store: Kept.store) private var uses = ""
    private var counts: [String: Int] { Dictionary(uses.split(separator: ",").compactMap { let p = $0.split(separator: ":"); return p.count == 2 ? (String(p[0]), Int(p[1]) ?? 0) : nil }, uniquingKeysWith: +) }
    func count(_ tool: Tool) { var all = counts; all[tool.id, default: 0] += 1; uses = all.map { "\($0.key):\($0.value)" }.joined(separator: ",") }
    var favourites: (tools: [Tool], used: Bool) {
        let mine = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.compactMap { Tools.find($0.key) }, start = ["record-screen", "remove-background", "compress-video", "merge-pdfs"].compactMap(Tools.find)
        return (Array((mine + start.filter { s in !mine.contains { $0.id == s.id } }).prefix(4)), mine.count >= 2)
    }
    /// Where the window is when no tool is open.
    @Published var place = Place.home
    @AppStorage("pinnedTools", store: Kept.store) private var pinnedIDs = "record-screen,free-up-space,convert-images,compress-video,merge-pdfs"
    var pinned: [Tool] { pinnedIDs.split(separator: ",").compactMap { id in tools.first { $0.id == id } } }
    func isPinned(_ tool: Tool) -> Bool { pinnedIDs.split(separator: ",").contains { $0 == tool.id } }
    func pin(_ tool: Tool, _ on: Bool) {
        var ids = pinnedIDs.split(separator: ",").map(String.init).filter { $0 != tool.id }
        if on { ids.append(tool.id) }
        objectWillChange.send(); pinnedIDs = ids.joined(separator: ",")
    }
    func go(_ place: Place) { openTool = nil; self.place = place }
    /// Whether the search field is open over the window.
    @Published var searching = false
    /// Opens a tool afresh, even if it's the one already showing.
    func reopen(_ tool: Tool) { if openTool?.id == tool.id { visit += 1 }; openTool = tool }
    @Published private(set) var visit = 0
    @Published var notice: String?
    /// Nil until macOS has answered.
    @Published var finderEnabled: Bool?
    private var checkingFinder = false

    /// Brings the window forward on a tool. The app delegate fills this in.
    var showTool: (Tool?) -> Void = { _ in }

    @AppStorage("resultsFolder", store: Kept.store) var resultsFolder = ""
    @AppStorage("imageQuality", store: Kept.store) var imageQuality = 0.85
    @AppStorage("welcomed", store: Kept.store) var welcomed = false
    @AppStorage("shortcut", store: Kept.store) var shortcut = Shortcut.optionCommandK.rawValue

    /// Where results from the window go: the folder people picked, or a new dated one in Downloads.
    var windowDestination: Destination {
        #if DEBUG
        if let root = Finders.fixture { return .folder(root.appendingPathComponent("Results", isDirectory: true)) }
        #endif
        if !resultsFolder.isEmpty { return .folder(URL(fileURLWithPath: resultsFolder, isDirectory: true)) }
        let day = Date().formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        return .folder(URL.downloadsDirectory.appendingPathComponent("\(AppInfo.name) \(day)", isDirectory: true))
    }

    func chooseDestination() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { objectWillChange.send(); resultsFolder = url.path }
    }

    /// macOS can take seconds to answer this, so it never runs on the main thread, and never twice at once.
    func checkFinder() {
        guard !checkingFinder else { return }
        checkingFinder = true
        Task {
            let answer = await Task.detached { FIFinderSyncController.isExtensionEnabled }.value
            if finderEnabled != answer { finderEnabled = answer }
            checkingFinder = false
        }
    }

    @discardableResult
    func run(_ tool: Tool, _ files: [URL], _ settings: SettingValues = [:], to destination: Destination) -> Job? {
        do { return try queue.add(tool, inputs: files, settings: settings, destination: destination) }
        catch { notice = error.localizedDescription; return nil }
    }

    /// Joining files is one job. Everything else is one for each file, so each can finish or fail alone.
    func start(_ tool: Tool, _ files: [URL], _ settings: SettingValues, to destination: Destination) -> [Job] {
        var files = files
        if let size = tool.target(in: settings), size > 0 {
            let big = files.filter { $0.bytes >= TargetSize.bytes(size) }, small = files.count - big.count
            if small > 0 { notice = files.count == 1 ? "“\(files[0].lastPathComponent)” is already under \(TargetSize.words(size)), so it was left as it is." : "\(small.of("file")) \(small == 1 ? "is" : "are") already under \(TargetSize.words(size)), so \(small == 1 ? "it was" : "they were") left as \(small == 1 ? "it is" : "they are")." }
            files = big
        }
        guard !files.isEmpty else { return [] }
        count(tool)
        return (tool.joins ? [files] : files.map { [$0] }).compactMap { run(tool, $0, settings, to: destination) }
    }

    /// Everything that starts from a selection comes through here: Finder, Services and the drop zone.
    func perform(_ raw: String, on paths: [String], to destination: Destination = .besideOriginal) {
        guard let action = FileAction(raw) else { notice = "That action isn't available in this version."; return }
        let files = paths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !files.isEmpty else { notice = "Those files can't be found any more."; return }
        switch action {
        case .convert(let format):
            guard let tool = Tools.converter(for: FileKind(url: files[0])) else { return }
            var settings: SettingValues = ["format": .text(format.rawValue)]
            if tool.id == "convert-images" { settings["quality"] = .number(imageQuality) }
            // One job for each file, so one bad file doesn't hold back the rest.
            for file in files { run(tool, [file], settings, to: destination) }
        case .tool(let id):
            guard let tool = Tools.find(id) else { return }
            if tool.runsInQueue { _ = start(tool, files, [:], to: destination) } else { attached = files; showTool(tool) }
        case .ask, .open:
            attached = files
            openTool = nil
        }
    }

    /// Every tool when nothing is typed. A tab of a panel shows only when it's asked for.
    func search(_ text: String) -> [Tool] { text.trimmingCharacters(in: .whitespaces).isEmpty ? tools : Finding.hits(text, in: tools).map(\.tool) }

    func attachClipboard() {
        let board = Board.current
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            attached = files; attachedFromClipboard = false
        } else if let data = board.data(forType: .png) ?? board.data(forType: .tiff).flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }) {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("clipboard-\(UUID().uuidString)")
            let file = folder.appendingPathComponent("Clipboard image.png")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: file)
                attached = [file]; attachedFromClipboard = true
            } catch { notice = "The clipboard image couldn't be read." }
        } else { notice = "There's no file or image on the clipboard." }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do { newValue ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { notice = "macOS didn't allow that change. You can set it in System Settings, under Login Items." }
            objectWillChange.send()
        }
    }
}

extension Job {
    var name: String { inputs.count == 1 ? inputs[0].lastPathComponent : "\(inputs.count) files" }
    var detail: String {
        switch state {
        case .waiting: "Waiting"
        case .running: progress > 0 ? "\(tool.name), \(Int(progress * 100))%" : tool.name
        case .done: outputs.count == 1 ? "Saved as \(outputs[0].url.lastPathComponent)" : "\(outputs.count) files saved"
        case .failed(let why): why
        case .cancelled: "Canceled"
        case .undone: "Undone. The new file is in the Trash."
        }
    }
}
