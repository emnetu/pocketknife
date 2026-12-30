import AppKit
import Core
import Registry
import SwiftUI

/// The only road to the Trash: see the list, confirm it, get a result with Undo. Every tool that removes files uses it.
@MainActor final class Cleanup: ObservableObject {
    enum Step { case idle, confirming, moving, done(Removal), restored(Int, failed: Int), emptied(Int64, left: Int) }
    @Published var step = Step.idle
    private(set) var files: [FoundFile] = []
    private(set) var keeping: [String: String] = [:]
    private var remover = Remover()
    /// Uninstall App has limits of its own, because it moves whole apps.
    var move: (([FoundFile]) async -> Removal)?
    /// The files that left, so lists can drop them. Empty again after Undo.
    var changed: (Set<String>) -> Void = { _ in }

    var total: Int64 { files.reduce(0) { $0 + $1.size } }
    var frees: Int64 { files.reduce(0) { $0 + ($1.hardLinks > 1 ? 0 : $1.frees ?? $1.disk) } }
    var isConfirming: Bool { if case .confirming = step { true } else { false } }

    func ask(_ files: [FoundFile], keeping: [String: String] = [:]) {
        guard !files.isEmpty else { return }
        self.files = files; self.keeping = keeping
        step = .confirming
    }
    func confirm() {
        step = .moving
        Task {
            let removal = if let move { await move(files) } else { await remover.trash(files, keeping: keeping) }
            changed(Set(removal.moved.map(\.original.path)))
            step = .done(removal)
        }
    }
    func undo(_ removal: Removal) {
        let back = remover.restore(removal)
        changed([])
        step = .restored(back.restored.count, failed: back.failed.count)
    }
    func empty(_ removal: Removal) {
        let done = remover.emptyFromTrash(removal)
        step = .emptied(done.freed, left: done.left)
    }
}

extension Int64 { var bytes: String { self == 0 ? "0 KB" : formatted(.byteCount(style: .file)) } }
extension Int { func of(_ one: String) -> String { "\(formatted()) \(self == 1 ? one : one + "s")" } }

struct ConfirmRemoval: View {
    @ObservedObject var cleanup: Cleanup
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text("Move \(cleanup.files.count.of("file")) to the Trash?").font(Theme.Text.title).foregroundStyle(Theme.ink)
            Text("\(cleanup.total.bytes) in all. The space comes back when the Trash is emptied\(cleanup.frees == 0 ? ", though these share storage with other files, so it may be very little" : cleanup.frees < cleanup.total ? ", at least \(cleanup.frees.bytes) of it. Some of these share storage with other files" : "").")
                .font(Theme.Text.body).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(cleanup.files) { file in
                        HStack(spacing: 10) {
                            FileIcon(url: file.url, size: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(file.url.lastPathComponent).font(Theme.Text.body.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                                Text(file.url.place).font(Theme.Text.small).foregroundStyle(Theme.quiet).lineLimit(1).truncationMode(.head)
                            }
                            Spacer()
                            Text(file.size.bytes).font(Theme.Text.body).monospacedDigit().foregroundStyle(Theme.ink)
                        }.padding(.horizontal, 10).padding(.vertical, 5)
                    }
                }.padding(.vertical, 6)
            }.frame(height: 260).recess()
            HStack {
                Spacer()
                Button("Cancel") { cleanup.step = .idle }.buttonStyle(MainButton(primary: false)).keyboardShortcut(.cancelAction)
                Button("Move to Trash") { cleanup.confirm() }.buttonStyle(MainButton())
            }
        }.padding(Theme.Space.l).frame(width: 480).background(Theme.foam)
    }
}

/// What happened, with "in Trash" and "freed" kept apart.
struct CleanupResult: View {
    @ObservedObject var cleanup: Cleanup
    @State private var asking = false
    var body: some View {
        switch cleanup.step {
        case .idle, .confirming: EmptyView()
        case .moving: card { Text("Moving to the Trash").font(Theme.Text.heading); ProgressView().controlSize(.small) }
        case .done(let removal):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: Theme.Space.xl) {
                    figure("In Trash", removal.inTrash.bytes)
                    figure("Freed", Int64(0).bytes)
                    Spacer()
                    if !removal.moved.isEmpty {
                        Button("Undo") { cleanup.undo(removal) }.buttonStyle(MainButton())
                        Button("Delete for good") { asking = true }.buttonStyle(MainButton(primary: false))
                    }
                    close
                }
                Text(removal.moved.isEmpty ? "Nothing was moved." : "Moved \(removal.moved.count.of("file")). The space comes back once they’re deleted from the Trash.").font(Theme.Text.body).foregroundStyle(Theme.quiet)
                ForEach(removal.refused.prefix(4), id: \.path) { item in
                    Text("Left \(URL(fileURLWithPath: item.path).lastPathComponent) alone. \(item.why)").font(Theme.Text.small).foregroundStyle(Theme.alert)
                }
                if removal.refused.count > 4 { Text("And \((removal.refused.count - 4).of("other file")) left alone.").font(Theme.Text.small).foregroundStyle(Theme.alert) }
            }
            .padding(Theme.Space.l).card()
            .confirmationDialog("Delete \(removal.moved.count.of("file")) for good?", isPresented: $asking) {
                Button("Delete for Good", role: .destructive) { cleanup.empty(removal) }
            } message: { Text("This can’t be undone. It deletes only the files you just moved, not everything in the Trash.") }
        case .restored(let count, let failed):
            card { Text("Put back \(count.of("file"))\(failed > 0 ? ". \(failed) couldn’t be put back and may still be in the Trash" : "")").font(Theme.Text.heading); Spacer(); close }
        case .emptied(let freed, let left):
            card {
                figure("Freed", freed.bytes)
                if left > 0 { Text("\(left.of("file")) had already left the Trash or couldn’t be deleted.").font(Theme.Text.body).foregroundStyle(Theme.quiet) }
                Spacer(); close
            }
        }
    }
    private var close: some View { Button("Done") { cleanup.step = .idle }.buttonStyle(MainButton(primary: false)) }
    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(Theme.Text.small).foregroundStyle(Theme.quiet)
            Text(value).font(.system(size: 20, weight: .bold)).monospacedDigit().foregroundStyle(Theme.ink)
        }.accessibilityElement(children: .combine)
    }
    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: Theme.Space.m) { content() }.foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.l).card()
    }
}

extension URL {
    /// The folder, the way people say it.
    var place: String { (deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
}

/// Asks which folder to look in. Shared by the tools that read the disk.
struct FolderPicker: View {
    let tool: Tool
    let title: String, note: String
    let start: (URL) -> Void
    @State private var targeted = false
    var body: some View {
        VStack(spacing: 6) {
            CutoutView(id: tool.id, color: Theme.color(tool.category), size: 132, surface: Theme.sunk)
            Text(title).font(Theme.Text.heading).foregroundStyle(Theme.ink)
            Text(note).font(Theme.Text.body).foregroundStyle(Theme.quiet).multilineTextAlignment(.center).frame(maxWidth: 400)
            HStack {
                Button("Home folder") { start(.homeDirectory) }.buttonStyle(MainButton())
                Button("Downloads") { start(.downloadsDirectory) }.buttonStyle(MainButton(primary: false))
                Button("Choose folder") {
                    let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true
                    if panel.runModal() == .OK, let url = panel.url { start(url) }
                }.buttonStyle(MainButton(primary: false))
            }.padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).recess(active: targeted)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { load($0) { if let url = $0.first(where: { FileKind(url: $0) == .folder || $0.hasDirectoryPath }) { start(url) } } }
    }
}

struct Scanning: View {
    let title: String
    let totals: ScanTotals
    let cancel: () -> Void
    var body: some View {
        VStack(spacing: 8) {
            ProgressView().controlSize(.large)
            Text(title).font(Theme.Text.heading).foregroundStyle(Theme.ink).padding(.top, 6)
            Text("\(totals.files.of("file")), \(totals.disk.bytes)").font(Theme.Text.body).monospacedDigit().foregroundStyle(Theme.quiet)
            Button("Stop", action: cancel).buttonStyle(MainButton(primary: false)).padding(.top, 6)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).recess()
    }
}

/// The bar at the top of a tool that fills the window.
struct ToolBar<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    @EnvironmentObject var model: AppModel
    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Spacer().frame(width: 56)
            Button { model.openTool = nil } label: { Image(systemName: "chevron.left").font(Theme.Text.strong).foregroundStyle(Theme.ink).frame(width: 28, height: 28).contentShape(.rect) }
                .buttonStyle(.plain).help("All tools").accessibilityLabel("All tools")
            Text(title).font(Theme.Text.heading).foregroundStyle(Theme.ink)
            Spacer()
            trailing
        }.padding(.horizontal, Theme.Space.l).frame(height: 52)
    }
}
