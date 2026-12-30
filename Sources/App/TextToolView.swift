import AppKit
import Core
import Registry
import SwiftUI

/// The one screen every text tool shares: words in, results out as you type.
struct TextToolView: View {
    let tool: Tool
    @EnvironmentObject var model: AppModel
    @State private var text: [String] = []
    @State private var values: SettingValues = [:]
    @State private var results: [TextResult] = []
    @State private var problem: String?
    @State private var file: URL?
    @State private var targeted = false
    @State private var round = 0

    private var boxes: [TextTools.Box] { TextTools.boxes(tool.id) }
    private struct Work: Equatable { var text: [String], values: SettingValues, file: URL?, round: Int }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Button { model.openTool = nil } label: { Label("All tools", systemImage: "chevron.left") }.keyboardShortcut(.cancelAction)
            VStack(alignment: .leading, spacing: 4) {
                Text(tool.name).font(Theme.Text.title)
                Text(tool.summary).font(Theme.Text.body).foregroundStyle(Theme.quiet)
            }
            Notice()
            HStack(alignment: .top, spacing: Theme.Space.l) {
                if !boxes.isEmpty || !tool.settings.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        ForEach(Array(boxes.enumerated()), id: \.offset) { i, box in input(i, box) }
                        ForEach(tool.settings) { setting in
                            SettingControl(setting: setting, color: Theme.color(tool.category), value: Binding { values[setting.id] ?? setting.initial } set: { values[setting.id] = $0 })
                        }
                        if boxes.isEmpty { Button("Make another") { round += 1 }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction) }
                    }.frame(maxWidth: .infinity, alignment: .topLeading)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.alert).fixedSize(horizontal: false, vertical: true) }
                        ForEach(results) { TextResultView(result: $0) }
                    }.frame(maxWidth: .infinity, alignment: .topLeading)
                }.frame(maxWidth: .infinity)
            }
        }
        .padding(Theme.Space.l).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            let draft = DeveloperView.drafts[tool.id]
            text = draft?.text ?? boxes.map { _ in "" }; file = draft?.file
            values = tool.defaults.merging(draft?.values ?? [:]) { $1 }.merging(model.presets) { $1 }; model.presets = [:]
            if let first = model.attached.first { open(first); model.attached = [] }
        }
        .onDisappear { if tool.panel != nil, DeveloperView.isOpen { DeveloperView.drafts[tool.id] = .init(text: text, values: values, file: file) } }
        .onDrop(of: tool.accepts.isEmpty ? [] : [.fileURL], isTargeted: $targeted) { load($0) { if let first = $0.first { open(first) } } }
        .task(id: Work(text: text, values: values, file: file, round: round)) { await run() }
    }

    @ViewBuilder private func input(_ i: Int, _ box: TextTools.Box) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(box.title).font(Theme.Text.small).foregroundStyle(Theme.quiet)
                Spacer()
                if i == 0, !tool.accepts.isEmpty { Button("Choose a file") { if let first = chooseFiles(for: tool).first { open(first) } } }
                Button("Paste") { if let words = NSPasteboard.general.string(forType: .string) { file = nil; set(i, words) } }
            }
            if i == 0, let file {
                HStack { FileIcon(url: file); Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle); Spacer(); Button("Remove") { self.file = nil; set(0, "") } }.padding(10).card()
            } else {
                TextEditor(text: Binding { i < text.count ? text[i] : "" } set: { set(i, $0) }).font(.system(size: 13, design: tool.category == .developer ? .monospaced : .default)).scrollContentBackground(.hidden)
                    .overlay(alignment: .topLeading) { if i >= text.count || text[i].isEmpty { Text(box.hint).foregroundStyle(Theme.quiet).padding(.leading, 5).allowsHitTesting(false) } }
                    .padding(8).frame(minHeight: tool.id == "regex-tester" && i == 0 ? 34 : 120, maxHeight: tool.id == "regex-tester" && i == 0 ? 50 : .infinity).recess(active: targeted).accessibilityLabel(box.title)
            }
        }
    }

    private func set(_ i: Int, _ words: String) { while text.count <= i { text.append("") }; text[i] = words }
    private func open(_ url: URL) {
        guard tool.accepts.contains(FileKind(url: url)) else { model.notice = "\(tool.name) can't use “\(url.lastPathComponent)”."; return }
        file = url
    }

    private func run() async {
        // A short wait, so fast typing doesn't start work for every letter.
        try? await Task.sleep(for: .milliseconds(boxes.isEmpty ? 0 : 120))
        guard !Task.isCancelled else { return }
        let id = tool.id, text = text, values = values, file = file
        let work = Task.detached(priority: .userInitiated) { () throws -> [TextResult] in
            guard let file else { return try TextTools.run(id, text, values) }
            return try await id == "hash-generator" ? TextTools.hashes(of: file) : TextTools.run(id, [Reading.text(of: file)], values)
        }
        let answer = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
        guard !Task.isCancelled else { return }
        switch answer {
        case .success(let made): results = made; problem = nil
        case .failure(let error): results = []; problem = error.localizedDescription
        }
    }
}

struct TextResultView: View {
    let result: TextResult
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(result.title).font(Theme.Text.small).foregroundStyle(Theme.quiet)
                Spacer()
                Button(copied ? "Copied" : "Copy", action: copy).accessibilityLabel("Copy \(result.title)")
            }
            switch result.style {
            case .words: Text(result.text).textSelection(.enabled)
            case .code, .secret: Text(result.text).font(.system(size: result.style == .secret ? 17 : 12, design: .monospaced)).textSelection(.enabled)
            case .picture(let data): if let image = NSImage(data: data) { Image(nsImage: image).resizable().interpolation(.none).scaledToFit().frame(maxWidth: 280).draggable(Image(nsImage: image)).accessibilityLabel(result.title) }
            case .changes(let lines):
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text((line.kind == .added ? "+ " : line.kind == .removed ? "− " : "   ") + line.text).font(.system(size: 12, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading)
                            .background(line.kind == .added ? Color.green.opacity(0.18) : line.kind == .removed ? Color.red.opacity(0.18) : .clear)
                    }
                }.textSelection(.enabled)
            }
        }.padding(Theme.Space.m).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func copy() {
        let board = NSPasteboard.general
        board.clearContents()
        if case .picture(let data) = result.style { board.setData(data, forType: .png) } else { board.setString(result.text, forType: .string) }
        // Asks clipboard managers not to remember a password.
        if result.style == .secret { board.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
    }
}
