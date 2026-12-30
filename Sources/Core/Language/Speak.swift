import AVFoundation
import Foundation
import Registry

/// Words into speech, in the voices already on this Mac.
public enum Speak {
    public struct Voice: Identifiable, Hashable, Sendable { public let id: String, name: String, language: String, rank: Int }

    /// The best-sounding first, without the novelty ones.
    public static func voices(_ language: String? = nil) -> [Voice] {
        AVSpeechSynthesisVoice.speechVoices().filter { !$0.voiceTraits.contains(.isNoveltyVoice) && (language == nil || $0.language.hasPrefix(language!)) }
            .map { Voice(id: $0.identifier, name: $0.name, language: $0.language, rank: $0.quality.rawValue) }
            .sorted { ($0.language, -$0.rank, $0.name) < ($1.language, -$1.rank, $1.name) }
    }

    public static func utterance(_ text: String, voice: String?, speed: Double) -> AVSpeechUtterance {
        let words = AVSpeechUtterance(string: text)
        words.voice = voice.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? Reading.language(of: text).flatMap { AVSpeechSynthesisVoice(language: $0) }
        words.rate = Float(min(1, max(0, Double(AVSpeechUtteranceDefaultSpeechRate) * speed)))
        return words
    }

    /// Writes it as an M4A or MP3. The text goes a few paragraphs at a time, so a book doesn't fill the memory.
    public static func save(_ text: String, voice: String?, speed: Double, format: Format, name: String, in folder: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { throw Problem("There's nothing to read out.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let space = try Placer.workspace(near: folder)
        defer { try? FileManager.default.removeItem(at: space) }
        let raw = space.appendingPathComponent("speech.caf"), parts = Passages.pieces(words, size: 1_500), sink = Sink(raw)
        for (i, part) in parts.enumerated() {
            try Task.checkCancellation()
            try await sink.add(utterance(part, voice: voice, speed: speed))
            progress(Double(i + 1) / Double(parts.count) * 0.95)
        }
        try sink.close()
        let out = space.appendingPathComponent("speech.\(format.fileExtension)")
        var media = try await Media.read(raw); media.audio = "speech"
        try await FFmpeg.run(["-i", FFmpeg.file(raw)] + media.sound(for: format) + [FFmpeg.file(out)])
        return try Placer.place(out, in: folder, name: name, extension: format.fileExtension)
    }

    private final class Sink: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
        private let url: URL, voice = AVSpeechSynthesizer()
        private var file: AVAudioFile?, problem: Error?, finished: () -> Void = {}
        init(_ url: URL) { self.url = url; super.init(); voice.delegate = self }
        func speechSynthesizer(_ voice: AVSpeechSynthesizer, didFinish words: AVSpeechUtterance) { finished() }
        func speechSynthesizer(_ voice: AVSpeechSynthesizer, didCancel words: AVSpeechUtterance) { finished() }
        func add(_ words: AVSpeechUtterance) async throws {
            let once = Once()
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                // Older versions of macOS end with an empty piece of sound, newer ones only say they've finished.
                finished = { once.run { done.resume() } }
                voice.write(words) { [self] buffer in
                    guard let sound = buffer as? AVAudioPCMBuffer, sound.frameLength > 0 else { finished(); return }
                    do {
                        if file == nil { file = try AVAudioFile(forWriting: url, settings: sound.format.settings, commonFormat: sound.format.commonFormat, interleaved: sound.format.isInterleaved) }
                        try file?.write(from: sound)
                    } catch { problem = error }
                }
            }
            if let problem { throw problem }
        }
        func close() throws { guard file != nil else { throw Problem("This voice couldn't read that out. Try another one.") }; file = nil }
    }
}
