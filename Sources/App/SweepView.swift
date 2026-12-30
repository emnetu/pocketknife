import AppKit
import Core
import Registry
import SwiftUI

@MainActor final class SweepModel: ObservableObject {
    enum State { case idle, looking, reading(Int, Int), ready, nothing, failed(String) }
    struct Shot { let proposal: Proposal, age: ScreenshotAge, purpose: ScreenshotPurpose }
    @Published var state = State.idle
    @Published var byPurpose = false { didSet { arrange() } }
    @Published var review = Review([], removing: [])
    private var shots: [Shot] = []
    private var task: Task<Void, Never>?
    var finder: FileFinder = Finders.standard

    func start() {
        state = .looking
        let finder = finder
        task = Task {
            do {
                let query = FileQuery(kinds: [.screenshot], order: .oldest)
                let all = try await finder.files(for: query)
                let files = await Task.detached { query.pick(from: all, limit: 2_000).compactMap { file in file.fresh().map { (file, $0) } } }.value
                guard !files.isEmpty else { state = .nothing; return }
                state = .reading(0, files.count)
                shots = try await withThrowingTaskGroup(of: (Int, Shot).self) { group in
                    var next = 0, done: [(Int, Shot)] = []
                    func add() {
                        guard next < files.count else { return }
                        let i = next, (indexed, found) = files[i]; next += 1
                        group.addTask {
                            try Task.checkCancellation()
                            let age = ScreenshotAge.of(indexed.added), purpose = ScreenshotPurpose.read(found.url)
                            return (i, Shot(proposal: Proposal(file: found, reason: purpose.title, sure: (age == .years || age == .halfYear) && !purpose.worthKeeping), age: age, purpose: purpose))
                        }
                    }
                    for _ in 0..<4 { add() }
                    while let shot = try await group.next() { done.append(shot); state = .reading(done.count, files.count); add() }
                    return done.sorted { $0.0 < $1.0 }.map(\.1)
                }
                review = Review([], removing: Set(shots.filter(\.proposal.sure).map(\.proposal.id)))
                arrange(); state = .ready
            } catch is CancellationError { state = .idle }
            catch { state = .failed(error.localizedDescription) }
        }
    }
    func stop() { task?.cancel(); state = .idle }
    private func arrange() {
        review.sections = byPurpose ? ScreenshotPurpose.allCases.map { p in .init(title: p.title, items: shots.filter { $0.purpose == p }.map(\.proposal)) }
            : ScreenshotAge.allCases.map { a in .init(title: a.title, items: shots.filter { $0.age == a }.map(\.proposal)) }
    }
}

struct SweepView: View {
    let tool: Tool
    @StateObject var sweep = SweepModel()
    var body: some View {
        VStack(spacing: 0) {
            ToolBar(title: tool.name) {
                if case .ready = sweep.state {
                    SettingControl(setting: Setting("group", "Group by", .choice([.init("age", "By age"), .init("purpose", "By purpose")]), initial: .text("age")), color: Theme.color(.files),
                                   value: Binding { .text(sweep.byPurpose ? "purpose" : "age") } set: { sweep.byPurpose = $0.text == "purpose" }, titled: false).frame(width: 190)
                }
            }
            Group {
                switch sweep.state {
                case .idle: start("Clear out old screenshots", "Finds them across your Mac and sorts them by age and what they were for. It all happens on this Mac.", tool.verb)
                case .looking: working("Looking for screenshots", nil)
                case .reading(let done, let all): working("Sorting \(all.of("screenshot"))", Double(done) / Double(max(all, 1)))
                case .ready: SweepGrid(review: sweep.review)
                case .nothing: start("No screenshots found", "Either there aren’t any, or Spotlight is still catching up.", "Look again")
                case .failed(let why): start(why, "Nothing was changed.", "Try again")
                }
            }.padding([.horizontal, .bottom], Theme.Space.l)
        }
    }
    private func start(_ title: String, _ note: String, _ verb: String) -> some View {
        VStack(spacing: 6) {
            CutoutView(id: tool.id, color: Theme.color(tool.category), size: 132, surface: Theme.sunk)
            Text(title).font(Theme.Text.heading).foregroundStyle(Theme.ink)
            Text(note).font(Theme.Text.body).foregroundStyle(Theme.quiet).multilineTextAlignment(.center).frame(maxWidth: 400)
            Button(verb) { sweep.start() }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction).padding(.top, 8)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).recess()
    }
    private func working(_ title: String, _ part: Double?) -> some View {
        VStack(spacing: 10) {
            if let part { ProgressView(value: part).progressViewStyle(Bar(color: Theme.color(.files))).frame(width: 260) } else { ProgressView().controlSize(.large) }
            Text(title).font(Theme.Text.heading).foregroundStyle(Theme.ink)
            Button("Stop") { sweep.stop() }.buttonStyle(MainButton(primary: false))
        }.frame(maxWidth: .infinity, maxHeight: .infinity).recess()
    }
}

struct SweepGrid: View {
    @ObservedObject var review: Review
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            CleanupResult(cleanup: review.cleanup)
            if review.visible.isEmpty { Text("All clear.").font(Theme.Text.heading).foregroundStyle(Theme.quiet).frame(maxWidth: .infinity, maxHeight: .infinity).recess() }
            else {
                ReviewHeader(review: review, note: "Receipts, bookings and anything from the last six months start as kept. Click a picture to change it.")
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(review.visible) { section in
                            SectionHeader(review: review, section: section)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 10)], spacing: 10) { ForEach(section.items) { shot($0) } }.padding(.horizontal, 6)
                        }
                    }.padding(10)
                }.recess()
            }
        }.modifier(Confirming(cleanup: review.cleanup))
    }
    private func shot(_ item: Proposal) -> some View {
        let removing = review.removing.contains(item.id)
        return Button { review.set([item], removing: !removing) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Color.clear.frame(height: 88).overlay { Preview(url: item.file.url) }.clipShape(.rect(cornerRadius: 7, style: .continuous)).opacity(removing ? 0.45 : 1)
                    .overlay(alignment: .topTrailing) {
                        if removing { Image(systemName: "trash.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.foam).frame(width: 24, height: 24).background(Theme.ink, in: .circle).padding(6) }
                    }
                Text(item.file.modified.formatted(date: .abbreviated, time: .omitted)).font(Theme.Text.small.weight(.medium)).foregroundStyle(Theme.ink)
                Text("\(item.reason), \(item.file.size.bytes)").font(.system(size: 10.5)).foregroundStyle(Theme.quiet).lineLimit(1)
            }.padding(7).card(11).contentShape(.rect)
        }.buttonStyle(.plain)
        .accessibilityLabel("\(item.file.url.lastPathComponent), \(removing ? "to be removed" : "kept")")
        .contextMenu { Button("Open") { NSWorkspace.shared.open(item.file.url) }; Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.file.url]) } }
    }
}

/// Fills its space with the picture, loaded small and off the main thread.
struct Preview: View {
    let url: URL
    @State private var image: CGImage?
    var body: some View {
        ZStack { Theme.sunkDeep; if let image { Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fill) } }
            .task(id: url) {
                image = await Task.detached {
                    CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 360] as CFDictionary) }
                }.value
            }
    }
}
