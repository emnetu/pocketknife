import AppKit
import Core
import Registry
import SwiftUI

@MainActor final class StorageModel: ObservableObject {
    struct Node: Identifiable, Equatable {
        enum Kind: Equatable { case folder, package, file(FoundFile), rest(Int) }
        let path: String, size: Int64, kind: Kind
        var id: String { path }
        var name: String { if case .rest = kind { "Smaller items" } else { (path as NSString).lastPathComponent } }
        var color: Color {
            switch kind {
            case .folder, .rest: Theme.quiet.opacity(0.45)
            case .package: Theme.color(.files)
            case .file(let file):
                switch FileKind(url: file.url) {
                case .video: Theme.color(.video)
                case .audio: Theme.color(.audio)
                case .image: Theme.color(.images)
                case .pdf, .document, .office: Theme.color(.docs)
                case .archive, .subtitle, .folder, .other: Theme.color(.files)
                }
            }
        }
    }
    enum State: Equatable { case idle, scanning, ready, failed(String) }

    @Published var state = State.idle
    @Published var totals = ScanTotals()
    @Published var here = ""
    @Published var chosen: Node?
    @Published private(set) var children: [String: [Node]] = [:]
    private var tints: [String: Color] = [:]
    /// A folder takes the colour of the biggest thing in it, however deep.
    func tint(_ node: Node) -> Color {
        guard node.kind == .folder else { return node.color }
        if let known = tints[node.path] { return known }
        let color = children[node.path]?.first.map(tint) ?? node.color
        tints[node.path] = color
        return color
    }
    private(set) var root = "", noPermission = 0
    private var task: Task<Void, Never>?
    let cleanup = Cleanup()

    func scan(_ folder: URL) {
        task?.cancel()
        root = folder.path; here = root; chosen = nil; children = [:]; totals = .init(); noPermission = 0; state = .scanning
        task = Task {
            // Collected off to the side, so the window redraws for progress and not for every file.
            var nodes: [String: [Node]] = [:]
            var sizes: [String: Int64] = [:]
            do {
                for try await event in Disk.scanner.scan([folder], ScanOptions()) {
                    switch event {
                    case .file(let file): nodes[Self.parent(file.path), default: []].append(.init(path: file.path, size: file.disk, kind: .file(file)))
                    case .folder(let f):
                        sizes[f.path] = f.disk
                        if f.path != root { nodes[Self.parent(f.path), default: []].append(.init(path: f.path, size: f.disk, kind: f.isPackage ? .package : .folder)) }
                    case .progress(let t), .done(let t): totals = t
                    case .skipped(_, let why): if why == "permission" { noPermission += 1 }
                    default: break
                    }
                }
                for (path, size) in sizes {
                    let listed = nodes[path, default: []].reduce(0) { $0 + $1.size }
                    if size - listed > 1 << 20 { nodes[path, default: []].append(.init(path: path + "/\u{0}rest", size: size - listed, kind: .rest(0))) }
                }
                children = nodes.mapValues { $0.sorted { $0.size > $1.size } }
                tints = [:]
                state = .ready
            } catch is CancellationError { state = .idle }
            catch { state = .failed(error.localizedDescription) }
        }
    }
    func stop() { task?.cancel(); state = .idle }

    func drop(_ paths: Set<String>) {
        for path in paths { children[Self.parent(path)]?.removeAll { $0.path == path } }
        chosen = nil
    }
    static func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
    /// From where the scan began down to here.
    var trail: [String] {
        var parts = [here]
        while parts[0] != root, parts[0].count > root.count { parts.insert(Self.parent(parts[0]), at: 0) }
        return parts
    }
}

struct StorageView: View {
    let tool: Tool
    @StateObject var storage = StorageModel()
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            ToolBar(title: tool.name) {
                if storage.state == .ready { Button("Look somewhere else") { storage.state = .idle }.buttonStyle(MainButton(primary: false)) }
            }
            Group {
                switch storage.state {
                case .idle: FolderPicker(tool: tool, title: "Where should I look?", note: "macOS may ask before it opens some folders. Files stay on this Mac, and iCloud files aren’t downloaded.") { storage.scan($0) }
                case .scanning: Scanning(title: "Measuring", totals: storage.totals) { storage.stop() }
                case .failed(let why): VStack(spacing: 10) { Text(why).font(Theme.Text.heading).foregroundStyle(Theme.ink); Button("Try again") { storage.state = .idle }.buttonStyle(MainButton()) }.frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ready: map
                }
            }.padding([.horizontal, .bottom], Theme.Space.l)
        }
        .onAppear {
            storage.cleanup.changed = { [weak storage] in storage?.drop($0) }
            if let folder = model.attached.first { model.attached = []; storage.scan(folder) }
        }
        .modifier(Confirming(cleanup: storage.cleanup))
    }

    private var map: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            CleanupResult(cleanup: storage.cleanup)
            HStack(spacing: 6) {
                ForEach(Array(storage.trail.enumerated()), id: \.element) { i, path in
                    if i > 0 { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.quiet) }
                    Button((path as NSString).lastPathComponent) { storage.here = path; storage.chosen = nil }.buttonStyle(.plain)
                        .font(i == storage.trail.count - 1 ? Theme.Text.strong : Theme.Text.body).foregroundStyle(Theme.ink)
                }
                Spacer()
                Text(nodes.reduce(0) { $0 + $1.size }.bytes).font(Theme.Text.strong).monospacedDigit().foregroundStyle(Theme.ink)
            }
            GeometryReader { space in
                let shown = Array(nodes.prefix(40))
                let frames = Treemap.layout(shown.map { Double($0.size) }, in: CGRect(origin: .zero, size: space.size).insetBy(dx: 6, dy: 6))
                ZStack(alignment: .topLeading) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, node in
                        Cell(node: node, inside: (storage.children[node.path] ?? []).prefix(24).map { ($0.size, storage.tint($0)) }, size: frames[i].size, chosen: storage.chosen == node) { press(node) }
                            .frame(width: max(0, frames[i].width - 4), height: max(0, frames[i].height - 4))
                            .offset(x: frames[i].minX + 2, y: frames[i].minY + 2)
                    }
                }
            }.recess()
            detail
        }
    }

    private var nodes: [StorageModel.Node] { storage.children[storage.here] ?? [] }

    private func press(_ node: StorageModel.Node) {
        if node.kind == .folder, storage.children[node.path] != nil { storage.here = node.path; storage.chosen = nil } else { storage.chosen = node }
    }

    private var detail: some View {
        HStack(spacing: Theme.Space.m) {
            if let node = storage.chosen {
                VStack(alignment: .leading, spacing: 2) {
                    Text(node.name).font(Theme.Text.strong).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                    Text(about(node)).font(Theme.Text.small).foregroundStyle(Theme.quiet)
                }
                Spacer()
                if case .rest = node.kind {} else { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)]) }.buttonStyle(MainButton(primary: false)) }
                if case .file(let file) = node.kind, Limits.standard.refusal(file.path) == nil { Button("Move to Trash") { storage.cleanup.ask([file]) }.buttonStyle(MainButton()) }
            } else {
                Text(storage.noPermission > 0 ? "macOS kept \(storage.noPermission.of("folder")) private, so they aren’t counted." : "Click a folder to look inside, or a file to see what it is.").font(Theme.Text.body).foregroundStyle(Theme.quiet)
                Spacer()
            }
        }.frame(height: 34)
    }

    private func about(_ node: StorageModel.Node) -> String {
        switch node.kind {
        case .file(let file):
            let opened = "\(node.size.bytes), last opened \(file.opened.formatted(date: .abbreviated, time: .omitted))"
            return file.inCloud ? "In iCloud, not downloaded. It takes up no space here." : opened
        case .package: return "\(node.size.bytes). Its contents belong to an app, so they’re shown as one item."
        case .rest: return "\(node.size.bytes) in items under 1 MB each."
        case .folder: return node.size.bytes
        }
    }

    private struct Cell: View {
        let node: StorageModel.Node, inside: [(size: Int64, color: Color)], size: CGSize, chosen: Bool
        let action: () -> Void
        var body: some View {
            Button(action: action) {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(node.kind == .folder ? Theme.raised : node.color)
                    if node.kind == .folder { preview }
                    if size.width > 64, size.height > 34 {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(node.name).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                            if size.height > 48 { Text(node.size.bytes).font(.system(size: 10.5)).monospacedDigit().opacity(0.8) }
                        }.foregroundStyle(isPlain ? Theme.ink : Color.black.opacity(0.85)).padding(7)
                    }
                    RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(chosen ? Theme.ink : Theme.edge, lineWidth: chosen ? 2.5 : 1)
                }.contentShape(.rect)
            }.buttonStyle(.plain).help("\(node.name), \(node.size.bytes)").accessibilityLabel("\(node.name), \(node.size.bytes)")
        }
        private var isPlain: Bool { if case .rest = node.kind { true } else { node.kind == .folder } }
        /// What's inside, one level down, as unlabelled blocks of colour.
        private var preview: some View {
            Canvas { context, area in
                // Beside the label when the block is short, below it when there's room, alone when there's no label.
                let labelled = area.width > 64 && area.height > 34, short = area.height < 80
                let left: Double = labelled && short ? min(110, area.width * 0.6) : 6
                let top: Double = labelled && !short ? 38 : 6
                guard area.width - left > 14, area.height - top > 12 else { return }
                let room = CGRect(x: left, y: top, width: area.width - left - 6, height: area.height - top - 6)
                for (block, frame) in zip(inside, Treemap.layout(inside.map { Double($0.size) }, in: room)) where frame.width > 3 && frame.height > 3 {
                    context.fill(Path(roundedRect: frame.insetBy(dx: 1, dy: 1), cornerRadius: 3), with: .color(block.color))
                }
            }
        }
    }
}

struct Confirming: ViewModifier {
    @ObservedObject var cleanup: Cleanup
    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding { cleanup.isConfirming } set: { if !$0, cleanup.isConfirming { cleanup.step = .idle } }) { ConfirmRemoval(cleanup: cleanup) }
    }
}

enum Treemap {
    /// Squarified: blocks as close to square as they'll go, biggest first. `values` must be in falling order.
    static func layout(_ values: [Double], in area: CGRect) -> [CGRect] {
        let sum = values.reduce(0, +)
        guard sum > 0, area.width > 0, area.height > 0 else { return values.map { _ in .zero } }
        let sizes = values.map { max($0, 0) * area.width * area.height / sum }
        var frames: [CGRect] = [], left = area, i = 0
        while i < sizes.count {
            let side = max(1, min(left.width, left.height))
            var row = [sizes[i]], total = sizes[i]
            func worst(_ items: [Double], _ sum: Double) -> Double {
                guard sum > 0, let small = items.min(), let big = items.max(), small > 0 else { return .infinity }
                return max(side * side * big / (sum * sum), sum * sum / (side * side * small))
            }
            while i + row.count < sizes.count {
                let next = sizes[i + row.count]
                if worst(row + [next], total + next) > worst(row, total) { break }
                row.append(next); total += next
            }
            let depth = total / side, wide = left.width >= left.height
            var at = wide ? left.minY : left.minX
            for size in row {
                let length = depth > 0 ? size / depth : 0
                frames.append(wide ? CGRect(x: left.minX, y: at, width: depth, height: length) : CGRect(x: at, y: left.minY, width: length, height: depth))
                at += length
            }
            left = wide ? CGRect(x: left.minX + depth, y: left.minY, width: max(0, left.width - depth), height: left.height)
                : CGRect(x: left.minX, y: left.minY + depth, width: left.width, height: max(0, left.height - depth))
            i += row.count
        }
        return frames
    }
}
