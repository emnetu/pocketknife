import AppKit
import Registry
import SwiftUI

/// The page every small tool shares: its picture, what it does, and its controls in one narrow column.
struct ToolPage<Content: View>: View {
    let tool: Tool
    @ViewBuilder var content: Content
    var body: some View {
        GeometryReader { room in ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ToolPlate(tool: tool, pictured: tool.panel == nil || tool.engine == .own).frame(maxWidth: .infinity).padding(.bottom, 6)
                Notice()
                content.environment(\.leads, true)
            }.frame(maxWidth: 560, alignment: .topLeading).padding(.horizontal, 32).padding(.top, tool.panel == nil ? ToolPlate.top(room.size.height) : 24).padding(.bottom, 32)
                .frame(maxWidth: .infinity)
        }.scrollBounceBehavior(.basedOnSize) }.paper(of: tool)
    }
}

/// How every tool introduces itself: its picture, its name, and what it does, always the same size and in the same place.
struct ToolPlate: View {
    let tool: Tool
    var on = false, pictured = true
    var title: String?
    static func top(_ room: Double) -> Double { max(12, min(72, room * 0.075)) }
    var body: some View {
        VStack(spacing: 0) {
            if pictured { ToolScene(tool: tool, on: on).frame(width: 260, height: 161).background(Theme.pair(0xFFFFFF, 0x242427)).clipShape(.rect(cornerRadius: 20, style: .continuous)).shadow(color: .black.opacity(0.12), radius: 13, y: 6).padding(.bottom, 20) }
            Text(title ?? tool.name).font(.system(size: 26, weight: .bold)).multilineTextAlignment(.center)
            Text(tool.summary).font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2).padding(.top, 4)
        }
    }
}

/// What a thing is to the list it's in.
enum RowKind { case row, note, bare, action }
extension ContainerValues { @Entry var rowKind = RowKind.row }
/// Under a tool's picture and title, which are centred, so the words that follow them are too.
extension EnvironmentValues { @Entry var leads = false }

/// Controls the way System Settings sets them out: rows that belong together on one surface, notes and buttons beneath.
struct Rows<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.leads) private var leads
    var body: some View {
        Group(subviews: Group { content }.toggleStyle(SwitchRow())) { all in
            let runs = Self.runs(all)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(runs) { run in
                    switch run.kind {
                    case .row:
                        VStack(spacing: 0) {
                            ForEach(run.items) { item in
                                item.frame(maxWidth: .infinity, minHeight: 24, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 10)
                                if item.id != run.items.last?.id { Divider().padding(.leading, 16) }
                            }
                        }.card()
                    case .note:
                        if leads, run.id == 0 || !runs.contains(where: { $0.kind == .row }) { ForEach(run.items) { $0.multilineTextAlignment(.center).padding(.horizontal, 24).frame(maxWidth: .infinity) } }
                        else { ForEach(run.items) { $0.padding(.horizontal, 4) } }
                    case .bare: ForEach(run.items) { $0 }
                    case .action: HStack(spacing: 10) { ForEach(run.items) { $0 } }.controlSize(.extraLarge).frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
    private struct Run: Identifiable { let id: Int, kind: RowKind; var items: [Subview] }
    private static func runs(_ all: SubviewsCollection) -> [Run] {
        var runs: [Run] = []
        for item in all { let kind = item.containerValues.rowKind; if runs.last?.kind == kind { runs[runs.count - 1].items.append(item) } else { runs.append(Run(id: runs.count, kind: kind, items: [item])) } }
        return runs
    }
}

/// A menu of choices the way System Settings has it: the words on the left, the choice on the right.
struct Pick<Value: Hashable, Options: View>: View {
    let title: String
    @Binding var selection: Value
    @ViewBuilder var options: Options
    init(_ title: String, selection: Binding<Value>, @ViewBuilder options: () -> Options) { self.title = title; _selection = selection; self.options = options() }
    var body: some View { HStack(spacing: 12) { Text(title); Spacer(minLength: 8); Picker(title, selection: $selection) { options }.labelsHidden().fixedSize() } }
}

/// The words on the left, a switch on the right.
struct SwitchRow: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(isOn: configuration.$isOn) { configuration.label.frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).controlSize(.small)
    }
}

/// Two halves of one page: what goes in, and what comes out.
struct Panes<Left: View, Right: View>: View {
    let tool: Tool
    @ViewBuilder var left: Left
    @ViewBuilder var right: Right
    var body: some View {
        VStack(spacing: 14) {
            Notice()
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 14) { left }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                right.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity).paper(of: tool)
    }
}

/// Where words are typed: a sheet of its own with its name and buttons along the top.
struct WordBox<Buttons: View>: View {
    let title: String, hint: String
    @Binding var text: String
    var code = false, active = false
    var file: URL?
    var clear: () -> Void = {}
    @ViewBuilder var buttons: Buttons
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) { Text(title).font(.system(size: 13, weight: .semibold)); Spacer(); buttons }.controlSize(.small).padding(.leading, 14).padding(.trailing, 10).frame(height: 42)
            Divider()
            if let file {
                VStack(spacing: 10) {
                    Thumbnail(url: file, size: 110)
                    Text(file.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Button("Remove", action: clear)
                }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TextEditor(text: $text).font(.system(size: 14, design: code ? .monospaced : .default)).lineSpacing(3).scrollContentBackground(.hidden).accessibilityLabel(title)
                    .overlay(alignment: .topLeading) { if text.isEmpty { Text(hint).font(.system(size: 14, design: code ? .monospaced : .default)).foregroundStyle(.tertiary).padding(.leading, 5).allowsHitTesting(false) } }
                    .padding(.horizontal, 9).padding(.vertical, 12)
            }
        }.card().overlay { RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(active ? Color.accentColor : .clear, lineWidth: 2) }
    }
}
extension View {
    /// A tab of a panel sits on the panel's own colour.
    @ViewBuilder func paper(of tool: Tool) -> some View { if tool.panel == nil { paper(Theme.color(tool.category)) } else { self } }
    func isNote() -> some View { containerValue(\.rowKind, .note) }
    func isBare() -> some View { containerValue(\.rowKind, .bare) }
}
