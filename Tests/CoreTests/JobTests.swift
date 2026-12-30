import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Registry
import Testing
import UniformTypeIdentifiers
@testable import Core

/// A folder of generated files that goes away with the test.
final class Fixture {
    let folder: URL
    /// Once, because tests run side by side.
    private static let helpers: Void = { Helper.folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Vendor/ffmpeg/bin").standardizedFileURL }()
    init() throws {
        _ = Self.helpers
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pk-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    func image(_ name: String, _ type: UTType, width: Int = 60, height: Int = 40, alpha: Bool = false, orientation: Int = 1) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let info = alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue))
        if !alpha { context.setFillColor(CGColor(red: 0.9, green: 0.2, blue: 0.1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    func video(_ name: String, _ codec: [String], sound: Bool = true) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        let audio = sound ? ["-f", "lavfi", "-i", "sine=d=1"] : []
        try await FFmpeg.run(["-f", "lavfi", "-i", "testsrc2=s=320x180:d=1:r=30"] + audio + codec + [FFmpeg.file(url)])
        return url
    }

    var names: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()) ?? [] }
}

func size(_ url: URL) throws -> [Int] {
    let info = Pictures.properties(try Pictures.open(url))
    return [info[kCGImagePropertyPixelWidth] as? Int ?? 0, info[kCGImagePropertyPixelHeight] as? Int ?? 0]
}

@MainActor func made(_ job: Job) throws -> URL { try #require(job.outputs.first).url }

@MainActor func finish(_ id: String, _ inputs: [URL], _ settings: SettingValues = [:], to destination: Destination = .besideOriginal) async throws -> Job {
    let queue = JobQueue()
    let job = try queue.add(try #require(Tools.all.first { $0.id == id }), inputs: inputs, settings: settings, destination: destination)
    await job.task?.value
    return job
}

@Suite(.serialized) @MainActor struct JobTests {
    @Test func everyImageFormatOpensAgain() async throws {
        let f = try Fixture()
        let photo = try f.image("Photo.png", .png)
        let before = try Data(contentsOf: photo)
        for format in ["jpeg", "heic", "webp", "tiff"] {
            let job = try await finish("convert-images", [photo], ["format": .text(format)])
            #expect(job.state == .done, "\(format): \(job.state)")
            #expect(try size(made(job)) == [60, 40])
        }
        let pdf = try await finish("convert-images", [photo], ["format": .text("pdf")])
        #expect(try PDFDocument(url: made(pdf))?.pageCount == 1)
        #expect(try Data(contentsOf: photo) == before)
        #expect(f.names == ["Photo.heic", "Photo.jpg", "Photo.pdf", "Photo.png", "Photo.tiff", "Photo.webp"])
    }

    @Test func takenNamesGetANumberAndNothingIsReplaced() async throws {
        let f = try Fixture()
        let photo = try f.image("Photo.png", .png)
        let taken = f.folder.appendingPathComponent("Photo.jpg")
        try Data("mine".utf8).write(to: taken)
        let job = try await finish("convert-images", [photo], ["format": .text("jpeg")])
        #expect(job.outputs.first?.url.lastPathComponent == "Photo 2.jpg")
        #expect(try String(contentsOf: taken, encoding: .utf8) == "mine")
    }

    @Test func sidewaysPhotosComeOutUpright() async throws {
        let f = try Fixture()
        let photo = try f.image("Side.jpg", .jpeg, orientation: 6)
        for format in ["png", "webp"] {
            let job = try await finish("convert-images", [photo], ["format": .text(format)])
            #expect(try size(made(job)) == [40, 60])
        }
    }

    @Test func clearAreasTurnWhiteInJPEG() async throws {
        let f = try Fixture()
        let job = try await finish("convert-images", [try f.image("Clear.png", .png, alpha: true)], ["format": .text("jpeg")])
        let image = try Pictures.upright(Pictures.open(made(job)), name: "")
        let pixel = try #require(image.dataProvider?.data as Data?)
        #expect(pixel[0] > 250 && pixel[1] > 250 && pixel[2] > 250)
    }

    @Test func videoConvertsToEveryFormat() async throws {
        let f = try Fixture()
        let clip = try await f.video("Clip.mkv", ["-c:v", "libvpx-vp9", "-cpu-used", "8", "-deadline", "realtime", "-c:a", "libopus"])
        for (format, codec) in [("mp4", "h264"), ("mov", "h264"), ("webm", "vp9"), ("gif", "gif")] {
            let job = try await finish("convert-video", [clip], ["format": .text(format)])
            #expect(job.state == .done, "\(format): \(job.state)")
            let media = try await Media.read(try made(job))
            #expect(media.video == codec)
            #expect(abs(media.duration - 1) < 0.15)
        }
    }

    @Test func silentVideoConverts() async throws {
        let f = try Fixture()
        let clip = try await f.video("Quiet.mov", ["-c:v", "hevc_videotoolbox", "-tag:v", "hvc1"], sound: false)
        let job = try await finish("convert-video", [clip], ["format": .text("mp4")])
        #expect(job.state == .done)
        #expect(try await Media.read(try made(job)).video == "hevc")
    }

    @Test func mergeKeepsOrderAndPageCount() async throws {
        let f = try Fixture()
        let wide = try f.image("wide.png", .png, width: 90, height: 30), tall = try f.image("tall.png", .png, width: 30, height: 90)
        let a = f.folder.appendingPathComponent("A.pdf"), b = f.folder.appendingPathComponent("B.pdf")
        try PDFs.pages(from: [wide, wide], to: a)
        try PDFs.pages(from: [tall], to: b)
        let job = try await finish("merge-pdfs", [b, a, wide])
        #expect(job.outputs.first?.url.lastPathComponent == "B merged.pdf")
        let merged = try #require(try PDFDocument(url: made(job)))
        #expect(merged.pageCount == 4)
        #expect(merged.page(at: 0).map { $0.bounds(for: .mediaBox).height > $0.bounds(for: .mediaBox).width } == true)
    }

    @Test func damagedFilesFailPlainlyAndLeaveNothingBehind() async throws {
        let f = try Fixture()
        for name in ["Bad.png", "Bad.mp4"] { try Data("not really".utf8).write(to: f.folder.appendingPathComponent(name)) }
        let image = try await finish("convert-images", [f.folder.appendingPathComponent("Bad.png")])
        let video = try await finish("convert-video", [f.folder.appendingPathComponent("Bad.mp4")], ["format": .text("mov")])
        for job in [image, video] { guard case .failed = job.state else { Issue.record("expected a failure, got \(job.state)"); continue } }
        #expect(f.names == ["Bad.mp4", "Bad.png"])
    }

    @Test func undoTrashesOnlyWhatTheJobMade() async throws {
        let f = try Fixture()
        let photo = try f.image("Photo.png", .png)
        let queue = JobQueue()
        let job = try queue.add(try #require(Tools.find("convert-images")), inputs: [photo], destination: .besideOriginal)
        await job.task?.value
        let made = try #require(job.outputs.first)
        // Someone else's file now sits where ours was: Undo has to leave it alone.
        try FileManager.default.moveItem(at: made.url, to: f.folder.appendingPathComponent("moved.jpg"))
        try Data("theirs".utf8).write(to: made.url)
        #expect(!job.canUndo)
        try queue.undo(job)
        #expect(f.names == ["Photo.jpg", "Photo.png", "moved.jpg"])
    }

    @Test func undoMovesTheNewFileToTheTrash() async throws {
        let f = try Fixture()
        let job = try await finish("convert-images", [try f.image("Photo.png", .png)])
        let first = try #require(job.outputs.first)
        let place = try #require(try first.trash())
        #expect(f.names == ["Photo.png"])
        #expect(FileManager.default.fileExists(atPath: place.path))
        try FileManager.default.removeItem(at: place) // our own fixture, by the exact path the Trash gave back
    }

    @Test func cancelStopsTheWorkAndSavesNothing() async throws {
        let f = try Fixture()
        let clip = f.folder.appendingPathComponent("Long.mp4")
        try await FFmpeg.run(["-f", "lavfi", "-i", "testsrc2=s=1280x720:d=20:r=30", "-c:v", "h264_videotoolbox", FFmpeg.file(clip)])
        let queue = JobQueue()
        let job = try queue.add(try #require(Tools.find("convert-video")), inputs: [clip], settings: ["format": .text("webm")], destination: .besideOriginal)
        try await Task.sleep(for: .milliseconds(400))
        queue.cancel(job)
        await job.task?.value
        #expect(job.state == .cancelled)
        #expect(f.names == ["Long.mp4"])
    }

    @Test func windowResultsGoToTheirOwnFolder() async throws {
        let f = try Fixture()
        let folder = f.folder.appendingPathComponent("Results")
        let job = try await finish("convert-images", [try f.image("Photo.png", .png)], to: .folder(folder))
        #expect(job.outputs.first?.url.deletingLastPathComponent().lastPathComponent == "Results")
    }
}
