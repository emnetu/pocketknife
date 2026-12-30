#if DEBUG
import AppKit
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
        make(root)
        await freeUp(root); await sweep(root); await ask(root)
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
        let free = FreeUpModel()
        free.gigabytes = 0.005
        for (name, stand) in [("rules", nil), ("AI", MockProvider { prompt in
            struct File: Decodable { let id: Int, name: String }
            let files = try JSONDecoder().decode([String: [File]].self, from: Data(prompt.data.utf8))["files"] ?? []
            return #"{"remove":[\#(files.filter { $0.name.hasSuffix(".dmg") }.map { #"{"id":\#($0.id),"reason":"An installer."}"# }.joined(separator: ","))],"unsure":[]}"#
        })] as [(String, MockProvider?)] {
            AIModel.shared.stand = stand; free.useAI = stand != nil
            if stand == nil, AIModel.shared.provider != nil { free.useAI = false }
            free.start()
            await wait { if case .ready = free.state { true } else if case .failed = free.state { true } else { false } }
            guard case .ready(let review, let note) = free.state else { check(false, "Free Up Space, \(name): \(free.state)"); continue }
            print("    ", note, review.picked.map(\.url.lastPathComponent))
            check(!review.picked.contains { $0.path.contains("Taxes") }, "Free Up Space, \(name): recent papers left alone")
            let before = review.total
            if let first = review.sections.first?.items.first { review.set([first], removing: false); check(review.total < before, "Free Up Space, \(name): total drops when a file is kept"); review.set([first], removing: true) }
            await remove(review, "Free Up Space, \(name)")
        }
        // An AI that invents a file must not be believed.
        AIModel.shared.stand = MockProvider { _ in #"{"remove":[{"id":999,"reason":"x"}],"unsure":[]}"# }; free.useAI = true
        free.start()
        await wait { if case .ready = free.state { true } else { false } }
        if case .ready(let review, let note) = free.state { check(note.contains("rules on this Mac") && !review.picked.isEmpty, "Free Up Space: a made-up file means the rules decide instead") } else { check(false, "Free Up Space: bad reply") }
        AIModel.shared.stand = nil
    }

    private static func sweep(_ root: URL) async {
        let sweep = SweepModel()
        sweep.start()
        await wait { if case .ready = sweep.state { true } else if case .failed = sweep.state { true } else { false } }
        guard case .ready = sweep.state else { check(false, "Screenshot Sweep: \(sweep.state)"); return }
        let picked = Set(sweep.review.picked.map(\.url.lastPathComponent))
        check(sweep.review.visible.flatMap(\.items).count == 4, "Screenshot Sweep: found the 4 screenshots and nothing else")
        check(picked == ["Screenshot 2024-03-01 at 10.00.00.png"], "Screenshot Sweep: picks only the old one that isn’t a receipt: \(picked)")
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

    private static func make(_ root: URL) {
        func put(_ path: String, _ data: Data, daysAgo: Double) {
            let url = root.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url)
            try? FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-daysAgo * 86_400)], ofItemAtPath: url.path)
        }
        put("Downloads/App one.dmg", Data(repeating: 1, count: 4_000_000), daysAgo: 200)
        put("Downloads/App two.dmg", Data(repeating: 2, count: 3_000_000), daysAgo: 90)
        put("Documents/Taxes 2026.pdf", Data(repeating: 3, count: 6_000_000), daysAgo: 20)
        put("Documents/Lease.pdf", Data(repeating: 4, count: 50_000), daysAgo: 40)
        put("Pictures/Harbour.png", picture(["Harbour"]), daysAgo: 500)
        put("Desktop/Screenshot 2024-02-01 at 09.00.00.png", picture(["Receipt", "Order number 5521", "Subtotal $41.00", "Tax $3.20", "Total $44.20 paid"]), daysAgo: 600)
        put("Desktop/Screenshot 2024-03-01 at 10.00.00.png", picture(["Holiday ideas", "Blue house by the sea"]), daysAgo: 580)
        put("Desktop/Screenshot 2026-11-01 at 10.00.00.png", picture(["Meeting notes"]), daysAgo: 58)
        put("Desktop/Screenshot 2026-12-20 at 10.00.00.png", picture(["Colours"]), daysAgo: 9)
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
#endif
