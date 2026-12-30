import AppKit
import Core
import Registry
import SwiftUI

@MainActor final class DuplicatesModel: ObservableObject {
    enum State: Equatable { case idle, scanning(String), ready, failed(String) }
    @Published var state = State.idle
    @Published var totals = ScanTotals()
    @Published var groups: [DuplicateGroup] = []
    @Published var skipped = 0
    /// Copies that exist but aren't offered, because they're in places this app leaves alone.
    @Published var offLimits = 0
    private var task: Task<Void, Never>?
    private var before: [DuplicateGroup] = []
    let cleanup = Cleanup()

    func scan(_ folder: URL) {
        task?.cancel()
        groups = []; totals = .init(); skipped = 0; offLimits = 0; state = .scanning("Looking through your files")
        task = Task {
            var options = ScanOptions()
            options.smallestFile = 4096; options.skipHidden = true
            options.exclude = [URL.homeDirectory.path + "/Library", URL.homeDirectory.path + "/Applications"]
            var found: [DuplicateGroup] = []
            do {
                for try await event in Disk.scanner.copies(in: [folder], options) {
                    switch event {
                    case .copies(let files):
                        // Only files that may be removed can count as extras.
                        let mine = files.filter { Limits.standard.refusal($0.path) == nil }
                        if mine.count > 1 { found.append(DuplicateGroup(mine)); offLimits += files.count - mine.count } else { offLimits += files.count - 1 }
                    case .stage(let name, _): state = .scanning(name == "compare" ? "Comparing every byte" : "Checking files of the same size")
                    case .progress(let t), .done(let t): totals = t
                    case .skipped: skipped += 1
                    default: break
                    }
                }
                groups = found.sorted { ($0.frees, $0.id) > ($1.frees, $1.id) }
                state = .ready
            } catch is CancellationError { state = .idle }
            catch { state = .failed(error.localizedDescription) }
        }
    }
    func stop() { task?.cancel(); state = .idle }

    var extras: [FoundFile] { groups.flatMap(\.extras) }
    func resolve() {
        before = groups
        var keeping: [String: String] = [:]
        for group in groups { for file in group.extras { keeping[file.path] = group.keep } }
        cleanup.ask(extras, keeping: keeping)
    }
    func changed(_ gone: Set<String>) {
        if gone.isEmpty { groups = before; return }
        groups = groups.compactMap { group in
            let left = group.files.filter { !gone.contains($0.path) }
            return left.count > 1 ? DuplicateGroup(left) : nil
        }
    }
    func keep(_ path: String, in group: DuplicateGroup) {
        if let i = groups.firstIndex(where: { $0.id == group.id }) { groups[i].keep = path }
    }
}

struct DuplicatesView: View {
    let tool: Tool
    @StateObject var duplicates = DuplicatesModel()
    var folder: Binding<URL?> = .constant(nil)
    @EnvironmentObject var model: AppModel

    private var freeing: String {
        let total = duplicates.groups.reduce(0) { $0 + $1.frees }
        return total == 0 ? "They share storage, so removing the extras tidies up but frees little." : "Removing the extras frees at least \(total.bytes)."
    }
    var body: some View {
        Group {
            switch duplicates.state {
            case .idle: FolderPicker(title: "Find exact copies", note: "Only files that match byte for byte count. App data, hidden files and files still in iCloud are left out.") { TwinScene() } start: { folder.wrappedValue = $0; duplicates.scan($0) }
            case .scanning(let what): Working(title: what, note: "\(duplicates.totals.files.of("file")), \(duplicates.totals.disk.bytes)") { duplicates.stop() }
            case .failed(let why): Message(symbol: "exclamationmark.triangle", title: "That didn’t work", note: why, button: "Try Again") { duplicates.state = .idle }
            case .ready: results.toolbar { ToolbarItem { Button { folder.wrappedValue = nil; duplicates.state = .idle } label: { Label("Look Somewhere Else", systemImage: "folder") }.help("Look somewhere else") } }
            }
        }
        .onAppear {
            duplicates.cleanup.changed = { [weak duplicates] in duplicates?.changed($0) }
            if let given = model.attached.first { model.attached = []; folder.wrappedValue = given; duplicates.scan(given) } else if duplicates.state == .idle, let known = folder.wrappedValue { duplicates.scan(known) }
        }
        .modifier(Confirming(cleanup: duplicates.cleanup))
    }

    private var leftAlone: String {
        "\(duplicates.offLimits == 1 ? "1 copy is" : "\(duplicates.offLimits.formatted()) copies are") in places \(AppInfo.name) leaves alone, such as apps, app data and folders outside your own."
    }

    private var results: some View {
        VStack(spacing: 0) {
            CleanupResult(cleanup: duplicates.cleanup).padding(.horizontal, 20).padding(.top, 12)
            if duplicates.groups.isEmpty {
                Message(symbol: "checkmark.circle", title: duplicates.offLimits > 0 ? "Nothing here to tidy" : "No exact copies here", note: duplicates.offLimits > 0 ? leftAlone : "Checked \(duplicates.totals.files.of("file")).")
            } else {
                HStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(duplicates.extras.count == 1 ? "1 extra copy" : "\(duplicates.extras.count.formatted()) extra copies").font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                        Text("Every file in a group is identical, byte for byte. \(freeing)").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Keep One of Each") { duplicates.resolve() }.buttonStyle(.borderedProminent).controlSize(.large)
                }.padding(.horizontal, 24).padding(.vertical, 16)
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(duplicates.groups) { group in Copies(group: group) { duplicates.keep($0, in: group) } }
                        if duplicates.offLimits > 0 { Text(leftAlone) }
                        if duplicates.skipped > 0 { Text("\(duplicates.skipped.of("item")) couldn’t be read or changed during the scan, so they were left out.") }
                    }.font(.system(size: 11.5)).foregroundStyle(.secondary).padding(24)
                }
            }
        }
    }

    /// One file and all its copies: the file on the left, and which copy stays on the right.
    private struct Copies: View {
        let group: DuplicateGroup
        let keep: (String) -> Void
        var body: some View {
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 8) {
                    Thumbnail(url: group.files[0].url, size: 84).frame(width: 96, height: 84)
                    Text("\(group.files[0].size.bytes) each").font(.system(size: 11.5)).foregroundStyle(.secondary).monospacedDigit()
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(group.files) { file in
                        let kept = file.path == group.keep
                        Button { keep(file.path) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: kept ? "checkmark.circle.fill" : "circle").font(.system(size: 17)).foregroundStyle(kept ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(file.url.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                    Text(file.url.place).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                                }
                                Spacer()
                                Text(kept ? (file.path == group.files[0].path ? "Keep. \(group.reason)" : "Keep. You chose it.") : "Extra").font(.system(size: 11.5)).foregroundStyle(kept ? .primary : .secondary)
                            }.padding(.vertical, 8).contentShape(.rect)
                        }.buttonStyle(.plain).help("Keep this one").accessibilityLabel("Keep \(file.url.lastPathComponent) in \(file.url.place)").accessibilityAddTraits(kept ? .isSelected : [])
                        if file.id != group.files.last?.id { Divider().padding(.leading, 28) }
                    }
                    if group.sharesStorage { Text("They share storage, so removing them frees \(group.frees == 0 ? "little or nothing" : "less").").font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 6) }
                }
            }.font(.system(size: 13)).foregroundStyle(.primary).padding(16).card(16)
        }
    }
}
