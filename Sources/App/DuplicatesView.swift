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
    @EnvironmentObject var model: AppModel

    private var freeing: String {
        let total = duplicates.groups.reduce(0) { $0 + $1.frees }
        return total == 0 ? "They share storage, so removing the extras tidies up but frees little." : "Removing the extras frees at least \(total.bytes)."
    }
    var body: some View {
        VStack(spacing: 0) {
            ToolBar(title: tool.name) {
                if duplicates.state == .ready { Button("Look somewhere else") { duplicates.state = .idle }.buttonStyle(MainButton(primary: false)) }
            }
            Group {
                switch duplicates.state {
                case .idle: FolderPicker(tool: tool, title: "Where should I look?", note: "Only files that match byte for byte count. App data, hidden files and files still in iCloud are left out.") { duplicates.scan($0) }
                case .scanning(let what): Scanning(title: what, totals: duplicates.totals) { duplicates.stop() }
                case .failed(let why): VStack(spacing: 10) { Text(why).font(Theme.Text.heading).foregroundStyle(Theme.ink); Button("Try again") { duplicates.state = .idle }.buttonStyle(MainButton()) }.frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ready: results
                }
            }.padding([.horizontal, .bottom], Theme.Space.l)
        }
        .onAppear {
            duplicates.cleanup.changed = { [weak duplicates] in duplicates?.changed($0) }
            if let folder = model.attached.first { model.attached = []; duplicates.scan(folder) }
        }
        .modifier(Confirming(cleanup: duplicates.cleanup))
    }

    private var leftAlone: String {
        "\(duplicates.offLimits == 1 ? "1 copy is" : "\(duplicates.offLimits.formatted()) copies are") in places \(AppInfo.name) leaves alone, such as apps, app data and folders outside your own."
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            CleanupResult(cleanup: duplicates.cleanup)
            if duplicates.groups.isEmpty {
                VStack(spacing: 6) {
                    CutoutView(id: tool.id, color: Theme.color(tool.category), size: 110, surface: Theme.sunk)
                    Text(duplicates.offLimits > 0 ? "Nothing here to tidy" : "No exact copies here").font(Theme.Text.heading).foregroundStyle(Theme.ink)
                    Text(duplicates.offLimits > 0 ? leftAlone : "Checked \(duplicates.totals.files.of("file")).").font(Theme.Text.body).foregroundStyle(Theme.quiet)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).recess()
            } else {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(duplicates.extras.count == 1 ? "1 extra copy" : "\(duplicates.extras.count.formatted()) extra copies") in \(duplicates.groups.count.of("group"))").font(Theme.Text.title).foregroundStyle(Theme.ink)
                        Text("Every file in a group is identical, byte for byte. \(freeing)").font(Theme.Text.body).foregroundStyle(Theme.quiet)
                    }
                    Spacer()
                    Button("Keep one of each") { duplicates.resolve() }.buttonStyle(MainButton())
                }
                ScrollView {
                    LazyVStack(spacing: 10) { ForEach(duplicates.groups) { group in Group_(group: group) { duplicates.keep($0, in: group) } } }.padding(10)
                }.recess()
                if duplicates.offLimits > 0 { Text(leftAlone).font(Theme.Text.small).foregroundStyle(Theme.quiet) }
                if duplicates.skipped > 0 { Text("\(duplicates.skipped.of("item")) couldn’t be read or changed during the scan, so they were left out.").font(Theme.Text.small).foregroundStyle(Theme.quiet) }
            }
        }
    }

    private struct Group_: View {
        let group: DuplicateGroup
        let keep: (String) -> Void
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(group.files.count) copies, \(group.files[0].size.bytes) each").font(Theme.Text.strong).foregroundStyle(Theme.ink)
                    Spacer()
                    if group.sharesStorage { Text("They share storage, so removing them frees \(group.frees == 0 ? "little or nothing" : "less")").font(Theme.Text.small).foregroundStyle(Theme.quiet) }
                }
                ForEach(group.files) { file in
                    let kept = file.path == group.keep
                    HStack(spacing: 10) {
                        FileIcon(url: file.url, size: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.url.lastPathComponent).font(Theme.Text.body.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                            Text(file.url.place).font(Theme.Text.small).foregroundStyle(Theme.quiet).lineLimit(1).truncationMode(.head)
                        }
                        Spacer()
                        if kept {
                            Text(file.path == group.files[0].path ? "Keeping. \(group.reason)" : "Keeping. You chose it.").font(Theme.Text.small.weight(.medium)).foregroundStyle(Theme.ink)
                        } else { Button("Keep this one") { keep(file.path) }.buttonStyle(MainButton(primary: false)) }
                    }.opacity(kept ? 1 : 0.8)
                }
            }.padding(Theme.Space.m).card(11)
        }
    }
}
