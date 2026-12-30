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
    /// Paths of files nothing here knows how to get back.
    private(set) var onlyCopies: Set<String> = []
    private var remover = Remover()
    /// Uninstall App has limits of its own, because it moves whole apps.
    var move: (([FoundFile]) async -> Removal)?
    /// The files that left, so lists can drop them. Empty again after Undo.
    var changed: (Set<String>) -> Void = { _ in }

    var total: Int64 { files.reduce(0) { $0 + $1.size } }
    var frees: Int64 { files.reduce(0) { $0 + ($1.hardLinks > 1 ? 0 : $1.frees ?? $1.disk) } }
    var isConfirming: Bool { if case .confirming = step { true } else { false } }

    func ask(_ files: [FoundFile], keeping: [String: String] = [:], onlyCopies: Set<String> = []) {
        guard !files.isEmpty else { return }
        self.onlyCopies = onlyCopies.intersection(files.map(\.path)); self.keeping = keeping
        // Those come first, so they're seen before the button is.
        self.files = files.filter { onlyCopies.contains($0.path) } + files.filter { !onlyCopies.contains($0.path) }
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

extension Int64 { var bytes: String { self == 0 ? "0 KB" : formatted(.byteCount(style: .file)).replacingOccurrences(of: "kB", with: "KB") } }
extension Int { func of(_ one: String) -> String { "\(formatted()) \(self == 1 ? one : one + (one.hasSuffix("s") ? "es" : "s"))" } }

struct ConfirmRemoval: View {
    @ObservedObject var cleanup: Cleanup
    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                Image(nsImage: NSImage(named: NSImage.trashFullName) ?? NSImage()).resizable().frame(width: 60, height: 60).accessibilityHidden(true)
                Text("Move \(cleanup.files.count.of("file")) to the Trash?").font(.system(size: 17, weight: .bold))
                Text("\(cleanup.total.bytes) in all. The space comes back when the Trash is emptied\(cleanup.frees == 0 ? ", though these share storage with other files, so it may be very little" : cleanup.frees < cleanup.total ? ", at least \(cleanup.frees.bytes) of it. Some of these share storage with other files" : "").")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if !cleanup.onlyCopies.isEmpty {
                    Label(cleanup.onlyCopies.count == cleanup.files.count ? (cleanup.files.count == 1 ? "This may be your only copy." : "These may be your only copies.") : "\(cleanup.onlyCopies.count) of these may be your only \(cleanup.onlyCopies.count == 1 ? "copy" : "copies"), listed first.", systemImage: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                }
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(cleanup.files) { file in
                        HStack(spacing: 10) {
                            FileIcon(url: file.url, size: 26)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Text(file.url.place).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                            }
                            Spacer()
                            if cleanup.onlyCopies.contains(file.path) { Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).help("This may be your only copy").accessibilityLabel("May be your only copy") }
                            Text(file.size.bytes).monospacedDigit().foregroundStyle(.secondary)
                        }.padding(.horizontal, 12).padding(.vertical, 6)
                        if file.id != cleanup.files.last?.id { Divider().padding(.leading, 48) }
                    }
                }.padding(.vertical, 4)
            }.frame(height: min(270, Double(cleanup.files.count) * 47 + 8)).card(12)
            HStack(spacing: 10) {
                Button { cleanup.step = .idle } label: { Text("Cancel").frame(maxWidth: .infinity) }.keyboardShortcut(.cancelAction)
                Button { cleanup.confirm() } label: { Text("Move to Trash").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
            }.controlSize(.large)
        }.padding(20).frame(width: 440)
    }
}

/// What happened, with "in Trash" and "freed" kept apart.
struct CleanupResult: View {
    @ObservedObject var cleanup: Cleanup
    @State private var asking = false
    var body: some View {
        switch cleanup.step {
        case .idle, .confirming: EmptyView()
        case .moving: card { ProgressView().controlSize(.small); Text("Moving to the Trash").font(Theme.Text.heading) }
        case .done(let removal):
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    Image(systemName: removal.moved.isEmpty ? "exclamationmark.circle.fill" : "checkmark.circle.fill").font(.system(size: 28)).foregroundStyle(removal.moved.isEmpty ? .orange : .green).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(removal.moved.isEmpty ? "Nothing was moved" : "Moved \(removal.moved.count.of("file")) to the Trash").font(Theme.Text.heading)
                        if !removal.moved.isEmpty { Text("The space comes back once they’re deleted from the Trash.").font(.system(size: 12)).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    figure("In Trash", removal.inTrash.bytes)
                    figure("Freed", Int64(0).bytes)
                }
                ForEach(removal.refused.prefix(4), id: \.path) { item in
                    Text("Left \(URL(fileURLWithPath: item.path).lastPathComponent) alone. \(item.why)").font(.system(size: 11.5)).foregroundStyle(Theme.alert)
                }
                if removal.refused.count > 4 { Text("And \((removal.refused.count - 4).of("other file")) left alone.").font(.system(size: 11.5)).foregroundStyle(Theme.alert) }
                HStack {
                    if !removal.moved.isEmpty {
                        Button { cleanup.undo(removal) } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                        Button("Delete for Good…") { asking = true }
                    }
                    Spacer()
                    close
                }
            }
            .padding(16).card()
            .confirmationDialog("Delete \(removal.moved.count.of("file")) for good?", isPresented: $asking) {
                Button("Delete for Good", role: .destructive) { cleanup.empty(removal) }
            } message: { Text("This can’t be undone. It deletes only the files you just moved, not everything in the Trash.") }
        case .restored(let count, let failed):
            card {
                Image(systemName: failed > 0 ? "exclamationmark.circle.fill" : "arrow.uturn.backward.circle.fill").font(.system(size: 24)).foregroundStyle(failed > 0 ? .orange : .accentColor).accessibilityHidden(true)
                Text("Put back \(count.of("file"))\(failed > 0 ? ". \(failed) couldn’t be put back and may still be in the Trash" : "")").font(Theme.Text.heading); Spacer(); close
            }
        case .emptied(let freed, let left):
            card {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 28)).foregroundStyle(.green).accessibilityHidden(true)
                figure("Freed", freed.bytes)
                if left > 0 { Text("\(left.of("file")) had already left the Trash or couldn’t be deleted.").foregroundStyle(.secondary) }
                Spacer(); close
            }
        }
    }
    private var close: some View { Button("Done") { cleanup.step = .idle } }
    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(value).font(.system(size: 19, weight: .bold, design: .rounded)).monospacedDigit()
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
        }.accessibilityElement(children: .combine)
    }
    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 14) { content() }.frame(maxWidth: .infinity, alignment: .leading).padding(16).card()
    }
}

extension URL {
    /// The folder, the way people say it.
    var place: String {
        #if DEBUG
        if let root = Finders.fixture, path.hasPrefix(root.path) { return "~" + deletingLastPathComponent().path.dropFirst(root.path.count) }
        #endif
        return (deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }
}

/// Asks which folder to look in. Shared by the tools that read the disk.
struct FolderPicker<Scene: View>: View {
    let title: String, note: String
    @ViewBuilder var scene: Scene
    let start: (URL) -> Void
    @State private var targeted = false
    var body: some View {
        Welcome(title: title, note: note) { scene } controls: {
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    place("Home", "house", .homeDirectory)
                    place("Downloads", "arrow.down.circle", .downloadsDirectory)
                    place("Desktop", "menubar.dock.rectangle", .desktopDirectory)
                    Tile(title: "Other…", symbol: "folder.badge.plus") {
                        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true
                        if panel.runModal() == .OK, let url = panel.url { start(url) }
                    }
                }.frame(maxWidth: 480)
                Text("Or drop a folder here.").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(targeted ? Color.accentColor : .clear, lineWidth: 2).padding(10).allowsHitTesting(false) }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { load($0) { if let url = $0.first(where: { FileKind(url: $0) == .folder || $0.hasDirectoryPath }) { start(url) } } }
    }
    private func place(_ name: String, _ symbol: String, _ url: URL) -> some View { Tile(title: name, symbol: symbol) { start(url) } }

    private struct Tile: View {
        let title: String, symbol: String, action: () -> Void
        @State private var over = false
        var body: some View {
            Button(action: action) {
                VStack(spacing: 8) { Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(Color.accentColor).frame(height: 26); Text(title).font(.system(size: 12.5, weight: .medium)) }
                    .frame(maxWidth: .infinity).padding(.vertical, 14).card(14, over: over).contentShape(.rect)
            }.buttonStyle(.plain).onHover { over = $0 }
        }
    }
}

/// Puts a tool's own buttons in the window's toolbar.
struct ToolBar<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    var body: some View { Color.clear.frame(height: 0).toolbar { ToolbarItem { trailing } } }
}
