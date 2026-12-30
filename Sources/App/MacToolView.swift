import AppKit
import Core
import Registry
import SwiftUI

/// The Mac tools. Each has a small screen of its own under one shared heading.
struct MacToolView: View {
    let tool: Tool
    @EnvironmentObject var model: AppModel

    var body: some View {
        switch tool.id {
        case "uninstall-app": UninstallScreen().frame(maxHeight: .infinity, alignment: .top).paper(Theme.color(.mac))
        case "slow-mac": SlowView()
        case "clipboard-history": ClipboardScreen(history: MacModel.shared.clipboard, tool: tool)
        default: ToolPage(tool: tool) { screen }
        }
    }

    @ViewBuilder private var screen: some View {
        switch tool.id {
        case "battery-health": BatteryScreen()
        case "network-speed": NetworkScreen()
        case "disk-speed": DiskSpeedScreen()
        case "keep-awake": AwakeScreen()
        case "eject-disks": EjectScreen()
        case "wifi-qr": WiFiScreen()
        case "presentation-mode": PresentScreen()
        case "clean-keyboard": CleanKeyboardScreen()
        case "dead-pixels": PixelScreen()
        case "startup-items": StartupScreen()
        case "damaged-app": DamagedScreen()
        case "reset-permissions": PermissionsScreen()
        case "hidden-settings": HiddenSettingsScreen()
        case "display-control": DisplayScreen()
        case "mouse-fixes": MouseScreen()
        default: EmptyView()
        }
    }
}

/// Runs one piece of work at a time and holds its result or its problem.
@MainActor final class Runner<Value: Sendable>: ObservableObject {
    @Published var value: Value?
    @Published var problem: String?
    @Published var progress = 0.0
    @Published private(set) var isBusy = false
    private var task: Task<Void, Never>?
    func run(_ work: @escaping @Sendable () async throws -> Value) {
        guard !isBusy else { return }
        isBusy = true; problem = nil; progress = 0
        task = Task {
            do { value = try await work() } catch is CancellationError {} catch { problem = error.localizedDescription }
            isBusy = false
        }
    }
    func stop() { task?.cancel() }
}

struct ProblemText: View { let text: String?; var body: some View { if let text { Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.alert).fixedSize(horizontal: false, vertical: true).isNote() } } }
struct Hint: View { let text: String; init(_ text: String) { self.text = text }; var body: some View { Text(text).font(.system(size: 12)).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true).isNote() } }
private struct Figure: View {
    let title: String, value: String
    var body: some View { VStack(alignment: .leading, spacing: 2) { Text(value).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText()); Text(title).font(.system(size: 13)).foregroundStyle(Theme.quiet) }.accessibilityElement(children: .combine).padding(18).frame(maxWidth: .infinity, alignment: .leading).card() }
}
private struct Row<Trailing: View>: View {
    let title: String, detail: String
    @ViewBuilder let trailing: Trailing
    var body: some View {
        HStack { VStack(alignment: .leading, spacing: 2) { Text(title); if !detail.isEmpty { Text(detail).font(Theme.Text.small).foregroundStyle(Theme.quiet).lineLimit(2).truncationMode(.middle) } }; Spacer(minLength: 12); trailing }
    }
}
/// A list of the apps on this Mac, or any app from a folder.
private struct AppPicker: View {
    @Binding var app: InstalledApp?
    /// Under the tool's name there's nothing else to choose, so it goes without its title.
    var titled = true
    @State private var apps: [InstalledApp] = []
    var body: some View {
        HStack {
            if titled { Pick("App", selection: $app) { options } } else { Picker("App", selection: $app) { options }.labelsHidden().fixedSize() }
            Button("Browse") {
                let panel = NSOpenPanel(); panel.allowedContentTypes = [.application]; panel.directoryURL = URL(fileURLWithPath: "/Applications")
                if panel.runModal() == .OK, let url = panel.url { app = InstalledApp(url) }
            }
        }.task { apps = await Task.detached { InstalledApp.all() }.value }
    }
    @ViewBuilder private var options: some View {
        Text("Choose an app").tag(InstalledApp?.none)
        if let app, !apps.contains(app) { Text(app.name).tag(InstalledApp?.some(app)) }
        ForEach(apps) { Text($0.name).tag(InstalledApp?.some($0)) }
    }
}

private struct BatteryScreen: View {
    @StateObject private var run = Runner<[TextResult]>()
    var body: some View {
        Rows {
            ProblemText(text: run.problem)
            ForEach(run.value ?? []) { line in Row(title: line.title, detail: "") { Text(line.text).textSelection(.enabled) } }
            if run.isBusy { ProgressView().isBare() } else { Button("Check Again") { run.run { try await Battery.report() } }.main(false) }
        }.onAppear { run.run { try await Battery.report() } }
    }
}

private struct NetworkScreen: View {
    @StateObject private var run = Runner<NetworkSpeed.Result>()
    private func speed(_ v: Double) -> String { "\(v.formatted(.number.precision(.fractionLength(v < 10 ? 1 : 0)))) Mbps" }
    var body: some View {
        Rows {
            Hint("Runs the test built into macOS, which talks to Apple's servers. It takes about 20 seconds and can use a few hundred megabytes.")
            ProblemText(text: run.problem)
            if let v = run.value {
                HStack(spacing: 14) { Figure(title: "Download", value: speed(v.down)); Figure(title: "Upload", value: speed(v.up)) }.isBare()
                HStack(spacing: 14) { if let d = v.delay { Figure(title: "Delay", value: "\(Int(d.rounded())) ms") }; if let b = v.busy { Figure(title: "Delay while busy", value: "\(Int(b.rounded())) ms") } }.isBare()
            }
            if run.isBusy { HStack(spacing: 12) { ProgressView().controlSize(.small); Text("Testing"); Spacer(); Button("Stop") { run.stop() } } }
            else { Button(run.value == nil ? "Start" : "Test Again") { run.run { try await NetworkSpeed.measure() } }.main() }
        }.onDisappear { run.stop() }
    }
}

private struct DiskSpeedScreen: View {
    @StateObject private var run = Runner<DiskSpeed.Result>()
    @State private var disks: [(name: String, folder: URL)] = [("This Mac", FileManager.default.temporaryDirectory)]
    @State private var choice = 0
    private func speed(_ v: Double) -> String { "\(Int(v.rounded()).formatted()) MB/s" }
    var body: some View {
        Rows {
            Hint("Writes a 1 GB file and reads it back, then removes it.")
            if disks.count > 1 { Pick("Disk", selection: $choice) { ForEach(Array(disks.enumerated()), id: \.offset) { Text($1.name).tag($0) } }.disabled(run.isBusy) }
            ProblemText(text: run.problem)
            if let v = run.value { HStack(spacing: 14) { Figure(title: "Write", value: speed(v.write)); Figure(title: "Read", value: speed(v.read)) }.isBare() }
            if run.isBusy { HStack { ProgressView(value: run.progress); Button("Stop") { run.stop() } } }
            else { Button(run.value == nil ? "Start" : "Test Again", action: start).main() }
        }
        .onAppear { disks = [("This Mac", FileManager.default.temporaryDirectory)] + Volumes.removable().map { ($0.name, $0.url) } }
        .onChange(of: choice) { run.value = nil }
        .onDisappear { run.stop() }
    }
    private func start() {
        let folder = disks[choice].folder, run = run
        run.run { try await DiskSpeed.measure(in: folder) { done in Task { @MainActor in run.progress = done } } }
    }
}

private struct AwakeScreen: View {
    @ObservedObject private var mac = MacModel.shared
    @AppStorage("mac.awake.minutes", store: Kept.store) private var minutes = 60
    @AppStorage("mac.awake.screen", store: Kept.store) private var screenToo = true
    var body: some View {
        Rows {
            if mac.isAwake {
                Text(mac.awakeUntil.map { "Awake until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Awake until you turn it off").font(Theme.Text.heading)
                Button("Turn Off") { mac.sleepAgain() }.main()
            } else {
                Pick("For", selection: $minutes) { Text("15 minutes").tag(15); Text("1 hour").tag(60); Text("2 hours").tag(120); Text("5 hours").tag(300); Text("Until I turn it off").tag(0) }
                Toggle("Keep the screen on too", isOn: $screenToo)
                Button("Keep Awake") { mac.stayAwake(minutes: minutes == 0 ? nil : minutes, screenToo: screenToo) }.main()
            }
            Hint("Closing a laptop's lid still puts it to sleep. This also ends when Pocketknife quits.")
        }
    }
}

private struct EjectScreen: View {
    @State private var disks: [Volumes.Volume] = []
    @State private var problems: [String] = []
    @State private var busy = false
    var body: some View {
        Rows {
            ForEach(problems, id: \.self) { ProblemText(text: $0) }
            if disks.isEmpty { Hint("Nothing is plugged in that can be ejected.") }
            ForEach(disks) { disk in Row(title: disk.name, detail: "\(disk.free.bytes) free of \(disk.size.bytes)") { Button("Eject") { eject([disk]) }.accessibilityLabel("Eject \(disk.name)") } }
            if disks.count > 1 { Button("Eject All") { eject(disks) }.main() }
        }
        .disabled(busy).onAppear(perform: look)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in look() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in look() }
    }
    private func look() { disks = Volumes.removable() }
    private func eject(_ list: [Volumes.Volume]) { busy = true; problems = []; Task { for disk in list { if let why = await Volumes.eject(disk) { problems.append(why) } }; busy = false; look() } }
}

private struct WiFiScreen: View {
    @StateObject private var run = Runner<String>()
    @State private var names: [String] = []
    @State private var name = ""
    @State private var password = ""
    @State private var shown = false
    var body: some View {
        Rows {
            HStack {
                TextField("Network name", text: $name).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                if !names.isEmpty { Menu("Saved networks") { ForEach(names, id: \.self) { n in Button(n) { name = n; password = "" } } }.fixedSize() }
            }
            HStack {
                Group { if shown { TextField("Password", text: $password) } else { SecureField("Password", text: $password) } }.textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                Toggle("Show", isOn: $shown)
                Button("Get the Saved One") { let n = name; run.run { try await WiFi.password(for: n) } }.disabled(name.isEmpty || run.isBusy)
            }
            Hint("macOS asks for an administrator's name and password before it hands over a saved one. Nothing here is stored or sent.")
            ProblemText(text: run.problem)
            if !name.isEmpty, let data = try? TextTools.qr(WiFi.code(name: name, password: password)), let image = NSImage(data: data) {
                Image(nsImage: image).resizable().interpolation(.none).frame(width: 240, height: 240).padding(18).background(.white, in: .rect(cornerRadius: 18, style: .continuous)).shadow(color: .black.opacity(0.1), radius: 8, y: 3).draggable(Image(nsImage: image)).accessibilityLabel("Wi-Fi code for \(name)").frame(maxWidth: .infinity).isBare()
                Text(password.isEmpty ? "Point a phone's camera at this to join. Without a password it only works for open networks." : "Point a phone's camera at this to join.").foregroundStyle(.secondary).frame(maxWidth: .infinity).isBare()
                Button("Copy Picture") { let board = Board.current; board.clearContents(); board.setData(data, forType: .png); if !password.isEmpty { board.setString("", forType: .init("org.nspasteboard.ConcealedType")) } }
            }
        }
        .task { names = await WiFi.saved() }
        .onChange(of: run.value) { if let word = run.value { password = word; run.value = nil } }
    }
}

private struct ClipboardScreen: View {
    @ObservedObject var history: ClipboardHistory
    let tool: Tool
    @State private var search = ""
    private var shown: [ClipboardHistory.Item] { search.isEmpty ? history.items : history.items.filter { words($0).localizedCaseInsensitiveContains(search) } }
    private func words(_ item: ClipboardHistory.Item) -> String { switch item.content { case .text(let t): t; case .files(let f): f.map(\.lastPathComponent).joined(separator: ", "); case .picture: "Picture" } }
    var body: some View {
        ToolPage(tool: tool) {
            Rows {
                Toggle("Remember what I copy", isOn: Binding { history.isOn } set: { MacModel.shared.keepClipboard($0) })
                Hint("Keeps the last 100 things in memory, and forgets them when Pocketknife quits. Passwords copied from a password manager are skipped when it marks them.")
            }
            if !history.items.isEmpty {
                HStack { TextField("Search", text: $search).textFieldStyle(.roundedBorder).controlSize(.large).frame(maxWidth: 260); Spacer(); Button("Clear") { history.clear() } }
                Rows {
                    ForEach(shown) { item in
                        HStack(spacing: 12) {
                            if case .picture(let data) = item.content, let image = NSImage(data: data) { Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: 120, maxHeight: 60).clipShape(.rect(cornerRadius: 6, style: .continuous)) }
                            else if case .files(let files) = item.content, let first = files.first { FileIcon(url: first, size: 28); Text(words(item).prefix(300)).lineLimit(2) }
                            else { Text(words(item).prefix(300)).lineLimit(2) }
                            Spacer(minLength: 12)
                            Text(item.at.formatted(date: .omitted, time: .shortened)).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                            Button("Copy") { history.copy(item) }
                            Button { history.remove(item) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Remove").accessibilityLabel("Remove")
                        }
                    }
                }
            }
        }
    }
}

private struct UninstallScreen: View {
    @EnvironmentObject var model: AppModel
    @State private var app: InstalledApp?
    @State private var review: Review?
    @State private var problem: String?
    var body: some View {
        VStack(spacing: 0) {
            if let app, review != nil {
                HStack(spacing: 14) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 44, height: 44).accessibilityHidden(true)
                    AppPicker(app: $app).controlSize(.large)
                    Spacer(minLength: 0)
                }.padding(.horizontal, 24).padding(.vertical, 14)
            }
            ProblemText(text: problem).padding(.horizontal, 24)
            if let review { ReviewList(review: review, note: "The app and what it left in your Library. Look through the list first: some of it may be things you made.") }
            else { VStack(spacing: 20) {
                ToolPlate(tool: Tools.find("uninstall-app")!)
                AppPicker(app: $app, titled: false).controlSize(.large).fixedSize()
                Text("You’ll see the whole list before anything moves.").foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .onChange(of: app) { find() }
        .onAppear { if let first = model.attached.first { app = InstalledApp(first); model.attached = [] } }
    }
    private var tool: Uninstaller {
        #if DEBUG
        if let root = Finders.fixture { return Uninstaller(library: root.appendingPathComponent("Library"), apps: [root.appendingPathComponent("Applications")]) }
        #endif
        return Uninstaller()
    }
    private func find() {
        review = nil; problem = nil
        guard let app else { return }
        let tool = tool
        Task {
            do {
                let found = try await tool.find(app)
                guard self.app == app else { return }
                let made = Review([.init(title: app.name, items: found.filter(\.sure)), .init(title: "Might belong to it", items: found.filter { !$0.sure })], removing: Set(found.filter(\.sure).map(\.id)))
                made.cleanup.move = { await tool.trash($0, of: app) }
                review = made
            } catch { problem = error.localizedDescription }
        }
    }
}

private struct PresentScreen: View {
    @ObservedObject private var mac = MacModel.shared
    var body: some View {
        Rows {
            Toggle("Presenting", isOn: Binding { mac.isPresenting } set: { mac.present($0) })
            Hint("Hides everything on the desktop behind your wallpaper and keeps the screen on. Your files stay where they are.")
            Hint("macOS doesn't let apps silence notifications, so turn on Do Not Disturb yourself.")
            Button("Open Focus Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension")!) }.main(false)
        }
    }
}

private struct CleanKeyboardScreen: View {
    @ObservedObject private var mac = MacModel.shared
    @State private var refused = false
    var body: some View {
        Rows {
            if let end = mac.cleaningUntil {
                Text("The keyboard is off").font(Theme.Text.heading)
                HStack(spacing: 4) { Text("It comes back in"); Text(timerInterval: Date.now...max(end, .now + 1), countsDown: true).monospacedDigit() }
                Button("Done Cleaning") { mac.doneCleaning() }.main()
            } else {
                Hint("Turns the keys off for two minutes so you can wipe them. The mouse or trackpad still works, and the power button always does.")
                Button("Turn the Keyboard Off") { refused = !mac.clean() }.main()
                if refused { ProblemText(text: "macOS needs your permission first. Allow Pocketknife under Accessibility in Privacy & Security, then press the button again.") }
            }
        }
    }
}

private struct PixelScreen: View {
    var body: some View {
        Rows {
            Hint("Fills the screen with black, white, red, green and blue in turn. Look for a dot that doesn't match. Click for the next color, or press Esc to stop.")
            Button("Start") { PixelTest.shared.start() }.main()
        }
    }
}

private struct StartupScreen: View {
    @State private var items: [StartupItem]?
    @State private var problem: String?
    var body: some View {
        Rows {
            Hint("Programs that start by themselves. A change counts from the next time you log in. Apps that use macOS's newer way are listed in System Settings.")
            Button("Open Login Items Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!) }.main(false)
            ProblemText(text: problem)
            if items?.isEmpty == true { Hint("There are none.") }
            ForEach(items ?? []) { item in
                Row(title: item.label, detail: "\(item.reach.rawValue)\(item.startsAtLogin ? "" : ", when it's needed"). \(item.program)") {
                    if item.canSwitch { Toggle("On", isOn: Binding { item.isOn } set: { set(item, $0) }).toggleStyle(.switch).labelsHidden().accessibilityLabel(item.label) } else { Text("Needs an administrator").font(Theme.Text.small).foregroundStyle(Theme.quiet) }
                }
            }
        }.task { items = await StartupItem.all() }
    }
    private func set(_ item: StartupItem, _ on: Bool) { Task { do { try await StartupItem.set(item.label, on: on); problem = nil } catch { problem = error.localizedDescription }; items = await StartupItem.all() } }
}

private struct DamagedScreen: View {
    @EnvironmentObject var model: AppModel
    @State private var app: InstalledApp?
    @State private var result: AppCheck?
    @State private var asking = false
    @State private var message: String?
    @State private var problem: String?
    var body: some View {
        Rows {
            Hint("macOS marks apps from the internet and checks them before they first open. Sometimes that check says a good app is damaged.")
            AppPicker(app: $app)
            ProblemText(text: problem)
            if let message { Text(message) }
            if let app, let result {
                Text(result.explanation).fixedSize(horizontal: false, vertical: true)
                if result.canLetThrough { Button("Let “\(app.name)” through") { asking = true }.main() }
            }
        }
        .onAppear { if let first = model.attached.first { app = InstalledApp(first); model.attached = [] } }
        .task(id: app) { result = nil; message = nil; problem = nil; if let app { result = await AppCheck.look(app.url) } }
        .confirmationDialog("Let “\(app?.name ?? "")” skip macOS's safety check?", isPresented: $asking) {
            Button("Let It Through") { Task { guard let app else { return }; do { try await AppCheck.letThrough(app.url); message = "Done. Open “\(app.name)” as usual."; result = await AppCheck.look(app.url) } catch { problem = error.localizedDescription } } }
        } message: { Text("This check stops harmful apps. Only skip it if you know who made this app and got it from them.") }
    }
}

private struct PermissionsScreen: View {
    @State private var app: InstalledApp?
    @State private var kind = "All"
    @State private var asking = false
    @State private var message: String?
    @State private var problem: String?
    var body: some View {
        Rows {
            Hint("Makes macOS forget what you allowed an app to do, so it asks again. This often fixes an app that can't see the camera, the screen or a folder.")
            AppPicker(app: $app)
            Pick("Forget", selection: $kind) { ForEach(Permissions.kinds, id: \.id) { Text($0.name).tag($0.id) } }
            Button("Reset") { asking = true }.main().disabled(app == nil)
            ProblemText(text: problem)
            if let message { Text(message) }
        }
        .onChange(of: app) { message = nil; problem = nil }
        .confirmationDialog("Reset permissions for “\(app?.name ?? "")”?", isPresented: $asking) {
            Button("Reset") { Task { guard let app else { return }; message = nil; problem = nil; do { try await Permissions.reset(kind, for: app); message = "Done. Quit “\(app.name)” and open it again." } catch { problem = error.localizedDescription } } }
        } message: { Text("You'll have to allow it again the next time it asks.") }
    }
}

private struct HiddenSettingsScreen: View {
    @State private var on: Set<String> = []
    @State private var waiting: Set<String> = []
    @State private var problem: String?
    private var groups: [String] { HiddenSetting.all.map(\.group).reduce(into: []) { if !$0.contains($1), $1 != "Mouse" { $0.append($1) } } }
    var body: some View {
        Rows {
            Hint("Switching one off puts back what you had before.")
            ProblemText(text: problem)
            ForEach(waiting.sorted(), id: \.self) { name in Row(title: "\(name) has to restart to show this", detail: "It comes back by itself in a moment.") { Button("Restart \(name)") { waiting.remove(name); Task { try? await HiddenSetting.restart(name) } } } }
            ForEach(groups, id: \.self) { group in
                Text(group).font(Theme.Text.heading).padding(.top, 6).padding(.horizontal, 4).isBare()
                ForEach(HiddenSetting.all.filter { $0.group == group }) { setting in
                    Toggle(setting.title, isOn: Binding { on.contains(setting.id) } set: { set(setting, $0) })
                }
            }
            Hint("The ones for typing and saving count for apps you open from now on.")
        }.onAppear(perform: read)
    }
    private func read() { on = Set(HiddenSetting.all.filter { $0.isOn() }.map(\.id)) }
    private func set(_ setting: HiddenSetting, _ wanted: Bool) { do { try setting.set(wanted); problem = nil; if let name = setting.restarts { waiting.insert(name) } } catch { problem = error.localizedDescription }; read() }
}

private struct DisplayScreen: View {
    @State private var displays: [Displays.Display] = []
    @State private var before: (display: CGDirectDisplayID, mode: Int32)?
    @State private var left = 0
    @State private var problem: String?
    var body: some View {
        Rows {
            ProblemText(text: problem)
            if before != nil { Row(title: "Keep this size?", detail: "Going back in \(left) seconds") { HStack { Button("Go Back") { goBack() }; Button("Keep") { before = nil }.main() } } }
            ForEach(displays) { display in
                Pick(display.name, selection: Binding { display.current } set: { set(display, $0) }) { ForEach(display.modes) { Text($0.name).tag($0.number) } }
            }
            Hint("Every size this display offers, including those macOS hides. It goes back to normal when you log out.")
        }
        .onAppear { displays = Displays.all() }
        .onDisappear { if before != nil { goBack() } }
        .task(id: before?.mode) { guard before != nil else { return }; left = 15; while left > 0 { try? await Task.sleep(for: .seconds(1)); if Task.isCancelled { return }; left -= 1 }; goBack() }
    }
    private func set(_ display: Displays.Display, _ mode: Int32) {
        guard mode != display.current else { return }
        do { try Displays.set(mode, on: display.id); problem = nil; if before == nil { before = (display.id, display.current) } } catch { problem = error.localizedDescription }
        displays = Displays.all()
    }
    private func goBack() { if let old = before { before = nil; try? Displays.set(old.mode, on: old.display); displays = Displays.all() } }
}

private struct MouseScreen: View {
    @ObservedObject private var mac = MacModel.shared
    @State private var straight = false
    @State private var refused = false
    @State private var problem: String?
    private let setting = HiddenSetting.all.first { $0.id == "straight-mouse" }!
    var body: some View {
        Rows {
            Toggle("Scroll the other way with a mouse wheel", isOn: Binding { mac.wheelReversed } set: { refused = !mac.reverseWheel($0) })
            Hint("The trackpad keeps its own direction. Works while Pocketknife is running.")
            if refused { ProblemText(text: "macOS needs your permission first. Allow Pocketknife under Accessibility in Privacy & Security, then switch this on again.") }
            Toggle("Move the pointer exactly as far as the mouse", isOn: Binding { straight } set: { do { try setting.set($0); problem = nil } catch { problem = error.localizedDescription }; straight = setting.isOn() })
            Hint("Turns off pointer acceleration. Plug the mouse in again, or log out and back in, to feel it.")
            ProblemText(text: problem)
        }.onAppear { straight = setting.isOn() }
    }
}
