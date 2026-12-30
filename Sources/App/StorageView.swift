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
    #if DEBUG
    /// Made-up sizes, for films and pictures.
    func stage(_ folder: String, _ made: [String: [Node]]) { root = folder; here = folder; children = made; tints = [:]; state = .ready }
    #endif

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
    var folder: Binding<URL?> = .constant(nil)
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            switch storage.state {
            case .idle: FolderPicker(title: "See what’s taking up space", note: "macOS may ask before it opens some folders. Files stay on this Mac, and iCloud files aren’t downloaded.") { MapScene() } start: { folder.wrappedValue = $0; storage.scan($0) }
            case .scanning: Working(title: "Measuring", note: "\(storage.totals.files.of("file")), \(storage.totals.disk.bytes)") { storage.stop() }
            case .failed(let why): Message(symbol: "exclamationmark.triangle", title: "That didn’t work", note: why, button: "Try Again") { storage.state = .idle }
            case .ready: map.toolbar { ToolbarItem { Button { folder.wrappedValue = nil; storage.state = .idle } label: { Label("Look Somewhere Else", systemImage: "folder") }.help("Look somewhere else") } }
            }
        }
        .onAppear {
            storage.cleanup.changed = { [weak storage] in storage?.drop($0) }
            if let given = model.attached.first { model.attached = []; folder.wrappedValue = given; storage.scan(given) } else if storage.state == .idle, let known = folder.wrappedValue { storage.scan(known) }
        }
        .modifier(Confirming(cleanup: storage.cleanup))
    }

    private var map: some View {
        VStack(alignment: .leading, spacing: 14) {
            CleanupResult(cleanup: storage.cleanup)
            HStack(spacing: 5) {
                ForEach(Array(storage.trail.enumerated()), id: \.element) { i, path in
                    let last = i == storage.trail.count - 1
                    if i > 0 { Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary) }
                    Button { storage.here = path; storage.chosen = nil } label: {
                        HStack(spacing: 5) { Image(systemName: "folder.fill").font(.system(size: 11)).foregroundStyle(Theme.color(.files)); Text((path as NSString).lastPathComponent).fontWeight(last ? .semibold : .regular).foregroundStyle(last ? .primary : .secondary) }.contentShape(.rect)
                    }.buttonStyle(.plain)
                }
                Spacer()
                Text(nodes.reduce(0) { $0 + $1.size }.bytes).font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
            }
            GeometryReader { space in
                let shown = Array(nodes.prefix(40))
                let frames = Treemap.layout(shown.map { Double($0.size) }, in: CGRect(origin: .zero, size: space.size).insetBy(dx: -3, dy: -3))
                ZStack(alignment: .topLeading) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, node in
                        Cell(node: node, inside: (storage.children[node.path] ?? []).prefix(24).map { ($0.size, storage.tint($0)) }, size: frames[i].size, chosen: storage.chosen == node) { press(node) }
                            .frame(width: max(0, frames[i].width - 6), height: max(0, frames[i].height - 6))
                            .offset(x: frames[i].minX + 3, y: frames[i].minY + 3)
                    }
                }
            }
            detail
        }.padding(20)
    }

    private var nodes: [StorageModel.Node] { storage.children[storage.here] ?? [] }

    private func press(_ node: StorageModel.Node) {
        if node.kind == .folder, storage.children[node.path] != nil { storage.here = node.path; storage.chosen = nil } else { storage.chosen = node }
    }

    private var detail: some View {
        HStack(spacing: 12) {
            if let node = storage.chosen {
                FileIcon(url: URL(fileURLWithPath: node.path), size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(node.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    Text(about(node)).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer()
                if case .rest = node.kind {} else { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)]) } }
                if case .file(let file) = node.kind, Limits.standard.refusal(file.path) == nil { Button("Move to Trash…") { storage.cleanup.ask([file]) } }
            } else {
                HStack(spacing: 14) { ForEach([("Video", ToolCategory.video), ("Pictures", .images), ("Audio", .audio), ("Documents", .docs), ("Everything else", .files)], id: \.0) { name, c in HStack(spacing: 5) { Circle().fill(Theme.color(c)).frame(width: 8, height: 8); Text(name) } } }.font(.system(size: 11.5)).foregroundStyle(.secondary)
                Spacer()
                Text(storage.noPermission > 0 ? "macOS kept \(storage.noPermission.of("folder")) private, so they aren’t counted." : "Click a folder to look inside.").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }.frame(height: 36)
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
        @State private var over = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: min(10, min(size.width, size.height) / 5), style: .continuous)
            Button(action: action) {
                ZStack(alignment: .topLeading) {
                    if isPlain { shape.fill(over ? Theme.lifted : Theme.raised) } else { shape.fill(node.color.gradient); if over { shape.fill(.white.opacity(0.12)) } }
                    if node.kind == .folder { preview }
                    if size.width > 64, size.height > 34 {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(node.name).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                            if size.height > 48 { Text(node.size.bytes).font(.system(size: 11)).monospacedDigit().opacity(0.8) }
                        }.foregroundStyle(isPlain ? Color.primary : .white).shadow(color: .black.opacity(isPlain ? 0 : 0.25), radius: 1, y: 0.5).padding(9)
                    }
                    shape.strokeBorder(chosen ? Color.primary : .clear, lineWidth: 2.5)
                }.contentShape(.rect)
            }.buttonStyle(.plain).onHover { over = $0 }.help("\(node.name), \(node.size.bytes)").accessibilityLabel("\(node.name), \(node.size.bytes)")
        }
        private var isPlain: Bool { if case .rest = node.kind { true } else { node.kind == .folder } }
        /// What's inside, one level down, as unlabelled blocks of colour.
        private var preview: some View {
            Canvas { context, area in
                // Beside the label when the block is short, below it when there's room, alone when there's no label.
                let labelled = area.width > 64 && area.height > 34, short = area.height < 80
                let left: Double = labelled && short ? min(110, area.width * 0.6) : 8
                let top: Double = labelled && !short ? 44 : 6
                guard area.width - left > 14, area.height - top > 12 else { return }
                let room = CGRect(x: left, y: top, width: area.width - left - 8, height: area.height - top - 8)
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
