import AppKit
import Core
import Registry
import SwiftUI

/// Comes before the app itself, so a refusal happens before any window, setting or rule.
@main enum Launch {
    @MainActor static func main() {
        #if !DEBUG
        if let why = StartUp.refusal(CommandLine.arguments, ProcessInfo.processInfo.environment) { fputs(why + "\n", stderr); exit(64) }
        #endif
        PocketknifeApp.main()
    }
}

struct PocketknifeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene {
        Settings { SettingsView().environmentObject(AppModel.shared) }
    }
}

/// Takes the keyboard without bringing the whole app forward.
final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = AppModel.shared
    private var status: NSStatusItem?
    private var panel: FloatingPanel?
    private var window: NSWindow?
    private var wasAsked = false
    #if DEBUG
    var mainWindow: NSWindow? { window }
    var menuPanel: NSPanel? { panel }
    /// SwiftUI puts a delegate of its own in front, so checks can't get at this one through the app.
    private(set) static weak var current: AppDelegate?
    #endif

    /// Debug builds print how long after the process started each launch step was reached.
    static func mark(_ step: String) {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["PK_TIMING"] != nil else { return }
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&name, 4, &info, &size, nil, 0)
        let start = info.kp_proc.p_starttime
        fputs(String(format: "%.2fs %@\n", Date().timeIntervalSince1970 - Double(start.tv_sec) - Double(start.tv_usec) / 1e6, step), stderr)
        #endif
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        Self.mark("will finish launching"); _ = Self.written
        #if DEBUG
        Self.current = self
        #endif
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(opened(_:reply:)), forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let i = CommandLine.arguments.firstIndex(of: "--snapshots"), CommandLine.arguments.count > i + 1 {
            Snapshots.run(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]), only: CommandLine.arguments.count > i + 2 ? CommandLine.arguments[i + 2] : "")
            exit(0)
        }
        #if DEBUG
        if let at = CommandLine.arguments.firstIndex(of: "--find") {
            for phrase in CommandLine.arguments.dropFirst(at + 1) { print(phrase, "→", Finding.missing(phrase).map { "(no tool for \($0.wanted); nearest \($0.nearest.map(\.id)))" } ?? Finding.hits(phrase).prefix(6).map { $0.tool.id + ($0.settings["format"]?.text.map { " [\($0)]" } ?? "") }.joined(separator: ", ")) }
            exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--shots") { let a = CommandLine.arguments; Task { await Shots.run(to: URL(fileURLWithPath: a[i + 1]), only: a.count > i + 2 ? a[i + 2] : ""); exit(0) }; return }
        if let i = CommandLine.arguments.firstIndex(of: "--film") { let a = CommandLine.arguments; Task { for scene in a.dropFirst(i + 2) { await Film.run(to: URL(fileURLWithPath: a[i + 1]), scene) }; fflush(stdout); exit(0) }; return }
        if CommandLine.arguments.contains("--self-check") { Task { let code = await SelfCheck.run(); fflush(stdout); exit(code) }; return }
        #endif
        SuggestionModel.shared.start()
        Self.mark("launched")
        NSApp.servicesProvider = self
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.menuIcon
        item.button?.toolTip = AppInfo.name
        item.button?.setAccessibilityLabel(AppInfo.name)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        status = item
        preparePanel()
        Self.mark("panel ready")
        model.checkFinder()
        MacModel.shared.resume(); CleanUp.shared.projects.tidy()
        SlowModel.shared.start(); StartupModel.shared.start()
        RuleNotice.shared.anchor = { [weak self] in
            guard let button = self?.status?.button, let bar = button.window, let screen = bar.screen else { return nil }
            return (bar.convertToScreen(button.convert(button.bounds, to: nil)), screen)
        }
        RuleNotice.shared.isCovered = { [weak self] in self?.panel?.isVisible ?? false }
        RulesModel.shared.tell = { RuleNotice.shared.show($0) }
        HotKey.shared.action = { [weak self] in self?.togglePanel() }
        HotKey.shared.register(Shortcut(rawValue: model.shortcut) ?? .none)
        model.showTool = { [weak self] in self?.showWindow($0) }
        RecorderModel.shared.clock = { [weak self] time in
            guard let self, let item = self.status else { return }
            item.length = time == nil ? NSStatusItem.squareLength : NSStatusItem.variableLength
            item.button?.image = time == nil ? Self.menuIcon : NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: "Stop recording")
            item.button?.imagePosition = time == nil ? .imageOnly : .imageLeading
            item.button?.font = .monospacedDigitSystemFont(ofSize: 0, weight: .medium)
            item.button?.title = time.map { " " + $0 } ?? ""
            item.button?.setAccessibilityLabel(time.map { "Stop recording, \($0)" } ?? AppInfo.name)
        }
        model.queue.onFinish = { [weak self] job in History.shared.add(job); Recents.shared.finished(job); self?.finished(job) }
        model.queue.onUndo = { History.shared.forget($0.id) }
        #if DEBUG
        // Runs a Finder request without Finder: --perform ACTION FILE...
        if let i = CommandLine.arguments.firstIndex(of: "--perform"), CommandLine.arguments.count > i + 2 {
            receive(CommandLine.arguments[i + 1], Array(CommandLine.arguments[(i + 2)...]))
            return
        }
        #endif
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--click-through") { Task { let code = await ClickThrough.run(self, to: CommandLine.arguments.dropFirst(i + 1).first); fflush(stdout); exit(code) }; return }
        #endif
        // After the checks above, which make their own folders first.
        RulesModel.shared.start()
        // Opened by hand, it shows itself. Started at login, or by Finder with a job to do, it stays in the menu bar.
        let atLogin = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if !model.welcomed || !(atLogin || wasAsked) { model.welcomed = true; showWindow(nil) }
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if isReplaced, !hasVisibleWindows, case .ready = RecorderModel.shared.state, !model.queue.jobs.contains(where: \.isActive) { startNewer() } else { showWindow(nil) }
        return false
    }
    /// It lives on in the menu bar, so without this a new version put in its place wouldn't show until the old one is quit.
    private var isReplaced: Bool { Self.written.map { was in Self.stamp().map { $0 != was } ?? false } ?? false }
    private static let written = stamp()
    private static func stamp() -> Date? { Bundle.main.executablePath.flatMap { try? FileManager.default.attributesOfItem(atPath: $0)[.modificationDate] as? Date } }
    private func startNewer() {
        let how = NSWorkspace.OpenConfiguration(); how.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: how) { app, _ in Task { @MainActor in if app != nil { NSApp.terminate(nil) } else { self.showWindow(nil) } } }
    }
    func applicationDidBecomeActive(_ notification: Notification) { model.checkFinder() }

    static var menuIcon: NSImage { AppIcon.menu }

    // MARK: Panel

    private func preparePanel() {
        let view = PanelView(queue: model.queue) { [weak self] tool in self?.panel?.orderOut(nil); self?.showWindow(tool) }.environmentObject(model)
        let host = NSHostingController(rootView: view)
        host.sizingOptions = .preferredContentSize
        let panel = FloatingPanel(contentViewController: host)
        panel.styleMask = [.borderless, .nonactivatingPanel]
        panel.hidesOnDeactivate = false; panel.level = .popUpMenu
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.animationBehavior = .utilityWindow
        panel.delegate = self
        self.panel = panel
    }

    @objc func togglePanel() {
        // While recording, the icon and the shortcut mean stop.
        if RecorderModel.shared.isRecording { RecorderModel.shared.stop(); return }
        guard let panel else { return }
        if panel.isVisible { panel.orderOut(nil) } else { showPanel() }
    }

    func showPanel() {
        guard let panel, let button = status?.button, let bar = button.window else { return }
        RuleNotice.shared.hide()
        panel.layoutIfNeeded()
        let anchor = bar.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = (bar.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let x = min(max(anchor.midX - panel.frame.width / 2, screen.minX + 8), screen.maxX - panel.frame.width - 8)
        panel.setFrameTopLeftPoint(.init(x: x, y: anchor.minY - 6))
        panel.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: .panelOpened, object: nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        // Stay put while files are being dragged in; close on a click elsewhere.
        if notification.object as? NSWindow === panel, NSEvent.pressedMouseButtons == 0 || !NSApp.isActive { panel?.orderOut(nil) }
    }

    // MARK: Window

    #if DEBUG
    /// A window off screen that checks use, so they never take the keyboard from someone at work.
    var aside: NSWindow? { didSet { window = aside } }
    #endif

    func showWindow(_ tool: Tool?) {
        model.openTool = tool
        #if DEBUG
        if let aside { aside.orderFrontRegardless(); return }
        #endif
        if window == nil {
            let made = NSWindow(contentRect: .init(x: 0, y: 0, width: 1060, height: 720), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            made.title = AppInfo.name; made.toolbarStyle = .unified; made.titlebarAppearsTransparent = true
            made.isReleasedWhenClosed = false; made.delegate = self
            let host = NSHostingView(rootView: WindowView().environmentObject(model))
            // Long text would otherwise stretch the window to fit it.
            host.sizingOptions = []; host.sceneBridgingOptions = [.toolbars, .title]; made.contentMinSize = .init(width: 860, height: 560)
            made.contentView = host
            made.center(); made.setFrameAutosaveName("Main")
            window = made
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === window { NSApp.setActivationPolicy(.accessory) }
    }

    // MARK: Requests from Finder

    /// The small file an archived project leaves behind. Opening it shows what it is, and nothing is restored until someone says so.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let stub = urls.first(where: { $0.pathExtension.lowercased() == Archives.stubEnding }) else { return }
        wasAsked = true; model.welcomed = true
        CleanUp.shared.projects.open(stub: stub)
        CleanUp.shared.tab = "archive-projects"; showWindow(Tools.find("archive-projects"))
    }

    @objc func opened(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        let sender = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value ?? 0
        guard FinderStatus.isOurExtension(sender),
              let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let request = URL(string: text).flatMap(FinderRequest.init(url:)) else { return }
        receive(request.action, request.paths)
    }

    private var fromFinder: Set<UUID> = []

    private func receive(_ action: String, _ paths: [String]) {
        wasAsked = true
        let before = Set(model.queue.jobs.map(\.id))
        model.perform(action, on: paths)
        fromFinder.formUnion(Set(model.queue.jobs.map(\.id)).subtracting(before))
        if action == "open" { showWindow(nil) } else if action == "ask" || model.notice != nil { showPanel() }
        // Quick jobs just finish. Slower ones show themselves in the menu bar.
        Task {
            try? await Task.sleep(for: .seconds(1))
            if model.queue.jobs.contains(where: { fromFinder.contains($0.id) && $0.isActive }) { status?.button?.contentTintColor = .controlAccentColor }
        }
    }

    private func finished(_ job: Job) {
        Self.mark("job finished: \(job.name)")
        if !model.queue.jobs.contains(where: \.isActive) { status?.button?.contentTintColor = nil }
        guard fromFinder.remove(job.id) != nil else { return }
        if case .failed = job.state { showPanel(); return }
        // Select everything from this batch once the last of it is done.
        finishedFromFinder += job.outputs.map(\.url)
        if fromFinder.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(finishedFromFinder); finishedFromFinder = [] }
    }
    private var finishedFromFinder: [URL] = []

    // MARK: Services, which reach the iCloud folders the Finder extension can't

    @objc func convertService(_ board: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) { popUp(board) { $0.convert.flatMap { [($0.title, $0.items)] } } }
    @objc func actionsService(_ board: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) { popUp(board) { [(nil, $0.actions)] } }

    private var offered: [FileMenu.Item] = []
    private func popUp(_ board: NSPasteboard, _ pick: (FileMenu) -> [(String?, [FileMenu.Item])]) {
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let sections = pick(FileMenu(urls: urls))
        offered = sections.flatMap(\.1)
        let menu = NSMenu()
        var tag = 0
        for (title, items) in sections {
            if let title { menu.addItem(.sectionHeader(title: title)) }
            for item in items { let entry = NSMenuItem(title: item.title, action: #selector(choose(_:)), keyEquivalent: ""); entry.target = self; entry.tag = tag; tag += 1; menu.addItem(entry) }
        }
        if tag == 0 { menu.addItem(withTitle: "Nothing for this selection yet", action: nil, keyEquivalent: "") }
        // Answer Finder first: it waits for this method to return.
        DispatchQueue.main.async { menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }
    }
    @objc private func choose(_ sender: NSMenuItem) {
        guard offered.indices.contains(sender.tag) else { return }
        receive(offered[sender.tag].action, offered[sender.tag].paths)
    }
}
