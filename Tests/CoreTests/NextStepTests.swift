import AppKit
import Foundation
import PDFKit
import Registry
import Testing
@testable import Core

/// What's suggested for a file that just arrived, and above all what isn't.
@Suite struct NextStepTests {
    /// A minute from now, so files made a moment ago count as finished.
    private let now = Date.now + 60
    private func look(_ urls: [URL], recordings: Bool = false, ago: Double = 60, done: Set<String> = []) async -> [NextStep] {
        await NextSteps.look(urls.map { .init(url: $0, date: now - ago, isRecording: recordings) }, done: done, now: now)
    }
    private func empty(_ f: Fixture, _ name: String, _ size: UInt64) throws -> URL {
        let url = f.folder.appendingPathComponent(name)
        #expect(FileManager.default.createFile(atPath: url.path, contents: nil)); let file = try FileHandle(forWritingTo: url); try file.truncate(atOffset: size); try file.close()
        return url
    }
    private func pdf(_ f: Fixture, _ name: String, from picture: URL) throws -> URL { let url = f.folder.appendingPathComponent(name); try PDFs.pages(from: [picture], to: url); return url }
    private let letter = ["Rental agreement for the boat house", "The tenant pays on the first of each month", "Keys are returned to the harbour office", "Signed in Copenhagen on Friday"]

    @Test func aScanIsOfferedAndOtherPDFsAreNot() async throws {
        let f = try Fixture(), scan = try pdf(f, "Rental.pdf", from: f.words("page.png", letter))
        let step = try #require(await look([scan]).first)
        #expect(step.kind == .searchable && step.tool == "searchable-pdf" && step.title == "Make Searchable" && step.startsAtOnce && step.files == [scan])
        // An album of photos has nothing to search for.
        let album = try pdf(f, "Album.pdf", from: f.photo("sea.png", .png)); #expect(await look([album]).isEmpty)
        // Real text is already searchable.
        let typed = f.folder.appendingPathComponent("Typed.pdf"), text = letter.joined(separator: "\n")
        try await MainActor.run { let view = NSTextView(frame: .init(x: 0, y: 0, width: 500, height: 300)); view.string = text; return view.dataWithPDF(inside: view.bounds) }.write(to: typed)
        #expect(await look([typed]).isEmpty)
        // A password, or bytes that aren't a PDF, is no reason to guess.
        let locked = f.folder.appendingPathComponent("Locked.pdf"); #expect(PDFDocument(url: scan)!.write(to: locked, withOptions: [.userPasswordOption: "a", .ownerPasswordOption: "b"]))
        let broken = try f.text("Broken.pdf", "not a pdf"); #expect(await look([locked, broken]).isEmpty)
        // Done once, the original isn't offered again.
        try FileManager.default.copyItem(at: typed, to: f.folder.appendingPathComponent("Rental searchable.pdf")); #expect(await look([scan]).isEmpty)
    }

    @Test func onlyHugeRecordingsAreShrunk() async throws {
        let f = try Fixture(), over = try empty(f, "Screen Recording A.mov", 1_400_000_000), under = try empty(f, "Screen Recording B.mov", 400_000_000), small = try empty(f, "Screen Recording C.mov", 90_000_000)
        let slack = try #require(await look([over], recordings: true).first), send = try #require(await look([under], recordings: true).first)
        #expect(slack.title == "Shrink for Slack" && slack.settings["target"]?.number == 1_000 && !slack.startsAtOnce && slack.tool == "compress-video" && slack.why.contains("1.4 GB"))
        #expect(send.title == "Shrink to Send" && send.settings.isEmpty && !send.why.contains("Slack"))
        #expect(await look([small], recordings: true).isEmpty)
        // A film someone downloaded is not theirs to send.
        #expect(await look([over]).isEmpty)
    }

    @Test func picturesThatCameTogetherAreOneCard() async throws {
        let f = try Fixture(), a = try f.image("IMG_1.heic", .heic), b = try f.image("IMG_2.heic", .heic), old = try f.image("IMG_0.heic", .heic), jpeg = try f.image("Beach.jpg", .jpeg)
        let steps = await NextSteps.look([.init(url: a, date: now - 60), .init(url: b, date: now - 90), .init(url: old, date: now - 7_200), .init(url: jpeg, date: now - 60)], now: now)
        #expect(steps.count == 1 && steps[0].files == [a, b] && steps[0].title == "Make 2 JPEGs" && steps[0].name == "2 images" && steps[0].settings == ["format": .text("jpeg")])
        // Already converted beside it.
        _ = try f.image("IMG_1.jpg", .jpeg); #expect(await look([a]).isEmpty)
    }

    @Test func seeThroughWebPBecomesAPNG() async throws {
        let f = try Fixture(), clear = f.folder.appendingPathComponent("Logo.webp"), solid = f.folder.appendingPathComponent("Shop.webp")
        try await FFmpeg.run(["-f", "lavfi", "-i", "color=red@0.4:s=64x64,format=rgba", "-frames:v", "1", "-c:v", "libwebp", FFmpeg.file(clear)])
        try await FFmpeg.run(["-f", "lavfi", "-i", "color=red:s=64x64", "-frames:v", "1", "-c:v", "libwebp", FFmpeg.file(solid)])
        #expect(await look([clear]).map(\.title) == ["Make PNG"]); #expect(await look([solid]).map(\.title) == ["Make JPEG"])
    }

    @Test func onlyWhatThisMacCannotPlayIsConverted() async throws {
        let f = try Fixture(), film = try await f.video("Talk.mkv", ["-c:v", "mpeg4"]), fine = try await f.video("Fine.mp4", ["-c:v", "mpeg4"])
        #expect(await look([film]).map(\.title) == ["Make MP4"]); #expect(await look([fine]).isEmpty)
    }

    @Test func anArchiveAlreadyOpenedIsLeftAlone() async throws {
        let f = try Fixture(), inside = f.folder.appendingPathComponent("Fonts"); try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        for n in ["a", "b", "c"] { try Data(n.utf8).write(to: inside.appendingPathComponent("\(n).txt")) }
        let zip = f.folder.appendingPathComponent("Download.zip")
        let ditto = try Process.run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-c", "-k", "--keepParent", inside.path, zip.path]); ditto.waitUntilExit()
        #expect(await look([zip]).isEmpty, "Fonts is lying beside it")
        try FileManager.default.removeItem(at: inside)
        let step = try #require(await look([zip]).first); #expect(step.title == "Unzip" && step.why == "3 files inside")
        try FileManager.default.createDirectory(at: f.folder.appendingPathComponent("Download"), withIntermediateDirectories: true); #expect(await look([zip]).isEmpty)
    }

    @Test func waveAwayOnceAndItStaysAwayThroughARename() async throws {
        let f = try Fixture(), a = try f.image("IMG_1.heic", .heic), marks = try #require(await look([a]).first).marks
        #expect(marks.allSatisfy { !$0.contains("IMG") }, "Nothing kept says what the file was called")
        let b = f.folder.appendingPathComponent("Harbour.heic"); try FileManager.default.moveItem(at: a, to: b)
        #expect(await look([b], done: Set(marks)).isEmpty); #expect(await look([b]).count == 1)
    }

    @Test func oldEmptyLinkedAndUnfinishedFilesAreSkipped() async throws {
        let f = try Fixture(), a = try f.image("IMG_1.heic", .heic), link = f.folder.appendingPathComponent("Link.heic"); try FileManager.default.createSymbolicLink(at: link, withDestinationURL: a)
        #expect(await look([a], ago: 8 * 86_400).isEmpty); #expect(await look([link]).isEmpty); #expect(await look([f.folder.appendingPathComponent("Gone.heic")]).isEmpty)
        #expect(await NextSteps.look([.init(url: a, date: .now)], now: .now).isEmpty, "Still being written")
    }

    /// Every step must open a tool that takes those files, allows those settings, and never asks a provider.
    @Test func everyStepFitsItsToolAndStaysOnThisMac() async throws {
        let f = try Fixture(), film = try await f.video("Talk.mkv", ["-c:v", "mpeg4"]), sound = f.folder.appendingPathComponent("Note.wma")
        try await FFmpeg.run(["-f", "lavfi", "-i", "sine=d=1", "-c:a", "wmav2", FFmpeg.file(sound)])
        let zip = f.folder.appendingPathComponent("Set.tar.gz"); try Data([1, 2, 3]).write(to: zip)
        let files = [try pdf(f, "Rental.pdf", from: f.words("page.png", letter)), try f.image("IMG_1.heic", .heic), film, sound, zip]
        let huge = try empty(f, "Screen Recording A.mov", 1_400_000_000); var steps = await look(files); steps += await look([huge], recordings: true)
        #expect(Set(steps.map(\.kind)) == Set(NextStep.Kind.allCases), "\(steps.map(\.title))")
        for step in steps {
            let tool = try #require(Tools.find(step.tool)); #expect(NextSteps.tools.contains(step.tool)); #expect(tool.takes(step.files.map(FileKind.init(url:))), "\(step.title)")
            // Before the target size setting lands, the shrink step opens with the tool's own choice.
            let settings = step.settings.filter { id, _ in tool.settings.contains { $0.id == id } }; #expect(settings.count == step.settings.count || step.kind == .shrink)
            #expect(throws: Never.self, "\(step.title)") { _ = try tool.checked(settings) }
            #expect([.apple, .ffmpeg].contains(tool.engine) && tool.runsInQueue, "\(step.title) runs on this Mac")
        }
    }
}
