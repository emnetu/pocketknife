import Core
import FinderSync
import Registry
import SwiftUI

/// The window: where things are on the left, the thing you're doing on the right.
struct WindowView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var still
    @ObservedObject private var recorder = RecorderModel.shared
    @ObservedObject private var ai = AIModel.shared
    @ObservedObject private var plans = PlansModel.shared
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var wasShown = NavigationSplitViewVisibility.all
    private var isEditing: Bool { if case .editing = recorder.state { model.openTool?.id == "record-screen" } else { false } }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar(queue: model.queue).navigationSplitViewColumnWidth(min: 196, ideal: 214, max: 280)
        } detail: {
            // Takes whatever room there is, so a tall page scrolls or squeezes and never pushes the window about.
            GeometryReader { g in detail.frame(width: g.size.width, height: g.size.height) }.background(Theme.page)
        }
        // A recording being edited gets the whole window. The sidebar comes back with the next page, unless it was already put away.
        .onChange(of: isEditing) { if isEditing { wasShown = columns; columns = .detailOnly } else if columns == .detailOnly { columns = wasShown } }
        .background { Button("Search") { model.searching = true }.keyboardShortcut("f").hidden() }
        .overlay { if model.searching { SearchOverlay().transition(.scale(scale: 0.97, anchor: .top).combined(with: .opacity)) } }
        .animation(still ? nil : .spring(response: 0.24, dampingFraction: 0.86), value: model.searching)
        .sheet(item: $ai.offer) { ConnectSheet(use: $0.use, then: $0.then) }
        .background { Color.clear.sheet(item: $plans.open) { PlanSheet(review: $0) } }
        .frame(minWidth: 860, minHeight: 560)
    }

    @ViewBuilder private var detail: some View {
        if let tool = model.openTool ?? (model.place == .category(.developer) ? Tools.find("developer") : nil) {
            page(tool).navigationTitle(CleanUp.holds(tool) ? "Clean Up" : isDeveloper(tool) ? "Developer" : tool.name).navigationSubtitle(isDeveloper(tool) ? DeveloperView.tab(for: tool, model).name : saysItself(tool) ? "" : tool.summary)
                .toolbar {
                    if !(isDeveloper(tool) && model.place == .category(.developer)) { ToolbarItem(placement: .navigation) { Button { model.openTool = nil } label: { Label("Back", systemImage: "chevron.left") }.help("Back").keyboardShortcut("[") } }
                    ToolbarItem { Button { model.pin(tool, !model.isPinned(tool)) } label: { Label(model.isPinned(tool) ? "Unpin" : "Pin to sidebar", systemImage: model.isPinned(tool) ? "pin.fill" : "pin") }.help(model.isPinned(tool) ? "Unpin from the sidebar" : "Pin to the sidebar") }
                }
        } else {
            switch model.place {
            case .home, .tool: HomeView(queue: model.queue).navigationTitle("Home")
            case .cleanUp: CleanUpView().navigationTitle("Clean Up")
            case .activity: ActivityView(queue: model.queue).navigationTitle("Activity")
            case .category(let c): CategoryView(category: c).id(c).navigationTitle(c.title).navigationSubtitle(model.tools.filter { $0.category == c && $0.id != "ask" }.count.of("tool"))
            }
        }
    }

    private func isDeveloper(_ tool: Tool) -> Bool { tool.engine == .panel || tool.panel != nil }

    /// Pages that open with the tool's picture and what it does don't need it said twice.
    private func saysItself(_ tool: Tool) -> Bool { !(tool.engine == .text || ["batch-rename", "organize-downloads"].contains(tool.id)) || ["password-generator", "uuid-generator", "lorem-ipsum"].contains(tool.id) }

    @ViewBuilder private func page(_ tool: Tool) -> some View {
        switch tool.id {
        case _ where isDeveloper(tool): DeveloperView(tool: tool)
        case _ where tool.engine == .text: TextToolView(tool: tool).id(tool.id)
        case _ where tool.engine == .mac: MacToolView(tool: tool).id(tool.id)
        case _ where CleanUp.holds(tool): CleanUpView(opening: tool.id)
        case "record-screen": RecorderView(tool: tool)
        case "ask": AskView().paper(Theme.color(.files))
        case "upscale-image": UpscaleView(tool: tool, queue: model.queue).id("\(tool.id) \(model.visit)")
        case "organize-mac": OrganizeView(tool: tool)
        case "rules": RulesView(tool: tool)
        case "batch-rename", "organize-downloads": MovesView(tool: tool).id(tool.id)
        case _ where tool.engine == .own: CaptureToolView(tool: tool).id(tool.id)
        case _ where tool.engine == .language: LanguageToolView(tool: tool).id(tool.id)
        case _ where tool.hasEditor: EditToolView(tool: tool, queue: model.queue).id(tool.id)
        default: ToolView(tool: tool, queue: model.queue).id("\(tool.id) \(model.visit)")
        }
    }

}

/// The search field over the sidebar. Rows that scroll under it fade out instead of showing through.
private struct SearchOnTop: ViewModifier {
    private var field: some View { SearchButton().padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 8) }
    func body(content: Content) -> some View {
        if #available(macOS 26, *) { content.safeAreaBar(edge: .top, spacing: 0) { field }.scrollEdgeEffectStyle(.hard, for: .top) } else { content.safeAreaInset(edge: .top, spacing: 0) { field.background(.bar) } }
    }
}

struct Sidebar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var queue: JobQueue
    /// Rows are hidden below, so a line shows where the list stops.
    @State private var more = false

    private var selection: Binding<Place?> {
        Binding {
            if let tool = model.openTool { return CleanUp.holds(tool) ? .cleanUp : tool.id == "record-screen" ? .tool(tool.id) : model.isPinned(tool) ? .tool(tool.id) : tool.id == "ask" ? .home : .category(tool.category) }
            return model.place
        } set: { if let new = $0 { go(new) } }
    }
    private func go(_ place: Place) { if case .tool(let id) = place { model.openTool = Tools.find(id) } else { model.go(place) } }

    var body: some View {
        // The list ends above Settings. Laid over the list, Settings and the rows under it were drawn on top of each other in a small window.
        VStack(spacing: 0) { list; Divider().opacity(more ? 1 : 0); SettingsRow(); DiskGauge() }
    }
    private var list: some View {
        List(selection: selection) {
            Section {
                item(.home, "Home", "house")
                item(.cleanUp, "Clean Up", "internaldrive")
                if Tools.find("record-screen") != nil { item(.tool("record-screen"), "Record", "record.circle") }
                item(.activity, "Activity", "clock.arrow.circlepath").badge(queue.jobs.filter(\.isActive).count)
            }
            // The ones with a row of their own above aren't repeated.
            let pinned = model.pinned.filter { $0.id != "record-screen" && !CleanUp.holds($0) }
            if !pinned.isEmpty {
                Section("Pinned") {
                    ForEach(pinned) { tool in
                        Label { Text(tool.name) } icon: { ToolIcon(tool, size: 18) }.tag(Place.tool(tool.id))
                            .contextMenu { Button("Unpin") { model.pin(tool, false) } }
                    }
                }
            }
            Section("Tools") {
                ForEach(ToolCategory.allCases.filter { c in model.tools.contains { $0.category == c } }, id: \.self) { c in
                    item(.category(c), c.title, ToolIcon.symbol(c), Theme.color(c))
                }
            }
        }
        .listStyle(.sidebar)
        .modifier(SearchOnTop())
        .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height - $0.visibleRect.maxY > 20 } action: { more = $1 }
    }

    private func item(_ place: Place, _ title: String, _ symbol: String, _ color: Color? = nil) -> some View {
        Label { Text(title) } icon: { if let color { Image(systemName: symbol).foregroundStyle(color) } else { Image(systemName: symbol) } }
            .tag(place).simultaneousGesture(TapGesture().onEnded { if model.openTool != nil { go(place) } })
    }
}

/// How full the Mac is, always in view. It opens the tool that does something about it.
struct DiskGauge: View {
    @EnvironmentObject var model: AppModel
    @State private var space: (free: Int64, all: Int64)?
    @State private var over = false
    var body: some View {
        Button { model.openTool = Tools.find("storage-explorer") } label: {
            VStack(alignment: .leading, spacing: 5) {
                if let space {
                    let used = 1 - Double(space.free) / Double(max(1, space.all))
                    HStack { Text("\(Int(Double(space.free) / 1e9)) GB free").fontWeight(.medium); Spacer(); Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.tertiary).opacity(over ? 1 : 0) }.font(.system(size: 11))
                    GeometryReader { g in
                        Capsule().fill(.quaternary)
                        Capsule().fill(used > 0.9 ? Theme.alert : Theme.quiet).frame(width: g.size.width * used)
                    }.frame(height: 4)
                }
            }.padding(.horizontal, 16).padding(.vertical, 12).contentShape(.rect)
        }.buttonStyle(.plain).onHover { over = $0 }.help("See what’s filling the disk")
        .task { space = DiskGauge.read() }
    }
    static func read() -> (free: Int64, all: Int64)? {
        guard let v = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]), let free = v.volumeAvailableCapacityForImportantUsage, let all = v.volumeTotalCapacity else { return nil }
        return (free, Int64(all))
    }
}

// MARK: Browsing

/// A tool as a picture of what it does. With a file in hand, the picture is that file.
struct ToolCard: View {
    let tool: Tool
    var look: FileLook?
    var why: String?
    var big = false
    var act: (() -> Void)?
    @EnvironmentObject var model: AppModel
    @ObservedObject private var ai = AIModel.shared
    @State private var over = false
    var body: some View {
        Button { if let act { act() } else { model.openTool = tool } } label: {
            VStack(alignment: .leading, spacing: 0) {
                ToolScene(tool: tool, look: look, on: over).frame(height: big ? 172 : 112).background(Theme.pair(0xFFFFFF, 0x242427))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) { Text(tool.name).font(.system(size: big ? 16 : 13, weight: .semibold)).lineLimit(1); if tool.asksAI, let provider = ai.provider { ProviderMark(name: provider.name, size: big ? 14 : 12).help("Uses \(provider.name)") } }
                    Text(why ?? tool.summary).font(.system(size: big ? 13 : 11.5)).foregroundStyle(why == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor)).lineLimit(1)
                }.padding(.horizontal, big ? 16 : 12).padding(.vertical, big ? 13 : 10)
            }.frame(maxWidth: .infinity, alignment: .leading).clipShape(.rect(cornerRadius: 14, style: .continuous)).card(14, over: over).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { over = $0 }.animation(.easeOut(duration: 0.15), value: over)
        .contextMenu { Button(model.isPinned(tool) ? "Unpin from Sidebar" : "Pin to Sidebar") { model.pin(tool, !model.isPinned(tool)) } }
        .accessibilityLabel(tool.name).accessibilityHint(why ?? tool.summary)
    }
}

struct ToolGrid: View {
    let tools: [Tool]
    var look: FileLook?
    var body: some View { LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14)], spacing: 14) { ForEach(tools) { ToolCard(tool: $0, look: look) } } }
}

struct CategoryView: View {
    let category: ToolCategory
    @EnvironmentObject var model: AppModel
    var body: some View {
        let tools = model.tools.filter { $0.category == category && $0.id != "ask" }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if tools.count > 4 { HStack(spacing: 14) { ForEach(lead(tools)) { ToolCard(tool: $0, big: true) } } }
                ToolGrid(tools: tools.count > 4 ? tools.filter { t in !lead(tools).contains { $0.id == t.id } } : tools)
            }.padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 24)
        }.paper(Theme.color(category))
    }
    /// The two people reach for most lead the page.
    private func lead(_ tools: [Tool]) -> [Tool] {
        let first = ["record-screen", "compress-video", "clean-audio", "extract-audio", "convert-images", "remove-background", "merge-pdfs", "compress-pdf", "zip", "qr-code", "slow-mac", "uninstall-app"].compactMap { id in tools.first { $0.id == id } }
        return Array((first + tools).reduce(into: [Tool]()) { all, t in if !all.contains(where: { $0.id == t.id }) { all.append(t) } }.prefix(2))
    }
}

