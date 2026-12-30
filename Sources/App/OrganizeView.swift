import AppKit
import Core
import Registry
import SwiftUI
import UniformTypeIdentifiers

/// Organize My Mac: how the folders are now, how they could be, and nothing moves until someone says so.
struct OrganizeView: View {
    let tool: Tool
    @ObservedObject var organize = OrganizeModel.shared
    @ObservedObject private var ai = AIModel.shared
    @EnvironmentObject private var model: AppModel
    @State private var targeted = false

    var body: some View {
        Group {
            switch organize.state {
            case .idle: welcome
            case .looking(let n): Working(title: "Reading the names of your folders", note: n == 0 ? nil : n.of("item")) { organize.stop() }
            case .asking(let name): Working(title: "\(name) is working out a structure", note: "This can take a minute or two.") { organize.stop() }
            case .ready:
                if let map = organize.map, let plan = organize.plan, let settled = organize.settled {
                    if plan.changes.isEmpty && organize.wishes.isEmpty { Message(symbol: "checkmark.circle", title: "This is already in order", note: "Nothing in \(organize.startName) stands out as doubled or scattered." + (organize.note.map { " " + $0 } ?? ""), button: "Start Over") { organize.startOver() } }
                    else { OrganizePlan(organize: organize, map: map, plan: plan, settled: settled) }
                }
            case .moving(let n, let all): Working(title: "Moving", note: "\(n) of \(all)", part: Double(n) / Double(max(1, all))) { organize.stop() }
            case .undoing: VStack(spacing: 14) { ProgressView().controlSize(.large); Text("Putting everything back").font(.system(size: 17, weight: .semibold)) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .done(let result): OrganizeDone(organize: organize, result: result)
            case .undone(let back): undone(back)
            case .failed(let why): Message(symbol: "exclamationmark.triangle", title: "That didn’t work", note: "\(why) Nothing was changed.", button: "Start Over") { organize.startOver() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).paper(Theme.color(tool.category))
        .contentShape(.rect)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { items in load(items) { urls in if case .idle = organize.state, let first = urls.first(where: { FileKind(url: $0) == .folder }) { organize.folder = first } } }
        .onAppear {
            if let first = model.attached.first(where: { FileKind(url: $0) == .folder }) { organize.startOver(); organize.folder = first }
            model.attached = []; organize.check()
        }
    }

    private var welcome: some View {
        Welcome(title: "One clear place for everything", note: "Scattered and doubled folders come together. You see it all before anything moves.") { OrganizeScene() } controls: {
            VStack(spacing: 14) {
                Menu {
                    Button("Home Folder") { organize.folder = nil }
                    Button("Choose a Folder…", action: choose)
                } label: { Label(organize.isHome ? "Start in Home Folder" : "Start in \(organize.start.lastPathComponent)", systemImage: organize.isHome ? "house" : "folder") }
                    .fixedSize().help("System folders, apps and photo libraries are always left alone")
                if let provider = ai.provider {
                    Button { organize.look(with: provider) } label: { Text("Suggest with \(provider.name)").padding(.horizontal, 14) }.main().controlSize(.extraLarge).keyboardShortcut(.defaultAction)
                    HStack(spacing: 6) { ProviderMark(name: provider.name, size: 13); Text("Sends \(provider.name) names, sizes and dates. Never what’s inside.").font(Theme.Text.small).foregroundStyle(.secondary) }.help("The names, folders, sizes, dates and kinds of up to 260 folders and files")
                    Button("Suggest Without AI") { organize.look(with: nil) }.buttonStyle(.link)
                } else {
                    Button { organize.look(with: nil) } label: { Text("Suggest a Structure").padding(.horizontal, 20) }.main().controlSize(.extraLarge).keyboardShortcut(.defaultAction)
                    ConnectAI(title: "Connect AI for Better Suggestions…", use: .organize, sparkle: true)
                }
                if let last = organize.last {
                    HStack(spacing: 10) {
                        Text("\(last.title), tidied \(last.date.formatted(.relative(presentation: .named))): \(last.moves.count.of("move"))").foregroundStyle(.secondary)
                        Button("Undo") { organize.undo() }.accessibilityLabel("Undo the last time")
                    }.font(Theme.Text.body).padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 7).card(12)
                }
            }
        }
    }
    private func choose() {
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.directoryURL = organize.start; panel.prompt = "Start Here"
        if panel.runModal() == .OK, let url = panel.url { organize.folder = url }
    }
    private func undone(_ back: MoveRecord.Undone) -> some View {
        let lines = back.left.map { "\(($0.path as NSString).lastPathComponent): \($0.why)" } + back.kept.map { "\(($0 as NSString).lastPathComponent) stays, because something new is in it." }
        return Message(symbol: back.left.isEmpty ? "arrow.uturn.backward.circle" : "exclamationmark.triangle", title: back.left.isEmpty ? "Everything is back where it was" : "\(back.back.of("move")) undone, \(back.left.count) couldn’t be", note: lines.prefix(12).joined(separator: "\n"), button: "Done") { organize.startOver() }
    }
}

/// The two trees, what to say about them, and one button.
private struct OrganizePlan: View {
    @ObservedObject var organize: OrganizeModel
    let map: FolderMap, plan: FolderPlan, settled: Settled
    @ObservedObject private var ai = AIModel.shared
    @State private var question = ""
    @State private var wish = ""
    @State private var showsWarnings = false
    @State private var showsRefused = false
    @FocusState private var asking: Bool
    /// Questions and new plans go to a provider only if one made this plan.
    private var provider: AIProvider? { plan.by == nil ? nil : ai.provider }

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            header
            HStack(alignment: .top, spacing: Theme.Space.m) {
                TreeCard(title: "Now", note: left, more: map.leftAlone().prefix(30).joined(separator: ", "), rows: before, selected: organize.selected, pick: organize.pick) { row in BeforeRow(organize: organize, map: map, plan: plan, settled: settled, row: row) }
                TreeCard(title: "After", note: settled.gone.isEmpty ? nil : "\(settled.gone.count.of("empty folder")) to the Trash", rows: after, selected: organize.selected, pick: organize.pick) { row in AfterRow(organize: organize, map: map, plan: plan, settled: settled, row: row) }
            }
            // What was picked has room of its own only once something is.
            if organize.selected.flatMap({ settled.nodes[$0] }) != nil { HStack(alignment: .top, spacing: Theme.Space.m) { about; changes }.frame(height: 122) } else { change }
            footer
        }
        .padding(.horizontal, 16).padding(.bottom, 14).padding(.top, 4)
        .toolbar { ToolbarItem { Button { organize.startOver() } label: { Label("Start Over", systemImage: "arrow.counterclockwise") }.help("Start over") } }
        .sheet(isPresented: $organize.isConfirming) { ConfirmMoves(organize: organize, settled: settled) }
        .onChange(of: organize.selected) { question = "" }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let by = plan.by { MadeBy(by, "Suggested", size: 14, strong: true) } else { Text("Suggested structure").font(Theme.Text.heading) }
            if let note = organize.note { Text(note).font(Theme.Text.small).foregroundStyle(Theme.quiet).lineLimit(2).help(note) }
            Spacer(minLength: 8)
            if organize.selected == nil { Text("Click anything to see why it moves").font(Theme.Text.small).foregroundStyle(Theme.quiet).lineLimit(1) }
            if !plan.refused.isEmpty { Button("\(plan.refused.count) left out") { showsRefused = true }.buttonStyle(.link).font(Theme.Text.small).help("Suggestions that didn’t pass the app’s checks").popover(isPresented: $showsRefused) { list("These didn’t pass the app’s own checks, so they aren’t in the plan.", plan.refused.map { r in (r.id.flatMap { map.holds($0) ? map[$0].name : nil } ?? "A new folder", r.why) }) } }
            if plan.by == nil {
                if let ready = ai.provider { Button { organize.again(with: ready) } label: { AILabel("Ask \(ready.name)", ready, size: 13) }.help("Sends the names, folders, sizes, dates and kinds of up to 260 folders and files to \(ready.name), and nothing inside them.") }
                else { ConnectAI(title: "Connect AI…", use: .organize, sparkle: true) }
            }
        }.frame(minHeight: 24)
    }
    private var left: String? { let names = map.leftAlone(); return names.isEmpty ? nil : "\(names.count.of("other")) left alone" }

    // MARK: Rows

    private func order(_ a: (Bool, String), _ b: (Bool, String)) -> Bool { a.0 != b.0 ? a.0 : a.1.localizedStandardCompare(b.1) == .orderedAscending }
    private func inside(_ id: Int, _ depth: Int) -> [TreeRow] { (organize.inside[id] ?? []).enumerated().map { TreeRow(id: "\(id)/\($0.offset)", item: nil, name: $0.element, depth: depth) } }
    private var before: [TreeRow] {
        var rows: [TreeRow] = []
        func add(_ ids: [Int], _ depth: Int) {
            for id in ids.sorted(by: { order((map[$0].isFolder, map[$0].name), (map[$1].isFolder, map[$1].name)) }) {
                rows.append(TreeRow(id: "\(id)", item: id, name: map[id].name, depth: depth))
                if organize.openBefore.contains(id) { if map[id].isWhole { rows += inside(id, depth + 1) } else { add(map[id].children, depth + 1) } }
            }
        }
        add(map[0].children, 0); return rows
    }
    private var after: [TreeRow] {
        var rows: [TreeRow] = []
        func isFolder(_ id: Int) -> Bool { id < 0 || map[id].isFolder }
        func add(_ ids: [Int], _ depth: Int) {
            for id in ids.sorted(by: { order((isFolder($0), settled.nodes[$0]?.name ?? ""), (isFolder($1), settled.nodes[$1]?.name ?? "")) }) {
                guard let node = settled.nodes[id] else { continue }
                rows.append(TreeRow(id: "\(id)", item: id, name: node.name, depth: depth))
                if organize.openAfter.contains(id) { if id > 0, map[id].isWhole { rows += inside(id, depth + 1) } else { add(node.children, depth + 1) } }
            }
        }
        add((settled.nodes[0]?.children ?? []).filter { !settled.gone.contains($0) }, 0); return rows
    }

    // MARK: Under the trees

    private func path(_ text: String) -> String { let up = (text as NSString).deletingLastPathComponent; return up.isEmpty ? (map.isHome ? "Home" : map.root.lastPathComponent) : up }
    @ViewBuilder private var about: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let id = organize.selected, let node = settled.nodes[id] ?? nil {
                HStack(spacing: 7) {
                    KindIcon(item: map.holds(id) ? map[id] : nil, size: 16)
                    Text(node.name).font(Theme.Text.strong).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                    Text(place(id, node)).font(Theme.Text.small).foregroundStyle(Theme.quiet).lineLimit(1).truncationMode(.middle)
                }
                ScrollView { Text(said(id, node)).font(.system(size: 12)).foregroundStyle(Theme.ink.opacity(0.85)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }.scrollBounceBehavior(.basedOnSize)
                HStack(spacing: 6) {
                    TextField("Ask about this", text: $question, prompt: Text(provider.map { "Ask \($0.name) about this" } ?? "Ask about this")).textFieldStyle(.roundedBorder).focused($asking).onSubmit { ask(id) }.accessibilityLabel("Ask about this")
                    if organize.answering == id { ProgressView().controlSize(.small).frame(width: 40) }
                    else { Button { ask(id) } label: { Text("Ask") }.disabled(question.isEmpty).help(provider.map { "Sends the question, and the names, sizes and dates in and around this item, to \($0.name)" } ?? "Answered from what the app knows. Nothing is sent.") }
                }
            }
        }.padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card(12)
    }
    private func place(_ id: Int, _ node: Settled.Node) -> String {
        guard map.holds(id) else { return "New, in \(path(settled.path(id)))" }
        let old = path(map.path(id)); if settled.gone.contains(id) { return "in \(old), will be emptied" }
        let new = path(settled.path(id)); return old == new ? "in \(old)" : "\(old) → \(new)"
    }
    private func said(_ id: Int, _ node: Settled.Node) -> String {
        if let answer = organize.answers[id] { return answer.text }
        return FolderPlanner.answer(about: id, map, plan, settled)
    }
    private func ask(_ id: Int) { organize.ask(question.trimmingCharacters(in: .whitespacesAndNewlines), about: id, with: provider) }

    private var changes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Change the plan").font(Theme.Text.strong)
            ScrollView {
                if organize.wishes.isEmpty { Text(provider == nil ? "Untick what should stay, or name a folder to leave alone." : "Untick what should stay, or say what you’d like instead.").font(.system(size: 12)).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }
                else { wishes }
            }.scrollBounceBehavior(.basedOnSize)
            wishing("Such as \(hint)")
        }.padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).card(12)
    }
    private var wishes: some View {
        VStack(alignment: .leading, spacing: 3) { ForEach(organize.wishes, id: \.self) { text in HStack(spacing: 5) { Button { organize.drop(text, with: provider) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless).foregroundStyle(Theme.quiet).accessibilityLabel("Drop “\(text)”"); Text(text).font(.system(size: 12)).lineLimit(1).truncationMode(.tail) } } }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var hint: String { provider == nil ? "“keep my Desktop as it is”" : "“fewer folders”" }
    private func wishing(_ prompt: String) -> some View {
        HStack(spacing: 6) {
            TextField("Change the plan", text: $wish, prompt: Text(prompt)).textFieldStyle(.roundedBorder).onSubmit(redo).accessibilityLabel("What to change")
            Button(action: redo) { if let provider { AILabel("Regenerate", provider, size: 12) } else { Text("Regenerate") } }.disabled(wish.isEmpty && organize.off.isEmpty)
        }
    }
    /// The same in one line, with what was asked for so far above it.
    private var change: some View {
        VStack(alignment: .leading, spacing: 6) { if !organize.wishes.isEmpty { wishes.frame(maxHeight: 44).fixedSize(horizontal: false, vertical: true) }; wishing("Change the plan, such as \(hint)") }.padding(8).card(12)
    }
    private func redo() { guard !(wish.isEmpty && organize.off.isEmpty) else { return }; organize.again(with: provider, wish: wish); wish = "" }

    private var footer: some View {
        HStack(spacing: 12) {
            if !organize.warnings.isEmpty {
                Button { showsWarnings = true } label: { Label("\(organize.warnings.count.of("place")) \(organize.warnings.count == 1 ? "points" : "point") at old folders", systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor) }.buttonStyle(.borderless)
                    .popover(isPresented: $showsWarnings, arrowEdge: .top) { list("These still name the old places. The app doesn’t change them, so they may need the new path.", organize.warnings.map { ($0.source, $0.note) }) }
            }
            Spacer()
            Text(summary).font(Theme.Text.small).foregroundStyle(Theme.quiet).multilineTextAlignment(.trailing)
            Button { organize.isConfirming = true } label: { Text(settled.count == 0 ? "Nothing to Move" : "Move \(settled.count.of("Item"))…").padding(.horizontal, 6) }.main().controlSize(.extraLarge).disabled(settled.count == 0)
        }
    }
    private var summary: String { [settled.made > 0 ? settled.made.of("new folder") : nil, organize.off.isEmpty ? nil : "\(organize.off.count) unticked"].compactMap { $0 }.joined(separator: ", ") }
    private func list(_ title: String, _ lines: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).fixedSize(horizontal: false, vertical: true)
            ScrollView { VStack(alignment: .leading, spacing: 8) { ForEach(lines.indices, id: \.self) { i in VStack(alignment: .leading, spacing: 1) { Text(lines[i].0).font(Theme.Text.strong); Text(lines[i].1).font(Theme.Text.small).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true) } } }.frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 240).scrollBounceBehavior(.basedOnSize)
        }.padding(14).frame(width: 340)
    }
}

// MARK: - Trees

/// A line in a tree. Names inside a project have no item of their own, since they never move by themselves.
struct TreeRow: Identifiable, Equatable { let id: String, item: Int?, name: String, depth: Int }

private struct TreeCard<Row: View>: View {
    let title: String, note: String?
    var more = ""
    let rows: [TreeRow]
    let selected: Int?, pick: (Int) -> Void
    @ViewBuilder let row: (TreeRow) -> Row
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) { Text(title).font(Theme.Text.heading); Spacer(); if let note { Text(note).font(Theme.Text.small).foregroundStyle(Theme.quiet).help(more) } }.padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 6)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    // A lazy list guesses the height of rows it hasn't drawn, and jumping to one left a gap above it. Only very long trees need it.
                    Group { if isLong { LazyVStack(spacing: 1) { lines } } else { VStack(spacing: 1) { lines } } }.padding(5)
                }
                // Picking something on one side brings it into view on the other.
                .onChange(of: selected) { if let selected { withAnimation(isLong ? nil : Theme.quick) { reader.scrollTo("\(selected)") } } }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).card()
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
    private var isLong: Bool { rows.count > 400 }
    private var lines: some View {
        ForEach(rows) { line in
            row(line).padding(.leading, 6 + Double(line.depth) * 15).padding(.trailing, 6).padding(.vertical, 3).frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                .background { if let id = line.item, id == selected { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor.opacity(0.16)) } }
                .contentShape(.rect).onTapGesture { if let id = line.item { pick(id) } }
        }
    }
}

private struct Chevron: View {
    let isOpen: Bool, shows: Bool, name: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.quiet).rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 14, height: 18).contentShape(.rect) }
            .buttonStyle(.plain).opacity(shows ? 1 : 0).disabled(!shows).accessibilityHidden(!shows).accessibilityLabel(isOpen ? "Close \(name)" : "Open \(name)")
    }
}

/// An icon by kind alone, so showing thousands of rows never touches the files.
struct KindIcon: View {
    let item: FolderItem?
    var size = 17.0
    private static var made: [String: NSImage] = [:]
    static func image(_ url: URL?) -> NSImage {
        let key = url?.pathExtension.lowercased() ?? "/"; if let old = made[key] { return old }
        let new = NSWorkspace.shared.icon(for: url == nil ? .folder : UTType(filenameExtension: key) ?? .data); made[key] = new; return new
    }
    var body: some View {
        Image(nsImage: Self.image(item?.kind == .file ? item?.url : nil)).resizable().frame(width: size, height: size)
            .overlay(alignment: .bottomTrailing) { if item?.isProject == true { Image(systemName: "shippingbox.fill").font(.system(size: size * 0.42)).foregroundStyle(.white).padding(size * 0.07).background(Hue.tangerine.deep, in: .circle).offset(x: size * 0.18, y: size * 0.12) } }
            .accessibilityHidden(true)
    }
}
private struct Inner: View { let name: String; var body: some View { Text(name).font(.system(size: 11.5)).foregroundStyle(Theme.quiet).lineLimit(1).truncationMode(.middle).padding(.leading, 18) } }

private struct BeforeRow: View {
    @ObservedObject var organize: OrganizeModel
    let map: FolderMap, plan: FolderPlan, settled: Settled, row: TreeRow
    var body: some View {
        if let id = row.item {
            let item = map[id], change = plan.changes.first { $0.id == id }, isGone = settled.gone.contains(id), problem = settled.problems[id]
            HStack(alignment: .top, spacing: 5) {
                Chevron(isOpen: organize.openBefore.contains(id), shows: item.isFolder && (item.isWhole || !item.children.isEmpty), name: item.name) { organize.reveal(id); organize.openBefore.formSymmetricDifference([id]) }
                if change != nil { Toggle(isOn: Binding { !organize.off.contains(id) } set: { _ in organize.toggle(id) }) { Text("Change \(item.name)") }.toggleStyle(.checkbox).labelsHidden().controlSize(.small).padding(.top, 1) }
                KindIcon(item: item)
                Button { organize.pick(id) } label: { VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(.system(size: 12.5)).foregroundStyle(isGone ? Theme.quiet : Theme.ink).lineLimit(1).truncationMode(.middle)
                    if let problem { Text(problem).font(Theme.Text.small).foregroundStyle(Theme.alert).fixedSize(horizontal: false, vertical: true) }
                    else if isGone, let change { Text(change.reason).font(Theme.Text.small).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true) }
                }.contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel(item.name + (isGone ? ", will be emptied" : "")).accessibilityHint(change?.reason ?? "")
                Spacer(minLength: 0)
                if isGone { Text("Emptied").font(Theme.Text.small).foregroundStyle(Theme.quiet).padding(.top, 2) }
            }.help(item.stays ?? "")
        } else { Inner(name: row.name) }
    }
}

private struct AfterRow: View {
    @ObservedObject var organize: OrganizeModel
    let map: FolderMap, plan: FolderPlan, settled: Settled, row: TreeRow
    var body: some View {
        if let id = row.item, let node = settled.nodes[id] {
            let item = map.holds(id) ? map[id] : nil, change = plan.changes.first { $0.id == id }, isNew = item == nil, isChanged = node.isMoved || node.was != nil
            HStack(alignment: .top, spacing: 5) {
                Chevron(isOpen: organize.openAfter.contains(id), shows: isNew ? !node.children.isEmpty : item!.isFolder && (item!.isWhole || !node.children.isEmpty), name: node.name) { organize.reveal(id); organize.openAfter.formSymmetricDifference([id]) }
                KindIcon(item: item)
                Button { organize.pick(id) } label: { VStack(alignment: .leading, spacing: 1) {
                    Text(node.name).font(.system(size: 12.5, weight: isChanged || isNew ? .medium : .regular)).lineLimit(1).truncationMode(.middle)
                    if let was = node.was { Text(was).font(Theme.Text.small).foregroundStyle(Theme.faint).strikethrough(color: Theme.faint).lineLimit(1).truncationMode(.middle) }
                    if isChanged, !isNew { Text(why(id, node, change)).font(Theme.Text.small).foregroundStyle(Theme.quiet).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                }.contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel(node.name + (isNew ? ", new" : node.was.map { ", was called \($0)" } ?? (node.isMoved ? ", moved" : ""))).accessibilityHint(isChanged ? why(id, node, change) : "")
                Spacer(minLength: 0)
                if isNew { Text("New").font(Theme.Text.small).foregroundStyle(Theme.quiet).padding(.top, 2) }
            }
            .padding(.vertical, isChanged || isNew ? 2 : 0).padding(.trailing, 4)
            .background { if isChanged || isNew { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Hue.tangerine.back.opacity(0.42)) } }
        } else { Inner(name: row.name) }
    }
    private func why(_ id: Int, _ node: Settled.Node, _ change: FolderChange?) -> String {
        if let change, !organize.off.contains(id) { return change.reason }
        guard map.holds(id), let up = map[id].parent else { return "" }
        return up == 0 ? "From \(map.isHome ? "Home" : map.root.lastPathComponent)" : "From \(map.path(up))"
    }
}

// MARK: - Saying yes, and what happened

struct ConfirmMoves: View {
    @ObservedObject var organize: OrganizeModel
    let settled: Settled
    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                Image(nsImage: KindIcon.image(nil)).resizable().frame(width: 60, height: 60).accessibilityHidden(true)
                Text("Move \(settled.count.of("item")) on your disk?").font(.system(size: 17, weight: .bold))
                Text("This really moves files in \(organize.startName). Projects go as they are, and nothing is deleted." + (settled.gone.isEmpty ? "" : " \(settled.gone.count.of("folder")) left empty \(settled.gone.count == 1 ? "goes" : "go") to the Trash.") + " Undo puts everything back.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            if !organize.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label("These still point at the old places and may stop working until you update them:", systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                    Warnings(warnings: organize.warnings)
                }
            }
            HStack(spacing: 10) {
                Button { organize.isConfirming = false } label: { Text("Cancel").frame(maxWidth: .infinity) }.keyboardShortcut(.cancelAction)
                Button { organize.apply() } label: { Text("Move \(settled.count.of("Item"))").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
            }.controlSize(.large)
        }.padding(20).frame(width: 440)
    }
}

private struct Warnings: View {
    let warnings: [OldPath]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(warnings) { w in VStack(alignment: .leading, spacing: 1) { Text(w.source).font(Theme.Text.strong).lineLimit(1).truncationMode(.middle); Text(w.note).font(Theme.Text.small).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true) } }
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
        }.scrollBounceBehavior(.basedOnSize).frame(height: min(136, Double(warnings.count) * 40 + 20)).card(12)
    }
}

private struct OrganizeDone: View {
    @ObservedObject var organize: OrganizeModel
    let result: Organizer.Result
    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            VStack(spacing: 6) {
                Image(systemName: result.moved == 0 ? "tray" : "checkmark.circle.fill").font(.system(size: 40)).foregroundStyle(result.moved == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.green)).accessibilityHidden(true)
                Text(result.moved == 0 ? "Nothing moved" : "\(result.moved.of("item")) moved").font(Theme.Text.title)
                Text([result.made > 0 ? "\(result.made.of("new folder"))." : nil, result.emptied > 0 ? "\(result.emptied.of("empty folder")) went to the Trash." : nil, result.record == nil ? nil : "Every move is written down, so Undo works later too."].compactMap { $0 }.joined(separator: " ")).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if !result.skipped.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(result.skipped.count.of("item")) stayed where \(result.skipped.count == 1 ? "it was" : "they were")").font(Theme.Text.heading)
                    ScrollView { VStack(alignment: .leading, spacing: 7) { ForEach(result.skipped) { s in VStack(alignment: .leading, spacing: 1) { Text(s.name).font(Theme.Text.strong); Text(s.why).font(Theme.Text.small).foregroundStyle(Theme.quiet) } } }.padding(12).frame(maxWidth: .infinity, alignment: .leading) }.scrollBounceBehavior(.basedOnSize).frame(height: min(136, Double(result.skipped.count) * 40 + 20)).card(12)
                }.frame(maxWidth: 440)
            }
            if !organize.warnings.isEmpty, result.moved > 0 {
                VStack(alignment: .leading, spacing: 6) { Text("Still pointing at old places").font(Theme.Text.heading); Warnings(warnings: organize.warnings) }.frame(maxWidth: 440)
            }
            HStack(spacing: 10) {
                if result.record != nil { Button("Undo") { organize.undo() }.main(false) }
                Button("Show in Finder") { NSWorkspace.shared.open(organize.start) }.main(false)
                Button("Done") { organize.startOver() }.main().keyboardShortcut(.defaultAction)
            }.controlSize(.large)
            Spacer(minLength: 0)
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Folders lying about on the left, and the same ones in a short, straight tree.
struct OrganizeScene: View {
    private func folder(_ color: Color, _ size: Double = 40) -> some View { Image(systemName: "folder.fill").font(.system(size: size)).foregroundStyle(color.gradient).shadow(color: .black.opacity(0.18), radius: 4, y: 2) }
    private func line(_ hue: Hue, _ width: Double, _ inset: Double) -> some View { HStack(spacing: 7) { Image(systemName: "folder.fill").font(.system(size: 15)).foregroundStyle(hue.deep); Capsule().fill(.black.opacity(0.16)).frame(width: width, height: 6); Spacer(minLength: 0) }.padding(.leading, inset) }
    var body: some View {
        ZStack {
            Backing(category: .files)
            ZStack {
                folder(Hue.tangerine.deep).rotationEffect(.degrees(-16)).offset(x: -24, y: -34)
                folder(Hue.leaf.deep, 34).rotationEffect(.degrees(12)).offset(x: 20, y: -10)
                folder(Hue.tangerine.deep, 34).rotationEffect(.degrees(8)).offset(x: -28, y: 14)
                folder(Hue.sky.deep, 30).rotationEffect(.degrees(-9)).offset(x: 14, y: 40)
            }.offset(x: -82)
            Image(systemName: "arrow.right").font(.system(size: 20, weight: .heavy)).foregroundStyle(Theme.color(.files)).offset(x: -18)
            VStack(alignment: .leading, spacing: 9) { line(.tangerine, 46, 0); line(.tangerine, 34, 16); line(.tangerine, 40, 16); line(.leaf, 52, 0); line(.sky, 38, 0) }
                .padding(12).frame(width: 118).background(.white, in: .rect(cornerRadius: 11, style: .continuous)).shadow(color: .black.opacity(0.16), radius: 9, y: 5).offset(x: 70)
        }
    }
}
