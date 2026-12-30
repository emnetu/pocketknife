import Core
import Registry
import SwiftUI

/// The menu bar panel: type, drop, or pick up what just finished.
struct PanelView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var queue: JobQueue
    @ObservedObject var ask = AskModel.shared
    @ObservedObject private var rules = RulesModel.shared
    @ObservedObject private var slow = SlowModel.shared
    @ObservedObject var ai = AIModel.shared
    @ObservedObject private var recents = Recents.shared
    var open: (Tool?) -> Void
    @State var text = ""
    @State private var targeted = false
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            field
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                if !text.isEmpty { results } else if !ask.isIdle {
                    Text(ask.asked).font(Theme.Text.strong).foregroundStyle(.secondary).lineLimit(2).padding(.horizontal, 2)
                    AnswerView(ask: ask, compact: true)
                    Notice()
                } else {
                    PlanCards(compact: true) { open(nil); PlansModel.shared.review($0) }
                    SlowCard { SlowModel.shared.showsList = true; open(Tools.find("slow-mac")) }
                    RulesInPanel { open(Tools.find("rules")) }
                    if model.attached.isEmpty, let item = recents.items.first, recents.access == .allowed { Newest(item: item, step: steps.first { $0.files.contains(item.url) }, open: open) }
                    tray
                    if model.attached.isEmpty { quick }
                    Notice()
                    if !queue.jobs.isEmpty { recent }
                    if model.attached.isEmpty { SuggestionsView(quiet: !rules.state.questions.isEmpty || slow.isReady && slow.load.pressure >= .high, steps: steps.filter { step in !step.files.contains { $0 == recents.items.first?.url } }) }
                }
            }.padding(12)
            Divider()
            HStack(spacing: 0) {
                foot("Open \(AppInfo.name)", "macwindow") { open(nil) }
                Spacer()
                SettingsLink { Image(systemName: "gearshape").frame(width: 28, height: 24).contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(.secondary).help("Settings").accessibilityLabel("Settings")
            }.padding(.horizontal, 12).padding(.vertical, 7)
        }
        .frame(width: 348)
        .background(Theme.page.opacity(0.6)).background(PanelGlass())
        .clipShape(.rect(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous).strokeBorder(Theme.edge, lineWidth: 0.5))
        .onDrop(of: [.fileURL], isTargeted: $targeted) { load($0) { model.attached = $0; model.attachedFromClipboard = false } }
        .onAppear { typing = true; recents.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .panelOpened)) { _ in typing = true; recents.refresh() }
    }

    private var steps: [NextStep] { recents.waiting(queue) }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
            TextField(ai.asker == nil ? "Find a tool or a file" : "Ask, or find a tool", text: $text)
                .textFieldStyle(.plain).font(.system(size: 17)).focused($typing)
                .onSubmit {
                    // A tool's name opens the tool. Anything else is a question.
                    if let tool = model.search(text).first(where: { $0.name.lowercased().hasPrefix(text.lowercased()) }), !text.isEmpty { open(tool); text = "" } else { send() }
                }
        }.padding(.horizontal, 16).frame(height: 50)
    }

    private func send() { ask.ask(text, files: model.attached); text = "" }

    private var results: some View {
        VStack(alignment: .leading, spacing: 1) {
            PanelRow(title: ai.provider.map { "Ask \($0.name)" } ?? (ai.asker == nil ? "Find files by name" : "Ask"), note: ai.provider == nil ? "Stays on this Mac" : model.attached.isEmpty ? "Sends only these words" : "Sends these words and the file names", icon: Group { if let name = ai.provider?.name { ProviderMark(name: name, size: 22).frame(width: 30, height: 30) } else { ToolIcon(id: "ask", category: .files, size: 30) } }) { send() }
            ForEach(model.search(text).prefix(5)) { tool in PanelRow(title: tool.name, note: tool.summary, icon: ToolIcon(tool, size: 30)) { open(tool); text = "" } }
        }.padding(.horizontal, -4)
    }

    private var quick: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(model.pinned.prefix(4)) { tool in QuickTool(tool: tool) { open(tool) } }
        }
    }

    private var tray: some View {
        Group {
            if model.attached.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 20, weight: .light)).foregroundStyle(targeted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary)).frame(width: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(targeted ? "Let go to see what fits" : "Drop files here").font(Theme.Text.strong)
                        Text("Results land beside them").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Clipboard") { model.attachClipboard() }.controlSize(.small).help("Use the file or picture on the clipboard")
                }.padding(14)
            } else { attached.padding(14) }
        }
        .recess(active: targeted).animation(Theme.quick, value: targeted)
    }

    private var attached: some View {
        let menu = FileMenu(urls: model.attached)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                FileIcon(url: model.attached[0], size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.attached.count == 1 ? model.attached[0].lastPathComponent : "\(model.attached.count) files").font(Theme.Text.strong).lineLimit(1).truncationMode(.middle)
                    if model.attached.count == 1 { Text(FileFacts.line(model.attached[0])).font(.system(size: 11)).foregroundStyle(.secondary) }
                }
                Spacer()
                Button { model.attached = [] } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.tertiary).accessibilityLabel("Clear")
            }
            if menu.convert.isEmpty && menu.actions.isEmpty { Text("There's no tool for this kind of file yet.").foregroundStyle(.secondary) }
            ForEach(menu.convert.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 6) {
                    Text(menu.convert[i].title.map { "Convert \($0) to" } ?? "Convert to").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    chips(menu.convert[i].items)
                }
            }
            if !menu.actions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Or").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    chips(menu.actions)
                }
            }
        }
    }

    private func chips(_ items: [FileMenu.Item]) -> some View {
        Flow(spacing: 6) {
            ForEach(items, id: \.action) { item in
                Button(item.title) {
                    model.perform(item.action, on: item.paths, to: model.attachedFromClipboard ? model.windowDestination : .besideOriginal)
                    model.attached = []
                }
            }
        }
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            ForEach(queue.jobs.prefix(3)) { JobRow(job: $0) }
        }.padding(.horizontal, 4)
    }

    private func foot(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).font(.system(size: 12)).frame(height: 24).contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(.secondary)
    }
}

/// The file that just landed, with its likeliest next step. A click on it shows everything that fits.
private struct Newest: View {
    let item: Recents.Item
    /// When it very likely needs something, that takes the place of the usual button, with the reason.
    var step: NextStep?
    var open: (Tool?) -> Void
    @EnvironmentObject var model: AppModel
    @State private var look: FileLook?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { HStack(spacing: 12) {
            Button { model.attached = [item.url]; model.attachedFromClipboard = false } label: {
                HStack(spacing: 12) {
                    Thumbnail(url: item.url, size: 52).frame(width: 64, height: 46)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.what == "Download" ? item.url.lastPathComponent : "New \(item.what.lowercased())").font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        Text(step?.why ?? item.date.formatted(.relative(presentation: .named)).capitalizedFirst).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(.rect)
            }.buttonStyle(.plain).help("See everything that fits").accessibilityLabel(item.url.lastPathComponent)
            if let step { StepClose(step: step) }
            else if let first = Likely.with(item.url, look).first {
                Button(first.title) { first.act(model); if model.attached == [item.url] { open(model.openTool) } }.fixedSize()
            }
        }
            if let step { Button(step.title) { model.take(step) }.padding(.leading, 76) }
        }
        .padding(10).card()
        .task(id: item.url) { look = nil; if FileKind(url: item.url) == .image { look = await FileLook.quick(item.url)?.full() } }
    }
}

private struct PanelRow<Icon: View>: View {
    let title: String, note: String, icon: Icon
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                icon
                VStack(alignment: .leading, spacing: 1) { Text(title).font(.system(size: 13, weight: .medium)); Text(note).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
            }.padding(.horizontal, 8).padding(.vertical, 6).background(over ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 9, style: .continuous)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { over = $0 }
    }
}

private struct QuickTool: View {
    let tool: Tool, action: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ToolIcon(tool, size: 40)
                Text(tool.name).font(.system(size: 11)).multilineTextAlignment(.center).lineLimit(2).frame(height: 28, alignment: .top)
            }.frame(maxWidth: .infinity).padding(.top, 8).padding(.horizontal, 2).background(over ? AnyShapeStyle(.quaternary.opacity(0.7)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12, style: .continuous)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { over = $0 }.accessibilityLabel(tool.name)
    }
}

/// The same material as the system's own menus.
struct PanelGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView { let v = NSVisualEffectView(); v.material = .popover; v.state = .active; v.blendingMode = .behindWindow; return v }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct Flow: Layout {
    var spacing = 6.0
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = place(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, place(subviews, width: bounds.width).points) { view.place(at: .init(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified) }
    }
    private func place(_ views: Subviews, width: Double) -> (points: [CGPoint], width: Double, height: Double) {
        var x = 0.0, y = 0.0, row = 0.0, widest = 0.0, points: [CGPoint] = []
        for view in views {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            points.append(.init(x: x, y: y)); x += size.width + spacing; row = max(row, size.height); widest = max(widest, x - spacing)
        }
        return (points, widest, y + row)
    }
}

extension Notification.Name { static let panelOpened = Notification.Name("panelOpened") }

extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }
