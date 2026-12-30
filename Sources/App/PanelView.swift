import Core
import Registry
import SwiftUI

struct PanelView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var queue: JobQueue
    @ObservedObject var ask = AskModel.shared
    @ObservedObject var ai = AIModel.shared
    var open: (Tool?) -> Void
    @State private var text = ""
    @State private var targeted = false
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            field
            if !text.isEmpty { results } else if !ask.isIdle {
                Text(ask.asked).font(Theme.Text.strong).foregroundStyle(Theme.quiet).lineLimit(2).padding(.horizontal, 2)
                AnswerView(ask: ask, compact: true)
                Notice()
            } else {
                if model.attached.isEmpty { favourites }
                tray
                SuggestionsView()
                Notice()
                if !queue.jobs.isEmpty { jobs }
            }
            HStack {
                Button("Open \(AppInfo.name)") { open(nil) }
                Spacer()
                SettingsLink { Text("Settings") }
            }.buttonStyle(.plain).font(Theme.Text.small.weight(.medium)).foregroundStyle(Theme.quiet).padding(.horizontal, 2)
        }
        .padding(14).frame(width: 340)
        .background(Theme.foam, in: .rect(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous).strokeBorder(Theme.edge))
        .onAppear { typing = true }
        .onReceive(NotificationCenter.default.publisher(for: .panelOpened)) { _ in typing = true }
    }

    private var field: some View {
        TextField("Ask, or find a tool", text: $text)
            .textFieldStyle(.plain).font(.system(size: 15)).foregroundStyle(Theme.ink).focused($typing)
            .onSubmit {
                // A tool's name opens the tool. Anything else is a question.
                if let tool = model.search(text).first(where: { $0.name.lowercased().hasPrefix(text.lowercased()) }), !text.isEmpty { open(tool); text = "" } else { send() }
            }
            .padding(.horizontal, Theme.Space.m).frame(height: 40).card(11)
    }

    private func send() { ask.ask(text, files: model.attached); text = "" }

    private var results: some View {
        let found = model.search(text)
        return VStack(alignment: .leading, spacing: 2) {
            Button { send() } label: {
                HStack(spacing: 10) {
                    CutoutView(id: "ask", color: Theme.color(.files), size: 30, surface: Theme.foam)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ai.provider.map { "Ask \($0.name)" } ?? (ai.asker == nil ? "Find files by name" : "Ask")).font(Theme.Text.strong).foregroundStyle(Theme.ink)
                        Text(ai.provider == nil ? "Stays on this Mac" : model.attached.isEmpty ? "Sends only these words" : "Sends these words and the file names").font(Theme.Text.small).foregroundStyle(Theme.quiet)
                    }
                    Spacer()
                }.padding(6).contentShape(.rect)
            }.buttonStyle(.plain)
            ForEach(found.prefix(5)) { tool in
                Button { open(tool); text = "" } label: {
                    HStack(spacing: 10) {
                        CutoutView(id: tool.id, color: Theme.color(tool.category), size: 30, surface: Theme.foam)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tool.name).font(Theme.Text.strong).foregroundStyle(Theme.ink)
                            Text(tool.summary).font(Theme.Text.small).foregroundStyle(Theme.quiet)
                        }
                        Spacer()
                    }.padding(6).contentShape(.rect)
                }.buttonStyle(.plain)
            }
        }
    }

    private var favourites: some View {
        let first = ["record-screen", "free-up-space"].compactMap { id in model.tools.first { $0.id == id } }
        let rest = model.tools.filter { t in t.places.contains(.menuBar) && !first.contains { $0.id == t.id } }
        return HStack(alignment: .top, spacing: Theme.Space.s) {
            ForEach((first + rest).prefix(3)) { tool in
                Button { open(tool) } label: {
                    VStack(spacing: 6) {
                        CutoutView(id: tool.id, color: Theme.color(tool.category), size: 46)
                        Text(tool.name).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.85)
                    }.frame(maxWidth: .infinity).padding(.vertical, 11).padding(.horizontal, 4).card(11).contentShape(.rect)
                }.buttonStyle(.plain)
            }
        }
    }

    private var tray: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.attached.isEmpty {
                VStack(spacing: 3) {
                    Text("Drop files here").font(Theme.Text.strong).foregroundStyle(Theme.ink)
                    Button("or use the clipboard") { model.attachClipboard() }.buttonStyle(.plain).font(Theme.Text.small).foregroundStyle(Theme.quiet)
                }.frame(maxWidth: .infinity).padding(.vertical, 16)
            } else { attached }
        }
        .padding(10).recess(active: targeted)
        .animation(Theme.quick, value: targeted)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { load($0) { model.attached = $0; model.attachedFromClipboard = false } }
    }

    private var attached: some View {
        let menu = FileMenu(urls: model.attached)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                FileIcon(url: model.attached[0], size: 28)
                Text(model.attached.count == 1 ? model.attached[0].lastPathComponent : "\(model.attached.count) files").font(Theme.Text.strong).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Clear") { model.attached = [] }.buttonStyle(.plain).font(Theme.Text.small.weight(.medium)).foregroundStyle(Theme.quiet)
            }
            if menu.convert.isEmpty && menu.actions.isEmpty { Text("There's no tool for this kind of file yet.").font(Theme.Text.body).foregroundStyle(Theme.quiet) }
            ForEach(menu.convert.indices, id: \.self) { i in
                let section = menu.convert[i]
                VStack(alignment: .leading, spacing: 6) {
                    Text(section.title.map { "Convert \($0) to" } ?? "Convert to").font(Theme.Text.small).foregroundStyle(Theme.quiet)
                    chips(section.items)
                }
            }
            if !menu.actions.isEmpty { chips(menu.actions) }
        }
    }

    private func chips(_ items: [FileMenu.Item]) -> some View {
        Flow(spacing: 6) {
            ForEach(items, id: \.action) { item in
                Button(item.title) {
                    model.perform(item.action, on: item.paths, to: model.attachedFromClipboard ? model.windowDestination : .besideOriginal)
                    model.attached = []
                }.buttonStyle(MainButton(primary: false))
            }
        }
    }

    private var jobs: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(queue.jobs.prefix(4)) { JobRow(job: $0) }
        }.padding(.horizontal, 2)
    }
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
