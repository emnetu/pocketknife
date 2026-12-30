import AppKit
import Core
import Registry
import SwiftUI

/// One field for everything: tools, files and questions. It opens over whatever you're doing, and closes back to it.
struct SearchOverlay: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var ask = AskModel.shared
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var ai = AIModel.shared
    @State var text = ""
    @State private var chosen = 0
    @State private var files: [IndexedFile] = []
    /// Your newest files in the format just named, so "heic to jpg" can be done from here.
    @State private var ready: [URL] = []
    @FocusState private var typing: Bool

    private enum Row: Identifiable {
        case tool(Finding.Hit), turn(URL, Finding.Hit), near(Tool), file(IndexedFile), ask
        var id: String { switch self { case .tool(let h): "t" + h.id; case .turn(let u, _): "c" + u.path; case .near(let t): "n" + t.id; case .file(let f): "f" + f.path; case .ask: "ask" } }
    }
    private var trimmed: String { text.trimmingCharacters(in: .whitespaces) }
    private var gap: (wanted: String, nearest: [Tool])? { Finding.missing(text) }
    private var hits: [Finding.Hit] { gap == nil ? Array(Finding.hits(text, in: model.tools.filter { $0.id != "ask" }).prefix(6)) : [] }
    private var rows: [Row] {
        if trimmed.isEmpty { return model.favourites.tools.map { .near($0) } }
        return hits.map(Row.tool) + (hits.first.map { hit in ready.map { .turn($0, hit) } } ?? []) + (gap?.nearest.map(Row.near) ?? []) + files.filter { f in !ready.contains(f.url) }.prefix(hits.isEmpty ? 7 : 3).map(Row.file) + (ai.provider == nil ? [] : [.ask])
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.22).ignoresSafeArea().onTapGesture { close() }.accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .medium)).foregroundStyle(.secondary)
                    TextField(ai.provider == nil ? "What do you want to do?" : "What do you want to do? Or just ask", text: $text).textFieldStyle(.plain).font(.system(size: 22)).focused($typing).onSubmit { open(rows.indices.contains(chosen) ? rows[chosen] : nil) }
                        .onKeyPress(.downArrow) { chosen = min(chosen + 1, max(0, rows.count - 1)); return .handled }.onKeyPress(.upArrow) { chosen = max(0, chosen - 1); return .handled }
                        .accessibilityLabel("Search tools and files")
                }.padding(.horizontal, 20).frame(height: 60)
                Divider()
                if !ask.isIdle { ScrollView { AnswerView(ask: ask).padding(14) }.frame(maxHeight: 420) } else { list }
            }
            .frame(width: 620).background(Theme.pair(0xFFFFFF, 0x232327, lightAlpha: 0.97, darkAlpha: 0.97)).background(.thickMaterial).clipShape(.rect(cornerRadius: 20, style: .continuous)).overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.edge, lineWidth: 1) }.shadow(color: .black.opacity(0.32), radius: 40, y: 18).padding(.top, 74)
        }
        .onAppear { typing = true }.onExitCommand { close() }
        .onChange(of: text) { chosen = 0; if !ask.isIdle { ask.stop() } }
        .onChange(of: ask.reviewing) { if ask.reviewing { model.openTool = Tools.find("ask"); model.searching = false } }
        .task(id: trimmed) {
            guard trimmed.count > 2, !Task.isCancelled else { files = []; ready = []; return }
            if let hit = hits.first, let from = hit.from, Recents.shared.access == .allowed { ready = await Recents.newest(from) } else { ready = [] }
            try? await Task.sleep(for: .milliseconds(180)); guard !Task.isCancelled else { return }
            let query = FileQuery(words: trimmed.split(separator: " ").map(String.init).filter { $0.count > 2 })
            guard let all = try? await Finders.standard.files(for: query) else { return }
            let best = await Task.detached { query.pick(from: all, limit: 8) }.value
            if !Task.isCancelled { files = best }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let gap, !trimmed.isEmpty {
                Label("There’s no tool for \(gap.wanted) yet." + (gap.nearest.isEmpty ? "" : gap.nearest.count == 1 ? " The nearest thing here is:" : " The nearest things here are:"), systemImage: "info.circle").foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 8)
            } else if trimmed.isEmpty { heading(model.favourites.used ? "Tools you use" : "Try") }
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                if case .turn = row, i == 1 { heading("Do it now") }
                if case .file = row, i == 0 || !isFile(rows[i - 1]) { heading("Files") }
                line(row, i == chosen).onTapGesture { open(row) }.onHover { if $0 { chosen = i } }
            }
            if rows.isEmpty, gap == nil { Text("Nothing here is called that. Try saying what you want to end up with, such as “smaller photo”.").foregroundStyle(.secondary).padding(14) }
        }.padding(8)
    }
    private func isFile(_ row: Row) -> Bool { if case .file = row { true } else { false } }
    private func heading(_ text: String) -> some View { Text(text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 3) }

    private func line(_ row: Row, _ on: Bool) -> some View {
        HStack(spacing: 13) {
            switch row {
            case .tool(let hit): tool(hit.tool, note: hit.settings.isEmpty ? nil : hit.tool.summary(of: hit.settings), on)
            case .near(let t): tool(t, note: nil, on)
            case .turn(let url, let hit):
                Thumbnail(url: url, size: 40).frame(width: 60, height: 40)
                VStack(alignment: .leading, spacing: 1) { Text(url.lastPathComponent).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle); Text("\(url.place), \(url.bytes.bytes)").font(.system(size: 12)).opacity(0.7).lineLimit(1) }
                Spacer(minLength: 8)
                Text("\(hit.tool.verb) to \(hit.tool.summary(of: hit.settings))").font(.system(size: 12, weight: .medium)).opacity(0.8)
            case .file(let file):
                FileIcon(url: file.url, size: 32).frame(width: 60)
                VStack(alignment: .leading, spacing: 1) { Text(file.url.lastPathComponent).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle); Text(file.url.place).font(.system(size: 12)).opacity(0.7).lineLimit(1) }
            case .ask:
                ProviderMark(name: ai.provider?.name, size: 19).environment(\.colorScheme, on ? .light : scheme).frame(width: 30, height: 30).background(on ? AnyShapeStyle(.white) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8, style: .continuous)).frame(width: 60)
                VStack(alignment: .leading, spacing: 1) { Text("Ask \(ai.provider?.name ?? "")").font(.system(size: 14, weight: .medium)); Text("“\(trimmed)”").font(.system(size: 12)).opacity(0.7).lineLimit(1) }
            }
            if case .turn = row {} else { Spacer(minLength: 0) }
            if on { Image(systemName: "return").font(.system(size: 12, weight: .semibold)).opacity(0.8) }
        }
        .padding(.horizontal, 10).frame(height: 50).foregroundStyle(on ? .white : .primary).background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12, style: .continuous)).contentShape(.rect)
        .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
    @ViewBuilder private func tool(_ tool: Tool, note: String?, _ on: Bool) -> some View {
        ToolScene(tool: tool).frame(width: 60, height: 38).background(Theme.pair(0xFFFFFF, 0x242427)).clipShape(.rect(cornerRadius: 7, style: .continuous))
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 7) { Text(tool.name).font(.system(size: 14, weight: .semibold)); if let note, !note.isEmpty { Text("to \(note)").font(.system(size: 11.5, weight: .semibold)).padding(.horizontal, 7).frame(height: 18).background(on ? AnyShapeStyle(.white.opacity(0.25)) : AnyShapeStyle(Color.accentColor.opacity(0.15)), in: .capsule) } }
            Text(tool.summary).font(.system(size: 12)).opacity(0.7).lineLimit(1)
        }
    }

    private func open(_ row: Row?) {
        switch row {
        case .tool(let hit)?: model.presets = hit.settings; model.reopen(hit.tool); close()
        case .turn(let url, let hit)?: model.openTool = nil; model.begin(hit.tool, [url], hit.settings, now: true); close()
        case .near(let tool)?: model.reopen(tool); close()
        case .file(let file)?: model.go(.home); model.attached = [file.url]; model.attachedFromClipboard = false; close()
        case .ask?: ask.ask(trimmed, files: model.attached)
        case nil: break
        }
    }
    private func close() { if !ask.isIdle, !ask.reviewing { ask.stop() }; model.searching = false }
}

/// Looks like the search field at the top of any Mac sidebar. It's a button, because the real one opens over the page.
struct SearchButton: View {
    @EnvironmentObject var model: AppModel
    @State private var over = false
    var body: some View {
        Button { model.searching = true } label: {
            HStack(spacing: 6) { Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)); Text("Search or ask"); Spacer(minLength: 4); Text("⌘K").font(.system(size: 11)).foregroundStyle(.tertiary) }
                .font(.system(size: 13)).foregroundStyle(.secondary).padding(.horizontal, 9).frame(height: 30)
                .background(.primary.opacity(over ? 0.09 : 0.055), in: .rect(cornerRadius: 9, style: .continuous)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { over = $0 }.keyboardShortcut("k").help("Search tools and files, or ask (Command-K)").accessibilityLabel("Search or ask")
    }
}
