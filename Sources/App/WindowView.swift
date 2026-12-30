import Core
import FinderSync
import Registry
import SwiftUI

struct WindowView: View {
    @EnvironmentObject var model: AppModel
    @State private var text = ""

    var body: some View {
        Group {
            switch model.openTool {
            case let tool? where tool.id == "storage-explorer": StorageView(tool: tool)
            case let tool? where tool.id == "find-duplicates": DuplicatesView(tool: tool)
            case let tool? where ["batch-rename", "organize-downloads"].contains(tool.id): MovesView(tool: tool).id(tool.id)
            case let tool? where tool.id == "record-screen": RecorderView(tool: tool)
            case let tool? where tool.id == "ask": AskView()
            case let tool? where tool.id == "free-up-space": FreeUpView(tool: tool)
            case let tool? where tool.id == "screenshot-sweep": SweepView(tool: tool)
            case let tool? where tool.engine == .panel || tool.panel != nil: DeveloperView(tool: tool)
            case let tool? where tool.engine == .text: TextToolView(tool: tool).id(tool.id)
            case let tool? where tool.engine == .mac: MacToolView(tool: tool).id(tool.id)
            case let tool? where tool.engine == .own: CaptureToolView(tool: tool).id(tool.id)
            case let tool? where tool.engine == .language: LanguageToolView(tool: tool).id(tool.id)
            case let tool? where tool.hasEditor: EditToolView(tool: tool, queue: model.queue).id(tool.id)
            case let tool?: ToolView(tool: tool, queue: model.queue).id(tool.id)
            case nil: home
            }
        }
        .frame(minWidth: 780, minHeight: 520)
        .background(Theme.foam)
    }

    private var home: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.xs) {
                Spacer().frame(width: 64)
                Spacer()
                tab("All", nil)
                ForEach(ToolCategory.allCases.filter { c in model.tools.contains { $0.category == c } }, id: \.self) { tab($0.title, $0) }
                Spacer()
                TextField("Ask or search", text: $text).onSubmit { if model.search(text).isEmpty { askInstead() } else { model.openTool = model.search(text).first; text = "" } }.textFieldStyle(.plain).font(Theme.Text.body).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 10).frame(width: 150, height: 28).recess(radius: Theme.Radius.control)
            }.padding(.horizontal, Theme.Space.l).frame(height: 52)
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    Notice()
                    if model.finderEnabled == false, text.isEmpty, model.attached.isEmpty { FinderStep() }
                    if !model.attached.isEmpty { InHand() }
                    let kinds = model.attached.map(FileKind.init(url:))
                    let shown = model.search(text).filter { (model.category == nil || $0.category == model.category) && (kinds.isEmpty || $0.takes(kinds)) }
                    if shown.isEmpty {
                        VStack(spacing: 10) {
                            Text("No tool matches “\(text)”.").font(Theme.Text.heading).foregroundStyle(Theme.quiet)
                            Button("Ask instead") { askInstead() }.buttonStyle(MainButton())
                        }.frame(maxWidth: .infinity, minHeight: 200)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 158, maximum: 230), spacing: 14)], spacing: 14) {
                        ForEach(shown) { tool in Tile(tool: tool) { model.openTool = tool } }
                    }
                }.padding(.horizontal, Theme.Space.l).padding(.bottom, Theme.Space.l)
            }
        }
    }

    private func askInstead() { AskModel.shared.ask(text, files: []); model.openTool = Tools.find("ask"); text = "" }

    private func tab(_ title: String, _ category: ToolCategory?) -> some View {
        let chosen = model.category == category
        return Button { model.category = category } label: {
            Text(title).font(.system(size: 12.5, weight: chosen ? .semibold : .regular)).foregroundStyle(chosen ? Theme.ink : Theme.quiet)
                .padding(.horizontal, 11).frame(height: 28)
                .background(chosen ? Theme.ink.opacity(0.1) : .clear, in: .rect(cornerRadius: Theme.Radius.control, style: .continuous)).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// The files someone brought along, while they choose a tool for them.
struct InHand: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(spacing: Theme.Space.m) {
            FileIcon(url: model.attached[0], size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.attached.count == 1 ? model.attached[0].lastPathComponent : "\(model.attached.count) files").font(Theme.Text.strong).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                Text("These tools can use \(model.attached.count == 1 ? "it" : "them").").font(Theme.Text.body).foregroundStyle(Theme.quiet)
            }
            Spacer()
            Button("Show every tool") { model.attached = [] }.buttonStyle(MainButton(primary: false))
        }.padding(Theme.Space.m).card()
    }
}

struct Tile: View {
    let tool: Tool
    let action: () -> Void
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                CutoutView(id: tool.id, color: Theme.color(tool.category), size: 84).frame(maxWidth: .infinity).frame(height: 108)
                    .scaleEffect(over && !still ? 1.05 : 1)
                Text(tool.name).font(Theme.Text.strong).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.9)
                Text(tool.summary).font(Theme.Text.small).foregroundStyle(Theme.quiet).lineLimit(2).multilineTextAlignment(.leading).frame(height: 30, alignment: .top)
            }.padding(13).frame(maxWidth: .infinity, alignment: .leading).card().contentShape(.rect)
        }.buttonStyle(.plain).onHover { over = $0 }.animation(Theme.quick, value: over)
        .accessibilityLabel(tool.name).accessibilityHint(tool.summary)
    }
}

/// The one thing people have to switch on themselves. It goes away when they have.
struct FinderStep: View {
    @EnvironmentObject var model: AppModel
    private let tick = Timer.publish(every: 3, on: .main, in: .common).autoconnect()
    var body: some View {
        HStack(spacing: Theme.Space.l) {
            Knife(size: 60)
            VStack(alignment: .leading, spacing: 3) {
                Text("Convert files right from Finder").font(Theme.Text.heading).foregroundStyle(Theme.ink)
                Text("Turn on \(AppInfo.name) in System Settings, then right-click any file.").font(Theme.Text.body).foregroundStyle(Theme.quiet)
            }
            Spacer()
            Button("Open System Settings") { FIFinderSyncController.showExtensionManagementInterface() }.buttonStyle(MainButton())
        }
        .padding(Theme.Space.l).card()
        .onReceive(tick) { _ in model.checkFinder() }
    }
}

struct ToolView: View {
    let tool: Tool
    @EnvironmentObject var model: AppModel
    @ObservedObject var queue: JobQueue
    @State var files: [URL] = []
    @State private var values: SettingValues = [:]
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer().frame(width: 64)
                Button { model.openTool = nil } label: { Label("All tools", systemImage: "chevron.left").font(Theme.Text.strong).foregroundStyle(Theme.ink).frame(height: 28).contentShape(.rect) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                Spacer()
            }.padding(.horizontal, Theme.Space.l).frame(height: 52)
            HStack(alignment: .top, spacing: Theme.Space.l) {
                VStack(spacing: Theme.Space.m) { Notice(); tray; recent }
                side.frame(width: 230)
            }.padding([.horizontal, .bottom], Theme.Space.l)
        }
        .onAppear {
            values = tool.defaults
            if tool.id == "convert-images" { values["quality"] = .number(model.imageQuality) }
            values.merge(model.presets) { $1 }; model.presets = [:]
            if files.isEmpty { add(model.attached); model.attached = [] }
        }
    }

    private func add(_ urls: [URL]) {
        let fit = urls.filter { tool.accepts.contains(FileKind(url: $0)) && !files.contains($0) }
        if fit.count < urls.filter({ !files.contains($0) }).count { model.notice = "\(tool.name) can't use some of those files, so they were left out." }
        files += fit
    }

    private var tray: some View {
        Group {
            if files.isEmpty {
                VStack(spacing: 6) {
                    CutoutView(id: tool.id, color: Theme.color(tool.category), size: 132, surface: Theme.sunk)
                    Text("Drop files here").font(Theme.Text.heading).foregroundStyle(Theme.ink)
                    Button("Choose files") { add(chooseFiles(for: tool)) }.buttonStyle(MainButton(primary: false)).padding(.top, 4)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(Array(files.enumerated()), id: \.element) { i, url in row(i, url) }
                        }.padding(10)
                    }
                    HStack {
                        Button("Add files") { add(chooseFiles(for: tool)) }
                        Spacer()
                        Button("Clear") { files = [] }
                    }.buttonStyle(MainButton(primary: false)).padding(10)
                }
            }
        }
        .recess(active: targeted).animation(Theme.quick, value: targeted)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { load($0, then: add) }
    }

    private func row(_ i: Int, _ url: URL) -> some View {
        HStack(spacing: 10) {
            FileIcon(url: url)
            Text(url.lastPathComponent).font(Theme.Text.body.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
            Spacer()
            if tool.joins, files.count > 1 {
                icon("Move \(url.lastPathComponent) up", "chevron.up") { files.swapAt(i, i - 1) }.disabled(i == 0)
                icon("Move \(url.lastPathComponent) down", "chevron.down") { files.swapAt(i, i + 1) }.disabled(i == files.count - 1)
            }
            icon("Remove \(url.lastPathComponent) from the list", "xmark") { files.removeAll { $0 == url } }
        }.padding(.horizontal, 10).padding(.vertical, 7).card(Theme.Radius.control)
    }

    private func icon(_ label: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.quiet).frame(width: 22, height: 22).contentShape(.rect) }
            .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    @ViewBuilder private var recent: some View {
        let mine = queue.jobs.filter { $0.tool.id == tool.id }.prefix(3)
        if !mine.isEmpty { VStack(spacing: 10) { ForEach(mine) { JobRow(job: $0) } }.padding(Theme.Space.m).card() }
    }

    private var side: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tool.name).font(Theme.Text.title).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Text(tool.summary).font(Theme.Text.body).foregroundStyle(Theme.quiet)
            }
            ForEach(tool.settings) { SettingControl(setting: $0, color: Theme.color(tool.category), value: binding($0)) }
            VStack(alignment: .leading, spacing: 3) {
                Text("Save to").font(Theme.Text.small).foregroundStyle(Theme.quiet)
                if case .folder(let folder) = model.windowDestination { Text("\(folder.lastPathComponent), in \(folder.deletingLastPathComponent().lastPathComponent)").font(Theme.Text.body).foregroundStyle(Theme.ink).help(folder.path) }
            }
            Spacer(minLength: 0)
            if !files.isEmpty, !tool.takes(files.map(FileKind.init(url:))) { Text(tool.isPair ? "Add one \(tool.id == "replace-audio" ? "video and one sound file" : "video and one subtitle file")." : "Add at least \(tool.minimumFiles) files.").font(Theme.Text.small).foregroundStyle(Theme.quiet) }
            Button(tool.verb) { start() }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction).disabled(!canStart)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var canStart: Bool { tool.takes(files.map(FileKind.init(url:))) && !(tool.needsWords && tool.settings.contains { if case .words = $0.control { (values[$0.id]?.text ?? "").isEmpty } else { false } }) }

    private func start() {
        if model.start(tool, files, values, to: model.windowDestination).count == (tool.joins ? 1 : files.count) { files = [] }
    }

    private func binding(_ setting: Setting) -> Binding<SettingValue> {
        Binding { values[setting.id] ?? setting.initial } set: { values[setting.id] = $0 }
    }
}

struct SettingControl: View {
    let setting: Setting
    let color: Color
    @Binding var value: SettingValue
    var titled = true

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            switch setting.control {
            case .choice(let options):
                if titled { Text(setting.title).font(Theme.Text.small).foregroundStyle(Theme.quiet) }
                Flow {
                    ForEach(options, id: \.id) { option in
                        let chosen = value.text == option.id
                        Button { value = .text(option.id) } label: {
                            Text(option.title).font(chosen ? Theme.Text.strong : Theme.Text.body).foregroundStyle(chosen ? Theme.foam : Theme.ink)
                                .padding(.horizontal, 11).frame(height: 28)
                                .background(chosen ? Theme.ink : Theme.ink.opacity(0.08), in: .rect(cornerRadius: Theme.Radius.control, style: .continuous)).contentShape(.rect)
                        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
            case .range(let range, let step, let unit):
                let now = value.number ?? range.lowerBound
                HStack { Text(setting.title); Spacer(); Text(unit == "%" ? "\(Int((now * 100).rounded()))%" : "\(now.formatted()) \(unit)").monospacedDigit() }.font(Theme.Text.small).foregroundStyle(Theme.quiet)
                Slider(value: Binding { now } set: { value = .number(min(range.upperBound, max(range.lowerBound, ($0 / step).rounded() * step))) }, in: range).tint(color).accessibilityLabel(setting.title)
            case .toggle:
                Toggle(setting.title, isOn: Binding { value.flag ?? false } set: { value = .flag($0) }).font(Theme.Text.body).tint(color)
            case .words(let hint, let secret):
                Text(setting.title).font(Theme.Text.small).foregroundStyle(Theme.quiet)
                let words = Binding { value.text ?? "" } set: { value = .text($0) }
                Group { if secret { SecureField(hint, text: words) } else { TextField(hint, text: words) } }
                    .textFieldStyle(.plain).font(Theme.Text.body).foregroundStyle(Theme.ink).padding(.horizontal, 10).frame(height: 30).recess(radius: Theme.Radius.control).accessibilityLabel(setting.title)
            case .edits: EmptyView()
            }
        }
    }
}
