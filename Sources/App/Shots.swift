#if DEBUG
import AppKit
import AVFoundation
import Core
import Registry
import SwiftUI

/// Pictures of the real window, with its real toolbar and materials, taken off screen. --shots FOLDER [only]
@MainActor enum Shots {
    final class Aside: NSWindow { override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
        // Drawn as the window in front, without taking the keyboard from anyone.
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        @objc func hasKeyAppearance() -> Bool { true }
        @objc func hasMainAppearance() -> Bool { true }
        @objc func _hasActiveAppearance() -> Bool { true }
        @objc func _hasActiveControls() -> Bool { true }
    }
    typealias Grab = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    static let grab: Grab? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage").map { unsafeBitCast($0, to: Grab.self) }

    static func settle(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    /// A window of its own for each made-up screen, so one can't leave marks on the next.
    static func stage(_ view: NSView) -> NSWindow {
        let made = Aside(contentRect: .init(x: -4000, y: 200, width: 1060, height: 720), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        made.isReleasedWhenClosed = false; made.toolbarStyle = .unified; made.titlebarAppearsTransparent = true; made.appearance = NSApp.appearance; made.contentView = view; made.setContentSize(.init(width: 1060, height: 720)); made.setFrameOrigin(.init(x: -4000, y: 200)); made.orderFrontRegardless()
        return made
    }
    static func shoot(_ window: NSWindow, _ name: String, _ folder: URL) {
        guard let image = grab?(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue() else { print("no picture of \(name)"); return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
    }

    static func run(to folder: URL, only: String) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = AppModel.shared, samples = folder.deletingLastPathComponent().appendingPathComponent("samples")
        let files = ((try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []).sorted { $0.path < $1.path }
        func named(_ n: String) -> [URL] { files.filter { $0.lastPathComponent.hasPrefix(n) } }
        let window = Aside(contentRect: .init(x: -4000, y: 200, width: 1060, height: 720), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.toolbarStyle = .unified; window.titlebarAppearsTransparent = true; window.title = AppInfo.name
        let host = NSHostingView(rootView: WindowView().environmentObject(model).environment(\.controlActiveState, .key)); host.sizingOptions = []; host.sceneBridgingOptions = [.toolbars, .title]
        window.contentView = host; window.setFrameOrigin(.init(x: -4000, y: 200)); window.orderFrontRegardless()
        model.finderEnabled = true; model.tools = Tools.all; await settle(1)
        if let photo = named("Hills").first {
            let out = folder.deletingLastPathComponent().appendingPathComponent("made")
            for (id, set) in [("convert-images", ["format": .text("heic")]), ("compress-images", [:]), ("images-to-pdf", [:])] as [(String, SettingValues)] { if let t = Tools.find(id) { model.run(t, [photo], set, to: .folder(out)) } }
            await settle(4)
        }
        if "icon".hasPrefix(only) {
            AppIcon.write(to: folder.appendingPathComponent("icon.png"))
            if let bar = AppIcon.menu.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)) { try? bar.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("menu-icon.png")) }
        }
        for (look, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance); window.appearance = NSApp.appearance; await settle(0.3)
            func take(_ name: String, _ set: () -> Void, wait: Double = 0.7) async { guard name.hasPrefix(only) else { return }; set(); await settle(wait); shoot(window, "\(name)-\(look)", folder) }
            await take("home", { Recents.shared.refresh(); model.go(.home) }, wait: 2)
            // The pretend Mac's own findings are tiny, and a real one's are private, so these are made up.
            if "home-mac".hasPrefix(only) || only.hasPrefix("home-mac") {
                let ai = AIModel.shared, found = Findings.shared, clean = CleanUp.shared, provider = MockProvider { _ in "" }
                func set(_ change: @escaping () -> Void = {}) -> () -> Void { { model.go(.activity); Fixtures.findings(); change(); model.go(.home) } }
                await take("home-mac", set()); await take("home-mac-ai", set { ai.stand = provider })
                await take("home-mac-asking", set { found.stage(asking: "Claude") }); await take("home-mac-advice", set { found.stage(advice: Fixtures.advice) })
                await take("home-mac-looking", set { clean.free.state = .looking; clean.projects.state = .looking(0, of: 0) })
                let size = window.frame.size; window.setContentSize(.init(width: 860, height: 560)); await take("home-mac-small", set()); window.setFrame(.init(origin: window.frame.origin, size: size), display: true)
                ai.stand = nil
                await take("home-mac-calm", set { Fixtures.slow(.calm); clean.free.state = .nothing; clean.projects.list = .init(); clean.projects.settle(); StartupModel.shared.stage([]) })
                await take("home-mac-first", set { Recents.shared.access = .unasked; clean.free.state = .idle; clean.projects.state = .idle })
                await take("home-mac-starting", set { Recents.shared.access = .refused; clean.free.state = .idle; clean.projects.state = .idle; StartupModel.shared.stage([]); SlowModel.shared.unstage() })
                Recents.shared.access = .allowed; found.unstage(); StartupModel.shared.stage([]); SlowModel.shared.unstage(); clean.free.state = .idle; clean.projects.state = .idle; clean.projects.list = .init(); clean.projects.settle()
            }
            for (name, state) in [("home-first", Recents.Access.unasked), ("home-refused", .refused)] { await take(name, { model.go(.home); Recents.shared.access = state }) }
            Recents.shared.access = .allowed
            if only.hasPrefix("steps"), let root = Finders.fixture {
                if look == "light" { try? await SelfCheck.arrivals(root) }
                Recents.shared.refresh(); model.go(.home); await settle(5); shoot(window, "steps-home-\(look)", folder)
                if let slack = Recents.shared.steps.first(where: { $0.kind == .shrink }) { model.take(slack); model.openTool = Tools.find(slack.tool); await settle(2); shoot(window, "steps-slack-\(look)", folder); model.openTool = nil; model.attached = [] }
            }
            if only.hasPrefix("organize"), let home = try? PretendHome.use(folder.deletingLastPathComponent().appendingPathComponent("organize-\(look)")) {
                let organize = OrganizeModel.shared, tool = Tools.find("organize-mac"); AIModel.shared.stand = PretendHome.provider()
                model.openTool = tool; await settle(1.2); shoot(window, "organize-start-\(look)", folder)
                organize.look(with: AIModel.shared.provider); await settle(2.5); shoot(window, "organize-plan-\(look)", folder)
                window.setContentSize(.init(width: 860, height: 560)); await settle(1.2); shoot(window, "organize-plan-small-\(look)", folder); window.setContentSize(.init(width: 1060, height: 720)); await settle(0.5)
                if let id = organize.map?.items.first(where: { $0.name == "website" })?.id { organize.pick(id); organize.ask("What’s in here?", about: id, with: AIModel.shared.provider) }; await settle(1.2); shoot(window, "organize-picked-\(look)", folder)
                window.setContentSize(.init(width: 860, height: 560)); await settle(1.5); shoot(window, "organize-small-\(look)", folder); window.setContentSize(.init(width: 1060, height: 720))
                organize.isConfirming = true; await settle(1.5); if let sheet = window.attachedSheet { shoot(sheet, "organize-confirm-\(look)", folder) }
                // Again as the window in front, since a sheet off screen is drawn as if nobody were using it.
                if let settled = organize.settled {
                    let host = NSHostingView(rootView: ConfirmMoves(organize: organize, settled: settled).environment(\.controlActiveState, .key)), front = Aside(contentRect: .init(origin: .init(x: -4000, y: 100), size: host.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
                    front.isReleasedWhenClosed = false; front.appearance = NSApp.appearance; front.contentView = host; front.setFrameOrigin(.init(x: -4000, y: 100)); front.orderFrontRegardless(); await settle(0.8); shoot(front, "organize-confirm-front-\(look)", folder); front.close()
                }
                organize.apply(); await settle(3); shoot(window, "organize-done-\(look)", folder)
                if let m = organize.map, m.root.path != home.resolvingSymlinksInPath().path { print("wrong folder") }
                AIModel.shared.stand = nil; PretendHome.putBack(); model.openTool = nil
            }
            if only.hasPrefix("rules"), let (home, _) = try? await PretendRules.use(folder.deletingLastPathComponent().appendingPathComponent("rules-\(look)")) {
                let rules = RulesModel.shared, notice = RuleNotice.shared, downloads = home.appendingPathComponent("Downloads"); AIModel.shared.stand = PretendRules.provider(); notice.lasts = 60; notice.anchor = { NSScreen.main.map { (NSRect(x: -3000, y: 900, width: 20, height: 20), $0) } }; rules.tell = { notice.show($0) }
                model.openTool = Tools.find("rules"); await settle(1); shoot(window, "rules-start-\(look)", folder)
                if rules.namingProblem == nil {
                    for (name, text) in [("document(3).txt", "INVOICE no. 4471\nAkerlund Boat Repairs\nNew mast, 12,000 kronor. Due 14 March 2027."), ("notes (2).txt", "Sailing club meeting. The race moves to Sunday, and Lena brings the buoys.")] { try? Data(text.utf8).write(to: downloads.appendingPathComponent(name)) }
                    rules.sentence = "name my downloads by what’s in them"; AIModel.shared.stand = nil; AIModel.shared.alone = true; rules.write(); await settle(20); shoot(window, "rules-card-name-\(look)", folder); AIModel.shared.alone = false; AIModel.shared.stand = PretendRules.provider(); rules.draft = nil
                }
                rules.sentence = "Keep my Downloads tidy"; rules.write(); await settle(2); shoot(window, "rules-card-\(look)", folder)
                window.setContentSize(.init(width: 860, height: 560)); await settle(0.8); shoot(window, "rules-small-\(look)", folder); window.setContentSize(.init(width: 1060, height: 720))
                rules.turnOn(); await settle(1); _ = try? PretendRules.drop("lease 2026.pdf", in: downloads); await settle(4.5); if let pane = notice.pane { shoot(pane, "rules-notice-\(look)", folder) }
                _ = try? PretendRules.drop("scan0001.pdf", in: downloads); await settle(4.5); if let pane = notice.pane { shoot(pane, "rules-notice-asks-\(look)", folder) }
                rules.sentence = "convert any HEIC I download to JPG"; AIModel.shared.stand = nil; AIModel.shared.alone = true; rules.write(); await settle(1.5); shoot(window, "rules-card-fixed-\(look)", folder); rules.turnOn(); await settle(1); _ = try? PretendRules.photo("IMG_1.heic", in: downloads); await settle(5)
                AIModel.shared.alone = false; AIModel.shared.stand = PretendRules.provider(); await settle(0.6); shoot(window, "rules-list-\(look)", folder)
                let panel = NSHostingView(rootView: PanelView(queue: model.queue) { _ in }.environmentObject(model)); let stage = Aside(contentRect: .init(x: -4000, y: 0, width: 348, height: 600), styleMask: [.borderless], backing: .buffered, defer: false); stage.isReleasedWhenClosed = false; stage.isOpaque = false; stage.backgroundColor = .clear; stage.appearance = NSApp.appearance; stage.contentView = panel; stage.setContentSize(panel.fittingSize); stage.setFrameOrigin(.init(x: -4000, y: 0)); stage.orderFrontRegardless(); await settle(1); shoot(stage, "rules-panel-\(look)", folder); stage.orderOut(nil)
                notice.hide(); rules.tell = nil; await rules.stop(); AIModel.shared.stand = nil; model.openTool = nil
            }
            if "home-drag".hasPrefix(only) || only == "home-drag" {
                let over = NSHostingView(rootView: NavigationSplitView { Sidebar(queue: model.queue).navigationSplitViewColumnWidth(214) } detail: { HomeView(queue: model.queue).navigationTitle("Home").overlay { Unfolded(held: Array(files.prefix(1))) } }.environmentObject(model).environment(\.controlActiveState, .key))
                over.sizingOptions = []; over.sceneBridgingOptions = [.toolbars, .title]; let stage = Self.stage(over); await settle(1.6); shoot(stage, "home-drag-\(look)", folder); stage.orderOut(nil)
            }
            await take("home-files", { model.attached = named("IMG_2041") }, wait: 4)
            model.attached = []
            for (name, words) in [("search", ""), ("search-jpg", "heic to jpg"), ("search-missing", "pdf to excel"), ("search-smaller", "smaller"), ("search-claude", "why is the sky blue")] where name.hasPrefix(only) {
                if name == "search-claude" { AIModel.shared.stand = MockProvider { _ in "" } }; defer { AIModel.shared.stand = nil }
                let over = NSHostingView(rootView: WindowView().overlay { SearchOverlay(text: words) }.environmentObject(model).environment(\.controlActiveState, .key))
                over.sizingOptions = []; over.sceneBridgingOptions = [.toolbars, .title]; model.go(.home); let stage = Self.stage(over); await settle(1.6); shoot(stage, "\(name)-\(look)", folder); stage.orderOut(nil)
            }
            await take("category") { model.go(.category(.images)) }
            if only.hasPrefix("kinds") { for c in ToolCategory.allCases where c != .developer { await take("kinds-\(c)") { model.go(.category(c)) } } }
            // Every picture at once, resting above and under the pointer below.
            if only.hasPrefix("scenes") {
                for on in [false, true] {
                    let all = VStack(spacing: 14) { ForEach(ToolCategory.allCases, id: \.self) { c in
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(200), spacing: 10), count: 9), alignment: .leading, spacing: 10) { ForEach(Tools.working.filter { $0.category == c }) { ToolScene(tool: $0, on: on).frame(width: 200, height: 124).clipShape(.rect(cornerRadius: 12)) } }
                    } }.padding(20).background(Theme.pair(0xFFFFFF, 0x242427))
                    let view = NSHostingView(rootView: AnyView(all)); view.frame.size = view.fittingSize; let stage = Self.stage(view); await settle(0.8); shoot(stage, "scenes-\(on ? "over" : "rest")-\(look)", folder); stage.orderOut(nil)
                }
            }
            // Every tool as it opens. `page` takes them all, `page-json-formatter` just one.
            if only.hasPrefix("page") {
                let one = only.dropFirst(5)
                for tool in Tools.working where one.isEmpty || one.split(separator: ",").contains(where: { $0 == tool.id }) {
                    model.go(.home); model.openTool = tool; await settle(tool.engine == .mac ? 1.4 : 0.8); shoot(window, "page-\(tool.id)-\(look)", folder)
                }
                model.openTool = nil
            }
            DeveloperView.drafts["json-formatter"] = .init(text: ["{\"trip\":\"Copenhagen\",\"nights\":3,\"seats\":[\"12A\",\"12B\"],\"paid\":true}"], values: [:], file: nil)
            await take("developer", { model.openTool = Tools.find("json-formatter") }, wait: 1)
            for (name, h) in [("battery", Battery.Health(capacity: 91, needsService: false, cycles: 212, madeFor: 1000, charge: 64, minutes: 318)), ("battery-worn", .init(capacity: 72, needsService: true, cycles: 1_043, madeFor: 1000, charge: 38, isCharging: true, isPluggedIn: true, minutes: 52))] {
                await take(name, { BatteryView.stand = h; model.openTool = Tools.find("battery-health") }, wait: 1); BatteryView.stand = nil; model.openTool = nil; if name.hasPrefix(only) { await settle(0.4) }
            }
            for (name, unused) in [("startup", true), ("startup-calm", false)] { await take(name, { Fixtures.startup(unused: unused); model.openTool = Tools.find("startup-items") }, wait: 1) }
            Fixtures.week(); await take("activity") { model.go(.activity) }; History.shared.clear()
            for state in Fixtures.Slow.allCases {
                await take("slow-\(state.rawValue)", { AIModel.shared.stand = state == .explained ? MockProvider { _ in "" } : nil; Fixtures.slow(state); SlowModel.shared.showsList = state == .list || state == .explained; model.openTool = Tools.find("slow-mac") }, wait: 1)
                if state == .explained { await take("slow-explained-front", { SlowModel.shared.showsList = false }, wait: 1) }; AIModel.shared.stand = nil
            }
            model.openTool = nil; SlowModel.shared.unstage()
            await take("tool-empty") { model.openTool = Tools.find("compress-video") }
            let out = folder.deletingLastPathComponent().appendingPathComponent("made")
            for (name, set, id) in [("tool-single", Array(named("Hills").prefix(1)), "convert-images"), ("tool-many", files, "convert-images"), ("tool-mkv", Array(named("Talk").prefix(1)), "convert-video")] where name.hasPrefix(only) || only.hasPrefix(name) {
                ClickThrough.ready(); try? FileManager.default.removeItem(at: out)
                let kept = model.resultsFolder; model.resultsFolder = out.path; defer { model.resultsFolder = kept }
                model.openTool = nil; await settle(0.3); model.attached = set; model.openTool = Tools.find(id); await settle(4); shoot(window, "\(name)-\(look)", folder)
                JobQueue.pace = 4; _ = await ClickThrough.click(window, "Convert"); await settle(2.2); shoot(window, "\(name)-during-\(look)", folder)
                JobQueue.pace = 0; await settle(12); shoot(window, "\(name)-after-\(look)", folder)
            }
            model.openTool = nil
            // A target size, from opening to done. `size` takes them all, `size-film` just one.
            for (name, id, file, size) in [("size-film", "compress-video", "Ferry", 10.0), ("size-song", "compress-audio", "Interview", 2), ("size-photo", "compress-images", "IMG_", 0.5), ("size-pdf", "compress-pdf", "Brochure", 1), ("size-tiny", "compress-video", "Ferry", 0.2), ("size-under", "compress-images", "IMG_", 25), ("size-many", "compress-images", "", 1), ("size-default", "compress-video", "Ferry", 5)] as [(String, String, String, Double)] where name.hasPrefix(only) || only.hasPrefix(name) {
                guard let tool = Tools.find(id) else { continue }
                ClickThrough.ready(); try? FileManager.default.removeItem(at: out)
                let kept = model.resultsFolder; model.resultsFolder = out.path; defer { model.resultsFolder = kept }
                model.openTool = nil; await settle(0.3); model.attached = name == "size-many" ? files.filter { FileKind(url: $0) == .image } : Array(named(file).prefix(1))
                model.presets = name == "size-default" ? [:] : ["target": .number(size)]; model.openTool = tool; await settle(5); shoot(window, "\(name)-\(look)", folder)
                if ["size-tiny", "size-under"].contains(name) { continue }
                _ = await ClickThrough.click(window, tool.verb); let end = Date.now + 60
                while model.queue.jobs.contains(where: \.isActive), .now < end { await settle(0.3) }
                await settle(1.5); shoot(window, "\(name)-after-\(look)", folder)
            }
            model.openTool = nil
            // Two clips of different sizes made into one, and a video on its way to a GIF.
            if "joins".hasPrefix(only) || only.hasPrefix("joins"), let root = Finders.fixture {
                let clips = [("Small", "1280x720"), ("Large", "3840x2160")].map { (root.appendingPathComponent("\($0.0).mp4"), $0.1) }
                try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                for (url, size) in clips { _ = try? await Helper.run(Helper.url("ffmpeg"), ["-nostdin", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=s=\(size):d=1:r=30", "-c:v", "h264_videotoolbox", "-pix_fmt", "yuv420p", url.path]) }
                ClickThrough.ready(); try? FileManager.default.removeItem(at: out)
                let kept = model.resultsFolder; model.resultsFolder = out.path; defer { model.resultsFolder = kept }
                model.openTool = nil; await settle(0.3); model.attached = clips.map(\.0); model.openTool = Tools.find("merge-videos"); await settle(3); shoot(window, "joins-\(look)", folder)
                _ = await ClickThrough.click(window, "Merge"); await settle(5); shoot(window, "joins-after-\(look)", folder)
                model.openTool = nil; await settle(0.3); model.attached = [clips[0].0]; model.presets = ["format": .text("gif")]; model.openTool = Tools.find("convert-video"); await settle(4); shoot(window, "joins-gif-\(look)", folder)
                model.openTool = nil; await settle(0.3); model.attached = [clips[0].0]; model.openTool = Tools.find("convert-video"); await settle(3); shoot(window, "joins-mp4-\(look)", folder); model.openTool = nil
            }
            // Pages with a file in them and the work done.
            for (name, id, file, press) in [("done-redact", "redact", "Downloads/Lease 2026.pdf", "Find Emails, Phones and Cards"), ("done-trim", "trim-video", "Downloads/Conference talk.mov", ""), ("done-summarize", "summarize", "Downloads/Lease 2026.pdf", "Summarize")] where name.hasPrefix(only) || only.hasPrefix(name) {
                guard let root = Finders.fixture, let tool = Tools.find(id) else { continue }
                ClickThrough.ready(); model.openTool = nil; await settle(0.3); model.attached = [root.appending(path: file)]; model.openTool = tool; await settle(3)
                if !press.isEmpty { _ = await ClickThrough.click(window, press); await settle(id == "summarize" ? 14 : 3) }
                if id == "trim-video", let a = await ScreenCheck.place(window, "Start of part 1"), let b = await ScreenCheck.place(window, "End of part 1") {
                    await ScreenCheck.drag(window, .init(x: a.midX, y: a.midY), .init(x: a.midX + (b.midX - a.midX) * 0.2, y: a.midY))
                    await ScreenCheck.drag(window, .init(x: b.midX, y: b.midY), .init(x: b.midX - (b.midX - a.midX) * 0.25, y: b.midY)); await settle(1)
                }
                shoot(window, "\(name)-\(look)", folder); model.openTool = nil
            }
            if "also".hasPrefix(only) || only == "also" {
                let free = CleanUp.shared.free, plan = FreeUpPlan(target: .max, picked: Array(Fixtures.picked.prefix(2)), others: [], by: nil), finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
                free.state = .ready(FreeUpModel.review(plan), FreeUpModel.note(plan))
                AlsoUsing.shared.items = [.init(name: "Xcode", note: "Build files and simulators. Clear them in Xcode’s settings.", size: 21_400_000_000, button: "Open Xcode", app: URL(fileURLWithPath: "/Applications/Xcode.app"), open: finder), .init(name: "App caches", note: "Apps make these again by themselves, and macOS clears them when it needs room.", size: 3_200_000_000, button: "Show in Finder", app: nil, open: finder), .init(name: "Trash", note: "Still takes up room until you empty it.", size: nil, button: "Open Trash", app: nil, open: finder)]
                await take("also", { model.openTool = Tools.find("free-up-space") }, wait: 1.5); model.openTool = nil; free.state = .idle; AlsoUsing.shared.items = []
            }
            // A real download, in three launches: "real-get" starts and cancels, "real-resume" finishes, "real-use" upscales and removes.
            if only.hasPrefix("real-"), look == "light", let tool = Tools.find("upscale-image") {
                ModelStore.place = folder.deletingLastPathComponent().appendingPathComponent("real-models")
                let item = UpscaleModel.curated[2], store = ModelStore.shared, began = Date.now
                func say(_ what: String) { print(String(format: "%6.1f", -began.timeIntervalSinceNow), what, store.state(item)); fflush(stdout) }
                func wait(_ limit: Double, _ done: (ModelStore.State) -> Bool) async { let end = Date.now + limit; while !done(store.state(item)), .now < end { await settle(0.2) } }
                func stopped(_ s: ModelStore.State) -> Bool { switch s { case .downloading, .checking: false; default: true } }
                ClickThrough.ready(); model.attached = named("Cheetah"); model.openTool = tool; await settle(2); say("opened")
                switch only {
                case "real-get":
                    _ = await ClickThrough.click(window, "Download \(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))"); say("pressed Download")
                    await wait(60) { if case .downloading(let p) = $0 { p > 0.5 } else { stopped($0) } }; say("before Cancel"); shoot(window, "real-downloading", folder)
                    _ = await ClickThrough.click(window, "Cancel"); await wait(10, stopped); await settle(0.5); say("after Cancel"); shoot(window, "real-cancelled", folder)
                case "real-resume":
                    _ = await ClickThrough.click(window, "Resume"); say("pressed Resume"); await wait(100, stopped); await settle(0.5); say("ended"); shoot(window, "real-finished", folder)
                default:
                    _ = await ClickThrough.click(window, "Most detail"); _ = await ClickThrough.click(window, "Upscale"); await settle(1)
                    for _ in 0..<95 where model.queue.jobs.contains(where: \.isActive) { await settle(1) }
                    say("upscaled: " + model.queue.jobs.map(\.detail).joined()); shoot(window, "real-upscaled", folder)
                    _ = await ClickThrough.click(window, "Remove…"); await settle(1); shoot(window.attachedSheet ?? window, "real-asking", folder)
                    if let sheet = window.attachedSheet { _ = await ClickThrough.click(sheet, "Move to Trash") } else { print("no question appeared") }
                    await wait(10) { $0 == .absent }; await settle(0.5); say("after removing"); shoot(window, "real-removed", folder)
                }
                return
            }
            if only.hasPrefix("upscale"), let tool = Tools.find("upscale-image") {
                ModelStore.place = folder.deletingLastPathComponent().appendingPathComponent("models")
                ClickThrough.ready(); model.openTool = nil; await settle(0.3); model.openTool = tool; await settle(1.5); shoot(window, "upscale-empty-\(look)", folder); model.openTool = nil; await settle(0.3)
                // The whole way through with a larger model that is already here.
                if only == "upscale-true" {
                    guard look == "light" else { return }
                    model.attached = named("Koch"); model.openTool = tool; await settle(2); _ = await ClickThrough.click(window, "True to original"); await settle(0.5); shoot(window, "upscale-true-chosen", folder)
                    _ = await ClickThrough.click(window, "Preview a Part"); await settle(9); shoot(window, "upscale-true-preview", folder)
                    _ = await ClickThrough.click(window, "Upscale"); await settle(15); shoot(window, "upscale-true-during", folder)
                    for _ in 0..<90 where model.queue.jobs.contains(where: \.isActive) { await settle(1) }
                    await settle(2); shoot(window, "upscale-true-after", folder); return
                }
                for picture in ["Cheetah", "Large"] where !named(picture).isEmpty {
                    model.attached = named(picture); model.openTool = tool; await settle(2); shoot(window, "upscale-\(picture)-\(look)", folder)
                    if picture == "Cheetah" {
                        _ = await ClickThrough.click(window, "Preview a Part"); await settle(3); shoot(window, "upscale-preview-\(look)", folder)
                        _ = await ClickThrough.click(window, "Upscale"); await settle(2.5); shoot(window, "upscale-during-\(look)", folder); await settle(8); shoot(window, "upscale-after-\(look)", folder)
                    }
                    model.openTool = nil; await settle(0.3)
                }
                for (name, view) in [("add", AddModel(store: .shared) { _ in }), ("add-found", AddModel(store: .shared, address: "https://huggingface.co/Phips/4xNature_realplksr_dysample", found: try? await AddedModels.look("https://huggingface.co/Phips/4xNature_realplksr_dysample")) { _ in })] {
                    let small = NSHostingView(rootView: view.environment(\.controlActiveState, .key)); small.frame.size = small.fittingSize; let box = Aside(contentRect: small.frame, styleMask: [.titled], backing: .buffered, defer: false)
                    box.isReleasedWhenClosed = false; box.contentView = small; box.setFrameOrigin(.init(x: -4000, y: 100)); box.orderFrontRegardless(); await settle(0.6); shoot(box, "upscale-\(name)-\(look)", folder); box.orderOut(nil)
                }
                model.attached = named("Cheetah") + named("Koch") + named("Large"); model.openTool = tool; await settle(2); shoot(window, "upscale-many-\(look)", folder); model.openTool = nil
            }
            await take("free-up") { model.openTool = Tools.find("free-up-space") }
            await take("sweep") { model.openTool = Tools.find("screenshot-sweep") }
            await take("storage") { model.openTool = Tools.find("storage-explorer") }
            await take("archive") { model.openTool = Tools.find("archive-projects") }
            await take("duplicates") { model.openTool = Tools.find("find-duplicates") }
            await take("ask") { model.openTool = Tools.find("ask") }
            await take("record") { model.openTool = Tools.find("record-screen") }
            for (name, title, view) in Fixtures.screens(folder) where name.hasPrefix(only) {
                let id = ["review": "free-up-space", "grid": "screenshot-sweep", "map": "storage-explorer", "copies": "find-duplicates", "projects": "archive-projects", "answer": "ask"][String(name.prefix { $0 != "-" })]
                let staged = NSHostingView(rootView: NavigationSplitView { Sidebar(queue: model.queue).navigationSplitViewColumnWidth(214) } detail: { view.background(Theme.page).navigationTitle(title) }.environmentObject(model).environment(\.controlActiveState, .key))
                staged.frame = host.frame; staged.sizingOptions = []; staged.sceneBridgingOptions = [.toolbars, .title]; model.openTool = id.flatMap(Tools.find); let stage = Self.stage(staged); await settle(1.2); if stage.frame.height > 760 { print("\(name) grew the window to \(stage.frame.size)") }
                shoot(stage, "\(name)-\(look)", folder); stage.orderOut(nil); model.openTool = nil
            }
            for (name, view) in [("settings-general", AnyView(SettingsView())), ("settings-ai", AnyView(AISettings())), ("settings-ai-on", AnyView(AISettings())), ("settings-ai-open", AnyView(AISettings(open: true))), ("settings-ai-open-end", AnyView(AISettings(open: true))), ("connect", AnyView(ConnectSheet(use: .freeUp))), ("connect-organize", AnyView(ConnectSheet(use: .organize))), ("connect-done", AnyView(ConnectSheet(use: .overview, then: {}, isDone: true))), ("confirm", Fixtures.confirm), ("confirm-only", Fixtures.confirmOnly), ("size-target", Fixtures.sizes)] where name.hasPrefix(only) {
                let stood = AIModel.shared.stand; AIModel.shared.stand = Finders.fixture == nil ? MockProvider { _ in "" } : nil; AIModel.shared.statuses = ["claude": .signedIn(as: nil), "chatgpt": .signedOut, "copilot": .missing]
                // With made-up files the choice is made up too, so these can show it both ways.
                if Finders.fixture != nil { if name.hasPrefix("settings-ai-o") || name == "connect-done" { AIModel.shared.use(Providers.all[0]) } else { AIModel.shared.disconnect() } }
                let small = NSHostingView(rootView: view.environmentObject(model).environment(\.controlActiveState, .key)), box = Aside(contentRect: .init(origin: .zero, size: small.fittingSize), styleMask: [.titled, .closable], backing: .buffered, defer: false)
                box.appearance = NSApp.appearance; box.contentView = small; box.title = name.hasPrefix("confirm") || name.hasPrefix("connect") || name == "size-target" ? "" : "Settings"; box.setFrameOrigin(.init(x: -4000, y: 100)); box.orderFrontRegardless(); await settle(0.8)
                if name.hasSuffix("-end") { await ClickThrough.scroll(box, by: 2_000); await settle(0.4) }
                shoot(box, "\(name)-\(look)", folder); box.orderOut(nil); AIModel.shared.stand = stood
            }
            // The one window that opens on screen, so only when it's asked for by its whole name.
            if only == "window-settings", look == "dark", Finders.fixture != nil {
                AIModel.shared.statuses = ["claude": .signedIn(as: nil), "chatgpt": .signedOut, "copilot": .missing]; AIModel.shared.use(Providers.all[0])
                Kept.store.set("ai", forKey: "settingsPage"); let before = Set(NSApp.windows.map(\.windowNumber))
                if let menu = NSApp.mainMenu?.items.first?.submenu, let i = menu.items.firstIndex(where: { $0.keyEquivalent == "," }) { menu.performActionForItem(at: i) } else { print("no Settings in the menu") }
                await settle(1.5)
                if let real = NSApp.windows.first(where: { $0.isVisible && !before.contains($0.windowNumber) }) {
                    print("real settings \(real.frame.size)"); shoot(real, "window-settings", folder); ClickThrough.ready(); await settle(0.5)
                    await ClickThrough.scroll(real, by: 2_000); _ = await ClickThrough.click(real, "What gets sent"); await settle(0.6); await ClickThrough.scroll(real, by: 2_000); await settle(0.4); shoot(real, "window-settings-sent", folder)
                    Kept.store.set("general", forKey: "settingsPage"); await settle(0.8); shoot(real, "window-settings-general", folder); real.close()
                } else { print("FAIL no Settings window") }
            }
            if "editor".hasPrefix(only) || only.hasPrefix("editor"), let data = try? Data(contentsOf: folder.appendingPathComponent("home-\(look).png")), let picture = CIImage(data: data) {
                let take = folder.deletingLastPathComponent().appendingPathComponent("take-\(UUID().uuidString)")
                if let recording = try? await FakeTake.make(in: take, picture: data), let editor = try? await EditorModel(recording) {
                    let face = try? await AVAssetImageGenerator(asset: AVURLAsset(url: Recording.camera(take))).image(at: .zero).image
                    let made = RecorderSnapshots(editor: editor, screen: picture, camera: face.map { CIImage(cgImage: $0) })
                    editor.recording.edit.backdrop = .blue; editor.selected = editor.recording.edit.zooms.first?.id; editor.time = 2.6
                    await editor.loadFrames(); RecorderModel.shared.state = .editing(editor)
                    let view = NSHostingView(rootView: NavigationSplitView(columnVisibility: .constant(.detailOnly)) { Sidebar(queue: model.queue).navigationSplitViewColumnWidth(214) } detail: { RecorderView(tool: Tools.find("record-screen")!, still: made.still(2.6)).background(Theme.page).navigationTitle("Record Screen") }.environmentObject(model).environment(\.controlActiveState, .key))
                    view.sizingOptions = []; view.sceneBridgingOptions = [.toolbars, .title]; window.contentView = view; model.openTool = Tools.find("record-screen"); await settle(1)
                    shoot(window, "editor-\(look)", folder); RecorderModel.shared.state = .ready; window.contentView = host; model.openTool = nil
                }
                try? FileManager.default.removeItem(at: take)
            }
            for (name, set) in [("panel", []), ("slow-panel", []), ("slow-panel-after", []), ("steps-panel", []), ("panel-claude", []), ("panel-files", Array(named("Hills").prefix(1)))] as [(String, [URL])] where name.hasPrefix(only) {
                model.attached = set; Recents.shared.refresh(); await settle(0.5)
                if name.hasPrefix("slow") { Fixtures.slow(name.hasSuffix("after") ? .after : .memory) }; defer { SlowModel.shared.unstage() }
                if name == "panel-claude" { AIModel.shared.stand = MockProvider { _ in "" } }; defer { if name == "panel-claude" { AIModel.shared.stand = nil } }
                let view = NSHostingController(rootView: PanelView(queue: model.queue, text: name == "panel-claude" ? "smaller video" : "") { _ in }.environmentObject(model).environment(\.controlActiveState, .key)); view.sizingOptions = .preferredContentSize
                let panel = FloatingPanel(contentViewController: view); panel.styleMask = [.borderless, .nonactivatingPanel]; panel.hidesOnDeactivate = false; panel.isOpaque = false; panel.backgroundColor = .clear; panel.appearance = NSApp.appearance
                panel.setFrameOrigin(.init(x: -3000, y: 300)); panel.orderFrontRegardless(); await settle(0.8)
                panel.setFrameOrigin(.init(x: -3000, y: 300)); await settle(0.2)
                shoot(panel, "\(name)-\(look)", folder); panel.orderOut(nil); model.attached = []
            }
        }
    }
}

/// Made-up files, for the screens that only fill up after a real search.
@MainActor enum Fixtures {
    /// A week's work, made from files that exist in the pretend Mac.
    static func week() {
        guard let root = Finders.fixture else { return }
        let all = ["Desktop", "Downloads"].flatMap { (try? FileManager.default.contentsOfDirectory(at: root.appending(path: $0), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] }.filter { ["jpg", "png", "heic", "pdf", "mov", "mp4"].contains($0.pathExtension.lowercased()) }.sorted { $0.path < $1.path }
        let ago = [0.02, 0.05, 1, 1.05, 1.1, 1.2, 2, 3, 3.1, 3.3, 5, 5.1, 5.2, 5.3]
        for (i, day) in ago.enumerated() where !all.isEmpty {
            let url = all[i % all.count], kind = FileKind(url: url), size = Int64(1_200_000 + (i * 7_919_003) % 9_000_000)
            guard let output = try? Output(url) else { continue }
            History.shared.add(.init(tool: kind == .pdf ? "compress-pdf" : kind == .video ? "compress-video" : i % 3 == 0 ? "convert-images" : "compress-images", name: url.lastPathComponent, date: .now - day * 86_400, before: size * 3, after: size, outputs: [output]))
        }
    }
    enum Slow: String, CaseIterable { case memory, processor, calm, after, list, explained }
    /// A made-up afternoon of work, with some things left over from the morning.
    static func slow(_ state: Slow) {
        var pid: Int32 = 90_000
        func one(_ name: String, _ megabytes: Double, _ group: Running.Group, _ reason: String, app: String? = nil, project: String? = nil, ports: [UInt16] = [], helpers: Int = 0, idle: Double = 0) -> Running {
            let members = (0...helpers).map { i in pid += 1; var f = ProcessFacts(key: .init(pid: pid, seconds: 1, micros: 0), parent: 1); f.memory = Int64(megabytes * 1e6) / Int64(helpers + 1); f.ports = i == 0 ? ports : []; return f }
            var r = Running(id: name, name: name, members: members, group: group, reason: reason); r.app = app.map { URL(fileURLWithPath: $0) }; r.isApp = app != nil; r.project = project; r.idle = idle; return r
        }
        let left = [one("Next.js server", 2_340, .leftover, "A dev server for “old-shop”, which hasn’t changed in 12 days.", project: "old-shop", ports: [3000], helpers: 3), one("Claude Code", 910, .leftover, "A finished agent run. Nothing has happened in it for 5 hours.", project: "landing-page", helpers: 2),
                    one("Python", 640, .leftover, "Left from “scraper”, which is closed. It has done nothing for 3 hours.", project: "scraper"), one("github-mcp-server", 180, .leftover, "A helper for an agent that has quit.")]
        let rest = [one("Figma", 1_450, .idle, "Not used for 4 hours.", app: "/Applications/Figma.app", helpers: 6), one("Music", 380, .idle, "Not used for 6 hours.", app: "/System/Applications/Music.app"),
                    one("GitHub Actions runner", 420, .onPurpose, "Waiting for jobs from GitHub.", helpers: 1), one("webhook-listener", 96, .onPurpose, "Waiting for GitHub webhooks.", ports: [8787]), one("Postgres", 210, .onPurpose, "A database, waiting for connections.", ports: [5432], helpers: 5),
                    one("Cursor", 3_120, .inUse, "The app you’re working in.", app: "/Applications/Cursor.app", helpers: 11), one("Blender", 2_870, .inUse, "Used 8 minutes ago.", app: "/Applications/Blender.app"), one("Vite", 520, .inUse, "Part of “pocket-garden”, which is open.", project: "pocket-garden", ports: [5173])]
        var load = MacLoad(), d = Diagnosis(); load.available = 0.11; load.pressure = .high; d.problem = .memory; d.processor = 0.34; d.graphics = 0.12; d.isSettling = false; d.culprit = "Cursor"; d.upkeep = ["Spotlight is indexing your files so search works. It finishes by itself."]
        var list = left + rest, step = SlowModel.Step.idle
        switch state {
        case .memory, .list, .explained: break
        case .processor: load.available = 0.62; load.pressure = .normal; d.problem = .processor; d.processor = 0.91; d.culprit = "Python"; d.upkeep = []
        case .calm: load.available = 0.71; load.pressure = .normal; d.problem = nil; d.processor = 0.08; d.graphics = 0.04; d.upkeep = []; list = rest
        case .after:
            var now = load; now.available = 0.31; now.pressure = .normal; var o = Quitter.Outcome(); o.quit = left.map(\.name); o.forced = ["Python"]; step = .done(o, before: load, after: now); load = now; d.problem = nil; d.upkeep = []; list = rest
        }
        SlowModel.shared.stage(list, d, load, opening: "You’re working in Cursor and Blender, so those are protected.", step: step, by: state == .explained ? "Claude" : nil)
    }
    /// Made-up things that start by themselves. None of them is on this Mac's own list.
    static func startup(unused: Bool = true) {
        func one(_ name: String, _ note: String, app: String? = nil, advice: Bool = false, _ megabytes: Double? = nil, _ cores: Double? = nil, state: StartupUse.State = .on, reach: StartupItem.Reach = .you, source: StartupItem.Source = .file, choice: Bool = false) -> StartupUse {
            let label = "com.example." + name.lowercased().replacingOccurrences(of: " ", with: "-")
            var item = StartupItem(label: label, program: "/Applications/\(name).app/Contents/MacOS/\(name)", file: URL(fileURLWithPath: "/tmp/\(label).plist"), reach: reach, startsAtLogin: true, isOn: state != .off); item.source = source
            var use = StartupUse(item: item, name: name, app: app.map { URL(fileURLWithPath: $0) }, state: state, advice: advice ? note : nil, note: note, memory: megabytes.map { Int64($0 * 1e6) }, processor: cores); use.isEstimate = reach == .system; use.isChoice = choice; return use
        }
        let left = [one("Chess", "Opens at every login, but you haven’t looked at it on any of the 23 days Pocketknife has watched.", app: "/System/Applications/Chess.app", advice: true, 412, 0.04), one("Harbour Helper", "You last opened Harbour 5 months ago.", advice: true, 138, 0.002), one("Lantern Updater", "Lantern isn’t on this Mac any more, so this has nothing to do.", advice: true)]
        let rest = [one("Music", "Open now.", app: "/System/Applications/Music.app", 684, 0.03, source: .openAtLogin, choice: true), one("Meadow", "Works in the menu bar or in the background.", app: "/System/Applications/Weather.app", 96, 0.31, source: .openAtLogin, choice: true), one("Cove Sync", "Keeps your files in sync.", 240, 0.012), one("Orchard Database", "Works unseen while you use the Mac.", 58, 0.004, reach: .system), one("Quill helper", "Looks after your passwords.", 31, 0.001, source: .registered), one("Slate Updater", "Keeps Slate up to date.")]
        let other = [one("Tide", "Part of Tide Maps, which you last opened 12 days ago.", state: .off), one("Pebble Agent", "macOS doesn’t say which app this belongs to.", state: .notStarted), one("Copper Updater", "Keeps Copper up to date.", state: .notStarted)]
        StartupModel.shared.stage((unused ? left : []) + rest + other)
    }
    static func file(_ path: String, _ megabytes: Double, _ days: Double) -> FoundFile {
        let date = Date.now.addingTimeInterval(-days * 86_400), size = Int64(megabytes * 1_000_000)
        return FoundFile(path: path.hasPrefix("/") ? path : NSHomeDirectory() + "/" + path, size: size, disk: size, modified: date, opened: date, hardLinks: 1, inCloud: false, frees: size)
    }
    /// Small files that exist in the pretend Mac, so they have pictures, given the sizes real ones have.
    private static func made(_ name: String, _ megabytes: Double, _ days: Double, _ reason: String, sure: Bool) -> Proposal {
        Proposal(file: file(Finders.fixture.map { $0.appendingPathComponent(name).path } ?? name, megabytes, days), reason: reason, sure: sure, canGetBack: sure)
    }
static let picked = [("Downloads/Installer 4.2.dmg", 8_400.0, 240.0, "An installer you can download again."), ("Downloads/Studio 11.pkg", 3_100, 410, "An installer you can download again."), ("Downloads/Fonts backup.zip", 940, 320, "Everything in it is already unpacked beside it.")]
        .map { made($0.0, $0.1, $0.2, $0.3, sure: true) }
    static let others = [("Downloads/Holiday photos.zip", 6_100.0, 190.0, "A download not opened in 6 months."), ("Downloads/Conference talk.mov", 5_200, 400, "A download not opened in a year."), ("Downloads/Poster large.jpg", 310, 150, "A download not opened in 5 months."), ("Movies/Beach day.mov", 12_000.0, 800.0, "A video not opened in 2 years."), ("Documents/Archive 2023.zip", 2_300, 760, "Not opened in 2 years."), ("Music/Live set.wav", 1_700, 740, "Not opened in 2 years.")]
        .map { made($0.0, $0.1, $0.2, $0.3, sure: false) }
    /// Picked, typed, larger than the file, and not a size at all.
    static var sizes: AnyView {
        AnyView(VStack(spacing: 14) {
            ForEach(Array([(10_000_000, 128_400_000), (2_500_000, 48_000_000), (25_000_000, 8_200_000), (nil, nil)] as [(Int64?, Int64?)]).enumerated().map { ($0, $1.0, $1.1) }, id: \.0) { _, bytes, original in SizeTarget(bytes: .constant(bytes), original: original).padding(16).frame(width: 262).card(16) }
        }.padding(20).font(.system(size: 13)).paper(Theme.color(.video)))
    }
    /// What Claude might pick: things that can be got back, and two that can't.
    static let chosen = picked + [made("Movies/Beach day.mov", 12_000, 800, "A long video you haven't opened in two years.", sure: false), made("Downloads/Holiday photos.zip", 6_100, 190, "An old archive of photos.", sure: false)]
    static var confirmOnly: AnyView { let c = Cleanup(); c.ask(chosen.map(\.file), onlyCopies: Set(chosen.filter { !$0.sure }.map(\.id))); return AnyView(ConfirmRemoval(cleanup: c)) }
    static var confirm: AnyView { let c = Cleanup(); c.ask(picked.map(\.file)); return AnyView(ConfirmRemoval(cleanup: c)) }

    /// A Mac with something of everything to do.
    @MainActor static func findings() {
        let clean = CleanUp.shared, plan = FreeUpPlan(target: .max, picked: picked, others: others, by: nil); slow(.memory)
        clean.free.state = .ready(FreeUpModel.review(plan), FreeUpModel.note(plan)); clean.projects.list = oldProjects.list; clean.projects.settle(); clean.projects.state = .ready
        Recents.shared.access = .allowed; startup(); Findings.shared.stage()
    }
    static var advice: MacAdvice {
        let old = oldProjects.list.projects.prefix(3).map { MacThing($0) }, big = picked.sorted { $0.file.size > $1.file.size }.prefix(2).map { MacThing($0.file, note: $0.reason) }, left = SlowModel.shared.list.filter { $0.group == .leftover }.compactMap { MacThing($0) }
        return .init(by: "Claude", suggestions: [.init(title: "Clear two installers you’ve already used", why: "Both can be downloaded again from their makers.", things: Array(big)), .init(title: "Archive three projects you’ve finished with", why: "Nobody has changed them in over nine months.", things: Array(old)),
                                                  .init(title: "Quit what closed projects left running", why: "They’re using memory and nothing needs them.", things: left), .init(title: "Stop Chess from opening at login", why: "It hasn’t been looked at in weeks, and still opens when you want it.", things: StartupModel.shared.report!.unused.prefix(1).map { MacThing($0) })])
    }
    /// Made-up old projects: three to put away, one that just arrived and one that has to stay.
    static var oldProjects: ProjectsModel {
        func one(_ path: String, _ kind: Project.Kind, _ size: Int64, _ again: Int64, _ days: Double, hold: String? = nil, caution: String? = nil) -> OldProject {
            let url = URL(fileURLWithPath: NSHomeDirectory() + "/" + path, isDirectory: true)
            return OldProject(project: Project(url: url, kind: kind), weight: Weight(disk: size * 1_000_000, madeAgain: again * 1_000_000, files: 9_000, worked: .now - days * 86_400), hold: hold, caution: caution)
        }
        let model = ProjectsModel()
        model.list = OldProjectList([
            one("Code/harbour-shop", .node, 2_840, 2_310, 410), one("Code/weather-app", .xcode, 1_920, 1_640, 290), one("Documents/thesis-model", .python, 1_130, 890, 620),
            one("Code/old-blog", .node, 412, 380, 940, caution: "It was put here 2 weeks ago."), one("Code/harbour-shop-fixes", .node, 386, 301, 405, hold: "Its history is kept in another project."),
        ], small: 3)
        model.settle(); model.state = .ready
        return model
    }

    private static var measured: StorageModel?
    static func screens(_ shots: URL) -> [(String, String, AnyView)] {
        func tool(_ id: String) -> Tool { Tools.find(id)! }
        let free = FreeUpModel(), plan = FreeUpPlan(target: .max, picked: picked, others: others, by: nil)
        free.state = .ready(FreeUpModel.review(plan), FreeUpModel.note(plan))
        let pictures = PretendShot.all(in: shots.appendingPathComponent("pretend"))
        let shotsOf = pictures.enumerated().map { i, url in Proposal(file: file(url.path, 0.4 + Double(i % 5) * 0.5, i < 8 ? 380 + Double(i * 9) : 20 + Double(i)), reason: PretendShot.kinds[i % 5], sure: i < 8 && i % 5 != 3) }
        let sweep = SweepModel()
        sweep.review = Review([.init(title: "Over a year old", items: Array(shotsOf.prefix(8))), .init(title: "Last six months", items: Array(shotsOf.dropFirst(8).prefix(8)))], removing: []); sweep.state = .ready
        let copies = DuplicatesModel()
        copies.groups = [["Pictures/Trip/Harbour.heic", "Downloads/Harbour.heic", "Desktop/Harbour copy.heic"], ["Documents/Home/Lease signed.pdf", "Downloads/Lease signed.pdf"], ["Movies/Beach day.mov", "Downloads/Beach day.mov"]].enumerated().map { i, paths in DuplicateGroup(paths.map { file($0, [6.2, 1.4, 840][i], 60) }) }
        copies.state = .ready
        if measured == nil {
            let root = shots.deletingLastPathComponent().appendingPathComponent("Sample/Home")
            for (path, size) in [("Movies/Beach day.mov", 9), ("Movies/Interview.mov", 5), ("Movies/Exports/Cut 3.mp4", 4), ("Pictures/Trip/IMG_2041.heic", 2), ("Pictures/Trip/IMG_2042.heic", 2), ("Pictures/Poster.png", 3), ("Music/Demo.wav", 4), ("Music/Mix.aiff", 2), ("Documents/Lease.pdf", 2), ("Documents/Book.pdf", 3), ("Downloads/Installer.dmg", 6), ("Downloads/Clip.mov", 3), ("Archive.zip", 5), ("Holiday.mov", 7)] {
                let url = root.appendingPathComponent(path)
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: url.path) { try? Data(count: size << 20).write(to: url) }
            }
            measured = StorageModel(); measured?.scan(root)
        }
        func asked(_ words: String, _ state: AskModel.State, by: String? = nil) -> AnyView { let m = AskModel(); m.by = by; m.asked = words; m.state = state; return AnyView(AskView(ask: m).paper(Theme.color(.files))) }
        let found = [("Downloads/Lease 2026.pdf", 2.1, 31.0), ("Documents/Home/Lease signed.pdf", 1.4, 40)].map { file($0.0, $0.1, $0.2) }.map { IndexedFile(path: $0.path, size: $0.size, added: $0.modified, modified: $0.modified, lastUsed: $0.opened) }
        let trash = URL.homeDirectory.appending(path: ".Trash"), finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        AlsoUsing.shared.items = [.init(name: "App caches", note: "Apps make these again by themselves, and macOS clears them when it needs room.", size: 14_200_000_000, button: "Show in Finder", app: finder, open: trash), .init(name: "Trash", note: "Still takes up room until you empty it.", size: nil, button: "Open Trash", app: nil, open: trash)]
        let clean = CleanUp(free: free, sweep: sweep, copies: copies, map: measured!)
        let installers = picked.filter { $0.reason.hasPrefix("An installer") }
        let byClaude = FreeUpModel(), theirs = FreeUpPlan(target: .max, picked: chosen, others: others.filter { o in !chosen.contains { $0.id == o.id } }, by: "Claude")
        byClaude.state = .ready(FreeUpModel.review(theirs), FreeUpModel.note(theirs))
        return [("review", "Clean Up", AnyView(CleanUpView(opening: "free-up-space", clean: clean))), ("review-ai", "Clean Up", AnyView(CleanUpView(opening: "free-up-space", clean: CleanUp(free: byClaude, sweep: sweep, copies: copies, map: measured!)))), ("grid", "Clean Up", AnyView(CleanUpView(opening: "screenshot-sweep", clean: clean))),
            ("map", "Clean Up", AnyView(CleanUpView(opening: "storage-explorer", clean: clean))), ("copies", "Clean Up", AnyView(CleanUpView(opening: "find-duplicates", clean: clean))), ("projects", "Clean Up", AnyView(CleanUpView(opening: "archive-projects", clean: CleanUp(free: free, sweep: sweep, copies: copies, projects: oldProjects, map: measured!)))),
            ("answer-found", "Ask", asked("Find the lease I downloaded last month", .answer(.found("Your lease", found, byName: false)))),
            ("answer-claude", "Ask", asked("Find the lease I downloaded last month", .answer(.found("Your lease", found, byName: false)), by: "Claude")),
            ("answer-plan", "Ask", asked("Clear out old installers", .answer(.plan("Old installers", "These can all be downloaded again.", Review([.init(title: "Old installers", items: installers)], removing: Set(installers.map(\.id))))))),
            ("answer-action", "Ask", asked("Make these small enough to email", .answer(.action(tool("convert-images"), ["Beach.png", "Harbour.png"].map { URL(fileURLWithPath: NSHomeDirectory() + "/Desktop/" + $0) }, ["format": .text("jpeg"), "quality": .number(0.6)], "JPEG at a lower quality is small enough to email."))))]
    }
}
#endif
