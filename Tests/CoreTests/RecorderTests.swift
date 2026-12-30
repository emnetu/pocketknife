import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import Core

private typealias P = PointerLog.Point

@Suite struct MotionTests {
    @Test func burstsOfClicksShareAZoom() {
        let log = PointerLog(clicks: [P(t: 2, x: 0.2, y: 0.2), P(t: 3, x: 0.3, y: 0.2), P(t: 9, x: 0.8, y: 0.8)])
        let zooms = Edit.zooms(for: log, length: 12)
        #expect(zooms.count == 2 && zooms[0].stops.count == 2)
        #expect(abs(zooms[0].start - 1.4) < 1e-9 && abs(zooms[0].end - 4.8) < 1e-9)
    }
    @Test func clicksOutsideThePictureAreIgnored() { #expect(Edit.zooms(for: PointerLog(clicks: [P(t: 2, x: 1.4, y: 0.2)]), length: 5).isEmpty) }

    @Test func viewIsThereWhenTheClickHappens() {
        let log = PointerLog(moves: [P(t: 0, x: 0.5, y: 0.5)], clicks: [P(t: 3, x: 0.25, y: 0.75)])
        let stage = Stage(info: .init(width: 1600, height: 1000, length: 8, scale: 1), log: log, edit: { var e = Edit(); e.zooms = Edit.zooms(for: log, length: 8, scale: 2); return e }())
        #expect(abs(stage.motion.view(at: 1).zoom - 1) < 0.001)
        #expect(stage.motion.view(at: 3).zoom > 1.8)
        let frame = stage.frame(at: 3.3), x = frame.minX + 0.25 * frame.width, y = frame.maxY - 0.75 * frame.height
        #expect(abs(x - stage.canvas.width / 2) < 90 && abs(y - stage.canvas.height / 2) < 90, "the click is in the middle: \(x), \(y)")
        #expect(abs(stage.motion.view(at: 7).zoom - 1) < 0.01, "and lets go afterwards")
    }
    @Test func nothingJumps() {
        let log = PointerLog(moves: (0..<600).map { P(t: Double($0) / 60, x: 0.5 + 0.4 * sin(Double($0) / 40), y: 0.5) }, clicks: [P(t: 2, x: 0.8, y: 0.4), P(t: 2.6, x: 0.1, y: 0.9), P(t: 7, x: 0.5, y: 0.1)])
        let stage = Stage(info: .init(width: 1600, height: 1000, length: 10, scale: 1), log: log, edit: { var e = Edit(); e.zooms = Edit.zooms(for: log, length: 10); return e }())
        // Speed may be high in the middle of a zoom, but it has to build up and die away.
        let frames = (0..<600).map { stage.frame(at: Double($0) / 60) }
        func kick(_ value: (CGRect) -> CGFloat) -> Double { (2..<600).map { abs(value(frames[$0]) - 2 * value(frames[$0 - 1]) + value(frames[$0 - 2])) }.max()! }
        let worst = max(kick(\.minX), kick(\.minY), kick(\.width))
        #expect(worst < 25, "speed changed by \(worst) px in one frame")
    }
    @Test func zoomNeverOpensAGap() {
        let log = PointerLog(clicks: [P(t: 1, x: 0, y: 0), P(t: 5, x: 1, y: 1)])
        let stage = Stage(info: .init(width: 1600, height: 1000, length: 8, scale: 1), log: log, edit: { var e = Edit(); e.zooms = Edit.zooms(for: log, length: 8); return e }())
        for i in 0..<480 {
            let f = stage.frame(at: Double(i) / 60)
            #expect(f.minX <= stage.card.minX + 0.01 && f.minY <= stage.card.minY + 0.01 && f.maxX >= stage.card.maxX - 0.01 && f.maxY >= stage.card.maxY - 0.01)
        }
    }
    @Test func pointerIsExactlyOnTheClick() {
        let log = PointerLog(moves: (0..<300).map { P(t: Double($0) / 60, x: Double($0) / 300, y: 0.5) }, clicks: [P(t: 2.5, x: 0.5, y: 0.52)])
        let at = Motion(log: log, zooms: [], length: 5).pointer(at: 2.5)
        #expect(abs(at.x - 0.5) < 0.002 && abs(at.y - 0.52) < 0.002)
    }
    @Test func emptyRecordingsStillWork() { #expect(Motion(log: PointerLog(), zooms: [], length: 0).view(at: 5).zoom == 1) }
}

/// Makes a recording from drawn frames, exactly as the recorder would leave one on disk.
enum FakeRecording {
    static let size = CGSize(width: 1280, height: 800)
    static func make(in folder: URL, length: Double = 5) async throws -> Recording {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await movie(Recording.screen(folder), size, length, frames: 30) { c, t in
            c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(origin: .zero, size: size))
            c.setFillColor(CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)); c.fill(CGRect(x: 960 - 40, y: 200 - 40, width: 80, height: 80))
        }
        try await movie(Recording.camera(folder), .init(width: 640, height: 480), length - 1, frames: 30) { c, _ in
            c.setFillColor(CGColor(srgbRed: 0.1, green: 0.2, blue: 0.9, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        }
        // The red square is at 0.75, 0.75 from the top left.
        let log = PointerLog(moves: [.init(t: 0, x: 0.1, y: 0.1), .init(t: 2, x: 0.75, y: 0.75)], clicks: [.init(t: 2.5, x: 0.75, y: 0.75)])
        let recording = Recording(folder: folder, info: .init(width: 1280, height: 800, length: length, scale: 1, camera: 1), log: log)
        try recording.save()
        return recording
    }

    static func movie(_ url: URL, _ size: CGSize, _ length: Double, frames: Int, draw: (CGContext, Double) -> Void) async throws {
        let writer = try AVAssetWriter(url: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height])
        writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
        for i in 0..<Int(length * Double(frames)) {
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(buffer!), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer!), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            draw(c, Double(i) / Double(frames))
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(frames)))
        }
        input.markAsFinished(); await writer.finishWriting()
        if let error = writer.error { throw error }
    }
}

@Suite struct RenderTests {
    @Test func savedVideoZoomsOnTheClickAndShowsTheCamera() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pk-rec-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try await FakeRecording.make(in: folder)
        var recording = try Recording(opening: folder)
        recording.edit.start = 0.5; recording.edit.end = 4.5; recording.edit.pointerSize = 0
        let out = folder.appendingPathComponent("out.mp4")
        try await Movie(recording).save(recording, to: out, longSide: 960) { _ in }

        let asset = AVURLAsset(url: out), seconds = try await asset.load(.duration).seconds
        #expect(abs(seconds - 4) < 0.1, "trimmed to \(seconds)")
        let frames = AVAssetImageGenerator(asset: asset)
        frames.requestedTimeToleranceBefore = .zero; frames.requestedTimeToleranceAfter = .zero
        func look(_ t: Double) async throws -> (red: Int, blue: Int) {
            let image = try await frames.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
            var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
            CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            var red = 0, blue = 0
            for i in stride(from: 0, to: pixels.count, by: 4) { if pixels[i] > 180, pixels[i + 1] < 90 { red += 1 }; if pixels[i + 2] > 180, pixels[i] < 90 { blue += 1 } }
            return (red, blue)
        }
        let before = try await look(0.1), during = try await look(2.2)
        #expect(before.red > 1000 && Double(during.red) / Double(before.red) > 2.8, "red square grew from \(before.red) to \(during.red)")
        #expect(before.blue == 0 && during.blue > 1000, "camera starts a second in: \(before.blue), \(during.blue)")
    }
}
