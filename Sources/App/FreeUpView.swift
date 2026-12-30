import AppKit
import Core
import Registry
import SwiftUI

@MainActor final class FreeUpModel: ObservableObject {
    enum State { case idle, working(String), ready(Review, String), nothing, failed(String) }
    @Published var state = State.idle
    @Published var gigabytes = 25.0
    @AppStorage("aiChoosesFiles") var useAI = true
    private var task: Task<Void, Never>?
    var finder: FileFinder = Finders.standard

    func start() {
        let target = Int64(gigabytes * 1_000_000_000), provider = useAI ? AIModel.shared.provider : nil, finder = finder
        state = .working("Looking through your files")
        task = Task {
            do {
                let all = try await finder.files(for: FileQuery(minMegabytes: 1))
                let candidates = await Task.detached { FreeUp.candidates(all) }.value
                try Task.checkCancellation()
                guard !candidates.isEmpty else { state = .nothing; return }
                var plan = FreeUp.localPlan(candidates, target: target), problem: String?
                if let provider {
                    state = .working("\(provider.name) is choosing")
                    do { plan = try await FreeUp.plan(candidates, target: target, provider: provider) }
                    catch is CancellationError { throw CancellationError() }
                    catch { problem = "\(error.localizedDescription) These were chosen by rules on this Mac instead." }
                }
                try Task.checkCancellation()
                state = .ready(Self.review(plan), problem ?? Self.note(plan))
            } catch is CancellationError { state = .idle }
            catch { state = .failed(error.localizedDescription) }
        }
    }
    func stop() { task?.cancel(); state = .idle }

    static func review(_ plan: FreeUpPlan) -> Review {
        Review([.init(title: "Suggested", items: plan.picked), .init(title: "Worth a look", items: plan.others)], removing: Set(plan.picked.map(\.id)), target: plan.target)
    }
    static func note(_ plan: FreeUpPlan) -> String {
        if plan.reachesTarget { return "Chosen by \(plan.by ?? "rules on this Mac"). Nothing moves until you say so." }
        return plan.picked.isEmpty ? "Nothing here is a safe bet to remove, so nothing is picked. The rest is for you to judge." : "\(plan.total.bytes) is as far as this can safely go. The rest is for you to judge."
    }
}

struct FreeUpView: View {
    let tool: Tool
    @StateObject var free = FreeUpModel()
    @ObservedObject var ai = AIModel.shared
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            ToolBar(title: tool.name) { if case .ready = free.state { Button("Start over") { free.state = .idle }.buttonStyle(MainButton(primary: false)) } }
            Group {
                switch free.state {
                case .idle: picker
                case .working(let what): VStack(spacing: 8) { ProgressView().controlSize(.large); Text(what).font(Theme.Text.heading).foregroundStyle(Theme.ink).padding(.top, 6); Button("Stop") { free.stop() }.buttonStyle(MainButton(primary: false)).padding(.top, 6) }.frame(maxWidth: .infinity, maxHeight: .infinity).recess()
                case .ready(let review, let note): ReviewList(review: review, note: note)
                case .nothing: message("Nothing stands out", "Every big file here has been used lately or lives somewhere \(AppInfo.name) leaves alone.")
                case .failed(let why): message(why, "Nothing was changed.")
                }
            }.padding([.horizontal, .bottom], Theme.Space.l)
        }
    }

    private func message(_ title: String, _ note: String) -> some View {
        VStack(spacing: 8) {
            CutoutView(id: tool.id, color: Theme.color(tool.category), size: 110, surface: Theme.sunk)
            Text(title).font(Theme.Text.heading).foregroundStyle(Theme.ink)
            Text(note).font(Theme.Text.body).foregroundStyle(Theme.quiet).multilineTextAlignment(.center).frame(maxWidth: 420)
            Button("Back") { free.state = .idle }.buttonStyle(MainButton(primary: false)).padding(.top, 6)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).recess()
    }

    private var picker: some View {
        VStack(spacing: Theme.Space.l) {
            CutoutView(id: tool.id, color: Theme.color(tool.category), size: 110, surface: Theme.sunk)
            VStack(spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    TextField("25", value: Binding { free.gigabytes } set: { free.gigabytes = min(2000, max(0.1, $0)) }, format: .number.precision(.fractionLength(0...1)))
                        .textFieldStyle(.plain).font(.system(size: 44, weight: .bold)).monospacedDigit().multilineTextAlignment(.trailing).fixedSize().accessibilityLabel("Gigabytes to free up")
                    Text("GB").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.quiet)
                }.foregroundStyle(Theme.ink)
                if let space = Self.space { Text("\(space.free.bytes) free now, of \(space.all.bytes)").font(Theme.Text.body).foregroundStyle(Theme.quiet) }
            }
            Slider(value: Binding { min(free.gigabytes, 200) } set: { free.gigabytes = $0.rounded() }, in: 1...200).tint(Theme.color(.files)).frame(width: 340).accessibilityLabel("Gigabytes to free up")
            HStack { ForEach([25.0, 50, 100], id: \.self) { size in Button("\(Int(size)) GB") { free.gigabytes = size }.buttonStyle(MainButton(primary: false)) } }
            Button(tool.verb) { free.start() }.buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
            if let provider = ai.provider {
                VStack(spacing: 4) {
                    Toggle("Let \(provider.name) choose", isOn: free.$useAI).toggleStyle(.switch).controlSize(.mini).font(Theme.Text.body).foregroundStyle(Theme.ink)
                    Text(free.useAI ? "It gets the names, folders, sizes and dates of up to 200 files, and nothing inside them." : "Rules on this Mac choose. Nothing is sent.").font(Theme.Text.small).foregroundStyle(Theme.quiet)
                }
            } else { Text("Rules on this Mac choose, and nothing is sent. Connect AI in Settings for a closer look.").font(Theme.Text.small).foregroundStyle(Theme.quiet) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).recess()
    }

    private static var space: (free: Int64, all: Int64)? {
        guard let v = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]), let free = v.volumeAvailableCapacityForImportantUsage, let all = v.volumeTotalCapacity else { return nil }
        return (free, Int64(all))
    }
}
