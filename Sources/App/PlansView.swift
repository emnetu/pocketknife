import AppKit
import Core
import Registry
import SwiftUI

/// Cleanups that AI apps have suggested. This is the only place one can be approved, and only by pressing the button under the list.
///
/// A plan is read once and kept. If its file changes afterwards, that changes nothing here, and there's no file, link or message this listens to that means yes.
@MainActor final class PlansModel: ObservableObject {
    static let shared = PlansModel()
    @Published private(set) var waiting: [PlanReview] = []
    /// The one being looked at.
    @Published var open: PlanReview?
    /// Says so under the menu bar icon.
    var tell: ((PlanReview) -> Void)?
    private(set) var plans = Plans(), limits = Limits.standard
    private var known: [UUID: Plan] = [:], done: Set<UUID> = [], watch: PlanWatch?, reading: Task<Void, Never>?

    func start() {
        plans.tidy()
        watch = PlanWatch(plans) { Task { @MainActor in PlansModel.shared.read() } }
        read()
    }
    func use(_ plans: Plans, _ limits: Limits) { watch = nil; self.plans = plans; self.limits = limits; known = [:]; done = []; waiting = []; open = nil }

    func read() {
        let before = reading, plans = plans, limits = limits
        reading = Task {
            await before?.value
            let known = known, done = done
            let found = await Task.detached { plans.waiting().filter { !done.contains($0.id) }.map { PlanReview(known[$0.id] ?? $0, limits: limits) } }.value
            for one in found where self.known[one.id] == nil { self.known[one.id] = one.plan; if !one.files.isEmpty { tell?(one) } }
            // Those with nothing left to move answer themselves.
            for one in found where one.files.isEmpty { finish(one, .init(.moved, left: one.plan.items.count)) }
            waiting = found.filter { !$0.files.isEmpty && !self.done.contains($0.id) }
        }
    }
    func settled() async { await reading?.value }
    /// Looks at the files again, so what's shown is what's there now.
    func review(_ one: PlanReview) {
        let limits = limits
        Task { let fresh = await Task.detached { PlanReview(one.plan, limits: limits) }.value; if !done.contains(one.id), !fresh.files.isEmpty { open = fresh } else { read() } }
    }
    func decline(_ one: PlanReview) { finish(one, .init(.declined)); open = nil }
    func finish(_ one: PlanReview, _ answer: PlanAnswer) { done.insert(one.id); waiting.removeAll { $0.id == one.id }; plans.finish(one.id, answer) }
}

extension PlanReview: Identifiable {
    public var id: UUID { plan.id }
    var title: String { "\(plan.sender) suggests moving \(files.count.of("file")) to the Trash" }
    var size: Int64 { files.reduce(0) { $0 + $1.size } }
}

/// On Home and in the menu bar panel, while one waits.
struct PlanCards: View {
    @ObservedObject var plans = PlansModel.shared
    var compact = false
    var open: (PlanReview) -> Void
    var body: some View {
        ForEach(plans.waiting.prefix(compact ? 2 : 4)) { one in
            HStack(spacing: 12) {
                Image(nsImage: NSImage(named: NSImage.trashEmptyName) ?? NSImage()).resizable().frame(width: compact ? 26 : 34, height: compact ? 26 : 34).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(one.title).font(.system(size: 13, weight: .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text("\(one.size.bytes). Nothing moves until you say so.").font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Button("Review…") { open(one) }.controlSize(compact ? .small : .regular).accessibilityLabel("Review, \(one.title)")
            }.padding(compact ? 10 : 14).card(compact ? 12 : 14)
        }
    }
}

/// The list, and the only button that acts on it.
struct PlanSheet: View {
    let review: PlanReview
    @ObservedObject var plans = PlansModel.shared
    @StateObject private var cleanup = Cleanup()
    @State private var chosen: Set<String>
    @Environment(\.dismiss) private var dismiss
    init(review: PlanReview) { self.review = review; _chosen = State(initialValue: Set(review.keeping.keys)) }

    private var isDeciding: Bool { if case .idle = cleanup.step { true } else { false } }
    private var picked: [FoundFile] { review.files.filter { chosen.contains($0.path) } }
    private var alone: Int { picked.filter { review.keeping[$0.path] == nil }.count }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Image(nsImage: NSImage(named: NSImage.trashEmptyName) ?? NSImage()).resizable().frame(width: 56, height: 56).accessibilityHidden(true)
                Text(review.title).font(.system(size: 17, weight: .bold)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Text("Its reason: “\(review.plan.reason)”").foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            if isDeciding { list; buttons } else {
                CleanupResult(cleanup: cleanup)
                HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).controlSize(.large) }
            }
        }.padding(22).frame(width: 520)
        .interactiveDismissDisabled(!isDeciding)
        .onAppear {
            cleanup.changed = { gone in
                if !gone.isEmpty { plans.finish(review, .init(.moved, moved: gone.count, left: review.plan.items.count - gone.count)) }
                else if case .done(let removal) = cleanup.step, !removal.moved.isEmpty { plans.finish(review, .init(.restored)) }
            }
        }
    }

    private var count: String { chosen.isEmpty ? "Choose what goes" : "\(chosen.count.formatted()) of \(review.files.count.formatted()) chosen, \(picked.reduce(0) { $0 + $1.size }.bytes)" }
    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding { chosen.count == review.files.count } set: { chosen = $0 ? Set(review.files.map(\.path)) : [] }) { Text(count).font(.system(size: 12)).foregroundStyle(.secondary) }
                .accessibilityLabel("All files. \(count)").padding(.leading, 12)
            ScrollView {
                LazyVStack(spacing: 0) { ForEach(review.files) { file in row(file); if file.id != review.files.last?.id { Divider().padding(.leading, 40) } } }.padding(.vertical, 4)
            }.frame(height: min(300, Double(review.files.count) * 58 + 8)).card(12)
            if !review.refused.isEmpty { Text("\(review.refused.count.of("other file")) can’t be removed here, so \(review.refused.count == 1 ? "it isn’t" : "they aren’t") listed.").font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.leading, 12) }
        }
    }
    private func row(_ file: FoundFile) -> some View {
        let kept = review.keeping[file.path]
        return Toggle(isOn: Binding { chosen.contains(file.path) } set: { if $0 { chosen.insert(file.path) } else { chosen.remove(file.path) } }) {
            HStack(spacing: 10) {
                FileIcon(url: file.url, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Text(file.url.place).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    if let kept { Label("Same as \(URL(fileURLWithPath: kept).lastPathComponent) in \(URL(fileURLWithPath: kept).place), which stays", systemImage: "equal.circle.fill").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                    else { Label("May be your only copy", systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).font(.system(size: 11)) }
                }
                Spacer(minLength: 0)
                Text(file.size.bytes).monospacedDigit().foregroundStyle(.secondary)
            }.contentShape(.rect)
        }.padding(.horizontal, 12).padding(.vertical, 6).accessibilityLabel("\(file.url.lastPathComponent) in \(file.url.place), \(file.size.bytes)" + (kept == nil ? ", may be your only copy" : ", an exact copy"))
    }
    private var buttons: some View {
        HStack(spacing: 10) {
            Button("Decline") { plans.decline(review) }.help("Moves nothing and tells the AI app you said no")
            Spacer()
            Button("Not Now") { dismiss() }.keyboardShortcut(.cancelAction)
            // No key presses it, so typing on when this appears can't say yes.
            Button(chosen.isEmpty ? "Move to Trash" : "Move \(chosen.count.formatted()) to Trash") { approve() }.main().disabled(chosen.isEmpty)
        }.controlSize(.large)
    }
    private func approve() {
        cleanup.ask(picked, keeping: review.keeping.filter { chosen.contains($0.key) }, onlyCopies: review.onlyCopies)
        cleanup.confirm()
    }
}
