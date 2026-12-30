import AppKit
import Core
import Registry
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class ProjectsModel: ObservableObject {
    enum State: Equatable { case idle, looking(Int, of: Int), ready, failed(String) }
    struct Job: Equatable { var title: String, note: String, part: Double }
    /// What happened to what was ticked.
    struct Result { var done: [PutAway] = [], left: [(name: String, why: String)] = [], wasStopped = false }
    enum Outcome { case archived(Result), undone(Int, left: [String]), deleted(Int64, left: [String]), restored(URL), failed(String) }

    @Published var state = State.idle
    @Published var list = OldProjectList()
    @Published var ticked: Set<String> = []
    @Published var months = 6 { didSet { settle() } }
    @Published var place: ArchivePlace
    @Published private(set) var places: [ArchivePlace] = []
    @Published private(set) var shown: [OldProject] = []
    @Published private(set) var kept: [ArchivedProject] = []
    @Published private(set) var job: Job?
    @Published var outcome: Outcome?
    /// What became of work the app was closed in the middle of.
    @Published var news: [String] = []
    private var isTidying = false
    /// A small file someone opened, or the list of everything that's been archived.
    @Published var opened: ArchivedProject?
    @Published var isShowingKept = false
    private var task: Task<Void, Never>?
    private let archives: Archives, finder: ProjectFinder, everywhere: @Sendable () -> [ArchivePlace]
    static let choices = [3: "3 months", 6: "6 months", 12: "a year"]

    init() {
        if let root = Finders.fixture {
            // Checks get places, a list and a Trash of their own, so nothing of theirs reaches this Mac's.
            let limits = Limits(allowed: [root]), here = ArchivePlace(kind: .mac, name: "This Mac", folder: root.appendingPathComponent(Archives.folderName, isDirectory: true)), bin = root.appendingPathComponent(".Trash", isDirectory: true)
            everywhere = { [here] }
            archives = Archives(list: ArchiveList(file: root.appendingPathComponent(".archived.json")), limits: limits, places: everywhere) { url in
                try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
                let to = bin.appendingPathComponent("\(UUID().uuidString) \(url.lastPathComponent)"); try FileManager.default.moveItem(at: url, to: to); return to
            }
            finder = ProjectFinder(limits: limits, home: root)
        } else { archives = Archives(); finder = ProjectFinder(); everywhere = { ArchivePlace.all() } }
        let all = everywhere(); places = all; place = all[0]; kept = archives.list.all
    }

    var picked: [OldProject] { shown.filter { ticked.contains($0.id) && $0.hold == nil } }
    var total: Int64 { picked.reduce(0) { $0 + $1.size } }
    var isBusy: Bool { job != nil }

    /// Finishes or takes back what was going on when the app was last closed. Asked at every start, and again when a drive arrives.
    func tidy() {
        guard !isBusy, !isTidying else { return }
        isTidying = true
        Task { let found = await archives.finishInterrupted(); isTidying = false; if !found.isEmpty { news += found.map(\.words); if !isBusy { refresh() } } }
    }
    func refresh() {
        places = everywhere(); kept = archives.list.all
        // A drive that has gone can't stay chosen.
        if !places.contains(place) { place = places[0] }
    }
    func look(in folder: URL) {
        guard !isBusy else { return }
        // From then on Home keeps the count.
        if folder.standardizedFileURL == Findings.home.standardizedFileURL { Kept.store.set(true, forKey: "projectsLooked") }
        task?.cancel(); refresh(); outcome = nil; opened = nil; isShowingKept = false; state = .looking(0, of: 0)
        task = Task {
            do {
                let found = try await finder.look(in: folder) { done, all in Task { @MainActor in if case .looking = self.state { self.state = .looking(done, of: all) } } }
                list = found; settle(); state = .ready
            } catch is CancellationError { state = .idle } catch { state = .failed(error.localizedDescription) }
        }
    }
    func stop() { task?.cancel(); if !isBusy { state = .idle } }
    func settle() {
        shown = list.untouched(for: months)
        ticked = Set(shown.filter { $0.hold == nil && $0.caution == nil }.map(\.id))
    }

    func archive() {
        let these = picked, to = place
        guard !these.isEmpty, !isBusy else { return }
        outcome = nil; job = Job(title: "Packing “\(these[0].name)”", note: "", part: 0)
        task = Task {
            var result = Result()
            for (i, one) in these.enumerated() {
                if Task.isCancelled { result.wasStopped = true; break }
                do {
                    result.done.append(try await archives.archive(one, to: to) { step, part in
                        // Packing and checking each read every byte, so each is about half.
                        let title = step == .checking ? "Checking the copy of “\(one.name)”" : "Packing “\(one.name)”", along = (step == .checking ? 0.5 : 0) + part / 2
                        Task { @MainActor in self.show(Job(title: title, note: these.count == 1 ? one.size.bytes : "\(i + 1) of \(these.count)", part: (Double(i) + along) / Double(these.count))) }
                    })
                } catch is CancellationError { result.wasStopped = true; break } catch { result.left.append((one.name, error.localizedDescription)) }
            }
            let gone = Set(result.done.map(\.project.folder)); list.drop(gone); shown.removeAll { gone.contains($0.id) }; ticked.subtract(gone)
            job = nil; outcome = .archived(result); refresh()
        }
    }
    /// A late word about progress mustn't bring back a job that's over.
    private func show(_ next: Job) { if job != nil, next != job { job = next } }

    func undo(_ result: Result) {
        var back = 0, left: [String] = []
        for one in result.done { do { try archives.undo(one); back += 1 } catch { left.append(error.localizedDescription) } }
        outcome = .undone(back, left: left); refresh()
    }
    func deleteOriginals(_ result: Result) {
        guard !isBusy else { return }
        job = Job(title: "Checking the archives once more", note: "", part: 0)
        task = Task {
            var freed: Int64 = 0, left: [String] = []
            for (i, one) in result.done.enumerated() {
                show(Job(title: "Checking the archives once more", note: one.project.name, part: Double(i) / Double(result.done.count)))
                do { try await archives.deleteOriginal(one); freed += one.project.size } catch is CancellationError { left.append("Stopped. What’s left is still in the Trash."); break } catch { left.append(error.localizedDescription) }
            }
            job = nil; outcome = .deleted(freed, left: left)
        }
    }

    // MARK: Bringing back

    func open(stub: URL) {
        do { let project = try Archives.read(stub: stub); if !isBusy { outcome = nil }; opened = project } catch { outcome = .failed(error.localizedDescription) }
        refresh()
    }
    func isHere(_ project: ArchivedProject) -> Bool { archives.find(project) != nil }
    func canLeaveThisMac(_ project: ArchivedProject) -> Bool { archives.canLeaveThisMac(project) }
    func leaveThisMac(_ project: ArchivedProject) { do { try archives.leaveThisMac(project); refresh() } catch { outcome = .failed(error.localizedDescription) } }
    func reveal(_ project: ArchivedProject) { if let file = archives.find(project) { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
    func choose(for project: ArchivedProject) {
        let panel = NSOpenPanel(); panel.message = "Choose “\(URL(fileURLWithPath: project.archive).lastPathComponent)”"; panel.prompt = "Restore"
        if panel.runModal() == .OK, let file = panel.url { restore(project, from: file) }
    }
    func restore(_ project: ArchivedProject, from file: URL? = nil) {
        guard !isBusy else { return }
        outcome = nil; job = Job(title: "Restoring “\(project.name)”", note: "", part: 0)
        task = Task {
            do {
                let back = try await archives.restore(project, from: file) { step, part in
                    let title = switch step { case .fetching: "Getting “\(project.name)” from iCloud"; case .checking: "Checking “\(project.name)”"; default: "Restoring “\(project.name)”" }
                    Task { @MainActor in self.show(Job(title: title, note: project.size.bytes, part: step == .checking ? 0.5 + part / 2 : step == .fetching ? 0 : part / 2)) }
                }
                outcome = .restored(back); if opened?.id == project.id { opened = nil }
            } catch is CancellationError {} catch { outcome = .failed(error.localizedDescription) }
            job = nil; refresh(); if kept.isEmpty { isShowingKept = false }
        }
    }
}

/// Whole projects nobody has worked on for months, packed away in one press and brought back in another.
struct ProjectsView: View {
    @ObservedObject var projects: ProjectsModel
    @EnvironmentObject var model: AppModel
    var body: some View {
        Group {
            if let job = projects.job { Working(title: job.title, note: job.note, part: job.part) { projects.stop() } }
            else if let one = projects.opened { VStack(spacing: 0) { result; Opened(projects: projects, project: one) } }
            else if projects.isShowingKept { VStack(spacing: 0) { result; Kept(projects: projects) } }
            else { finding }
        }
        .toolbar {
            if !projects.isBusy {
                if projects.opened != nil || projects.isShowingKept { ToolbarItem { Button { projects.opened = nil; projects.isShowingKept = false; projects.outcome = nil } label: { Label("Find Projects", systemImage: "magnifyingglass") }.help("Find old projects") } }
                else {
                    if !projects.kept.isEmpty { ToolbarItem { Button { projects.isShowingKept = true; projects.outcome = nil } label: { Label("Archived", systemImage: "archivebox") }.help("See what’s archived") } }
                    if projects.state == .ready { ToolbarItem { Button { projects.state = .idle; projects.outcome = nil } label: { Label("Look Somewhere Else", systemImage: "folder") }.help("Look somewhere else") } }
                }
            }
        }
        .onAppear { projects.refresh(); projects.tidy(); if let given = model.attached.first { model.attached = []; projects.look(in: given) } }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification).merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification))) { _ in if !projects.isBusy { projects.refresh(); projects.tidy() } }
    }

    @ViewBuilder private var result: some View {
        if !projects.news.isEmpty {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "info.circle.fill").font(.system(size: 24)).foregroundStyle(Color.accentColor).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) { ForEach(Array(projects.news.enumerated()), id: \.offset) { Text($1).fixedSize(horizontal: false, vertical: true) } }.font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                Button("Done") { projects.news = [] }
            }.padding(16).card().padding(.horizontal, 20).padding(.top, 12)
        }
        if let outcome = projects.outcome { ProjectsResult(projects: projects, outcome: outcome).padding(.horizontal, 20).padding(.top, 12) }
    }

    @ViewBuilder private var finding: some View {
        switch projects.state {
        case .idle:
            VStack(spacing: 0) {
                result
                FolderPicker(title: "Put old projects away", note: "Packs projects you haven’t touched in months into one file each. A small file stays behind to bring each one back.") { ArchiveScene() } start: { projects.look(in: $0) }
            }
        case .looking(let done, let all): Working(title: all == 0 ? "Looking for projects" : "Adding up their sizes", note: all == 0 ? nil : "\(done) of \(all)", part: all == 0 ? nil : Double(done) / Double(all)) { projects.stop() }
        case .failed(let why): Message(symbol: "exclamationmark.triangle", title: "That didn’t work", note: why, button: "Try Again") { projects.state = .idle }
        case .ready: VStack(spacing: 0) { result; header; Divider(); if projects.shown.isEmpty { nothing } else { rows } }
        }
    }

    private var nothing: some View {
        Message(symbol: "checkmark.circle", title: "Nothing old enough here", note: projects.list.seen == 0 ? "There are no projects in this folder." : "Of \(projects.list.seen.of("project")), none has been left for \(ProjectsModel.choices[projects.months]!)\(projects.list.small > 0 ? " and is big enough to be worth it" : "").")
    }

    private var header: some View {
        let picked = projects.picked, again = picked.reduce(0) { $0 + $1.weight.madeAgain }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: Theme.Space.l) {
                HStack(alignment: .firstTextBaseline, spacing: 26) {
                    if picked.isEmpty { number(projects.shown.reduce(0) { $0 + $1.size }, "in \(projects.shown.count.of("old project")), none picked", .secondary) } else { number(projects.total, "in \(picked.count.of("project"))", .primary) }
                    if again > 0 { number(again, "of it packages and build files", .secondary) }
                }
                Spacer()
                Button { projects.archive() } label: { Label(picked.count < 2 ? "Archive Project" : "Archive \(picked.count) Projects", systemImage: "archivebox").padding(.horizontal, 6) }.buttonStyle(.borderedProminent).controlSize(.extraLarge).disabled(picked.isEmpty)
            }
            HStack(spacing: 18) {
                Picker("Untouched for", selection: $projects.months) { ForEach(ProjectsModel.choices.keys.sorted(), id: \.self) { Text(ProjectsModel.choices[$0]!).tag($0) } }.fixedSize()
                Picker("Keep in", selection: $projects.place) { ForEach(projects.places) { Label($0.name, systemImage: $0.symbol).tag($0) } }.fixedSize()
                Spacer(minLength: 0)
            }
            Text(note).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3)
        }.padding(.horizontal, 24).padding(.vertical, 14)
    }
    private var note: String {
        let how = "Each one is packed into a single file and compared with the original, byte for byte. Only then does the original move to the Trash."
        return projects.place.kind == .cloud ? how + " The packed file also takes room on this Mac until iCloud has it." : how
    }
    private func number(_ bytes: Int64, _ what: String, _ style: HierarchicalShapeStyle) -> some View {
        VStack(alignment: .leading, spacing: -2) { Amount(bytes: bytes); Text(what).font(.system(size: 13)).foregroundStyle(.secondary) }.foregroundStyle(style).fixedSize().accessibilityElement(children: .ignore).accessibilityLabel("\(bytes.bytes) \(what)")
    }

    private var rows: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(projects.shown) { row($0); Divider().padding(.leading, 90) }
                if projects.list.small > 0 { Text("\(projects.list.small.of("other old project")) \(projects.list.small == 1 ? "is" : "are") too small to be worth archiving.").font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.vertical, 12) }
            }.padding(.horizontal, 24).padding(.vertical, 6)
        }
    }
    private func row(_ one: OldProject) -> some View {
        let on = projects.ticked.contains(one.id) && one.hold == nil
        return HStack(spacing: 14) {
            if one.hold == nil { Tick(name: "Archive \(one.name)", state: on ? .on : .off) { if on { projects.ticked.remove(one.id) } else { projects.ticked.insert(one.id) } } }
            else { Image(systemName: "lock.fill").font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 18).accessibilityHidden(true) }
            Image(nsImage: NSWorkspace.shared.icon(for: .folder)).resizable().frame(width: 38, height: 38).frame(width: 44, height: 42).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(one.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text("\(one.project.kind.title), \(one.url.place)").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text("Last worked on \(one.weight.worked.formatted(.dateTime.month(.wide).year()))").foregroundStyle(.secondary).lineLimit(1)
                if let why = one.hold ?? one.caution { Text(why).font(.system(size: 11)).foregroundStyle(one.hold == nil ? .primary : .secondary).lineLimit(2).help(why) }
            }.font(.system(size: 12)).frame(width: 230, alignment: .leading)
            Text(one.size.bytes).font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(on ? .primary : .secondary).frame(width: 78, alignment: .trailing)
                .help(one.weight.madeAgain > 0 ? "\(one.weight.madeAgain.bytes) of it is packages and build files" : "")
        }.padding(.vertical, 7).opacity(one.hold == nil ? 1 : 0.7)
            .contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([one.url]) } }
    }

    /// Everything that's been put away.
    private struct Kept: View {
        @ObservedObject var projects: ProjectsModel
        var body: some View {
            if projects.kept.isEmpty { Message(symbol: "archivebox", title: "Nothing is archived") }
            else {
                ScrollView { LazyVStack(spacing: 0) { ForEach(projects.kept) { row($0); Divider().padding(.leading, 58) } }.padding(.horizontal, 24).padding(.vertical, 6) }
            }
        }
        private func row(_ one: ArchivedProject) -> some View {
            let here = projects.isHere(one)
            return HStack(spacing: 14) {
                Image(systemName: "archivebox.fill").font(.system(size: 22)).foregroundStyle(Theme.color(.files)).frame(width: 44, height: 42).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(one.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text(here ? "Archived \(one.archived.formatted(date: .abbreviated, time: .omitted)), \(one.where), \(one.packed.bytes)" : Archives.missing(one)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text("\(one.size.bytes) unpacked").font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                if here { Button("Restore") { projects.restore(one) }.accessibilityLabel("Restore \(one.name)") } else { Button("Choose…") { projects.choose(for: one) }.accessibilityLabel("Choose the archive of \(one.name)") }
            }.padding(.vertical, 7)
                .contextMenu {
                    if here { Button("Show in Finder") { projects.reveal(one) } }
                    if projects.canLeaveThisMac(one) { Button("Remove Download") { projects.leaveThisMac(one) } }
                }
        }
    }

    /// What a small file stands for, shown when it's opened.
    private struct Opened: View {
        @ObservedObject var projects: ProjectsModel
        let project: ArchivedProject
        var body: some View {
            let here = projects.isHere(project)
            Welcome(title: project.name, note: here ? "\(project.size.bytes) in \(project.files.of("file")), archived \(project.archived.formatted(date: .long, time: .omitted)) and kept \(project.where)." : Archives.missing(project)) { ArchiveScene() } controls: {
                VStack(spacing: 10) {
                    if here { Button { projects.restore(project) } label: { Label("Restore", systemImage: "arrow.uturn.backward").padding(.horizontal, 10) }.buttonStyle(.borderedProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction) }
                    else { Button("Choose the Archive…") { projects.choose(for: project) }.controlSize(.large) }
                    Text("It comes back beside the file you opened, just as it was.").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// What happened, with a way back.
private struct ProjectsResult: View {
    @ObservedObject var projects: ProjectsModel
    let outcome: ProjectsModel.Outcome
    @State private var asking = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch outcome {
            case .archived(let result): archived(result)
            case .undone(let count, let left): line(left.isEmpty ? "arrow.uturn.backward.circle.fill" : "exclamationmark.circle.fill", left.isEmpty ? .accentColor : .orange, "Put back \(count.of("project"))", ""); reasons(left)
            case .deleted(let freed, let left): line(left.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill", left.isEmpty ? .green : .orange, "Freed \(freed.bytes)", "The packed copies are untouched."); reasons(left)
            case .restored(let folder): line("checkmark.circle.fill", .green, "“\(folder.lastPathComponent)” is back", folder.place) { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) } }
            case .failed(let why): line("exclamationmark.circle.fill", .orange, "That didn’t work", why)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).card()
    }

    @ViewBuilder private func archived(_ result: ProjectsModel.Result) -> some View {
        let was = result.done.reduce(0) { $0 + $1.project.size }, now = result.done.reduce(0) { $0 + $1.project.packed }
        HStack(spacing: 14) {
            Image(systemName: result.done.isEmpty ? "exclamationmark.circle.fill" : "checkmark.circle.fill").font(.system(size: 28)).foregroundStyle(result.done.isEmpty ? .orange : .green).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.done.isEmpty ? "Nothing was archived" : "Archived \(result.done.count.of("project"))\(result.wasStopped ? " before you stopped" : "")").font(Theme.Text.heading)
                Text(result.done.isEmpty ? "Everything is where it was." : result.done.count == 1 ? "The original is in the Trash. The space comes back once it’s deleted from there." : "The originals are in the Trash. The space comes back once they’re deleted from there.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            if !result.done.isEmpty { figure("In Trash", was.bytes); figure("Packed", now.bytes) }
        }
        reasons(result.left.map { "Left “\($0.name)” alone. \($0.why)" })
        HStack {
            if !result.done.isEmpty {
                Button { projects.undo(result) } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                Button(result.done.count == 1 ? "Delete Original…" : "Delete Originals…") { asking = true }
            }
            Spacer(); close
        }
        .confirmationDialog(result.done.count == 1 ? "Delete the original of “\(result.done[0].project.name)” for good?" : "Delete the originals of \(result.done.count) projects for good?", isPresented: $asking) {
            Button("Delete for Good", role: .destructive) { projects.deleteOriginals(result) }
        } message: { Text("This can’t be undone. The packed copies are read through once more first, and will then be the only ones.") }
    }
    @ViewBuilder private func reasons(_ all: [String]) -> some View {
        ForEach(Array(all.prefix(4).enumerated()), id: \.offset) { Text($1).font(.system(size: 11.5)).foregroundStyle(Theme.alert).fixedSize(horizontal: false, vertical: true) }
        if all.count > 4 { Text("And \((all.count - 4).of("other")).").font(.system(size: 11.5)).foregroundStyle(Theme.alert) }
    }
    private func line(_ symbol: String, _ color: Color, _ title: String, _ note: String, @ViewBuilder more: () -> some View = { EmptyView() }) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text(title).font(Theme.Text.heading); if !note.isEmpty { Text(note).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }
            Spacer(); more(); close
        }
    }
    private var close: some View { Button("Done") { projects.outcome = nil } }
    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) { Text(value).font(.system(size: 19, weight: .bold, design: .rounded)).monospacedDigit(); Text(label).font(.system(size: 11)).foregroundStyle(.secondary) }.accessibilityElement(children: .combine)
    }
}

extension ArchivePlace { var symbol: String { switch kind { case .mac: "laptopcomputer"; case .drive: "externaldrive"; case .cloud: "icloud" } } }
extension ArchivedProject { var `where`: String { switch place { case .mac: "on this Mac"; case .cloud: "in iCloud Drive"; case .drive: "on “\(placeName)”" } } }

/// Folders going into a box.
struct ArchiveScene: View {
    var body: some View {
        ZStack {
            Backing(category: .files)
            folder(.docs).rotationEffect(.degrees(-12)).offset(x: -40, y: -34)
            folder(.audio).rotationEffect(.degrees(11)).offset(x: 40, y: -36)
            folder(.developer).overlay { Text("</>").font(.system(size: 17, weight: .black, design: .monospaced)).foregroundStyle(.white).offset(y: 5) }.offset(y: -46)
            Image(systemName: "archivebox.fill").font(.system(size: 88, weight: .bold)).foregroundStyle(Theme.color(.files)).shadow(color: .black.opacity(0.2), radius: 8, y: 4).offset(y: 26)
        }
    }
    private func folder(_ category: ToolCategory) -> some View { Image(systemName: "folder.fill").font(.system(size: 58, weight: .bold)).foregroundStyle(Theme.color(category).gradient).shadow(color: .black.opacity(0.18), radius: 6, y: 3) }
}
