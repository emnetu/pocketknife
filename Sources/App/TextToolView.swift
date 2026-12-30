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
        Group {
            if boxes.isEmpty {
                // Nothing to put in, so the answer comes first and its choices sit under it.
                ToolPage(tool: tool) {
                    answers
                    Rows { settings; Button("Make Another") { round += 1 }.main().keyboardShortcut(.defaultAction) }
                }
            } else {
                Panes(tool: tool) {
                    ForEach(Array(boxes.enumerated()), id: \.offset) { i, box in input(i, box) }
                    if !tool.settings.isEmpty { Rows { settings } }
                } right: {
                    if results.isEmpty, problem == nil {
                        VStack(spacing: 12) {
                            ToolScene(tool: tool).frame(width: 190, height: 118).clipShape(.rect(cornerRadius: 14, style: .continuous))
                            Text("Results appear as you type").foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity).background { RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.well) }
                    } else { ScrollView { answers.padding(2) }.scrollBounceBehavior(.basedOnSize).padding(-2) }
                }
            }
        }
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

    private var settings: some View {
        ForEach(tool.settings) { setting in
            SettingControl(setting: setting, value: Binding { values[setting.id] ?? setting.initial } set: { values[setting.id] = $0 })
        }
    }
    private var answers: some View {
        VStack(alignment: .leading, spacing: 12) {
            ProblemText(text: problem)
            ForEach(results) { TextResultView(result: $0) }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func input(_ i: Int, _ box: TextTools.Box) -> some View {
        WordBox(title: box.title, hint: box.hint, text: Binding { i < text.count ? text[i] : "" } set: { set(i, $0) }, code: tool.category == .developer, active: targeted, file: i == 0 ? file : nil, clear: { file = nil; set(0, "") }) {
            if i == 0, !tool.accepts.isEmpty { Button("Choose a File") { if let first = chooseFiles(for: tool).first { open(first) } } }
            Button("Paste") { if let words = Board.current.string(forType: .string) { file = nil; set(i, words) } }
        }.frame(maxHeight: tool.id == "regex-tester" && i == 0 ? 96 : .infinity)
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
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(result.title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.quiet)
                Spacer()
                if result.title != "Strength" { Button(action: copy) { Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc").contentTransition(.symbolEffect(.replace)) }.controlSize(.small).accessibilityLabel("Copy \(result.title)") }
            }
            switch result.style {
            case .words: Text(result.text).font(.system(size: result.text.count < 24 ? 26 : 14, weight: result.text.count < 24 ? .bold : .regular, design: result.text.count < 24 ? .rounded : .default)).lineSpacing(2).textSelection(.enabled)
            case .code, .secret: Text(result.text).font(.system(size: result.style == .secret ? 24 : result.text.count < 40 ? 16 : 13, weight: result.style == .secret ? .semibold : .regular, design: .monospaced)).textSelection(.enabled)
            case .picture(let data): if let image = NSImage(data: data) { Image(nsImage: image).resizable().interpolation(.none).scaledToFit().frame(maxWidth: 300).padding(14).background(.white, in: .rect(cornerRadius: 12, style: .continuous)).frame(maxWidth: .infinity).draggable(Image(nsImage: image)).accessibilityLabel(result.title) }
            case .changes(let lines):
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text((line.kind == .added ? "+ " : line.kind == .removed ? "− " : "   ") + line.text).font(.system(size: 12, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading)
                            .background(line.kind == .added ? Color.green.opacity(0.18) : line.kind == .removed ? Color.red.opacity(0.18) : .clear)
                    }
                }.textSelection(.enabled)
            }
        }.padding(.horizontal, 16).padding(.top, 11).padding(.bottom, 14).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func copy() {
        let board = Board.current
        board.clearContents()
        if case .picture(let data) = result.style { board.setData(data, forType: .png) } else { board.setString(result.text, forType: .string) }
        // Asks clipboard managers not to remember a password.
        if result.style == .secret { board.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
    }
}
