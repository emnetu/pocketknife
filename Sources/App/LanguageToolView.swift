import AppKit
import AVFoundation
import Core
import Registry
import SwiftUI
import Translation

/// Reads aloud, and says when it has stopped.
@MainActor final class Speaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var speaking = false
    private let voice = AVSpeechSynthesizer()
    override init() { super.init(); voice.delegate = self }
    func start(_ words: AVSpeechUtterance) { stop(); speaking = true; voice.speak(words) }
    func stop() { voice.stopSpeaking(at: .immediate); speaking = false }
    nonisolated func speechSynthesizer(_ voice: AVSpeechSynthesizer, didFinish words: AVSpeechUtterance) { Task { @MainActor in if !self.voice.isSpeaking { speaking = false } } }
}

/// The screen for Summarize, Ask a Document, Translate and Text to Speech: words or a file in, an answer out.
struct LanguageToolView: View {
    let tool: Tool
    @EnvironmentObject var model: AppModel
    @ObservedObject private var ai = AIModel.shared
    @StateObject private var speaker = Speaker()
    @State private var text = ""
    @State private var file: URL?
    @State private var targeted = false
    @State private var question = ""
    @State private var length = Summary.Length.short
    /// Reading with a provider sends the words of the file out, so it's chosen each time and never remembered.
    @State private var online = false
    @State private var language = "es"
    @State private var languages: [Locale.Language] = []
    @State private var translating: TranslationSession.Configuration?
    @State private var voice = ""
    @State private var spoken = "en"
    @State private var speed = 1.0
    @State private var format = Format.m4a
    @State private var answer = ""
    /// The provider that wrote the answer. Nil when it was Apple's model, on this Mac.
    @State private var by: String?
    @State private var from: [Passages.Passage] = []
    @State private var saved: URL?
    @State private var problem: String?
    @State private var progress: Double?
    @State private var work: Task<Void, Never>?

    private var needsModel: Bool { ["summarize", "ask-document"].contains(tool.id) }
    private var blocked: String? { needsModel && !online ? Writer.macProblem : nil }
    private var ready: Bool { (file != nil || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) && blocked == nil && (tool.id != "ask-document" || !question.trimmingCharacters(in: .whitespaces).isEmpty) }
    private var voices: [Speak.Voice] { Speak.voices(spoken) }

    var body: some View {
        Panes(tool: tool) { input; Rows { options; buttons } } right: {
            if answer.isEmpty, saved == nil, problem == nil, progress == nil {
                VStack(spacing: 12) {
                    ToolScene(tool: tool).frame(width: 190, height: 118).clipShape(.rect(cornerRadius: 14, style: .continuous))
                    Text(tool.summary).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background { RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.well) }
            } else { ScrollView { result.padding(2) }.scrollBounceBehavior(.basedOnSize).padding(-2) }
        }
        .onAppear { if let first = model.attached.first { open(first); model.attached = [] } }
        .onDisappear { work?.cancel(); speaker.stop() }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { load($0) { if let first = $0.first { open(first) } } }
        .task {
            guard tool.id == "translate" else { return }
            languages = await LanguageAvailability().supportedLanguages.sorted { name($0) < name($1) }
            // Into this Mac's language when that isn't what most people here already read.
            if let mine = Locale.current.language.languageCode?.identifier, mine != "en", languages.contains(where: { $0.minimalIdentifier == mine }) { language = mine }
        }
        .task(id: Heard(text: String(text.prefix(300)), file: file)) {
            guard tool.id == "text-to-speech" else { return }
            let words = if let file { (try? await Reading.text(of: file)) ?? "" } else { text }
            if let found = Reading.language(of: words), found != spoken, !Speak.voices(found).isEmpty { spoken = found; voice = "" }
        }
        .translationTask(translating) { await translate(with: $0) }
    }
    private struct Heard: Equatable { let text: String, file: URL? }

    private var input: some View {
        WordBox(title: "Text or a file", hint: "Type, paste or drop a file", text: $text, active: targeted, file: file, clear: { file = nil }) {
            Button("Choose a File") { if let first = chooseFiles(for: tool).first { open(first) } }
            Button("Paste") { if let words = Board.current.string(forType: .string) { file = nil; text = words } }
        }
    }

    @ViewBuilder private var options: some View {
        switch tool.id {
        case "summarize":
            Pick("Length", selection: $length) { Text("One line").tag(Summary.Length.line); Text("Short").tag(Summary.Length.short); Text("Main points").tag(Summary.Length.full) }.pickerStyle(.segmented)
            reader
        case "ask-document":
            TextField("Your question", text: $question).textFieldStyle(.plain).font(.system(size: 15)).onSubmit { if ready { start() } }
            reader
        case "translate":
            Pick("Into", selection: $language) { ForEach(languages, id: \.minimalIdentifier) { Text(name($0)).tag($0.minimalIdentifier) } }
        default:
            Picker("Voice", selection: $voice) { Text("Best for this text").tag(""); ForEach(voices) { Text("\($0.name), \(Locale.current.localizedString(forIdentifier: $0.language) ?? $0.language)").tag($0.id) } }
            Slider(value: $speed, in: 0.6...1.6) { Text("Speed") }
            Pick("Save as", selection: $format) { Text("M4A").tag(Format.m4a); Text("MP3").tag(Format.mp3) }.pickerStyle(.segmented)
        }
    }

    @ViewBuilder private var reader: some View {
        if let provider = ai.provider {
            Pick("Read by", selection: $online) { Text("This Mac").tag(false); Text(provider.name).tag(true) }.pickerStyle(.segmented)
            if online { HStack(spacing: 6) { ProviderMark(name: provider.name, size: 13); Text("Sends the words of your text or file to \(provider.name).").font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }.isNote() }
        }
        if let blocked { ProblemText(text: blocked) }
    }

    @ViewBuilder private var buttons: some View {
        Group {
            if tool.id == "text-to-speech" {
                Button(speaker.speaking ? "Stop" : "Listen") { speaker.speaking ? speaker.stop() : start() }.main().disabled(!ready)
                Button("Save as Sound") { save() }.main(false).disabled(!ready || progress != nil)
            } else if progress != nil { Button("Stop") { work?.cancel(); translating = nil; progress = nil }.main(false) }
            else { Button(tool.verb, action: start).main().keyboardShortcut(.defaultAction).disabled(!ready) }
        }
    }

    @ViewBuilder private var result: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if let progress { if progress > 0 { ProgressView(value: progress).accessibilityLabel("Working") } else { ProgressView().controlSize(.small).accessibilityLabel("Working") } }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.alert).fixedSize(horizontal: false, vertical: true) }
            if !answer.isEmpty {
                TextResultView(result: TextResult(tool.id == "ask-document" ? "Answer" : tool.id == "translate" ? "Translation" : "Summary", answer))
                if tool.id != "ask-document" { Button("Save as Text", action: saveText).main(false) }
                if needsModel { HStack(spacing: 8) { if let by { MadeBy(by, "Written") }; Text("This can be wrong, so check what matters.").font(.system(size: 12)).foregroundStyle(Theme.quiet) } }
            }
            ForEach(from) { passage in
                VStack(alignment: .leading, spacing: 4) {
                    Text(passage.page.map { "From page \($0)" } ?? "From the text").font(Theme.Text.small).foregroundStyle(Theme.quiet)
                    Text(passage.text).font(Theme.Text.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }.padding(Theme.Space.m).frame(maxWidth: .infinity, alignment: .leading).card()
            }
            if let saved {
                HStack { FileIcon(url: saved); Text(saved.lastPathComponent).lineLimit(1).truncationMode(.middle); Spacer(); Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([saved]) } }.padding(.horizontal, 14).padding(.vertical, 12).card()
            }
        }
    }

    private func name(_ language: Locale.Language) -> String { Locale.current.localizedString(forIdentifier: language.minimalIdentifier) ?? language.minimalIdentifier }
    private func open(_ url: URL) {
        guard tool.accepts.contains(FileKind(url: url)) else { model.notice = "\(tool.name) can't use “\(url.lastPathComponent)”."; return }
        file = url
    }
    private var title: String { file?.deletingPathExtension().lastPathComponent ?? tool.name }
    private var folder: URL { if case .folder(let folder) = model.windowDestination { folder } else { .downloadsDirectory } }

    /// Runs one piece of work at a time, and drops its answer if it was stopped.
    private func run(_ job: @escaping @MainActor () async throws -> Void) {
        work?.cancel(); problem = nil; saved = nil; progress = 0
        work = Task {
            do { try await job(); guard !Task.isCancelled else { return }; progress = nil }
            catch { guard !Task.isCancelled else { return }; progress = nil; problem = error.localizedDescription }
        }
    }
    private func words() async throws -> String { if let file { try await Reading.text(of: file) } else { text } }

    private func start() {
        let writer = online ? ai.provider.map(Writer.provider) ?? .mac : .mac
        by = online ? ai.provider?.name : nil
        switch tool.id {
        case "summarize":
            answer = ""
            run {
                let made = try await Summary.write(words(), length, with: writer) { done in Task { @MainActor in if progress != nil { progress = done } } }
                if !Task.isCancelled { answer = made }
            }
        case "ask-document":
            answer = ""; from = []
            run {
                let passages = if let file { try await Passages.open(file) } else { Passages(text) }
                let made = try await passages.answer(question, with: writer)
                if !Task.isCancelled { answer = made.text; from = made.from }
            }
        case "translate":
            answer = ""
            run {
                let words = try await words(), into = Locale.Language(identifier: language)
                guard let found = Reading.language(of: words) else { throw Problem("The language of this text couldn't be recognized.") }
                let source = Locale.Language(identifier: found)
                guard source.languageCode != into.languageCode || source.script != into.script else { throw Problem("This is already in \(name(into)).") }
                guard await LanguageAvailability().status(from: source, to: into) != .unsupported else { throw Problem("macOS can't translate from \(name(source)) to \(name(into)).") }
                try Task.checkCancellation()
                if translating?.source == source, translating?.target == into { translating?.invalidate() } else { translating = .init(source: source, target: into) }
                // The work goes on in `translate(with:)`, once macOS hands over a session.
                while translating != nil { try await Task.sleep(for: .milliseconds(80)) }
                if let failed = problem { throw Problem(failed) }
            }
        default:
            run { let words = try await words(); guard !Task.isCancelled else { return }; speaker.start(Speak.utterance(words, voice: voice.isEmpty ? nil : voice, speed: speed)) }
        }
    }

    /// Line by line, so paragraphs and lists keep their shape.
    private func translate(with session: TranslationSession) async {
        defer { translating = nil }
        do {
            var lines = try await words().components(separatedBy: "\n")
            let asked = lines.indices.filter { lines[$0].contains(where: \.isLetter) }.map { TranslationSession.Request(sourceText: lines[$0], clientIdentifier: String($0)) }
            guard !asked.isEmpty else { throw Problem("There's nothing to translate.") }
            var done = 0
            for try await made in session.translate(batch: asked) {
                if let i = made.clientIdentifier.flatMap(Int.init), lines.indices.contains(i) { lines[i] = made.targetText }
                done += 1; if progress != nil { progress = Double(done) / Double(asked.count) }
            }
            if progress != nil { answer = lines.joined(separator: "\n") }
        } catch is CancellationError {} catch { if progress != nil { problem = error.localizedDescription } }
    }

    private func save() {
        run {
            let made = try await Speak.save(words(), voice: voice.isEmpty ? nil : voice, speed: speed, format: format, name: title, in: folder) { done in Task { @MainActor in if progress != nil { progress = done } } }
            if !Task.isCancelled { saved = made }
        }
    }
    private func saveText() {
        run { saved = try Placer.write(answer, in: folder, name: tool.id == "translate" ? "\(title) in \(name(.init(identifier: language)))" : "\(title) summary") }
    }
}
