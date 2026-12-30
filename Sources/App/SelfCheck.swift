#if DEBUG
import AppKit
import AVFoundation
import Core
import CoreText
import Registry

/// Runs the real screens' models from start to finish on files it makes itself, Trash and Undo included.
/// PK_FIXTURE=folder Pocketknife --self-check
@MainActor enum SelfCheck {
    private static var failures = 0
    private static func check(_ ok: Bool, _ what: String) { print(ok ? "PASS" : "FAIL", what); if !ok { failures += 1 } }
    private static func wait(_ seconds: Double = 30, _ done: () -> Bool) async { let end = Date.now + seconds; while !done(), .now < end { try? await Task.sleep(for: .milliseconds(30)) } }

    static func run() async -> Int32 {
        guard let root = Finders.fixture, !FileManager.default.fileExists(atPath: root.path) else { print("FAIL set PK_FIXTURE to a folder that doesn’t exist yet"); return 1 }
        defer { try? FileManager.default.removeItem(at: root) }
        if let i = CommandLine.arguments.firstIndex(of: "--screens") { return await ScreenCheck.run(root, pictures: CommandLine.arguments.dropFirst(i + 1).first.map { URL(fileURLWithPath: $0) }) }
        make(root)
        if CommandLine.arguments.contains("--tools") { await tools(root); return failures == 0 ? 0 : 1 }
        await freeUp(root); await sweep(root); await ask(root); await record(root)
        return failures == 0 ? 0 : 1
    }

    private static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// Confirms a review and undoes it, checking the disk after each step.
    private static func remove(_ review: Review, _ name: String) async {
        let files = review.picked.map(\.url), total = review.total
        check(!files.isEmpty, "\(name): \(files.count) files picked")
        review.confirm()
        check(review.cleanup.isConfirming && files.allSatisfy(exists), "\(name): nothing moves before confirming")
        review.cleanup.confirm()
        await wait { if case .done = review.cleanup.step { true } else { false } }
        guard case .done(let removal) = review.cleanup.step else { check(false, "\(name): never finished"); return }
        check(removal.moved.count == files.count && !files.contains(where: exists), "\(name): moved to the Trash")
        check(removal.inTrash > 0 && removal.inTrash <= total + 4096 * Int64(files.count), "\(name): in Trash \(removal.inTrash) of \(total)")
        check(review.picked.isEmpty, "\(name): moved files leave the list")
        review.cleanup.undo(removal)
        check(files.allSatisfy(exists), "\(name): Undo put every file back")
        check(review.picked.count == files.count, "\(name): Undo put the list back")
    }

    private static func freeUp(_ root: URL) async {
        let free = FreeUpModel(), settled = { if case .ready = free.state { free.asking == nil } else if case .failed = free.state { true } else { false } }
        for (name, stand) in [("rules", nil), ("AI", MockProvider { prompt in
            struct File: Decodable { let id: Int, name: String }
            let files = try JSONDecoder().decode([String: [File]].self, from: Data(prompt.data.utf8))["files"] ?? []
            return #"{"remove":[\#(files.filter { $0.name.hasSuffix(".dmg") }.map { #"{"id":\#($0.id),"reason":"An installer."}"# }.joined(separator: ","))],"unsure":[]}"#
        })] as [(String, MockProvider?)] {
            free.start(); await Self.wait(30, settled)
            if let stand, case .ready(let review, _) = free.state { free.choose(with: stand, from: review); await Self.wait(30, settled) }
            guard case .ready(let review, let note) = free.state else { check(false, "Free Up Space, \(name): \(free.state)"); continue }
            print("    ", note, review.picked.map(\.url.lastPathComponent))
            check(!review.picked.contains { $0.path.contains("Taxes") }, "Free Up Space, \(name): recent papers left alone")
            let before = review.total
            if let first = review.sections.first?.items.first { review.set([first], removing: false); check(review.total < before, "Free Up Space, \(name): total drops when a file is kept"); review.set([first], removing: true) }
            // The bar takes less or more, and never picks a doubtful file by itself.
            let doubtful = Set(review.sections.flatMap(\.items).filter { !$0.sure }.map(\.id)), sure = review.removing
            review.reach(0); check(review.picked.isEmpty, "Free Up Space, \(name): the bar goes down to nothing")
            review.reach(review.all); check(review.removing == sure && review.removing.isDisjoint(with: doubtful), "Free Up Space, \(name): the bar goes back up to the sure ones only")
            await remove(review, "Free Up Space, \(name)")
        }
        // An AI that invents a file must not be believed.
        free.start(); await Self.wait(30, settled)
        if case .ready(let review, _) = free.state {
            let sure = review.removing
            free.choose(with: MockProvider { _ in #"{"remove":[{"id":999,"reason":"x"}],"unsure":[]}"# }, from: review); await Self.wait(30, settled)
            if case .ready(let after, let note) = free.state { check(after === review && after.removing == sure && note.contains("as it was"), "Free Up Space: a made-up file changes nothing") }
        } else { check(false, "Free Up Space: bad reply") }
    }

    private static func sweep(_ root: URL) async {
        let sweep = SweepModel()
        sweep.start()
        await wait { if case .ready = sweep.state { true } else if case .failed = sweep.state { true } else { false } }
        guard case .ready = sweep.state else { check(false, "Screenshot Sweep: \(sweep.state)"); return }
        check(sweep.review.picked.isEmpty, "Screenshot Sweep: nothing is picked for you")
        sweep.review.set(sweep.review.visible.flatMap(\.items).filter(\.sure), removing: true)
        let picked = Set(sweep.review.picked.map(\.url.lastPathComponent))
        check(sweep.review.visible.flatMap(\.items).count == 4, "Screenshot Sweep: found the 4 screenshots and nothing else")
        check(picked == ["Screenshot 2024-03-01 at 10.00.00.png"], "Screenshot Sweep: Pick Old Ones takes only the old one that isn’t a receipt: \(picked)")
        sweep.byPurpose = true
        let receipts = sweep.review.visible.first { $0.title == ScreenshotPurpose.receipts.title }?.items.map(\.file.url.lastPathComponent)
        check(receipts == ["Screenshot 2024-02-01 at 09.00.00.png"], "Screenshot Sweep: read the receipt: \(receipts ?? [])")
        check(Set(sweep.review.picked.map(\.url.lastPathComponent)) == picked, "Screenshot Sweep: choices survive regrouping")
        await remove(sweep.review, "Screenshot Sweep")
    }

    private static func ask(_ root: URL) async {
        let ask = AskModel()
        func reply(_ what: String, query: String = "null", tool: String = "null", files: String = "[]", settings: String = "[]") {
            AIModel.shared.stand = MockProvider { _ in #"{"do":"\#(what)","title":"T","reason":"R","query":\#(query),"tool":\#(tool),"files":\#(files),"settings":\#(settings),"choices":[]}"# }
        }
        func answer(_ text: String, _ files: [URL] = []) async -> AskModel.Card? {
            ask.ask(text, files: files)
            await wait { if case .answer = ask.state { true } else if case .failed = ask.state { true } else { false } }
            if case .answer(let card) = ask.state { return card }
            print("     state", ask.state); return nil
        }
        reply("find", query: #"{"words":["lease"],"kinds":["pdf"],"place":"anywhere","addedWithinDays":null,"olderThanDays":null,"unopenedDays":null,"minMegabytes":null,"order":"newest"}"#)
        if case .found(_, let files, _) = await answer("find my lease") { check(files.map(\.url.lastPathComponent) == ["Lease.pdf"], "Ask: finds a file") } else { check(false, "Ask: finds a file") }
        reply("clean", query: #"{"words":[],"kinds":["installer"],"place":"anywhere","addedWithinDays":null,"olderThanDays":30,"unopenedDays":null,"minMegabytes":null,"order":"biggest"}"#)
        if case .plan(_, _, let review) = await answer("clear old installers") { await remove(review, "Ask: cleanup") } else { check(false, "Ask: proposes a cleanup") }
        let photo = root.appendingPathComponent("Pictures/Harbour.png")
        reply("tool", tool: "\"convert-images\"", files: "[0]", settings: #"[{"id":"format","value":"jpeg"}]"#)
        if case .action(let tool, let files, let settings, _) = await answer("make it a jpeg", [photo]) {
            check(!exists(photo.deletingPathExtension().appendingPathExtension("jpg")), "Ask: a tool waits for Run")
            ask.run(tool, files, settings)
            guard case .answer(.ran(let jobs)) = ask.state else { check(false, "Ask: runs the tool"); return }
            await wait { jobs.allSatisfy { !$0.isActive } }
            check(jobs.first?.outputs.first.map { exists($0.url) && $0.url.deletingLastPathComponent().path == photo.deletingLastPathComponent().path } == true, "Ask: ran the tool, \(jobs.first?.detail ?? "")")
        } else { check(false, "Ask: sets up a tool") }
        AIModel.shared.stand = nil
    }

    /// Every conversion tool, started the way Finder does and the way the window does.
    private static func tools(_ root: URL) async {
        let model = AppModel.shared, box = root.appendingPathComponent("Originals"), out = root.appendingPathComponent("Results")
        var files: [String: URL] = [:]
        do {
            try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
            func ffmpeg(_ name: String, _ arguments: [String]) async throws { let url = box.appendingPathComponent(name); files[url.pathExtension] = url; try await Helper.run(Helper.url("ffmpeg"), ["-nostdin", "-v", "error"] + arguments + [url.path]) }
            // Real words, so Transcribe has something to hear. Written to a file, never played.
            let speech = try await Speak.save("The harbour opens at nine.", voice: Speak.voices("en-US").first?.id, speed: 1, format: .m4a, name: "Speech", in: root)
            try await ffmpeg("Clip.mov", ["-f", "lavfi", "-i", "testsrc2=s=1280x720:d=2:r=30,noise=alls=10:allf=t", "-i", speech.path, "-shortest", "-c:v", "mpeg4", "-q:v", "2", "-c:a", "aac"])
            try await ffmpeg("Song.wav", ["-i", speech.path])
            func save(_ name: String, _ data: Data) throws { let url = box.appendingPathComponent(name); files[url.pathExtension] = url; try data.write(to: url) }
            let mug = NSImage(size: .init(width: 900, height: 900), flipped: false) { r in
                NSGradient(starting: .init(white: 0.92, alpha: 1), ending: .init(white: 0.78, alpha: 1))!.draw(in: r, angle: 90)
                NSColor.systemRed.setFill(); NSBezierPath(roundedRect: .init(x: 280, y: 200, width: 300, height: 430), xRadius: 30, yRadius: 30).fill()
                NSColor.systemRed.setStroke(); let handle = NSBezierPath(ovalIn: .init(x: 530, y: 320, width: 170, height: 200)); handle.lineWidth = 38; handle.stroke()
                ("Best cup" as NSString).draw(at: .init(x: 320, y: 720), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 64), .foregroundColor: NSColor.black])
                return true
            }
            let bits = NSBitmapImageRep(data: mug.tiffRepresentation!)!
            try save("Mug.jpg", bits.representation(using: .jpeg, properties: [.compressionFactor: 1])!); try save("Mug.png", bits.representation(using: .png, properties: [:])!)
            try save("Notes.md", Data("# Notes\n\n- One\n- **Two**\n\n| A | B |\n| - | - |\n| 1 | 2 |\n".utf8))
            try save("Prices.csv", Data("Item,Price\nRope,12\nSail,340\n".utf8))
            try save("Clip.srt", Data("1\n00:00:00,100 --> 00:00:00,900\nHello\n".utf8))
            // Two pages with wide margins, so there's something to split and to crop.
            let make = [model.run(Tools.find("convert-documents")!, [files["md"]!], ["format": .text("docx")], to: .folder(box)), model.run(Tools.find("images-to-pdf")!, [files["png"]!, files["jpg"]!], ["page": .text("a4")], to: .folder(box)), model.run(Tools.find("zip")!, [files["md"]!, files["srt"]!], to: .folder(box))].compactMap { $0 }
            await wait { make.allSatisfy { !$0.isActive } }
            for job in make { guard let url = job.outputs.first?.url else { check(false, "Making samples: \(job.detail)"); return }; files[url.pathExtension] = url }
        } catch { check(false, "Making samples: \(error)"); return }
        let faces = root.appendingPathComponent("Pair.png")
        if let drawn = Samples.faces(), let png = NSBitmapImageRep(cgImage: drawn).representation(using: .png, properties: [:]) { try? png.write(to: faces) }
        let before = files.mapValues { try? Data(contentsOf: $0) }

        // Finder: everything its menu offers for each file, and for several at once.
        func finder(_ urls: [URL], _ label: String) async {
            let menu = FileMenu(urls: urls)
            for item in menu.convert.flatMap(\.items) + menu.actions {
                guard case let action? = FileAction(item.action) else { check(false, "\(label): \(item.action) isn’t known"); continue }
                if action == .open { continue }
                if case .tool(let id) = action, Tools.find(id)?.runsInQueue != true { continue }
                let known = Set(model.queue.jobs.map(\.id))
                model.perform(item.action, on: item.paths)
                let jobs = model.queue.jobs.filter { !known.contains($0.id) }
                await wait { jobs.allSatisfy { !$0.isActive } }
                check(!jobs.isEmpty && jobs.allSatisfy { $0.state == .done && $0.outputs.allSatisfy { exists($0.url) && $0.url.deletingLastPathComponent().path == urls[0].deletingLastPathComponent().path } }, "Finder, \(label), \(item.title): \(jobs.map(\.detail).joined(separator: "; "))")
            }
        }
        for ext in ["mov", "wav", "jpg", "png", "md", "docx", "pdf", "zip", "csv"] { await finder([files[ext]!], files[ext]!.lastPathComponent) }
        await finder([files["jpg"]!, files["png"]!, files["pdf"]!], "a mixed selection")
        await finder([files["mov"]!, files["srt"]!], "a video and its subtitles")
        await finder([files["mov"]!, files["wav"]!], "a video and a song")
        await finder([box], "a folder")

        // The window: each tool with its own first settings, into a results folder.
        for tool in Tools.ready where tool.runsInQueue {
            var fit = files.values.filter { tool.accepts.contains(FileKind(url: $0)) }.sorted { $0.path < $1.path }
            if tool.id == "blur-faces" { fit = [faces] }
            if tool.id == "merge-videos" { fit += fit }
            if tool.id == "replace-audio" { fit = [files["mov"]!, files["wav"]!] }
            let jobs = model.start(tool, fit, tool.defaults, to: .folder(out))
            await wait { jobs.allSatisfy { !$0.isActive } }
            check(jobs.count == (tool.joins ? 1 : fit.count) && jobs.allSatisfy { $0.state == .done && $0.outputs.allSatisfy { exists($0.url) && $0.url.path.hasPrefix(out.path) } }, "Window, \(tool.name): \(jobs.map(\.detail).joined(separator: "; "))")
        }
        check(files.allSatisfy { (try? Data(contentsOf: $0.value)) == before[$0.key]! }, "No original changed")
    }

    /// Everything after the camera and the screen: open a recording, change it, save it twice.
    private static func record(_ root: URL) async {
        let folder = root.appendingPathComponent("Recording test")
        do {
            _ = try await FakeTake.make(in: folder, picture: picture(["A recorded window", "Click here"]))
            let editor = try await EditorModel(Recording(opening: folder))
            check(editor.recording.edit.zooms.count == 2, "Record Screen: a zoom for each burst of clicks")
            let first = editor.recording.edit.zooms[0], second = editor.recording.edit.zooms[1]
            editor.move(first.id, start: first.start + 90, end: first.end + 90)
            check(editor.recording.edit.zooms[0].end <= second.start + 0.001, "Record Screen: zooms can’t be dragged over each other")
            editor.selected = second.id; editor.removeZoom()
            check(editor.recording.edit.zooms.count == 1, "Record Screen: a zoom can be removed")
            editor.recording.edit.end = 4; editor.recording.edit.backdrop = .blue
            try? await Task.sleep(for: .milliseconds(200))
            check(try Recording(opening: folder).edit == editor.recording.edit, "Record Screen: edits are kept on disk")
            let tool = Tools.find("record-screen")!, out = root.appendingPathComponent("Saved")
            let jobs = ["mp4", "gif"].compactMap { AppModel.shared.run(tool, [folder], ["format": .text($0)], to: .folder(out)) }
            check(jobs.count == 2, "Record Screen: both saves start. \(AppModel.shared.notice ?? "")")
            await wait { jobs.allSatisfy { !$0.isActive } }
            for job in jobs { check(job.outputs.first.map { exists($0.url) } == true, "Record Screen: \(job.detail)") }
            if let mp4 = jobs.first?.outputs.first?.url { let long = try await AVURLAsset(url: mp4).load(.duration).seconds; check(abs(long - 4) < 0.1, "Record Screen: trimmed to \(long) s") }
        } catch { check(false, "Record Screen: \(error)") }
    }

    static func make(_ root: URL) {
        func put(_ path: String, _ data: Data, daysAgo: Double) {
            let url = root.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url)
            try? FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-daysAgo * 86_400)], ofItemAtPath: url.path)
        }
        put("Downloads/App one.dmg", Data(repeating: 1, count: 4_000_000), daysAgo: 200)
        put("Downloads/App two.dmg", Data(repeating: 2, count: 3_000_000), daysAgo: 90)
        // As a browser leaves them, with the address they came from.
        for name in ["one", "two"] {
            guard let note = try? PropertyListSerialization.data(fromPropertyList: ["https://example.com/app-\(name).dmg"], format: .binary, options: 0) else { continue }
            _ = note.withUnsafeBytes { setxattr(root.appendingPathComponent("Downloads/App \(name).dmg").path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, $0.count, 0, 0) }
        }
        put("Documents/Taxes 2026.pdf", Data(repeating: 3, count: 6_000_000), daysAgo: 20)
        put("Documents/Lease.pdf", Data(repeating: 4, count: 50_000), daysAgo: 40)
        put("Pictures/Harbour.png", picture(["Harbour"]), daysAgo: 500)
        put("Desktop/Screenshot 2024-02-01 at 09.00.00.png", picture(["Receipt", "Order number 5521", "Subtotal $41.00", "Tax $3.20", "Total $44.20 paid"]), daysAgo: 600)
        put("Desktop/Screenshot 2024-03-01 at 10.00.00.png", picture(["Holiday ideas", "Blue house by the sea"]), daysAgo: 580)
        put("Desktop/Screenshot 2026-11-01 at 10.00.00.png", picture(["Meeting notes"]), daysAgo: 58)
        put("Desktop/Screenshot 2026-12-20 at 10.00.00.png", picture(["Colors"]), daysAgo: 9)
    }

    /// A Desktop and Downloads on an ordinary morning: a scan, two phone photos, a film this Mac can't play and a huge recording, with a PDF that needs nothing.
    static func arrivals(_ root: URL) async throws {
        let down = root.appendingPathComponent("Downloads", isDirectory: true), desk = root.appendingPathComponent("Desktop", isDirectory: true)
        for folder in [down, desk] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let letter = ["Rental agreement", "The tenant pays on the first of the month", "Keys go back to the harbour office", "Signed in Copenhagen on Friday"]
        func page(_ name: String, _ draw: (CGContext) -> Void) {
            var box = CGRect(x: 0, y: 0, width: 595, height: 842); guard let c = CGContext(down.appendingPathComponent(name) as CFURL, mediaBox: &box, nil) else { return }
            c.beginPDFPage(nil); draw(c); c.endPDFPage(); c.closePDF()
        }
        let scan = NSBitmapImageRep(data: picture(letter))!.cgImage!
        page("Rental contract.pdf") { $0.draw(scan, in: .init(x: 40, y: 420, width: 515, height: 343)) }
        page("Tickets.pdf") { c in for (i, line) in letter.enumerated() { c.textPosition = .init(x: 60, y: 760 - Double(i) * 30); CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: [.font: NSFont.systemFont(ofSize: 18)])), c) } }
        for i in 1...2 {
            let photo = NSImage(size: .init(width: 1200, height: 900), flipped: false) { r in
                NSGradient(starting: .init(hue: 0.55, saturation: 0.5, brightness: 0.95, alpha: 1), ending: .init(hue: 0.08 * Double(i), saturation: 0.55, brightness: 1, alpha: 1))!.draw(in: r, angle: 90)
                NSColor(hue: 0.6, saturation: 0.6, brightness: 0.4, alpha: 1).setFill(); NSBezierPath(ovalIn: .init(x: -200, y: -500 + i * 60, width: 1100, height: 800)).fill(); return true
            }
            guard let image = photo.cgImage(forProposedRect: nil, context: nil, hints: nil), let out = CGImageDestinationCreateWithURL(down.appendingPathComponent("IMG_204\(i).heic") as CFURL, "public.heic" as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(out, image, nil); CGImageDestinationFinalize(out)
        }
        try await Helper.run(Helper.url("ffmpeg"), ["-nostdin", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=s=640x360:d=1:r=30", "-c:v", "mpeg4", down.appendingPathComponent("Conference talk.mkv").path])
        // It takes up no room: only its length is large.
        let film = desk.appendingPathComponent("Screen Recording 2026-12-30 at 09.12.00.mov"); FileManager.default.createFile(atPath: film.path, contents: nil)
        let end = try FileHandle(forWritingTo: film); try end.truncate(atOffset: 1_400_000_000); try end.close()
        for folder in [down, desk] { for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) { try FileManager.default.setAttributes([.modificationDate: Date.now - 60], ofItemAtPath: url.path) } }
    }

    static func picture(_ lines: [String]) -> Data {
        let context = CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        for (i, line) in lines.enumerated() {
            context.textPosition = CGPoint(x: 80, y: 680 - Double(i) * 100)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: [.font: NSFont.systemFont(ofSize: 60), .foregroundColor: NSColor.black])), context)
        }
        return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    }
}

/// A recording as the recorder would leave it, made from one still picture.
@MainActor enum FakeTake {
    static func make(in folder: URL, picture: Data, length: Double = 9) async throws -> Recording {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let still = NSBitmapImageRep(data: picture)!.cgImage!, w = still.width / 2 * 2, h = still.height / 2 * 2
        try await film(Recording.screen(folder), w, h, length) { $0.draw(still, in: CGRect(x: 0, y: 0, width: w, height: h)) }
        try await film(Recording.camera(folder), 640, 480, length) { c in
            c.setFillColor(CGColor(srgbRed: 0.75, green: 0.8, blue: 0.82, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
            c.setFillColor(CGColor(srgbRed: 0.35, green: 0.4, blue: 0.44, alpha: 1)); c.fillEllipse(in: CGRect(x: 250, y: 200, width: 140, height: 170)); c.fillEllipse(in: CGRect(x: 160, y: -120, width: 320, height: 290))
        }
        let log = PointerLog(moves: [.init(t: 0, x: 0.55, y: 0.6), .init(t: 1.2, x: 0.6, y: 0.55), .init(t: 2, x: 0.2, y: 0.32), .init(t: 5.5, x: 0.25, y: 0.35), .init(t: 6.4, x: 0.74, y: 0.62)], clicks: [.init(t: 2.2, x: 0.2, y: 0.32), .init(t: 6.6, x: 0.74, y: 0.62)])
        let recording = Recording(folder: folder, info: .init(width: w, height: h, length: length, scale: 2, camera: 0), log: log)
        try recording.save()
        return recording
    }
    private static func film(_ url: URL, _ w: Int, _ h: Int, _ length: Double, draw: (CGContext) -> Void) async throws {
        let writer = try AVAssetWriter(url: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, nil, &made)
        guard let buffer = made else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        draw(CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
        for i in 0...Int(length * 10) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 10))
        }
        input.markAsFinished(); await writer.finishWriting()
        if let error = writer.error { throw error }
    }
}
#endif
