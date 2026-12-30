import AppKit
import Combine
import Core
import Registry
import SwiftUI

/// What this Mac's own checks have found, gathered for Home. Nothing here is sent anywhere until someone asks a provider to look.
@MainActor final class Findings: ObservableObject {
    static let shared = Findings()
    let free = CleanUp.shared.free, projects = CleanUp.shared.projects, slow = SlowModel.shared, recents = Recents.shared, login = StartupModel.shared
    @Published private(set) var lookedAt: Date?
    /// The provider that's looking, while it does.
    @Published private(set) var asking: String?
    @Published private(set) var advice: MacAdvice?
    @Published var problem: String?
    private var task: Task<Void, Never>?, watched: [AnyCancellable] = []

    private init() {
        // One thing to watch, whichever part of it changes.
        watched = [free.objectWillChange, projects.objectWillChange, slow.objectWillChange, recents.objectWillChange, login.objectWillChange].map { $0.sink { [weak self] _ in self?.objectWillChange.send() } }
    }

    // MARK: Looking

    /// Files are only looked through once someone has said yes, because macOS asks about each folder the first time.
    var seesFiles: Bool { recents.access == .allowed || recents.access == .unasked && Kept.store.bool(forKey: "cleanUpLooked") }
    var seesProjects: Bool { recents.access != .refused && Kept.store.bool(forKey: "projectsLooked") }
    static var home: URL { Finders.fixture ?? .homeDirectory }

    /// Fills in whatever hasn't been looked at since the app opened, or everything again.
    func look(again: Bool = false) {
        #if DEBUG
        if isStaged { return }
        #endif
        if again || login.report == nil { Task { await login.look() } }
        if again { slow.look() }
        if seesFiles, isIdle(free) || again && !isLookingAtFiles && free.asking == nil { free.start() }
        if seesProjects, projects.state == .idle || again && projects.state == .ready, !projects.isBusy { projects.look(in: Self.home) }
        if again || lookedAt == nil { lookedAt = .now }
    }
    private func isIdle(_ free: FreeUpModel) -> Bool { if case .idle = free.state { true } else { false } }
    /// The one yes that covers files and projects.
    func begin() { recents.allow(); lookForProjects(); look(again: true) }
    func lookForProjects() { Kept.store.set(true, forKey: "projectsLooked"); if projects.state != .ready, !projects.isBusy { projects.look(in: Self.home) } }

    var isLookingAtFiles: Bool { if case .looking = free.state { true } else { false } }
    var isLookingAtProjects: Bool { if case .looking = projects.state { true } else { false } }
    var isLooking: Bool { isLookingAtFiles || isLookingAtProjects || login.report == nil || !slow.isReady }

    // MARK: Asking a provider

    private var files: [Proposal] { if case .ready(let review, _) = free.state { review.visible.flatMap(\.items) } else { [] } }
    /// Everything found, biggest first, as a provider would see it.
    var things: [MacThing] {
        files.sorted { $0.file.size > $1.file.size }.map { MacThing($0.file, note: $0.reason) } + (projects.state == .ready ? projects.shown.map { MacThing($0) } : []) + slow.list.compactMap { MacThing($0) } + (login.report.map { $0.unused + $0.kept } ?? []).map { MacThing($0) }
    }
    /// Only ever from a press.
    func ask(_ provider: AIProvider) {
        guard asking == nil else { return }
        asking = provider.name; problem = nil
        task = Task {
            defer { asking = nil }
            do {
                // Half a list would get half an answer.
                while isLooking { try await Task.sleep(for: .milliseconds(200)) }
                let space = DiskGauge.read(), found = try await MacAdvice.ask(about: things, free: space?.free ?? 0, total: space?.all ?? 0, memoryIsLow: slow.diagnosis.problem == .memory, provider: provider)
                try Task.checkCancellation(); advice = found
            } catch is CancellationError {} catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }
    func stop() { task?.cancel() }
    func forget() { advice = nil; problem = nil }

    /// Suggestions about things that have since gone aren't worth showing.
    var suggestions: [MacAdvice.Suggestion] {
        let now = Set(things.map(\.mark))
        return (advice?.suggestions ?? []).filter { one in !isSettled(one.kind) || one.things.contains { now.contains($0.mark) } }
    }
    private func isSettled(_ kind: MacThing.Kind) -> Bool {
        switch kind { case .file: !isLookingAtFiles && !isIdle(free); case .project: projects.state == .ready; case .program: slow.isReady; case .startup: login.report != nil }
    }

    #if DEBUG
    /// For pictures: made-up findings, so nothing of this Mac's is ever photographed.
    private var isStaged = false
    func stage(advice: MacAdvice? = nil, asking: String? = nil) { isStaged = true; self.advice = advice; self.asking = asking; lookedAt = .now }
    func unstage() { isStaged = false; advice = nil; asking = nil; problem = nil; lookedAt = nil }
    #endif
}
private extension MacThing { var mark: String { "\(kind.rawValue)/\(folder ?? "")/\(name)" } }

/// The top of Home: what's worth doing on this Mac, whether or not an AI is connected.
struct YourMac: View {
    @ObservedObject var found: Findings
    @ObservedObject private var ai = AIModel.shared
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Your Mac").font(Theme.Text.page); Spacer()
                if found.isLooking { ProgressView().controlSize(.small); Text("Looking").foregroundStyle(.secondary) }
                else {
                    if let at = found.lookedAt { TimelineView(.periodic(from: at, by: 60)) { now in Text(now.date.timeIntervalSince(at) < 60 ? "Checked just now" : "Checked \(at.formatted(.relative(presentation: .named)))").foregroundStyle(.secondary) } }
                    Button { found.look(again: true) } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless).help("Look again").accessibilityLabel("Look Again")
                }
            }.font(.system(size: 12))
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if showsSpace { space.frame(maxWidth: .infinity, alignment: .leading); Divider() }
                    // The first seconds after opening, when nothing is known yet.
                    if !showsSpace, !hasRows { quiet(nil, "Looking over this Mac", "What’s running, and what opens when you log in").frame(maxWidth: .infinity, alignment: .leading) }
                    else { VStack(spacing: 2) { rows }.padding(8).frame(maxWidth: .infinity) }
                }.fixedSize(horizontal: false, vertical: true)
                Advice(found: found)
            }.card()
        }
        .onAppear { found.look() }
        .onChange(of: ai.provider?.name) { found.stop(); found.forget() }
        .animation(still ? nil : Theme.quick, value: found.advice).animation(still ? nil : Theme.quick, value: found.asking)
    }

    // MARK: Space

    private var showsSpace: Bool {
        guard found.seesFiles else { return false }
        // Before macOS has let it look in Downloads, finding nothing proves nothing.
        return switch found.free.state { case .nothing, .failed: found.recents.access == .allowed; case .ready(let review, _): found.recents.access == .allowed || review.all > Space.much; default: true }
    }
    @ViewBuilder private var space: some View {
        switch found.free.state {
        case .ready(let review, _): Space(review: review)
        case .idle, .looking: quiet(nil, "Looking for space", "Old downloads, installers and screenshots")
        case .nothing: quiet("checkmark.circle.fill", "Nothing big to clear", "Your large files have all been used lately.")
        case .failed(let why): quiet("exclamationmark.triangle", "Couldn’t look for space", why)
        }
    }
    private func quiet(_ symbol: String?, _ title: String, _ note: String) -> some View { Quiet(symbol: symbol, title: title, note: note) }

    // MARK: Everything else

    /// Whether `rows` has any. What's running always gives one, once it has been looked at twice.
    private var hasRows: Bool { found.slow.isReady || found.projects.state != .idle || found.recents.access == .allowed || found.login.report.map { !($0.unused + $0.kept).isEmpty } == true }
    @ViewBuilder private var rows: some View {
        let slow = found.slow, old = found.projects.shown
        if slow.isReady {
            let left = slow.chosen.filter { $0.group == .leftover }
            let using = "using \(left.reduce(0) { $0 + $1.memory }.bytes) of memory"
            if slow.diagnosis.problem == nil, !left.isEmpty { row("slow-mac", left.count.of("leftover program"), "Still running, \(using)") }
            else if slow.diagnosis.problem == .memory, !left.isEmpty { row("slow-mac", slow.headline, "\(left.count.of("leftover program")) \(left.count == 1 ? "is" : "are") \(using).") }
            else { row("slow-mac", slow.headline, slow.detail ?? "Memory and processor have room to spare.") }
        }
        switch found.projects.state {
        case .looking(let done, let all): row("archive-projects", "Looking for old projects", all > 0 ? "\(done) of \(all) checked" : "Ones you haven’t touched in months", busy: true)
        case .ready where !old.isEmpty: row("archive-projects", old.count.of("old project"), "\(old.reduce(0) { $0 + $1.size }.bytes), untouched for \(ProjectsModel.choices[found.projects.months] ?? "months")")
        case .ready: row("archive-projects", "No old projects", "Everything big has been worked on lately.")
        case .idle where found.recents.access == .allowed: row("archive-projects", "Look for old projects", "macOS may ask about your folders.") { found.lookForProjects() }
        default: EmptyView()
        }
        if let login = found.login.report, case let all = login.unused + login.kept, !all.isEmpty {
            let using = all.reduce(0) { $0 + ($1.memory ?? 0) }
            if login.unused.isEmpty { row("startup-items", all.count.of("login item"), using > 0 ? "Using \(using.bytes) of memory" : "See what starts by itself.") }
            else { row("startup-items", "\(login.unused.count.of("login item")) to review", login.unused.prefix(3).map(\.name).formatted(.list(type: .and)) + (login.unused.count > 3 ? " and more" : "")) }
        }
    }
    private func row(_ id: String, _ title: String, _ note: String, busy: Bool = false, act: (() -> Void)? = nil) -> some View {
        FindingRow(tool: id, title: title, note: note, busy: busy) { if let act { act() } else { model.openTool = Tools.find(id) } }
    }
}

/// The amount Clean Up opens with, and the files themselves, biggest in front.
private struct Space: View {
    @ObservedObject var review: Review
    @EnvironmentObject var model: AppModel
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var still
    static let much: Int64 = 1_000_000_000
    var body: some View {
        let sure = review.total > Self.much
        if sure || review.all > Self.much {
            let files = (sure ? review.picked : review.visible.flatMap(\.items).map(\.file)).sorted { $0.size > $1.size }.prefix(3).map(\.url)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 1) {
                        Amount(bytes: sure ? review.total : review.all, font: .system(size: 34, weight: .bold, design: .rounded))
                        Text(sure ? review.isAsSuggested ? "could go, in \(review.picked.count.of("file")) you can get back" : "picked, in \(review.picked.count.of("file"))" : "to look through, in \(review.count.of("old file"))").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    ZStack { ForEach(Array(files.enumerated().reversed()), id: \.element) { i, url in Thumbnail(url: url, size: 52).frame(width: 56, height: 56).rotationEffect(.degrees([0.0, 9, -9][i] * (over ? 1.4 : 1))).offset(x: [0.0, 28, -28][i] * (over ? 1.12 : 1), y: i == 0 ? 0 : 5) } }
                        .frame(width: 116, height: 70).accessibilityHidden(true)
                }
                Button("See What Could Go") { model.letChoose = false; model.openTool = Tools.find("free-up-space") }.controlSize(.large)
            }.padding(18).contentShape(.rect).onHover { over = $0 }.animation(still ? nil : Theme.quick, value: over)
        } else { Quiet(symbol: "checkmark.circle.fill", title: "Nothing big to clear", note: review.all > 0 ? "Old files add up to only \(review.all.bytes)." : "Your large files have all been used lately.") }
    }
}

/// A finding with nothing to do about it, or one that's still being worked out.
private struct Quiet: View {
    let symbol: String?, title: String, note: String
    var body: some View {
        HStack(spacing: 12) {
            if let symbol { Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(symbol.hasPrefix("check") ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary)).accessibilityHidden(true) } else { ProgressView().controlSize(.small) }
            VStack(alignment: .leading, spacing: 2) { Text(title).font(Theme.Text.heading); Text(note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }.padding(18).accessibilityElement(children: .combine)
    }
}

private struct FindingRow: View {
    let tool: String, title: String, note: String
    var busy = false
    var size: String?
    let act: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: act) {
            HStack(spacing: 12) {
                if let t = Tools.find(tool) { ToolIcon(t, size: 30).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 1) { Text(title).font(Theme.Text.strong).lineLimit(1); Text(note).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                Spacer(minLength: 0)
                if let size { Text(size).monospacedDigit().foregroundStyle(.secondary) }
                if busy { ProgressView().controlSize(.small) } else { Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary).accessibilityHidden(true) }
            }.padding(.horizontal, 10).padding(.vertical, 7).background(over ? AnyShapeStyle(Theme.well) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 9, style: .continuous)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { over = $0 }.accessibilityLabel(title).accessibilityValue([note, size].compactMap { $0 }.joined(separator: ", "))
    }
}

/// The one thing an AI does on Home. What it's sent is said before the press.
private struct Advice: View {
    @ObservedObject var found: Findings
    @ObservedObject private var ai = AIModel.shared
    @EnvironmentObject var model: AppModel
    @AppStorage("home.offersAI", store: Kept.store) private var offers = true
    var body: some View {
        VStack(spacing: 0) {
            if ai.provider != nil || offers { Divider() }
            if let provider = ai.provider {
                if let name = found.asking {
                    strip(ProviderMark(name: name, size: 22), found.isLooking ? "Getting the list ready" : "\(name) is looking over the list", "This can take a minute.") { ProgressView().controlSize(.small); Button("Stop") { found.stop() } }
                } else if let advice = found.advice, advice.by == provider.name { answer(advice, provider) }
                else {
                    strip(ProviderMark(name: provider.name, size: 22), found.problem ?? "Let \(provider.name) look over your Mac", found.problem == nil ? AIUse.overview.sends : "Nothing was changed.") {
                        Button(found.problem == nil ? "Look Over My Mac" : "Try Again") { found.ask(provider) }.main().controlSize(.large)
                    }
                }
            } else if offers {
                strip(Spark(size: 20), "Have an AI look over your Mac", "It suggests what’s most worth doing first.") {
                    ConnectAI(title: "Connect AI…", use: .overview) { if let provider = ai.provider { found.ask(provider) } }.controlSize(.large)
                    Button { offers = false } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Don’t offer this again").accessibilityLabel("Don’t Offer This Again")
                }
            }
        }
    }
    private func strip(_ mark: some View, _ title: String, _ note: String, @ViewBuilder _ buttons: () -> some View) -> some View {
        HStack(spacing: 12) {
            mark.frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) { Text(title).font(Theme.Text.strong); Text(note).font(.system(size: 11.5)).foregroundStyle(.secondary) }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
            Spacer(minLength: 8); buttons()
        }.padding(.horizontal, 18).padding(.vertical, 13)
    }
    @ViewBuilder private func answer(_ advice: MacAdvice, _ provider: AIProvider) -> some View {
        let list = found.suggestions
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                MadeBy(advice.by, "Suggested", strong: true); Spacer()
                Button("Ask Again") { found.ask(provider) }.help(AIUse.overview.sends)
                Button { found.forget() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Close").accessibilityLabel("Close Suggestions")
            }.padding(.horizontal, 10).padding(.bottom, 4)
            if let problem = found.problem { Text(problem).foregroundStyle(Theme.alert).padding(.horizontal, 10) }
            if list.isEmpty { Text(advice.suggestions.isEmpty ? "\(advice.by) found nothing worth doing right now." : "That’s everything on the list done.").foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 6) }
            ForEach(list) { one in
                FindingRow(tool: one.kind.tool, title: one.title, note: one.why, size: one.bytes > 0 ? one.bytes.bytes + ([.program, .startup].contains(one.kind) ? " of memory" : "") : nil) { model.letChoose = false; model.openTool = Tools.find(one.kind.tool) }.help(names(one))
            }
        }.padding(8).padding(.top, 6)
    }
    private func names(_ one: MacAdvice.Suggestion) -> String { one.things.prefix(8).map(\.name).joined(separator: "\n") + (one.things.count > 8 ? "\nand \(one.things.count - 8) more" : "") }
}
