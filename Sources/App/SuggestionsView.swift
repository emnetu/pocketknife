import AppKit
import Core
import Registry
import SwiftUI
import UserNotifications

/// Looks now and then for things worth tidying. Off until someone turns it on, silent unless they ask for notifications, and all on this Mac.
@MainActor final class SuggestionModel: ObservableObject {
    static let shared = SuggestionModel()
    @AppStorage("suggest.on", store: Kept.store) var isOn = false
    @AppStorage("suggest.asked", store: Kept.store) var asked = false
    @AppStorage("suggest.notify", store: Kept.store) private(set) var notifies = false
    @AppStorage("suggest.looked", store: Kept.store) private var looked = 0.0
    @AppStorage("suggest.told", store: Kept.store) private var told = 0.0
    @AppStorage("suggest.found", store: Kept.store) private var stored = Data()
    @AppStorage("suggest.hidden", store: Kept.store) private var hidden = Data()
    @Published private(set) var isLooking = false
    private var timer: Timer?
    var folders = (downloads: URL.downloadsDirectory, desktop: URL.desktopDirectory)

    private var quietUntil: [String: Date] { (try? JSONDecoder().decode([String: Date].self, from: hidden)) ?? [:] }
    /// The two that matter most. More would be a to-do list.
    var shown: [Suggestion] {
        guard isOn else { return [] }
        let quiet = quietUntil
        return Array(((try? JSONDecoder().decode([Suggestion].self, from: stored)) ?? []).filter { (quiet[$0.id] ?? .distantPast) < .now }.prefix(2))
    }

    /// Called when the panel opens and once an hour, but really looks at most every six hours.
    func lookIfDue() {
        guard isOn, !isLooking, Date.now.timeIntervalSince1970 - looked > 6 * 3600, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        look()
    }
    func look() {
        guard !isLooking else { return }
        isLooking = true
        let folders = folders
        Task {
            // Behind everything else the Mac is doing.
            if let found = try? await Task.detached(priority: .background, operation: { try await Suggestions.look(downloads: folders.downloads, desktop: folders.desktop) }).value {
                stored = (try? JSONEncoder().encode(found)) ?? Data(); looked = Date.now.timeIntervalSince1970
                tell()
            }
            isLooking = false
        }
    }
    func start() { timer = .scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in MainActor.assumeIsolated { SuggestionModel.shared.lookIfDue() } }; timer?.tolerance = 600 }
    func turn(on: Bool) { asked = true; isOn = on; if on { look() } else { stored = Data(); looked = 0 } }
    /// Not this one again for a month.
    func hide(_ one: Suggestion) { var quiet = quietUntil; quiet[one.id] = .now + 30 * 86_400; hidden = (try? JSONEncoder().encode(quiet)) ?? hidden; objectWillChange.send() }
    func open(_ one: Suggestion, in model: AppModel) { model.attached = one.folder.map { [$0] } ?? []; model.showTool(Tools.find(one.tool)) }

    func notify(_ on: Bool) {
        guard on else { notifies = false; return }
        Task { notifies = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) ?? false }
    }
    /// At most once a week, and only for something of a gigabyte or more.
    private func tell() {
        guard notifies, let first = shown.first, first.bytes >= 1_000_000_000, Date.now.timeIntervalSince1970 - told > 7 * 86_400 else { return }
        told = Date.now.timeIntervalSince1970
        let note = UNMutableNotificationContent(); note.title = first.text; note.body = "Open \(AppInfo.name) from the menu bar to go through them."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "suggestion", content: note, trigger: nil))
    }
}

/// A file that just arrived and what it very likely needs. One click sets that up.
struct StepCard: View {
    let step: NextStep
    @EnvironmentObject var model: AppModel
    @State private var over = false
    @FocusState private var onClose: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        HStack(spacing: 4) {
            Button { model.take(step) } label: {
                HStack(spacing: 12) {
                    Thumbnail(url: step.files[0], size: 40).frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(step.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(step.name).lineLimit(1).truncationMode(.middle).font(.system(size: 11)).foregroundStyle(.secondary)
                        Text(step.why).lineLimit(1).minimumScaleFactor(0.85).font(.system(size: 11)).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(.rect)
            }.buttonStyle(.plain).accessibilityLabel("\(step.title), \(step.name). \(step.why)")
            StepClose(step: step, shows: over || onClose).focused($onClose)
        }.padding(.leading, 12).padding(.trailing, 6).frame(height: 64).card(14, over: over).onHover { over = $0 }.animation(still ? nil : Theme.quick, value: over)
    }
}
/// Never for this file again. It's always there for VoiceOver and the keyboard, and shows under the pointer.
struct StepClose: View {
    let step: NextStep
    var shows = true
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Button { withAnimation(still ? nil : Theme.quick) { Recents.shared.dismiss(step) } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(shows ? AnyShapeStyle(.secondary) : AnyShapeStyle(.clear)).frame(width: 22, height: 22).contentShape(.rect) }
            .buttonStyle(.plain).help("Don’t suggest this for \(step.files.count == 1 ? "this file" : "these files") again").accessibilityLabel("Dismiss \(step.title), \(step.name)")
    }
}
/// Up to three of them on Home, under the newest files.
struct StepRow: View {
    let steps: [NextStep]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Next steps").font(Theme.Text.heading)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 236), spacing: 14)], spacing: 14) { ForEach(steps) { StepCard(step: $0).transition(.opacity) } }
        }
    }
}

/// One or two quiet lines in the menu bar panel. A new file's next step comes before tidying.
struct SuggestionsView: View {
    /// Something more pressing is asking already, so the offer waits.
    var quiet = false
    var steps: [NextStep] = []
    @ObservedObject private var tips = SuggestionModel.shared
    @EnvironmentObject var model: AppModel
    var body: some View {
        let few = Array(steps.prefix(tips.shown.isEmpty ? 2 : 1))
        VStack(alignment: .leading, spacing: 8) {
            ForEach(few) { StepCard(step: $0).transition(.opacity) }
            if !tips.asked, !quiet {
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(AppInfo.name) can tell you here when Downloads or the Desktop fill up.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack { Button("Turn On") { tips.turn(on: true) }; Button("No Thanks") { tips.turn(on: false) } }.controlSize(.small)
                }.padding(.horizontal, 4).frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(tips.shown.prefix(2 - few.count)) { one in
                HStack(spacing: 10) {
                    Button { tips.open(one, in: model) } label: {
                        HStack(spacing: 10) { ToolIcon(id: one.tool, category: .files, size: 28); Text(one.text).font(.system(size: 13, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading) }.contentShape(.rect)
                    }.buttonStyle(.plain).accessibilityLabel(one.text)
                    Button { tips.hide(one) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 20, height: 20).contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(.tertiary).help("Hide for a month").accessibilityLabel("Hide \(one.text)")
                }.padding(.horizontal, 12).padding(.vertical, 10).card()
            }
        }.onAppear { tips.lookIfDue() }.onReceive(NotificationCenter.default.publisher(for: .panelOpened)) { _ in tips.lookIfDue() }
    }
}

/// The same choices, in Settings.
struct SuggestionSettings: View {
    @ObservedObject private var tips = SuggestionModel.shared
    @ObservedObject private var recents = Recents.shared
    var body: some View {
        Toggle("Suggest next steps for new files, on Home and in the menu bar", isOn: Binding { recents.suggests && recents.access != .unasked } set: { recents.suggest($0) })
        Toggle("Suggest things to tidy, in the menu bar", isOn: Binding { tips.isOn } set: { tips.turn(on: $0) })
        if tips.isOn { Toggle("Also send a notification, once a week at most", isOn: Binding { tips.notifies } set: { tips.notify($0) }) }
    }
}
