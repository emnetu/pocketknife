import AppKit
import Core
import Registry
import SwiftUI

@MainActor final class FreeUpModel: ObservableObject {
    enum State { case idle, looking, ready(Review, String), nothing, failed(String) }
    @Published var state = State.idle
    /// The provider that's choosing, while it does.
    @Published var asking: String?
    private var candidates: [(file: FoundFile, score: Double, reason: String)] = []
    private var task: Task<Void, Never>?
    var finder: FileFinder = Finders.standard

    /// Looks by itself. Rules on this Mac do the choosing, and nothing is sent anywhere.
    func start() {
        let finder = finder
        state = .looking
        UserDefaults.standard.set(true, forKey: "cleanUpLooked")
        task = Task {
            do {
                let all = try await finder.files(for: FileQuery(minMegabytes: 1))
                candidates = await Task.detached { FreeUp.candidates(all) }.value
                try Task.checkCancellation()
                guard !candidates.isEmpty else { state = .nothing; return }
                let plan = FreeUp.localPlan(candidates, target: .max)
                state = .ready(Self.review(plan), Self.note(plan))
            } catch is CancellationError { state = .idle }
            catch { state = .failed(error.localizedDescription) }
        }
    }
    /// Home shows the same number this opens with, but only looks once someone has looked here themselves.
    func startAgain() { if case .idle = state, UserDefaults.standard.bool(forKey: "cleanUpLooked"), Recents.shared.access == .allowed { start() } }
    /// Only when someone asks for it.
    func choose(with provider: AIProvider, from review: Review) {
        let target = review.total > 0 ? review.total : review.all / 2
        asking = provider.name
        task = Task {
            defer { asking = nil }
            do {
                let plan = try await FreeUp.plan(candidates, target: target, provider: provider)
                try Task.checkCancellation(); state = .ready(Self.review(plan), Self.note(plan))
            } catch is CancellationError {} catch { state = .ready(review, "\(error.localizedDescription) The list is as it was.") }
        }
    }
    func stop() { task?.cancel(); if asking == nil { state = .idle }; asking = nil }

    static func review(_ plan: FreeUpPlan) -> Review {
        let all = plan.picked + plan.others
        func kind(_ item: Proposal) -> String {
            let kinds = FileQuery.kinds(of: item.file.path)
            if item.sure { return plan.by != nil ? "Suggested" : kinds.contains(.installer) ? "Installers" : "Already unpacked" }
            return item.reason.hasPrefix("A screenshot") ? "Old screenshots" : kinds.contains(.video) ? "Videos" : item.file.path.contains("/Downloads/") ? "Old downloads" : "Not opened in a long time"
        }
        let titles = ["Suggested", "Installers", "Already unpacked", "Old downloads", "Videos", "Old screenshots", "Not opened in a long time"]
        return Review(titles.map { title in .init(title: title, items: all.filter { kind($0) == title }.sorted { $0.file.size > $1.file.size }) }, removing: Set(plan.picked.map(\.id)), target: plan.target, recoverable: plan.by == nil)
    }
    static func note(_ plan: FreeUpPlan) -> String {
        plan.picked.isEmpty ? "Nothing here can simply be downloaded again, so nothing is picked. Tick what you don’t need." : plan.by.map { "Picked by \($0). Nothing moves until you confirm the list." } ?? "Only things you can get back are picked, such as installers. Tick anything else you don’t need."
    }
}

struct FreeUpView: View {
    let tool: Tool
    @StateObject var free = FreeUpModel()
    @ObservedObject var ai = AIModel.shared
    @ObservedObject private var recents = Recents.shared
    @EnvironmentObject private var model: AppModel
    /// The button on Home was for this one visit. It never carries over, since it sends file names to a provider.
    @State private var wanted = false
    @ObservedObject private var also = AlsoUsing.shared

    var body: some View {
        Group {
            switch free.state {
            case .idle:
                Welcome(title: "See what could go", note: "Finds installers, old downloads and big files you’ve stopped opening. macOS may ask about a few folders first. It all happens on this Mac.") { SweepScene() } controls: {
                    Button { recents.allow(); free.start() } label: { Text("Take a Look").padding(.horizontal, 20) }.buttonStyle(.borderedProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction)
                }
            case .looking: Working(title: "Looking through your files") { free.stop() }
            case .ready(let review, let note):
                ReviewList(review: review, note: note, chosen: note.hasPrefix("Picked by"), also: also.items) { chooser(review) }.task { also.look() }
                    .onChange(of: wanted, initial: true) { if wanted, let provider = ai.provider { free.choose(with: provider, from: review) }; wanted = false }
                    .toolbar { ToolbarItem { Button { free.start() } label: { Label("Look Again", systemImage: "arrow.clockwise") }.help("Look again") } }
            case .nothing:
                VStack(spacing: 0) {
                    Message(symbol: "checkmark.circle", title: "Nothing stands out", note: "Every big file here has been used lately or lives somewhere \(AppInfo.name) leaves alone.", button: "Look Again") { free.start() }.frame(maxHeight: also.items.isEmpty ? .infinity : 260)
                    if !also.items.isEmpty { List { Elsewhere(items: also.items) }.listStyle(.inset).scrollContentBackground(.hidden) }
                }.task { also.look() }
            case .failed(let why): Message(symbol: "exclamationmark.triangle", title: "That didn’t work", note: "\(why) Nothing was changed.", button: "Try Again") { free.start() }
            }
        }
        .onDisappear { wanted = false }
        // Once someone has let the app look at their files, it opens with the answer.
        .onAppear { wanted = model.letChoose; model.letChoose = false; if case .idle = free.state, recents.access != .unasked { free.start() } }
    }

    @ViewBuilder private func chooser(_ review: Review) -> some View {
        if let name = free.asking { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("\(name) is choosing").foregroundStyle(.secondary); Button("Stop") { free.stop() } } }
        else if let provider = ai.provider {
            Button { free.choose(with: provider, from: review) } label: { Label { Text("Let \(provider.name) Choose") } icon: { Spark(size: 13).accessibilityHidden(true) } }.controlSize(.extraLarge)
                .help("Sends the names, folders, sizes and dates of up to 200 files to \(provider.name), and nothing inside them.")
        } else { AISettingsLink(title: "Let AI Choose…", primary: false, sparkle: true).controlSize(.extraLarge).help("Connect Claude, ChatGPT or Copilot first") }
    }
}

/// Big things another app looks after. They're measured where that's allowed, never touched, and each opens the app that can clear it.
@MainActor final class AlsoUsing: ObservableObject {
    struct Item: Identifiable, Equatable { let name: String, note: String, size: Int64?, button: String, app: URL?, open: URL; var id: String { name } }
    static let shared = AlsoUsing()
    @Published var items: [Item] = []
    private var looked = false
    func look() {
        guard !looked, Finders.fixture == nil else { return }
        looked = true
        func app(_ id: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }
        let home = URL.homeDirectory, xcode = app("com.apple.dt.Xcode"), docker = app("com.docker.docker")
        Task {
            let builds = home.appending(path: "Library/Developer/Xcode/DerivedData"), phones = home.appending(path: "Library/Developer/CoreSimulator/Devices"), caches = home.appending(path: "Library/Caches")
            let (b, p, c) = await Task.detached(priority: .utility) { (Self.size(builds), Self.size(phones), Self.size(caches)) }.value
            var found: [Item] = []
            if let xcode, b + p > 500_000_000 { found.append(.init(name: "Xcode", note: "Build files and simulators. Clear them in Xcode’s settings.", size: b + p, button: "Open Xcode", app: xcode, open: xcode)) }
            // Docker's disk belongs to Docker, and even asking its size would bring up a permission question.
            if let docker { found.append(.init(name: "Docker", note: "Keeps its images in one large file. Its own settings show how much.", size: nil, button: "Open Docker", app: docker, open: docker)) }
            if c > 500_000_000 { found.append(.init(name: "App caches", note: "Apps make these again by themselves, and macOS clears them when it needs room.", size: c, button: "Show in Finder", app: nil, open: caches)) }
            found.append(.init(name: "Trash", note: "Still takes up room until you empty it.", size: nil, button: "Open Trash", app: nil, open: home.appending(path: ".Trash")))
            items = found.sorted { ($0.size ?? 0) > ($1.size ?? 0) }
        }
    }
    nonisolated private static func size(_ folder: URL) -> Int64 {
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey], options: [], errorHandler: { _, _ in true }) else { return 0 }
        var sum: Int64 = 0
        for case let url as URL in all { sum += Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0) }
        return sum
    }
}
