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
                // A screenshot can't be got back, so none is picked for anyone.
                review = Review([], removing: [])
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
        Group {
            switch sweep.state {
            case .idle:
                Welcome(title: "Clear out old screenshots", note: "Finds them across your Mac and sorts them by age and what they were for. It all happens on this Mac.") { SweepScene() } controls: {
                    Button { sweep.start() } label: { Text(tool.verb.titled).padding(.horizontal, 20) }.buttonStyle(.borderedProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction)
                }
            case .looking: Working(title: "Looking for screenshots") { sweep.stop() }
            case .reading(let done, let all): Working(title: "Sorting your screenshots", note: "\(done.formatted()) of \(all.formatted())", part: Double(done) / Double(max(all, 1))) { sweep.stop() }
            case .ready:
                SweepGrid(review: sweep.review).toolbar {
                    ToolbarItem { Picker("Group by", selection: $sweep.byPurpose) { Text("Age").tag(false); Text("Purpose").tag(true) }.pickerStyle(.segmented) }
                }
            case .nothing: Message(symbol: "camera.viewfinder", title: "No screenshots found", note: "Either there aren’t any, or Spotlight is still catching up.", button: "Look Again") { sweep.start() }
            case .failed(let why): Message(symbol: "exclamationmark.triangle", title: "That didn’t work", note: "\(why) Nothing was changed.", button: "Try Again") { sweep.start() }
            }
        }
        .onAppear { if case .idle = sweep.state, Recents.shared.access != .unasked { sweep.start() } }
    }
}

struct SweepGrid: View {
    @ObservedObject var review: Review
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        VStack(spacing: 0) {
            CleanupResult(cleanup: review.cleanup).padding(.horizontal, 20).padding(.top, 12)
            if review.visible.isEmpty { Message(symbol: "checkmark.circle", title: "All clear") }
            else {
                let old = review.visible.flatMap(\.items).filter(\.sure)
                ReviewHeader(review: review, note: "Nothing goes until you pick it. Pick Old Ones takes everything over six months old, except receipts and bookings.") {
                    Button("Pick Old Ones") { review.set(old, removing: true) }.controlSize(.extraLarge).disabled(old.allSatisfy { review.removing.contains($0.id) })
                }
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(review.visible) { section in
                            SectionHeader(review: review, section: section).padding(.top, 8)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 16) { ForEach(section.items) { shot($0) } }
                        }
                    }.padding(.horizontal, 24).padding(.bottom, 24)
                }
            }
        }.modifier(Confirming(cleanup: review.cleanup))
    }
    private func shot(_ item: Proposal) -> some View {
        let removing = review.removing.contains(item.id), shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { review.set([item], removing: !removing) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear.frame(height: 100).overlay { Preview(url: item.file.url).opacity(removing ? 0.5 : 1) }.clipShape(shape)
                    .overlay { shape.strokeBorder(Theme.edge) }
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "trash.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).frame(width: 25, height: 25).background(Theme.alert.gradient, in: .circle).overlay(Circle().strokeBorder(.white, lineWidth: 1.5)).padding(6)
                            .scaleEffect(removing ? 1 : 0.4).opacity(removing ? 1 : 0)
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.file.modified.formatted(date: .abbreviated, time: .omitted)).font(.system(size: 12, weight: .medium))
                    Text("\(item.reason), \(item.file.size.bytes)").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }.padding(.horizontal, 2)
            }.contentShape(.rect)
        }.buttonStyle(.plain).animation(still ? nil : Theme.quick, value: removing)
        .accessibilityLabel("\(item.file.url.lastPathComponent), \(removing ? "to be removed" : "kept")")
        .contextMenu { Button("Open") { NSWorkspace.shared.open(item.file.url) }; Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.file.url]) } }
    }
}

/// Fills its space with the picture, loaded small and off the main thread.
struct Preview: View {
    let url: URL
    @State private var image: CGImage?
    var body: some View {
        ZStack { Theme.well; if let image { Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fill) } }
            .task(id: url) {
                image = await Task.detached {
                    CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 360] as CFDictionary) }
                }.value
            }
    }
}
