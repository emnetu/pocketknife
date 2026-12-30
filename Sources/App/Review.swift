import AppKit
import Core
import QuickLook
import Registry
import SwiftUI

/// Files proposed for removal, with a choice on each. Used by every feature that proposes a cleanup.
@MainActor final class Review: ObservableObject {
    struct Section: Identifiable { let title: String, items: [Proposal]; var id: String { title } }
    @Published var sections: [Section] { didSet { settle() } }
    @Published var removing: Set<String> { didSet { settle() } }
    @Published private var gone: Set<String> = [] { didSet { settle() } }
    private var before: Set<String> = []
    let target: Int64?
    /// Whether "sure" here means it can be got back, which is the only time the list calls anything safe.
    let recoverable: Bool
    /// The provider that did the picking, if one did.
    let by: String?
    let cleanup = Cleanup()
    // Worked out once per change, because the bar asks many times a second while it's dragged.
    private(set) var visible: [Section] = [], picked: [FoundFile] = [], total: Int64 = 0, all: Int64 = 0, count = 0

    init(_ sections: [Section], removing: Set<String>, target: Int64? = nil, recoverable: Bool = false, by: String? = nil) {
        self.recoverable = recoverable; self.by = by
        self.sections = sections.filter { !$0.items.isEmpty }; self.removing = removing; self.target = target
        settle()
        cleanup.changed = { [weak self] moved in
            guard let self else { return }
            if moved.isEmpty { gone = before } else { before = gone; gone.formUnion(moved) }
        }
    }
    private func settle() {
        visible = sections.map { Section(title: $0.title, items: $0.items.filter { !gone.contains($0.id) }) }.filter { !$0.items.isEmpty }
        let items = visible.flatMap(\.items)
        picked = items.filter { removing.contains($0.id) }.map(\.file)
        total = picked.reduce(0) { $0 + $1.size }; all = items.reduce(0) { $0 + $1.file.size }; count = items.count
    }

    /// Whether what's ticked is just what can be got back, as it was when the list opened.
    var isAsSuggested: Bool { let sure = visible.flatMap(\.items).filter(\.sure); return recoverable && !sure.isEmpty && sure.count == picked.count && sure.allSatisfy { removing.contains($0.id) } }
    func set(_ items: [Proposal], removing on: Bool) { let ids = items.map(\.id); if on { removing.formUnion(ids) } else { removing.subtract(ids) } }
    /// Picks just enough to reach an amount, surest and biggest first. Doubtful files are never picked this way, but stay picked if someone ticked them.
    func reach(_ amount: Int64) {
        let items = visible.flatMap(\.items)
        var chosen = Set(items.filter { !$0.sure && removing.contains($0.id) }.map(\.id)), sum = items.reduce(0) { $0 + (chosen.contains($1.id) ? $1.file.size : 0) }
        for item in items.filter(\.sure).sorted(by: { $0.file.size > $1.file.size }) where sum + item.file.size / 2 <= amount { chosen.insert(item.id); sum += item.file.size }
        if chosen != removing { removing = chosen }
    }
    func confirm() { cleanup.ask(picked, onlyCopies: Set(visible.flatMap(\.items).filter { $0.canGetBack == false }.map(\.id))) }
}

/// What's leaving, drawn to scale: one block for each file. Drag the edge to take more or less.
struct ReviewBar: View {
    @ObservedObject var review: Review
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        let items = review.visible.flatMap(\.items).sorted { $0.file.size > $1.file.size }
        let leaving = items.filter { review.removing.contains($0.id) }, staying = items.filter { !review.removing.contains($0.id) }
        GeometryReader { g in
            let wide = g.size.width, unit = wide / Double(max(review.all, 1)), edge = min(wide, Double(review.total) * unit)
            ZStack(alignment: .leading) {
                Canvas { context, size in
                    var x = 0.0
                    for (item, on) in leaving.map({ ($0, true) }) + staying.map({ ($0, false) }) {
                        let w = Double(item.file.size) * unit
                        context.fill(Path(CGRect(x: x, y: 0, width: max(0.5, w - (w > 5 ? 1.5 : 0)), height: size.height)), with: .color(Self.color(item.file).opacity(on ? 1 : 0.2)))
                        x += w
                    }
                }.background(Theme.well).clipShape(.rect(cornerRadius: 9, style: .continuous))
                Capsule().fill(.white).shadow(color: .black.opacity(0.4), radius: 2.5, y: 1).frame(width: over ? 8 : 6, height: g.size.height + 8).offset(x: min(wide - 5, max(-1, edge - 4)))
            }
            .contentShape(.rect).onHover { over = $0 }
            .gesture(DragGesture(minimumDistance: 0).onChanged { review.reach(Int64(max(0, $0.location.x / unit))) })
            .animation(still ? nil : .easeOut(duration: 0.12), value: over)
        }
        .frame(height: 30)
        .help("Drag to remove more or less")
        .accessibilityElement(children: .ignore).accessibilityLabel("Amount to remove").accessibilityValue("\(review.total.bytes) of \(review.all.bytes)")
        .accessibilityAdjustableAction { review.reach(review.total + ($0 == .increment ? 1 : -1) * max(1, review.all / 10)) }
    }
    static func color(_ file: FoundFile) -> Color {
        switch FileKind(url: file.url) {
        case .video: Theme.color(.video)
        case .audio: Theme.color(.audio)
        case .image: Theme.color(.images)
        case .pdf, .document, .office: Theme.color(.docs)
        case .archive, .subtitle, .folder, .other: Theme.color(.files)
        }
    }
}

struct ReviewHeader<More: View>: View {
    @ObservedObject var review: Review
    var note: String?
    @ViewBuilder var more: More
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: Theme.Space.l) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 26) {
                        number(review.total, review.isAsSuggested ? "safe to remove" : "picked", .primary)
                        if review.all > review.total { number(review.all - review.total, review.isAsSuggested ? "more to look at" : "staying", .secondary) }
                    }
                }
                Spacer()
                more
                Button { review.confirm() } label: { Label("Move to Trash", systemImage: "trash").padding(.horizontal, 6) }.buttonStyle(.borderedProminent).controlSize(.extraLarge).disabled(review.picked.isEmpty)
            }
            ReviewBar(review: review)
            if note != nil || review.by != nil { HStack(spacing: 8) { if let by = review.by { MadeBy(by, "Picked") }; if let note { Text(note).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2) } } }
        }.animation(still ? nil : Theme.quick, value: review.total)
        .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 14)
    }
    private func number(_ bytes: Int64, _ what: String, _ style: HierarchicalShapeStyle) -> some View {
        VStack(alignment: .leading, spacing: -2) { Amount(bytes: bytes); Text(what).font(.system(size: 13)).foregroundStyle(.secondary).contentTransition(.opacity) }.foregroundStyle(style).fixedSize().accessibilityElement(children: .ignore).accessibilityLabel("\(bytes.bytes) \(what)")
    }
}
extension ReviewHeader where More == EmptyView { init(review: Review, note: String? = nil) { self.init(review: review, note: note) { EmptyView() } } }

struct ReviewList<More: View>: View {
    @ObservedObject var review: Review
    var note: String?
    var also: [AlsoUsing.Item] = []
    @ViewBuilder var more: More
    @State private var selected: Set<String> = []
    @State private var looking: URL?
    var body: some View {
        VStack(spacing: 0) {
            CleanupResult(cleanup: review.cleanup).padding(.horizontal, 20).padding(.top, 12)
            if review.visible.isEmpty { Message(symbol: "checkmark.circle", title: "That’s everything on the list") }
            else {
                ReviewHeader(review: review, note: note) { more }
                Divider()
                List(selection: $selected) {
                    ForEach(review.visible) { section in Section { ForEach(section.items) { row($0) } } header: { SectionHeader(review: review, section: section) } }
                    if !also.isEmpty { Elsewhere(items: also) }
                }
                .listStyle(.inset).scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: String.self) { ids in menu(ids) } primaryAction: { ids in items(ids).forEach { NSWorkspace.shared.open($0.file.url) } }
                .onKeyPress(.space) { looking = items(selected).first?.file.url; return looking == nil ? .ignored : .handled }
                .quickLookPreview($looking, in: items(selected).map(\.file.url))
            }
        }.modifier(Confirming(cleanup: review.cleanup))
    }

    private func items(_ ids: Set<String>) -> [Proposal] { review.visible.flatMap(\.items).filter { ids.contains($0.id) } }
    @ViewBuilder private func menu(_ ids: Set<String>) -> some View {
        let these = items(ids)
        if !these.isEmpty {
            Button("Open") { these.forEach { NSWorkspace.shared.open($0.file.url) } }
            Button("Quick Look") { looking = these[0].file.url }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(these.map(\.file.url)) }
            Divider()
            Button("Keep") { review.set(these, removing: false) }
            Button("Remove") { review.set(these, removing: true) }
        }
    }

    private func row(_ item: Proposal) -> some View {
        let removing = review.removing.contains(item.id)
        return HStack(spacing: 14) {
            Tick(name: "Remove \(item.file.url.lastPathComponent)", state: removing ? .on : .off) { review.set(selected.contains(item.id) ? items(selected) : [item], removing: !removing) }
            Thumbnail(url: item.file.url, size: 42).frame(width: 52, height: 42).opacity(removing ? 0.6 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.file.url.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text("\(item.file.url.place), last opened \(item.file.opened.formatted(.dateTime.month(.wide).year()))").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.reason).foregroundStyle(.secondary).lineLimit(removing && item.canGetBack == false ? 1 : 2).help(item.reason)
                if removing, item.canGetBack == false { Label("May be your only copy", systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).labelStyle(Tight()) }
            }.font(.system(size: 12)).frame(maxWidth: 220, alignment: .leading)
            Text(item.file.size.bytes).font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(removing ? .primary : .secondary).frame(width: 78, alignment: .trailing)
        }.padding(.vertical, 5)
    }
}
extension ReviewList where More == EmptyView { init(review: Review, note: String? = nil) { self.init(review: review, note: note) { EmptyView() } } }

private struct Tight: LabelStyle { func makeBody(configuration: Configuration) -> some View { HStack(spacing: 4) { configuration.icon.font(.system(size: 11)); configuration.title } } }

/// The Mac's own checkbox, with the dash for some but not all.
struct Tick: View {
    enum State { case off, some, on }
    let name: String, state: State, act: () -> Void
    var body: some View {
        Button(action: act) {
            ZStack {
                RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(state == .off ? AnyShapeStyle(Theme.field) : AnyShapeStyle(Color.accentColor)).overlay { RoundedRectangle(cornerRadius: 5.5, style: .continuous).strokeBorder(state == .off ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.clear)) }
                if state != .off { Image(systemName: state == .on ? "checkmark" : "minus").font(.system(size: 10.5, weight: .heavy)).foregroundStyle(.white) }
            }.frame(width: 18, height: 18).padding(5).contentShape(.rect)
        }.buttonStyle(.plain).padding(-5).accessibilityLabel(name).accessibilityValue(state == .on ? "on" : state == .some ? "some" : "off").accessibilityAddTraits(.isToggle)
    }
}

struct SectionHeader: View {
    @ObservedObject var review: Review
    let section: Review.Section
    var body: some View {
        let on = section.items.filter { review.removing.contains($0.id) }.count, all = on == section.items.count
        HStack(spacing: 14) {
            Tick(name: "Remove all in \(section.title)", state: all ? .on : on > 0 ? .some : .off) { review.set(section.items, removing: !all) }
            Text(section.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary)
            Text(on == 0 ? section.items.count.of("file") : "\(on) of \(section.items.count) picked").font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            Text(section.items.reduce(0) { $0 + $1.file.size }.bytes).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
        }.padding(.vertical, 5)
    }
}

/// What other apps are holding on to, with a way to each. Nothing here can be ticked.
struct Elsewhere: View {
    let items: [AlsoUsing.Item]
    var body: some View {
        Section { ForEach(items) { line($0) } } header: {
            VStack(alignment: .leading, spacing: 1) {
                Text("Also using space").font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary)
                Text("Looked after by other apps, so \(AppInfo.name) leaves them alone.").font(.system(size: 12)).foregroundStyle(.secondary)
            }.padding(.vertical, 5)
        }
    }
    private func line(_ item: AlsoUsing.Item) -> some View {
        HStack(spacing: 14) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: (item.app ?? item.open).path)).resizable().frame(width: 38, height: 38).frame(width: 52, height: 42).padding(.leading, 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text(item.name).fontWeight(.medium); Text(item.note).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2) }.frame(maxWidth: .infinity, alignment: .leading)
            Button(item.button) { NSWorkspace.shared.open(item.open) }
            Text(item.size?.bytes ?? "").font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.secondary).frame(width: 78, alignment: .trailing)
        }.padding(.vertical, 5)
    }
}
