import AppKit
import Core
import FinderSync
import Registry
import SwiftUI

/// Opens on what you have right now: the newest files, each with the thing you'd most likely do to it.
struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var queue: JobQueue
    @ObservedObject var recents = Recents.shared
    @State private var targeted = false
    /// The page is lit by the file at the top of it.
    @State private var light: Picture?
    @Environment(\.accessibilityReduceMotion) private var still
    private let tick = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)

    private var steps: [NextStep] { Array(recents.waiting(queue).prefix(3)) }
    private var results: [Job] { queue.jobs.filter { !$0.outputs.isEmpty && $0.canUndo } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Notice()
                if !model.attached.isEmpty { InHand().id(model.attached) }
                else {
                    latest
                    if !steps.isEmpty { StepRow(steps: steps) }
                    if recents.access == .allowed { ThisMac(recents: recents) }
                    if !results.isEmpty { shelf }
                    VStack(alignment: .leading, spacing: 12) {
                        Text(model.favourites.used ? "Tools you use" : "Good to start with").font(Theme.Text.heading)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14)], spacing: 14) { ForEach(model.favourites.tools) { ToolCard(tool: $0) } }
                    }
                    if model.finderEnabled == false { FinderStep() }
                }
            }.padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 24).frame(maxWidth: 1040).frame(maxWidth: .infinity)
        }
        .background(Wash(glow: light?.isReal == true ? light?.glow : nil, hue: Theme.color(.files)).animation(still ? nil : .easeInOut(duration: 0.6), value: light))
        .toolbar { ToolbarItemGroup { if model.attached.isEmpty { Button { model.attachClipboard() } label: { Label("Use Clipboard", systemImage: "doc.on.clipboard") }.help("Work on what you copied"); Button { model.attached = chooseFiles(for: nil) } label: { Label("Choose Files", systemImage: "plus") }.help("Choose files to work on").keyboardShortcut("o") } } }
        .task(id: model.attached.first ?? recents.items.first?.url) { light = if let url = model.attached.first ?? recents.items.first?.url { await Picture.load(url, side: 64) } else { nil } }
        .overlay { if targeted { Unfolded() } }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { load($0) { take($0) } }
        .animation(still ? nil : Theme.quick, value: targeted).animation(still ? nil : Theme.quick, value: model.attached)
        .onAppear { recents.refresh() }.onReceive(tick) { _ in recents.refresh() }.onChange(of: queue.jobs.count) { recents.refresh() }
    }
    private func take(_ files: [URL]) { model.attached = files; model.attachedFromClipboard = false }

    private func card(_ item: Recents.Item) -> NextStep? { steps.first { $0.files.contains(item.url) } }

    @ViewBuilder private var latest: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(recents.access == .allowed && !recents.items.isEmpty ? "Your latest" : "Start with a file").font(Theme.Text.page)
            switch recents.access {
            case .allowed where !recents.items.isEmpty:
                HStack(spacing: 14) {
                    Latest(item: recents.items[0], card: card(recents.items[0]), big: true, alone: recents.items.count == 1)
                    if recents.items.count > 1 { LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) { ForEach(recents.items.dropFirst().prefix(4)) { Latest(item: $0, card: card($0)) } } }
                }.fixedSize(horizontal: false, vertical: true)
            case .allowed: Invitation(title: "Drop anything here", note: "New screenshots and downloads will show up in this spot, ready to work on.")
            case .unasked: Invitation(title: "Your newest screenshot, download and recording, ready to work on", note: "macOS will ask about your Desktop and Downloads. Nothing leaves this Mac.", button: "Show My Latest Files") { recents.allow() }
            case .refused: Invitation(title: "Drop a file anywhere in this window", note: "Let \(AppInfo.name) see your Desktop and Downloads, and your latest files wait for you here.", button: "Open System Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!) }
            }
        }
    }

    private var shelf: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("Just made").font(Theme.Text.heading); Spacer(); Button("Show All") { model.go(.activity) }.buttonStyle(.link).font(.system(size: 12)) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) { ForEach(results.prefix(12)) { ResultTile(job: $0) } }.padding(.vertical, 2)
            }.scrollClipDisabled()
        }
    }
}

/// One recent file, seen properly, with what you'd likely do to it on the card.
struct Latest: View {
    let item: Recents.Item
    var card: NextStep?
    var big = false
    /// The big card is as tall as the small ones beside it, and with none beside it, it needs a height of its own.
    var alone = false
    @EnvironmentObject var model: AppModel
    @State private var look: FileLook?
    @State private var over = false
    private var isPage: Bool { [.pdf, .document, .office].contains(FileKind(url: item.url)) && (look.map { $0.image.width > 64 && $0.image.height >= $0.image.width } ?? false) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { model.attached = [item.url] } label: {
                Color.clear.overlay(alignment: isPage ? .top : .center) {
                    // A page stands in the card and runs on below it. Filling the card with one would only show its margin.
                    if let look, isPage { Image(decorative: look.image, scale: 1).resizable().frame(width: big ? 330 : 118, height: (big ? 330 : 118) * CGFloat(look.image.height) / CGFloat(look.image.width)).clipShape(.rect(cornerRadius: 3)).shadow(color: .black.opacity(0.22), radius: big ? 9 : 5, y: 2).padding(.top, big ? 18 : 10) }
                    else if let look, look.image.width > 64 { Image(decorative: look.image, scale: 1).resizable().aspectRatio(contentMode: .fill) } else { Image(nsImage: item.url.icon).resizable().aspectRatio(contentMode: .fit).frame(height: big ? 110 : 52) } }
                    .frame(height: alone ? 170 : big ? nil : 84).frame(maxHeight: .infinity).background(Theme.well).clipped().contentShape(.rect)
            }.buttonStyle(.plain).accessibilityLabel("\(item.what), \(item.url.lastPathComponent)").accessibilityHint("Shows everything you can do with it")
            VStack(alignment: .leading, spacing: big ? 10 : 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.url.lastPathComponent).font(.system(size: big ? 15 : 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text("\(item.what), \(item.date.formatted(.relative(presentation: .named)))").font(.system(size: big ? 12 : 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 6) { ForEach(Likely.with(item.url, look, card: card).prefix(big ? 2 : 1)) { action in Button { action.act(model) } label: { Label(action.title, systemImage: action.symbol).lineLimit(1) } }; Spacer(minLength: 0) }.controlSize(big ? .large : .small)
            }.padding(big ? 14 : 10)
        }
        .clipShape(.rect(cornerRadius: 14, style: .continuous)).card(14, over: over).onHover { over = $0 }
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .task(id: item.url) { look = await FileLook.quick(item.url); if FileKind(url: item.url) == .image, let seen = await look?.full() { withAnimation(.easeOut(duration: 0.2)) { look = seen } } }
    }
}

/// Home before there's anything of yours to show.
private struct Invitation: View {
    let title: String, note: String
    var button: String?
    var act: () -> Void = {}
    @State private var over = false
    var body: some View {
        HStack(spacing: 36) {
            Fan(open: over).frame(width: 230, height: 170)
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.system(size: 20, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                Text(note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let button { Button(button, action: act).buttonStyle(.borderedProminent).controlSize(.extraLarge).padding(.top, 6) }
            }.frame(maxWidth: 380, alignment: .leading)
            Spacer(minLength: 0)
        }.padding(.vertical, 26).padding(.horizontal, 32).card(20).onHover { over = $0 }
    }
}

/// Room worth getting back, when there is some. Nothing is said about small amounts.
private struct ThisMac: View {
    @ObservedObject var recents: Recents
    @ObservedObject private var free = CleanUp.shared.free
    private let much: Int64 = 1_000_000_000
    var body: some View {
        Group {
            if case .ready(let review, _) = free.state { Found(review: review, much: much) }
            else if recents.stale.size > much { Room(bytes: recents.stale.size, words: "in \(recents.stale.count.of("download")) from over 3 months ago", files: recents.biggest, tool: "free-up-space") }
            else if recents.screenshots.size > much { Room(bytes: recents.screenshots.size, words: "in \(recents.screenshots.count.of("screenshot"))", files: [], tool: "screenshot-sweep") }
        }.onAppear { free.startAgain() }
    }
    /// The number Clean Up opens with.
    private struct Found: View {
        @ObservedObject var review: Review
        let much: Int64
        var body: some View {
            let sure = review.total > much
            if sure || review.all > much {
                Room(bytes: sure ? review.total : review.all, words: sure ? review.isAsSuggested ? "could go, in \(review.picked.count.of("file")) you can get back" : "picked, in \(review.picked.count.of("file"))" : "to look through, in \(review.count.of("old file"))",
                     files: (sure ? review.picked : review.visible.flatMap(\.items).map(\.file)).sorted { $0.size > $1.size }.prefix(3).map(\.url), tool: "free-up-space")
            }
        }
    }
}
private struct Room: View {
    let bytes: Int64, words: String, files: [URL], tool: String
    @ObservedObject private var ai = AIModel.shared
    @EnvironmentObject var model: AppModel
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        let open = { model.letChoose = false; model.openTool = Tools.find(tool) }
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 20) {
                    if files.isEmpty { ToolScene(tool: Tools.find(tool)!, on: over).frame(width: 128, height: 80).background(Theme.pair(0xFFFFFF, 0x242427)).clipShape(.rect(cornerRadius: 11, style: .continuous)) }
                    else {
                        // The files themselves, biggest in front.
                        ZStack { ForEach(Array(files.enumerated().reversed()), id: \.element) { i, url in Thumbnail(url: url, size: 60).frame(width: 64, height: 64).rotationEffect(.degrees([0.0, 9, -9][i] * (over ? 1.4 : 1))).offset(x: [0.0, 32, -32][i] * (over ? 1.12 : 1), y: i == 0 ? 0 : 5) } }.frame(width: 136, height: 80)
                    }
                    VStack(alignment: .leading, spacing: 1) { Amount(bytes: bytes, font: .system(size: 30, weight: .bold, design: .rounded)); Text(words).foregroundStyle(.secondary).lineLimit(1) }
                    Spacer(minLength: 0)
                }.contentShape(.rect)
            }.buttonStyle(.plain).accessibilityElement(children: .combine)
            // The amount comes from sizes and dates on this Mac. The sparkle is for the part an AI does: deciding what to remove.
            // Apple's own model isn't offered here. Given a made-up list, it ticked a wedding film or a family backup most times it was asked.
            if tool == "free-up-space" {
                if let provider = ai.provider { Button { model.letChoose = true; model.openTool = Tools.find("free-up-space") } label: { pill("Let \(provider.name) Choose", provider) }.buttonStyle(.plain).help("Sends the names, folders, sizes and dates of up to 200 files to \(provider.name), and nothing inside them.") }
                else { ConnectAI(title: "Let AI Choose…", use: .freeUp, look: .pill, sparkle: true) }
            }
            Button(action: open) { pill("See What Could Go") }.buttonStyle(.plain)
        }.fixedSize(horizontal: false, vertical: true).padding(12).padding(.trailing, 6).card(over: over).onHover { over = $0 }.animation(still ? nil : Theme.quick, value: over)
    }
    private func pill(_ title: String, _ provider: AIProvider? = nil) -> some View { Group { if let provider { AILabel(title, provider) } else { Text(title) } }.font(.system(size: 13, weight: .medium)).padding(.horizontal, 14).frame(height: 32).background(Theme.well, in: .capsule).contentShape(.capsule) }
}

/// A picture, a page and a film folded together like the blades of a knife. They swing open under the pointer.
struct Fan: View {
    var open = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack {
            leaf(-1) { FilmLeaf() }
            leaf(1) { PageLeaf() }
            leaf(0) { Still(subject: .balloon) }
        }
        .animation(still ? nil : .spring(response: 0.45, dampingFraction: 0.62), value: open).accessibilityHidden(true)
    }
    private func leaf(_ side: Double, @ViewBuilder _ content: () -> some View) -> some View {
        content().frame(width: 100, height: 126).clipShape(.rect(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.white.opacity(0.85), lineWidth: 3))
            .shadow(color: .black.opacity(0.18), radius: 9, y: 4)
            .rotationEffect(.degrees(side * (open ? 26 : 13)), anchor: .init(x: 0.5, y: 1.3)).offset(x: side * (open ? 30 : 20), y: side == 0 ? (open ? -10 : 0) : 6)
    }
}
struct PageLeaf: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.white
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(Theme.color(.docs)).frame(width: 26, height: 6)
                ForEach([42.0, 38, 42, 30], id: \.self) { Capsule().fill(Color(white: 0.84)).frame(width: $0, height: 3.5) }
            }.padding(11)
        }
    }
}
struct FilmLeaf: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.5, green: 0.48, blue: 1), Color(red: 0.32, green: 0.3, blue: 0.86)], startPoint: .top, endPoint: .bottom)
            Image(systemName: "play.fill").font(.system(size: 19)).foregroundStyle(.white.opacity(0.95))
        }
    }
}

/// While files are held over the window, what fits them swings out from under the file and comes to rest in a row. Letting go on a card does that; anywhere else shows everything.
struct Unfolded: View {
    /// Set by pictures, which have nothing on the drag pasteboard.
    var held: [URL]?
    @EnvironmentObject var model: AppModel
    @State private var open = false
    @State private var under: String?
    @State private var look: FileLook?
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        let files = held ?? (NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        GeometryReader { g in
            // As many as fit at a size that's easy to hit while holding a file.
            let gap = 14.0, room = g.size.width - 48, most = max(2, min(5, Int((room + gap) / (150 + gap)))), cards = Self.choices(files, most), wide = min(196, (room - gap * Double(max(cards.count, 1) - 1)) / Double(max(cards.count, 1)))
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Group {
                    if files.count == 1, let look { Image(decorative: look.image, scale: 1).resizable().aspectRatio(contentMode: .fit).clipShape(.rect(cornerRadius: 12, style: .continuous)).shadow(color: .black.opacity(0.28), radius: 20, y: 10) }
                    else if !files.isEmpty { FilePile(urls: files) }
                }.frame(width: 280, height: min(200, g.size.height * 0.3)).scaleEffect(open || still ? 1 : 0.9)
                Text(files.count == 1 ? files[0].lastPathComponent : files.isEmpty ? "Let go to see what fits" : files.count.of("file")).font(.system(size: 24, weight: .bold)).lineLimit(1).truncationMode(.middle).padding(.top, 20)
                Text(cards.isEmpty ? " " : "Let go on one of these, or anywhere for everything").font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 3)
                HStack(spacing: gap) {
                    ForEach(Array(cards.enumerated()), id: \.element.id) { i, card in
                        let from = Double(i) - Double(cards.count - 1) / 2
                        face(card, wide)
                            .onDrop(of: [.fileURL], isTargeted: Binding { under == card.id } set: { under = $0 ? card.id : under == card.id ? nil : under }) { providers in load(providers) { card.act(model, $0) } }
                            // Folded, they lie on top of each other behind the file. Each swings down and out to its own place.
                            .rotationEffect(.degrees(open || still ? 0 : -78 + from * 9), anchor: .init(x: 0.5, y: -0.6)).offset(x: open || still ? 0 : -from * (wide + gap), y: open || still ? 0 : -90).opacity(open ? 1 : 0)
                            .animation(still ? .easeOut(duration: 0.15) : .spring(response: 0.46, dampingFraction: 0.74).delay(Double(i) * 0.035), value: open)
                    }
                }.padding(.top, 28)
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity).animation(still ? nil : .spring(response: 0.4, dampingFraction: 0.75), value: open)
        }
        .background { ZStack { Rectangle().fill(.regularMaterial); Theme.page.opacity(0.55) }.ignoresSafeArea() }
        .task { if let first = files.first { look = await FileLook.quick(first) } }
        .onAppear { open = true }.transition(.opacity)
    }
    private func face(_ card: Choice, _ wide: Double) -> some View {
        let lit = under == card.id, shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(spacing: 0) {
            ToolScene(tool: card.tool, look: look, on: lit).frame(height: wide * 0.62).background(Theme.pair(0xFFFFFF, 0x242427))
            Text(card.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(lit ? .white : .primary).padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 44).background(lit ? Color.accentColor : .clear)
        }.frame(width: wide).clipShape(shape).card(16, over: lit).overlay { shape.strokeBorder(lit ? Color.accentColor : .clear, lineWidth: 3) }.contentShape(shape).scaleEffect(lit ? 1.06 : 1).animation(.spring(response: 0.25, dampingFraction: 0.7), value: lit)
            .accessibilityElement(children: .ignore).accessibilityLabel(card.title)
    }
    struct Choice: Identifiable { let id: String, title: String, tool: Tool; let act: @MainActor (AppModel, [URL]) -> Void }
    @MainActor static func choices(_ files: [URL], _ most: Int) -> [Choice] {
        guard !files.isEmpty else { return [] }
        let kinds = files.map(FileKind.init(url:)), menu = FileMenu(urls: files)
        let turns = (menu.convert.count == 1 ? menu.convert[0].items : []).prefix(1).compactMap { item -> Choice? in
            guard case .convert(let format)? = FileAction(item.action), let tool = Tools.converter(for: kinds[0]) else { return nil }
            return Choice(id: item.action, title: "Make \(item.title)", tool: tool) { $0.begin(tool, $1, ["format": .text(format.rawValue)], now: true) }
        }
        let rest = Tools.ready.filter { t in t.takes(kinds) && !t.settings.contains { $0.id == "format" } }.sorted { rank($0) < rank($1) }.prefix(most - turns.count).map { tool in Choice(id: tool.id, title: tool.name, tool: tool) { $0.begin(tool, $1) } }
        return turns + rest
    }
    /// The things people do most, before the ones that need a moment's thought.
    private static func rank(_ tool: Tool) -> Int { ["compress-images", "compress-video", "compress-pdf", "merge-pdfs", "compress-audio", "clean-audio", "trim-video", "trim-audio", "remove-background", "mark-up", "video-to-gif", "fill-sign", "split-pdf", "resize-images", "extract-text"].firstIndex(of: tool.id) ?? 99 }
}

/// Swings into place from its top left corner, one after another.
struct Unfolds: ViewModifier {
    let index: Int
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        content.rotationEffect(.degrees(open || still ? 0 : -24), anchor: .init(x: -0.4, y: 0.5)).opacity(open ? 1 : 0)
            .onAppear { withAnimation(still ? nil : .spring(response: 0.46, dampingFraction: 0.72).delay(Double(index) * 0.03)) { open = true } }
    }
}

/// The files someone brought, and everything that can be done with them, shown on those files.
struct InHand: View {
    @EnvironmentObject var model: AppModel
    @State private var look: FileLook?
    @StateObject private var ahead = Rehearsals()
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let files = model.attached, menu = FileMenu(urls: files), kinds = files.map(FileKind.init(url:))
        let fit = model.tools.filter { $0.takes(kinds) && !$0.settings.contains { $0.id == "format" } }, ranked = look?.rank(fit) ?? fit.map { ($0, nil) }
        return VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .center, spacing: 28) {
                Group { if files.count == 1, let look { Image(decorative: look.image, scale: 1).resizable().aspectRatio(contentMode: .fit).clipShape(.rect(cornerRadius: 10, style: .continuous)).shadow(color: .black.opacity(0.22), radius: 16, y: 8) } else { FilePile(urls: files) } }.frame(width: 300, height: 216)
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(files.count == 1 ? files[0].lastPathComponent : files.count.of("file")).font(.system(size: 22, weight: .bold)).lineLimit(2).truncationMode(.middle)
                            Text(files.count == 1 ? FileFacts.line(files[0]) : files.reduce(Int64(0)) { $0 + $1.bytes }.bytes).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { model.attached = [] } label: { Label("Close", systemImage: "xmark").labelStyle(.iconOnly) }.buttonStyle(.bordered).buttonBorderShape(.circle).keyboardShortcut(.cancelAction).help("Put it down")
                    }
                    ForEach(menu.convert.indices, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 9) {
                            Text(menu.convert[i].title.map { "Turn \($0) into" } ?? "Turn into").font(Theme.Text.heading)
                            Flow(spacing: 8) { ForEach(Array(menu.convert[i].items.enumerated()), id: \.element.action) { n, item in turn(item, n) } }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(22).card(20)
            if !fit.isEmpty { LazyVGrid(columns: [GridItem(.adaptive(minimum: 176), spacing: 14)], spacing: 14) { ForEach(Array(ranked.enumerated()), id: \.element.0.id) { n, one in ToolCard(tool: one.0, look: look, why: one.1).modifier(Unfolds(index: n)) } } }
            else if menu.convert.isEmpty { Text("There’s no tool for this kind of file yet.").foregroundStyle(.secondary) }
        }
        .task {
            if files.count == 1 {
                if let tool = Tools.converter(for: kinds[0]) { ahead.update(tool, files, tool.defaults) }
                look = await FileLook.quick(files[0]); if kinds[0] == .image, let seen = await look?.full() { withAnimation(Theme.quick) { look = seen } }
            }
        }
    }
    private func turn(_ item: FileMenu.Item, _ n: Int) -> some View {
        let format: Format? = if case .convert(let f)? = FileAction(item.action) { f } else { nil }
        let size = format.flatMap { ahead.formats[$0.rawValue] }
        return Button {
            let urls = item.paths.map { URL(fileURLWithPath: $0) }
            if let format, let tool = Tools.converter(for: FileKind(url: urls[0])) { model.begin(tool, urls, ["format": .text(format.rawValue)], now: true) }
        } label: {
            VStack(spacing: 1) { Text(item.title).font(.system(size: 14, weight: .semibold)); if Rehearsals.suits(Tools.converter(for: FileKind(url: URL(fileURLWithPath: item.paths[0])))!, model.attached), item.paths.count == 1 { Text(size?.bytes ?? " ").font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit() } }
                .padding(.horizontal, 15).frame(minWidth: 74).frame(height: 46).background(Theme.well, in: .rect(cornerRadius: 11, style: .continuous)).contentShape(.rect)
        }.buttonStyle(.plain).modifier(Unfolds(index: n)).accessibilityLabel(item.title).accessibilityValue(size?.bytes ?? "")
    }
}

/// Up to three files, stacked the way they'd land on a desk.
struct FilePile: View {
    let urls: [URL]
    var body: some View {
        GeometryReader { space in
            ZStack {
                ForEach(Array(urls.prefix(3).enumerated().reversed()), id: \.element) { i, url in
                    Thumbnail(url: url, size: min(space.size.width, space.size.height) - (urls.count > 1 ? 22 : 0))
                        .rotationEffect(.degrees(i == 0 ? 0 : i == 1 ? -6 : 5)).offset(x: i == 0 ? 0 : i == 1 ? -8 : 9, y: i == 0 ? 0 : -4)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct ResultTile: View {
    @ObservedObject var job: Job
    @EnvironmentObject var model: AppModel
    @State private var over = false
    var body: some View {
        if let url = job.outputs.first?.url {
            VStack(alignment: .leading, spacing: 7) {
                Thumbnail(url: url, size: 104).frame(width: 136, height: 108).recess(radius: 12)
                    .overlay(alignment: .bottomTrailing) {
                        if over {
                            HStack(spacing: 4) {
                                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Image(systemName: "folder") }.help("Show in Finder").accessibilityLabel("Show in Finder")
                                Button { do { try model.queue.undo(job) } catch { model.notice = error.localizedDescription } } label: { Image(systemName: "arrow.uturn.backward") }.help("Undo. Moves the new file to the Trash").accessibilityLabel("Undo. Moves the new file to the Trash")
                            }.controlSize(.small).padding(6)
                        }
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(url.lastPathComponent).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Text(job.tool.name).font(.system(size: 11)).foregroundStyle(.secondary)
                }.frame(width: 136, alignment: .leading)
            }
            .contentShape(.rect).onHover { over = $0 }
            .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
            .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        }
    }
}

/// The one thing people have to switch on themselves. It goes away when they have.
struct FinderStep: View {
    @EnvironmentObject var model: AppModel
    private let tick = Timer.publish(every: 3, on: .main, in: .common).autoconnect()
    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app")).resizable().frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("Use these from a right-click in Finder").font(.system(size: 13, weight: .semibold))
                Text("Turn on \(AppInfo.name) under Finder extensions. It takes one switch.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open System Settings") { FIFinderSyncController.showExtensionManagementInterface() }
        }
        .padding(14).card().onReceive(tick) { _ in model.checkFinder() }
    }
}

struct RecordScene<Face: View>: View {
    var on: Bool
    @ViewBuilder var face: Face
    var body: some View {
        ZStack {
            Backing(category: .video)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white)
                HStack(spacing: 4) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.85)).frame(width: 5, height: 5) } }.padding(7)
                VStack(alignment: .leading, spacing: 6) {
                    Capsule().fill(.black.opacity(0.55)).frame(width: 52, height: 6)
                    Capsule().fill(.black.opacity(0.13)).frame(width: 96, height: 4)
                    Capsule().fill(.black.opacity(0.13)).frame(width: 78, height: 4)
                    RoundedRectangle(cornerRadius: 4).fill(Theme.color(.video)).frame(width: 40, height: 13).padding(.top, 3)
                }.padding(.top, 22).padding(.leading, 14)
                Image(systemName: "cursorarrow").font(.system(size: 17, weight: .bold)).foregroundStyle(.black).shadow(color: .white, radius: 1).offset(x: on ? 42 : 92, y: on ? 66 : 52)
                Circle().strokeBorder(Theme.color(.video), lineWidth: 1.5).frame(width: 26, height: 26).scaleEffect(on ? 1 : 0.2).opacity(on ? 0.9 : 0).offset(x: 30, y: 56)
            }
            .frame(width: 166, height: 96).shadow(color: .black.opacity(0.25), radius: 10, y: 5)
            .scaleEffect(on ? 1.75 : 1, anchor: .init(x: 0.22, y: 0.75))
        }
        .overlay(alignment: .bottomTrailing) {
            face.padding(10)
        }
        .environment(\.colorScheme, .light)
    }
}

