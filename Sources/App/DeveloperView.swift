import Core
import Registry
import SwiftUI

/// The 14 developer tools as tabs of one panel. Each tab is still a tool of its own underneath.
struct DeveloperView: View {
    struct Draft { var text: [String], values: SettingValues, file: URL? }
    /// What was typed in each tab, so moving between them loses nothing. It's forgotten when the panel closes, because it can hold passwords and tokens.
    @MainActor static var drafts: [String: Draft] = [:]
    @MainActor static var isOpen = false

    let tool: Tool
    @EnvironmentObject var model: AppModel
    @AppStorage("developer.tab") private var last = "json-formatter"

    private var tabs: [Tool] { Tools.tabs(of: "developer") }
    /// The tab asked for. Opened as a whole, it's one that takes the file in hand, or else the last one used.
    private var tab: Tool {
        if tool.panel != nil { return tool }
        let kinds = model.attached.map(FileKind.init(url:))
        return tabs.first { !kinds.isEmpty && $0.takes(kinds) } ?? tabs.first { $0.id == last } ?? tabs[0]
    }

    var body: some View {
        let shown = tab
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(tabs) { one in
                        Button { choose(one) } label: {
                            Label(one.name, systemImage: one.symbol).font(Theme.Text.body).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).frame(height: 28)
                                .background(one.id == shown.id ? Theme.color(.developer).opacity(0.25) : .clear, in: .rect(cornerRadius: 6)).contentShape(.rect)
                        }.buttonStyle(.plain).accessibilityAddTraits(one.id == shown.id ? .isSelected : [])
                    }
                }.padding(10)
            }.frame(width: 190)
            Divider()
            if shown.engine == .own { CaptureToolView(tool: shown).id(shown.id) } else { TextToolView(tool: shown).id(shown.id) }
        }
        .onAppear { Self.isOpen = true; choose(shown) }
        .onDisappear { Self.isOpen = false; Self.drafts = [:] }
    }

    private func choose(_ one: Tool) { last = one.id; model.openTool = one }
}
