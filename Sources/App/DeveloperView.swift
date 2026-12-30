import Core
import Registry
import SwiftUI

/// The 14 developer tools as tabs of one panel, laid out like the tabs of a Mac settings window. Each tab is still a tool of its own underneath.
struct DeveloperView: View {
    struct Draft { var text: [String], values: SettingValues, file: URL? }
    /// What was typed in each tab, so moving between them loses nothing. It's forgotten when the panel closes, because it can hold passwords and tokens.
    @MainActor static var drafts: [String: Draft] = [:]
    @MainActor static var isOpen = false

    let tool: Tool
    @EnvironmentObject var model: AppModel

    static var tabs: [Tool] { Tools.tabs(of: "developer") }
    private static let short = ["json-formatter": "JSON", "csv-json": "CSV", "base64": "Base64", "hash-generator": "Hash", "uuid-generator": "UUID", "password-generator": "Password", "timestamp-converter": "Time", "jwt-decoder": "JWT", "diff-checker": "Diff", "regex-tester": "Regex", "coordinate-picker": "Position", "clean-links": "Links", "unicode-inspector": "Unicode", "lorem-ipsum": "Lorem"]
    /// The tab asked for. Opened as a whole, it's one that takes the file in hand, or else the last one used.
    static func tab(for tool: Tool, _ model: AppModel) -> Tool {
        if tool.panel != nil { return tool }
        let kinds = model.attached.map(FileKind.init(url:)), last = UserDefaults.standard.string(forKey: "developer.tab") ?? "json-formatter"
        return tabs.first { !kinds.isEmpty && $0.takes(kinds) } ?? tabs.first { $0.id == last } ?? tabs[0]
    }

    var body: some View {
        let shown = Self.tab(for: tool, model)
        VStack(spacing: 0) {
            // All 14 side by side where they fit. A narrow window scrolls them.
            ViewThatFits(in: .horizontal) {
                strip(shown, 56).padding(.horizontal, 14)
                ScrollViewReader { reader in
                    ScrollView(.horizontal) { strip(shown, 60).padding(.horizontal, 14) }.scrollIndicators(.never)
                        .onAppear { reader.scrollTo(shown.id) }.onChange(of: shown.id) { reader.scrollTo(shown.id) }
                }
            }.padding(.top, 4).padding(.bottom, 8)
            Divider()
            Group { if shown.engine == .own { CaptureToolView(tool: shown) } else { TextToolView(tool: shown) } }.id(shown.id).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .paper(Theme.color(.developer))
        .background {
            Button("Next Tab") { step(shown, 1) }.keyboardShortcut("]", modifiers: [.command, .shift]).hidden()
            Button("Previous Tab") { step(shown, -1) }.keyboardShortcut("[", modifiers: [.command, .shift]).hidden()
        }
        .onAppear { Self.isOpen = true; choose(shown) }
        .onDisappear { Self.isOpen = false; Self.drafts = [:] }
    }

    private func strip(_ shown: Tool, _ width: Double) -> some View {
        HStack(spacing: 0) { ForEach(Self.tabs) { one in Tab(tool: one, name: Self.short[one.id] ?? one.name, on: one.id == shown.id, width: width) { choose(one) }.id(one.id) } }
    }
    private func choose(_ one: Tool) { UserDefaults.standard.set(one.id, forKey: "developer.tab"); model.openTool = one }
    private func step(_ shown: Tool, _ by: Int) { let all = Self.tabs; if let i = all.firstIndex(where: { $0.id == shown.id }) { choose(all[(i + by + all.count) % all.count]) } }

    private struct Tab: View {
        let tool: Tool, name: String, on: Bool, width: Double, action: () -> Void
        @State private var over = false
        var body: some View {
            Button(action: action) {
                VStack(spacing: 4) {
                    Image(systemName: tool.symbol).font(.system(size: 17)).frame(height: 21)
                    Text(name).font(.system(size: 10.5, weight: on ? .semibold : .regular)).lineLimit(1).fixedSize()
                }
                .foregroundStyle(on ? AnyShapeStyle(Theme.color(.developer)) : AnyShapeStyle(.secondary))
                .frame(width: width, height: 48).background(on ? AnyShapeStyle(.quaternary) : over ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 9, style: .continuous)).contentShape(.rect)
            }
            .buttonStyle(.plain).onHover { over = $0 }.help(tool.name).accessibilityLabel(tool.name).accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}
