import Foundation
import MLX

/// Everything a model has to do. Pictures are 1 x height x width x 3, from 0 to 1.
protocol Upscaler {
    func upscale(_ picture: MLXArray, width: Int, height: Int, progress: (Double) -> Void) -> MLXArray
}

/// What the app asks for, as JSON in the first argument. Pictures travel as plain red, green, blue bytes in files.
struct Request: Codable {
    var family: String
    /// The model's files by role: "model", or "transformer", "vae" and "prompt".
    var files: [String: [String]]
    var input: String, width: Int, height: Int
    var output: String, toWidth: Int, toHeight: Int
}
/// One line of progress, or the last line.
struct Line: Codable { var progress: Double?, seconds: Double?, loading: Double?, peak: Int? }

func say(_ line: Line) {
    let coder = JSONEncoder(); coder.outputFormatting = .sortedKeys
    FileHandle.standardOutput.write(try! coder.encode(line) + Data("\n".utf8))
}

setvbuf(stdout, nil, _IOLBF, 0)
guard CommandLine.arguments.count == 2, let ask = try? JSONDecoder().decode(Request.self, from: Data(CommandLine.arguments[1].utf8)) else { fail("pkupscale takes one argument: a request in JSON.") }

do {
    try withError {
        // Memory that was used once is handed back, so other apps keep theirs.
        Memory.cacheLimit = 1 << 30
        // This clock stops while the Mac sleeps.
        let clock = SuspendingClock(), began = clock.now
        func seconds(_ a: SuspendingClock.Instant, _ b: SuspendingClock.Instant) -> Double { let d = a.duration(to: b).components; return Double(d.seconds) + Double(d.attoseconds) / 1e18 }
        func files(_ role: String) throws -> [URL] {
            guard let paths = ask.files[role], !paths.isEmpty else { throw Trouble("The request has no \(role) file.") }
            return paths.map { URL(fileURLWithPath: $0) }
        }
        let model: Upscaler = switch ask.family {
        case "realplksr": try RealPLKSR(files("model"))
        case "seedvr2": try SeedVR2(transformer: files("transformer"), vae: files("vae"), prompt: files("prompt"))
        case "kandinsky-flash": try Kandinsky(transformer: files("transformer"), vae: files("vae"))
        default: throw Trouble("This app can’t run \(ask.family) models.")
        }
        let loaded = clock.now, bytes = try Data(contentsOf: URL(fileURLWithPath: ask.input), options: .mappedIfSafe)
        guard ask.width > 0, ask.height > 0, ask.toWidth > 0, ask.toHeight > 0, bytes.count == ask.width * ask.height * 3 else { throw Trouble("The picture’s size doesn’t match its data.") }
        let picture = MLXArray(bytes, [1, ask.height, ask.width, 3], type: UInt8.self).asType(.float32) / 255
        let made = model.upscale(picture, width: ask.toWidth, height: ask.toHeight) { say(Line(progress: min(1, $0))) }
        let pixels = round(made * 255).asType(.uint8)
        // A model that went wrong gives not-a-number, which turns black. Better to say so than to save it.
        guard made.asType(.float32).sum().item(Float.self).isFinite else { throw Trouble("The model couldn’t finish this picture.") }
        try pixels.asData(access: .copy).data.write(to: URL(fileURLWithPath: ask.output))
        say(Line(seconds: seconds(loaded, clock.now), loading: seconds(began, loaded), peak: Memory.peakMemory))
    }
} catch { fail("\(error)") }
