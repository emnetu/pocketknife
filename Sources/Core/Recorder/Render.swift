import AVFoundation
import CoreImage
import Foundation

/// Hands AVFoundation the stage to draw with. Playing and exporting both go through here.
final class StageInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange, enablePostProcessing = false, containsTweening = true, passthroughTrackID = kCMPersistentTrackID_Invalid
    let requiredSourceTrackIDs: [NSValue]?
    let stage: Stage, screen: CMPersistentTrackID, camera: CMPersistentTrackID?
    init(stage: Stage, screen: CMPersistentTrackID, camera: CMPersistentTrackID?, range: CMTimeRange) {
        self.stage = stage; self.screen = screen; self.camera = camera; timeRange = range
        requiredSourceTrackIDs = ([screen] + (camera.map { [$0] } ?? [])).map { NSNumber(value: $0) }
    }
}

final class StageCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    let sourcePixelBufferAttributes: [String: any Sendable]? = [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_32BGRA]]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true]
    private let queue = DispatchQueue(label: "stage", qos: .userInteractive)
    static let context = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
    static let color = CGColorSpace(name: CGColorSpace.itur_709)!

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}
    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        nonisolated(unsafe) let request = request
        queue.async {
            guard let instruction = request.videoCompositionInstruction as? StageInstruction, let output = request.renderContext.newPixelBuffer() else { request.finish(with: Problem("A frame couldn’t be drawn.")); return }
            guard let screen = request.sourceFrame(byTrackID: instruction.screen) else { request.finish(with: Problem("A frame is missing from the recording.")); return }
            let camera = instruction.camera.flatMap { request.sourceFrame(byTrackID: $0) }.map { CIImage(cvPixelBuffer: $0) }
            let image = instruction.stage.draw(screen: CIImage(cvPixelBuffer: screen), camera: camera, at: request.compositionTime.seconds)
            // The preview may ask for fewer pixels than the canvas has.
            let size = request.renderContext.size, fit = size.width / instruction.stage.canvas.width
            Self.context.render(fit == 1 ? image : image.transformed(by: .init(scaleX: fit, y: fit)), to: output, bounds: CGRect(origin: .zero, size: size), colorSpace: Self.color)
            request.finish(withComposedVideoFrame: output)
        }
    }
}

/// A recording made ready to play or save.
public struct Movie: @unchecked Sendable {
    public let asset: AVComposition
    public let range: CMTimeRange
    private let screen: CMPersistentTrackID, camera: CMPersistentTrackID?

    public init(_ recording: Recording) async throws {
        let movie = AVMutableComposition(), length = CMTime(seconds: recording.info.length, preferredTimescale: 600)
        func add(_ url: URL, _ type: AVMediaType, offset: Double) async throws -> CMPersistentTrackID? {
            let source = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let track = try await source.loadTracks(withMediaType: type).first, let into = movie.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            let range = try await track.load(.timeRange)
            // Something that began before the screen did loses its head; something that began after waits.
            let skip = CMTime(seconds: max(0, -offset), preferredTimescale: 48_000), wait = CMTime(seconds: max(0, offset), preferredTimescale: 48_000)
            let part = CMTimeRange(start: range.start + skip, end: CMTimeMinimum(range.end, range.start + skip + length - wait))
            if part.duration > .zero { try into.insertTimeRange(part, of: track, at: wait) }
            return into.trackID
        }
        let folder = recording.folder
        guard let screen = try await add(Recording.screen(folder), .video, offset: 0) else { throw Problem("The recording has no picture.") }
        self.screen = screen
        var second: CMPersistentTrackID?
        if let offset = recording.info.camera { second = try await add(Recording.camera(folder), .video, offset: offset) }
        camera = second
        if let offset = recording.info.microphone { _ = try await add(Recording.microphone(folder), .audio, offset: offset) }
        if let offset = recording.info.sound { _ = try await add(Recording.sound(folder), .audio, offset: offset) }
        asset = movie; range = CMTimeRange(start: .zero, duration: movie.duration)
    }

    public func picture(_ stage: Stage, frames: Int32 = 60) -> AVVideoComposition {
        let result = AVMutableVideoComposition()
        result.customVideoCompositorClass = StageCompositor.self
        result.renderSize = stage.canvas; result.frameDuration = CMTime(value: 1, timescale: frames)
        result.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2; result.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2; result.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        result.instructions = [StageInstruction(stage: stage, screen: screen, camera: camera, range: range)]
        return result
    }

    /// Saves an MP4, trimmed and drawn.
    public func save(_ recording: Recording, to url: URL, longSide: Double = 1920, progress: @escaping @Sendable (Double) -> Void) async throws {
        let stage = Stage(info: recording.info, log: recording.log, edit: recording.edit, longSide: longSide)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else { throw Problem("This Mac can’t save that video.") }
        export.videoComposition = picture(stage)
        export.timeRange = CMTimeRange(start: CMTime(seconds: recording.edit.start, preferredTimescale: 600), end: CMTimeMinimum(range.end, CMTime(seconds: recording.edit.end, preferredTimescale: 600)))
        export.shouldOptimizeForNetworkUse = true
        nonisolated(unsafe) let session = export
        let watch = Task { for await state in session.states(updateInterval: 0.2) { if case .exporting(let p) = state { progress(p.fractionCompleted) } } }
        defer { watch.cancel() }
        try await export.export(to: url, as: .mp4)
    }
}
