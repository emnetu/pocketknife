import AppKit
import Core
import Registry
import SwiftUI

/// Which AI apps on this Mac can use the tools. The other way round from connecting a provider, which lets this app use an AI.
@MainActor final class AIAppsModel: ObservableObject {
    static let shared = AIAppsModel()
    @Published private(set) var states: [AIApp: AIAppState] = [:]
    @Published private(set) var busy: AIApp?
    /// What to do next, or what went wrong, under the app it's about.
    @Published private(set) var notes: [AIApp: String] = [:]
    @Published private(set) var problems: [AIApp: String] = [:]
    /// The one whose change is being shown before it's made.
    @Published var asking: AIApp?
    private(set) var apps = AIApps()
    var installed: [AIApp] { AIApp.allCases.filter { (states[$0] ?? .missing) != .missing } }
    var hasLooked: Bool { states.count == AIApp.allCases.count }

    func use(_ apps: AIApps) { self.apps = apps; states = [:]; notes = [:]; problems = [:] }
    func refresh() async {
        let apps = apps
        await withTaskGroup(of: (AIApp, AIAppState).self) { group in
            for app in AIApp.allCases { group.addTask { (app, await apps.state(app)) } }
            for await (app, state) in group { states[app] = state }
        }
    }
    func connect(_ app: AIApp) { asking = nil; change(app, "Connected. \(app.restart)") { try await $0.connect(app) } }
    func disconnect(_ app: AIApp) { change(app, "Disconnected. \(app.restart.contains("next") ? "Sessions already open keep it until they end." : app.restart)") { try await $0.disconnect(app) } }
    private func change(_ app: AIApp, _ note: String, _ work: @escaping @Sendable (AIApps) async throws -> Void) {
        guard busy == nil else { return }
        busy = app; notes[app] = nil; problems[app] = nil; let apps = apps
        Task {
            do { try await work(apps); notes[app] = note } catch { problems[app] = error.localizedDescription }
            states[app] = await apps.state(app); busy = nil
        }
    }
    #if DEBUG
    /// For pictures only.
    func stage(_ states: [AIApp: AIAppState], notes: [AIApp: String] = [:]) { self.states = states; self.notes = notes; problems = [:] }
    #endif
}

/// Settings, AI, Connect to AI apps.
struct AIAppsPage: View {
    var back: () -> Void = {}
    @State var showsSetup = false
    var isStaged = false
    @ObservedObject private var model = AIAppsModel.shared
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var still
    private let tick = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
    var body: some View {
        Form {
            Section {
                if !model.hasLooked { HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Looking for AI apps").foregroundStyle(.secondary) } }
                else if model.installed.isEmpty { Text("Claude, Codex and Cursor aren’t on this Mac. Other apps can use the setup below.").foregroundStyle(.secondary) }
                else { ForEach(model.installed) { row($0) } }
            } header: {
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 60, height: 60).accessibilityHidden(true)
                    VStack(spacing: 4) {
                        Text("Connect to AI apps").font(.system(size: 20, weight: .bold)).foregroundStyle(.primary)
                        Text("Let them use \(AppInfo.name)’s tools. Then ask there for things like “blur the faces in this photo”.").font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: 380).frame(maxWidth: .infinity).padding(.bottom, 12).accessibilityElement(children: .combine)
            }
            Section {
                fact("macbook", "Files are worked on here", "On this Mac, by \(AppInfo.name). Your originals stay as they are.")
                fact("paperplane", "Results go to the AI app", "Text from a photo, words from a recording and file names may be sent on to its provider.")
                fact("hand.raised", "Only you can say yes to a cleanup", "An AI app can suggest files for the Trash. Nothing moves until you approve it here.")
            }
            Section {
                Button { withAnimation(still ? nil : Theme.quick) { showsSetup.toggle() } } label: {
                    HStack { Text("Set up another app"); Spacer(); Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(showsSetup ? 90 : 0)) }.contentShape(.rect)
                }.buttonStyle(.plain).accessibilityLabel("Set up another app").accessibilityValue(showsSetup ? "Open" : "Closed")
                if showsSetup {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Add this to the app’s MCP settings.").font(.system(size: 11.5)).foregroundStyle(.secondary)
                        CodeBlock(text: model.apps.setup)
                        Button { let board = NSPasteboard.general; board.clearContents(); board.setString(model.apps.setup, forType: .string); copied = true } label: { Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") }
                            .task(id: copied) { if copied { try? await Task.sleep(for: .seconds(2)); copied = false } }
                    }.padding(.vertical, 2)
                }
            }
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .top, spacing: 0) { HStack { Button(action: back) { Label("AI", systemImage: "chevron.left") }.buttonStyle(.borderless).keyboardShortcut("[").help("Back"); Spacer() }.padding(.horizontal, 20).padding(.top, 12) }
        .frame(width: 540, height: showsSetup ? 800 : 720)
        .task { if !isStaged { await model.refresh() } }
        // Someone may have changed the other app's settings meanwhile.
        .onReceive(tick) { _ in if !isStaged { Task { await model.refresh() } } }
        .sheet(item: $model.asking) { ConnectPreview(app: $0, model: model) }
    }

    private func row(_ app: AIApp) -> some View {
        let state = model.states[app] ?? .off, problem = model.problems[app] ?? { if case .trouble(let why) = state { why } else { nil } }()
        return HStack(spacing: 12) {
            AIAppIcon(place: model.apps.place(app)).frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) { Text(app.name).font(.system(size: 13.5, weight: .semibold)); if state == .on { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true) } }
                Text(problem ?? model.notes[app] ?? line(state)).font(.system(size: 11.5)).foregroundStyle(problem != nil ? AnyShapeStyle(Theme.alert) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true)
            }.layoutPriority(1).accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if model.busy == app { ProgressView().controlSize(.small) } else {
                switch state {
                case .on: Button("Disconnect") { model.disconnect(app) }.fixedSize().accessibilityLabel("Disconnect \(app.name)")
                case .off: Button("Connect…") { model.asking = app }.fixedSize().accessibilityLabel("Connect \(app.name)")
                case .elsewhere: Button("Disconnect") { model.disconnect(app) }.fixedSize().accessibilityLabel("Disconnect \(app.name)"); Button("Update…") { model.asking = app }.fixedSize().accessibilityLabel("Update \(app.name)")
                case .trouble, .missing: EmptyView()
                }
            }
        }.padding(.vertical, 5).disabled(model.busy != nil)
    }
    private func line(_ state: AIAppState) -> String {
        switch state { case .on: "Connected"; case .elsewhere: "Connected to a copy of \(AppInfo.name) that has moved."; default: "Not connected" }
    }
    private func fact(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text(title).fontWeight(.medium); Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 2).accessibilityElement(children: .combine)
    }
}

/// The installed app's own icon, as Finder shows it. A command-line tool has none, so it gets a plain terminal.
private struct AIAppIcon: View {
    let place: URL?
    var body: some View {
        if let place { Image(nsImage: NSWorkspace.shared.icon(forFile: place.path)).resizable().accessibilityHidden(true) }
        else { RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(Theme.pair(0x3A3A3C, 0x48484A)).overlay { Image(systemName: "terminal").font(.system(size: 13, weight: .medium)).foregroundStyle(.white) }.padding(2.5).accessibilityHidden(true) }
    }
}

private struct CodeBlock: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .padding(10).background(Theme.well, in: .rect(cornerRadius: 8, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.edge, lineWidth: 0.5))
    }
}

/// Exactly what will be written, and where, before it is.
struct ConnectPreview: View {
    let app: AIApp
    @ObservedObject var model: AIAppsModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                AIAppIcon(place: model.apps.place(app)).frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect \(app.name)?").font(.system(size: 17, weight: .bold))
                    Text("It can then use \(AppInfo.name)’s tools.").foregroundStyle(.secondary)
                }
            }.accessibilityElement(children: .combine)
            if let problem = model.apps.problem { Label(problem, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).fixedSize(horizontal: false, vertical: true) }
            else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("This is added to its settings").font(.system(size: 12, weight: .medium))
                    CodeBlock(text: model.apps.added(app))
                    Text(model.apps.file(app).path.replacingOccurrences(of: model.apps.home.path, with: "~")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                VStack(alignment: .leading, spacing: 6) {
                    line("doc.on.doc", "A copy of its settings is saved beside them first.")
                    line("arrow.clockwise", app.restart)
                }
            }
            HStack { Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction); Button("Connect") { model.connect(app) }.main().keyboardShortcut(.defaultAction).disabled(model.apps.problem != nil) }.controlSize(.large)
        }.padding(22).frame(width: 460)
    }
    private func line(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) { Image(systemName: symbol).font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: 16).accessibilityHidden(true); Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
    }
}
