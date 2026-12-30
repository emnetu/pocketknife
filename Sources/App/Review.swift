import AppKit
import Core
import Registry
import SwiftUI

/// Files proposed for removal, with a choice on each. Used by every feature that proposes a cleanup.
@MainActor final class Review: ObservableObject {
    struct Section: Identifiable { let title: String, items: [Proposal]; var id: String { title } }
    @Published var sections: [Section]
    @Published var removing: Set<String>
    @Published private var gone: Set<String> = []
    private var before: Set<String> = []
    let target: Int64?
    let cleanup = Cleanup()

    init(_ sections: [Section], removing: Set<String>, target: Int64? = nil) {
        self.sections = sections.filter { !$0.items.isEmpty }; self.removing = removing; self.target = target
        cleanup.changed = { [weak self] moved in
            guard let self else { return }
            if moved.isEmpty { gone = before } else { before = gone; gone.formUnion(moved) }
        }
    }

    var visible: [Section] { sections.map { Section(title: $0.title, items: $0.items.filter { !gone.contains($0.id) }) }.filter { !$0.items.isEmpty } }
    var picked: [FoundFile] { visible.flatMap(\.items).filter { removing.contains($0.id) }.map(\.file) }
    var total: Int64 { picked.reduce(0) { $0 + $1.size } }
    func set(_ items: [Proposal], removing on: Bool) { for item in items { if on { removing.insert(item.id) } else { removing.remove(item.id) } } }
    func confirm() { cleanup.ask(picked) }
}

struct ReviewHeader: View {
    @ObservedObject var review: Review
    var note: String?
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.l) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(review.total.bytes).font(Theme.Text.title).monospacedDigit().foregroundStyle(Theme.ink).contentTransition(.numericText(value: Double(review.total)))
                    Text(review.target.map { "of \($0.bytes), in \(review.picked.count.of("file"))" } ?? "in \(review.picked.count.of("file"))").font(Theme.Text.body).foregroundStyle(Theme.quiet).monospacedDigit()
                }.animation(still ? nil : Theme.quick, value: review.total)
                if let target = review.target { ProgressView(value: min(1, Double(review.total) / Double(max(target, 1)))).progressViewStyle(Bar(color: Theme.color(.files))).frame(maxWidth: 360) }
                if let note { Text(note).font(Theme.Text.body).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer()
            Button("Move to Trash") { review.confirm() }.buttonStyle(MainButton()).disabled(review.picked.isEmpty)
        }
    }
}

struct ReviewList: View {
    @ObservedObject var review: Review
    var note: String?
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            CleanupResult(cleanup: review.cleanup)
            if review.visible.isEmpty {
                Text("That’s everything on the list.").font(Theme.Text.heading).foregroundStyle(Theme.quiet).frame(maxWidth: .infinity, maxHeight: .infinity).recess()
            } else {
                ReviewHeader(review: review, note: note)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(review.visible) { section in
                            SectionHeader(review: review, section: section)
                            ForEach(section.items) { row($0) }
                        }
                    }.padding(10)
                }.recess()
            }
        }.modifier(Confirming(cleanup: review.cleanup))
    }

    private func row(_ item: Proposal) -> some View {
        let removing = review.removing.contains(item.id)
        return HStack(spacing: Theme.Space.m) {
            FileIcon(url: item.file.url, size: 34).opacity(removing ? 1 : 0.55)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.file.url.lastPathComponent).font(Theme.Text.body.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                Text(item.file.url.place).font(Theme.Text.small).foregroundStyle(Theme.quiet).lineLimit(1).truncationMode(.head)
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.reason).font(Theme.Text.small).foregroundStyle(Theme.ink).lineLimit(2).help(item.reason)
                Text("Last opened \(item.file.opened.formatted(.dateTime.month(.abbreviated).year()))").font(Theme.Text.small).foregroundStyle(Theme.quiet)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(item.file.size.bytes).font(Theme.Text.strong).monospacedDigit().foregroundStyle(Theme.ink).frame(width: 72, alignment: .trailing)
            KeepOrRemove(name: item.file.url.lastPathComponent, removing: Binding { removing } set: { review.set([item], removing: $0) })
        }
        .padding(.horizontal, 10).padding(.vertical, 7).card(Theme.Radius.control)
        .contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.file.url]) }; Button("Open") { NSWorkspace.shared.open(item.file.url) } }
    }
}

struct SectionHeader: View {
    @ObservedObject var review: Review
    let section: Review.Section
    var body: some View {
        let all = section.items.allSatisfy { review.removing.contains($0.id) }
        HStack {
            Text(section.title).font(Theme.Text.strong).foregroundStyle(Theme.ink)
            Text("\(section.items.count.formatted()), \(section.items.reduce(0) { $0 + $1.file.size }.bytes)").font(Theme.Text.small).foregroundStyle(Theme.quiet).monospacedDigit()
            Spacer()
            Button(all ? "Keep all" : "Remove all") { review.set(section.items, removing: !all) }.buttonStyle(.plain).font(Theme.Text.strong).foregroundStyle(Theme.ink)
        }.padding(.horizontal, 6).padding(.top, 8).padding(.bottom, 2)
    }
}

struct KeepOrRemove: View {
    let name: String
    @Binding var removing: Bool
    var body: some View {
        HStack(spacing: 2) { half("Keep", false); half("Remove", true) }
            .padding(2).background(Theme.sunk, in: .rect(cornerRadius: Theme.Radius.control, style: .continuous))
            .accessibilityElement(children: .contain).accessibilityLabel(name)
    }
    private func half(_ title: String, _ value: Bool) -> some View {
        let chosen = removing == value
        return Button { removing = value } label: {
            Text(title).font(.system(size: 11.5, weight: chosen ? .semibold : .regular)).foregroundStyle(chosen ? (value ? Theme.foam : Theme.ink) : Theme.quiet)
                .padding(.horizontal, 9).frame(height: 24)
                .background(chosen ? (value ? Theme.ink : Theme.raised) : .clear, in: .rect(cornerRadius: 7, style: .continuous)).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
