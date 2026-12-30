import AVFoundation
import Foundation
import Registry
import Speech

/// Speech into words, on this Mac. macOS fetches a language from Apple the first time it's needed, and the sound itself never leaves.
struct Transcribe: Engine {
    struct Word: Equatable, Sendable { var text: String, start: Double, end: Double }

    func run(_ work: Work) async throws -> [Made] {
        let shape = work.settings["as"]?.text ?? "text", language = work.settings["language"]?.text ?? "auto"
        return try await work.each { input, progress in
            let media = try await Media.read(input), sound = work.scratch("wav")
            guard media.audio != nil else { throw Problem("“\(input.lastPathComponent)” has no sound.") }
            try await FFmpeg.run(["-i", FFmpeg.file(input), "-map", "0:a:0", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", FFmpeg.file(sound)], length: media.duration) { progress($0 * 0.1) }
            let words = try await Self.words(in: sound, language: language, length: media.duration) { progress(0.1 + $0 * 0.9) }
            guard !words.isEmpty else { throw Problem("No speech was heard in “\(input.lastPathComponent)”. If there is some, choose its language.") }
            let out = work.scratch(shape == "text" ? "txt" : shape)
            let text = switch shape { case "srt": Self.captions(words).enumerated().map { "\($0 + 1)\n\(Self.clock($1.start, ",")) --> \(Self.clock($1.end, ","))\n\($1.text)\n" }.joined(separator: "\n")
                case "vtt": "WEBVTT\n\n" + Self.captions(words).map { "\(Self.clock($0.start, ".")) --> \(Self.clock($0.end, "."))\n\($0.text)\n" }.joined(separator: "\n")
                default: Self.paragraphs(words) }
            try Data(text.utf8).write(to: out)
            return out
        }.map { shape == "text" ? $0.named("transcript") : $0 }
    }

    static func words(in sound: URL, language: String, length: Double, progress: @escaping @Sendable (Double) -> Void) async throws -> [Word] {
        let locale = language == "auto" ? Locale.current : Locale(identifier: language)
        if #available(macOS 26, *) { return try await newer(sound, locale, length, progress) }
        return try await older(sound, locale)
    }

    @available(macOS 26, *)
    private static func newer(_ sound: URL, _ wanted: Locale, _ length: Double, _ progress: @escaping @Sendable (Double) -> Void) async throws -> [Word] {
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else { throw Problem("This Mac can't transcribe \(Locale.current.localizedString(forIdentifier: wanted.identifier) ?? "that language").") }
        let listener = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        if let missing = try await AssetInventory.assetInstallationRequest(supporting: [listener]) {
            do { try await missing.downloadAndInstall() } catch { throw Problem("macOS couldn't fetch that language from Apple. Check the internet connection and try again.") }
        }
        let analyzer = SpeechAnalyzer(modules: [listener])
        let heard = Task {
            var words: [Word] = []
            for try await result in listener.results {
                for run in result.text.runs {
                    let text = String(result.text[run.range].characters)
                    guard let range = run.audioTimeRange else { if !words.isEmpty { words[words.count - 1].text += text }; continue }
                    words.append(Word(text: text, start: range.start.seconds, end: range.end.seconds))
                }
                if length > 0 { progress(min(1, result.resultsFinalizationTime.seconds / length)) }
            }
            return words
        }
        return try await withTaskCancellationHandler {
            let last = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: sound))
            if let last { try await analyzer.finalizeAndFinish(through: last) } else { await analyzer.cancelAndFinishNow() }
            return try await heard.value
        } onCancel: { heard.cancel(); Task { await analyzer.cancelAndFinishNow() } }
    }

    /// Before macOS 26. Asks for permission once, and only ever listens on this Mac.
    private static func older(_ sound: URL, _ locale: Locale) async throws -> [Word] {
        guard await withCheckedContinuation({ done in SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) } }) else { throw Problem("Allow speech recognition in System Settings, under Privacy & Security.") }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else { throw Problem("This Mac can't transcribe that language without sending the sound to Apple, so it wasn't started.") }
        let request = SFSpeechURLRecognitionRequest(url: sound)
        request.requiresOnDeviceRecognition = true; request.addsPunctuation = true; request.shouldReportPartialResults = false
        let once = Once()
        return try await withCheckedThrowingContinuation { done in
            recognizer.recognitionTask(with: request) { result, error in
                if let error { once.run { done.resume(throwing: error) } }
                else if let result, result.isFinal { once.run { done.resume(returning: result.bestTranscription.segments.map { Word(text: $0.substring + " ", start: $0.timestamp, end: $0.timestamp + $0.duration) }) } }
            }
        }
    }

    /// Lines short enough to read: up to two rows of 42 letters and six seconds, broken at pauses and full stops.
    static func captions(_ words: [Word]) -> [Caption] {
        var made: [Caption] = [], open: [Word] = []
        func close() {
            let text = open.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            if let first = open.first, let last = open.last, !text.isEmpty { made.append(Caption(start: first.start, end: max(last.end, first.start + 0.7), text: rows(text))) }
            open = []
        }
        for word in words {
            if let first = open.first, let last = open.last {
                let size = open.reduce(0) { $0 + $1.text.count } + word.text.count, ended = last.text.trimmingCharacters(in: .whitespaces).last.map { ".?!。？！".contains($0) } ?? false
                if size > 84 || word.end - first.start > 6 || word.start - last.end > 0.8 || (ended && size > 24) { close() }
            }
            open.append(word)
        }
        close()
        for i in made.indices.dropLast() { made[i].end = min(made[i].end, made[i + 1].start) }
        return made
    }
    private static func rows(_ text: String) -> String {
        guard text.count > 42 else { return text }
        // The break that leaves the two rows most alike.
        let spaces = text.indices.filter { text[$0] == " " }, middle = text.count / 2
        guard let cut = spaces.min(by: { abs(text.distance(from: text.startIndex, to: $0) - middle) < abs(text.distance(from: text.startIndex, to: $1) - middle) }) else { return text }
        return text[..<cut] + "\n" + text[text.index(after: cut)...]
    }
    /// A new paragraph after a long pause.
    static func paragraphs(_ words: [Word]) -> String {
        var text = "", last: Word?
        for word in words {
            if let last, word.start - last.end > 1.8 { text = text.trimmingCharacters(in: .whitespaces) + "\n\n" + word.text.drop { $0 == " " } } else { text += word.text }
            last = word
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }
    static func clock(_ t: Double, _ mark: String) -> String { let ms = Int((t * 1000).rounded()); return String(format: "%02d:%02d:%02d\(mark)%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000) }
}

/// Runs something the first time only.
final class Once: @unchecked Sendable {
    private let lock = NSLock(); private var done = false
    func run(_ work: () -> Void) { if lock.withLock({ if done { return false }; done = true; return true }) { work() } }
}
