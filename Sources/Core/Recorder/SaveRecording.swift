import Foundation
import Registry

/// Saves an edited recording as a finished video. It's a job like any other, so it has progress and Undo.
struct SaveRecording: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let recording = try Recording(opening: work.inputs[0]), gif = work.settings["format"]?.text == "gif"
        let long = gif ? 960 : work.settings["size"]?.text == "4k" ? 3840.0 : 1920
        let file = work.scratch("mp4"), name = work.inputs[0].lastPathComponent
        try await Movie(recording).save(recording, to: file, longSide: long) { work.progress(gif ? $0 * 0.7 : $0) }
        guard gif else { return [Made(file, name: name, from: work.inputs[0])] }
        let step = Work(inputs: [file], settings: ["format": .text("gif")], workspace: work.workspace) { work.progress(0.7 + $0 * 0.3) }
        return try await ConvertVideo().run(step).map { Made($0.file, name: name, from: work.inputs[0]) }
    }
}
