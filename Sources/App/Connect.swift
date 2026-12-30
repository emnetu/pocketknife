import AppKit
import Core
import Registry
import SwiftUI

/// What an AI does in each place it's used, and exactly what it's sent there.
enum AIUse: String, CaseIterable, Identifiable {
    case overview = "home", ask, freeUp = "free-up-space", slow = "slow-mac", organize = "organize-mac", rules, document = "summarize"
    var id: String { rawValue }
    var tool: Tool? { Tools.find(rawValue) }
    var name: String { self == .document ? "Summarize and Ask a Document" : self == .overview ? "Look Over Your Mac" : tool?.name ?? "Ask" }
    var offer: String {
        switch self {
        case .overview: "Have an AI look over your Mac"
        case .ask, .document: "Ask for harder things"
        case .freeUp: "Let an AI choose what could go"
        case .slow: "Let an AI explain what’s running"
        case .organize: "Get better suggestions"
        case .rules: "Say it any way you like"
        }
    }
    var note: String {
        switch self {
        case .overview: "It suggests what’s most worth doing first. Every suggestion opens a page where you decide."
        case .ask, .document: "A connected AI follows longer requests in your own words."
        case .freeUp: "You see every pick, and nothing moves until you say so."
        case .slow: "It says what each program is for. You decide what to quit."
        case .rules: "It turns your sentence into a rule. You see what it would do before you turn it on."
        case .organize: "It works out which folders belong together. You see it all before anything moves."
        }
    }
    /// Said right after connecting, where someone came from.
    func now(_ name: String) -> String {
        switch self {
        case .overview: "\(name) can look over what was found on this Mac and suggest what to do first."
        case .ask, .document: "Ask for what you want in your own words, and \(name) works out the steps."
        case .freeUp: "\(name) can pick from the list of old files. Nothing moves until you say so."
        case .slow: "\(name) can explain each program on the list. You decide what to quit."
        case .rules: "Say what a rule should do in your own words, and \(name) turns it into one."
        case .organize: "\(name) can suggest which folders belong together. You see it all before anything moves."
        }
    }
    /// The button that starts it.
    var go: String { self == .overview ? "Look Over My Mac" : "Start" }
    /// Goes to where it's used. Nothing is sent by that.
    @MainActor func open(_ model: AppModel) {
        model.letChoose = false
        if self == .overview { model.attached = []; model.go(.home); model.showTool(nil) } else { model.showTool(tool ?? Tools.find("ask")) }
    }
    var sends: String {
        switch self {
        case .overview: "Names, folders, sizes and dates of what was found, names of programs, and how full the disk is. Never what’s in a file."
        case .ask: "Your words, and the names, kinds and sizes of files you attach."
        case .freeUp: "Names, folders, sizes and dates of up to 200 files."
        case .slow: "Names, commands, projects and load of programs. Passwords and keys are taken out first."
        case .organize: "Names, folders, sizes, dates and kinds of up to 260 items, and what you ask about them."
        case .rules: "Your sentence and folder names. A rule that sorts also sends each new file’s name, size, date and kind, and a few file names from each folder. Never what’s in a file. Naming files happens on this Mac, but if a rule that sorts watches the same folder, the new name is sent too."
        case .document: "Nothing, unless you pick it for a document. Then the text in it."
        }
    }
}

/// The three providers, each with the one thing to do next.
struct ProviderRows: View {
    /// Just this one, for lists that draw their own lines.
    var only: String?
    @ObservedObject var ai = AIModel.shared
    var body: some View { ForEach(Providers.all.filter { only == nil || $0.id == only }, id: \.id) { row($0) } }

    private func row(_ provider: AIProvider) -> some View {
        let status = ai.statuses[provider.id], chosen = ai.isChosen(provider)
        return HStack(spacing: 12) {
            ProviderMark(name: provider.name, size: 22).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) { Text(provider.name).font(.system(size: 13.5, weight: .semibold)); if chosen, case .signedIn = status { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true) } }
                Text(line(provider, status, chosen)).font(.system(size: 11.5)).foregroundStyle(ai.problems[provider.id] != nil ? AnyShapeStyle(Theme.alert) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true)
            }.layoutPriority(1)
            Spacer(minLength: 0)
            if ai.signingIn == provider.id { ProgressView().controlSize(.small) } else {
                switch status {
                case nil: ProgressView().controlSize(.small)
                case .missing: Link("How to Install", destination: provider.guide).fixedSize()
                case .signedOut: Button(provider.button) { ai.signIn(provider) }
                case .signedIn where chosen: Button("Disconnect") { ai.disconnect() }
                // Already signed in on this Mac, so it's one press away.
                case .signedIn: Button("Use \(provider.name)") { ai.use(provider) }.main(ai.provider == nil)
                }
            }
        }.padding(.vertical, 5)
    }

    private func line(_ provider: AIProvider, _ status: AIStatus?, _ chosen: Bool) -> String {
        if let problem = ai.problems[provider.id] { return problem }
        if ai.signingIn == provider.id { return "Finish signing in on the page that opened." }
        switch status {
        case nil: return "Checking"
        case .missing: return "Needs \(provider.tool), which isn’t installed."
        case .signedOut: return "Signs in through \(provider.tool)."
        case .signedIn(let who): return (chosen ? "Connected" : "Ready") + (who.map { ", as \($0)" } ?? ", through \(provider.tool)")
        }
    }
}

/// The sparkle on a tile, for the top of the page and the sheet.
private struct AITile: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        shape.fill(Theme.pair(0x7048DA, 0x7A55E0).gradient).overlay { shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.5) }
            .overlay { Image(systemName: "sparkles").font(.system(size: 26, weight: .semibold)).foregroundStyle(.white) }
            .frame(width: 54, height: 54).shadow(color: Theme.pair(0x7048DA, 0x000000).opacity(0.3), radius: 8, y: 3).accessibilityHidden(true)
    }
}

/// The provider's logo on a tile, ticked.
private struct Connected: View {
    let name: String
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        shape.fill(Theme.raised).overlay { shape.strokeBorder(Theme.edge) }.overlay { ProviderMark(name: name, size: 30) }.frame(width: 54, height: 54).shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            .overlay(alignment: .bottomTrailing) { Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).symbolRenderingMode(.palette).foregroundStyle(.white, .green).offset(x: 7, y: 7) }.accessibilityHidden(true)
    }
}

/// The AI page in Settings.
struct AISettings: View {
    @ObservedObject var ai = AIModel.shared
    @ObservedObject private var model = AppModel.shared
    /// What gets sent, feature by feature, for whoever wants to read it.
    @State var open = false
    /// The page about the other way round, where AI apps use this one.
    @State var showsApps = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View { if showsApps { AIAppsPage { showsApps = false } } else { providers } }
    private var providers: some View {
        Form {
            Section { ProviderRows() } header: {
                VStack(spacing: 10) {
                    if let provider = ai.provider { Connected(name: provider.name) } else { AITile() }
                    VStack(spacing: 4) {
                        Text(ai.provider.map { "\($0.name) is connected" } ?? "Connect an AI").font(.system(size: 20, weight: .bold)).foregroundStyle(.primary)
                        Text(ai.provider == nil ? "\(AppInfo.name) works without one." : "You’ll see its logo wherever something is sent to it.")
                            .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: 400).frame(maxWidth: .infinity).padding(.top, 6).padding(.bottom, 12).accessibilityElement(children: .combine)
            } footer: { Text("You sign in on the provider’s own page. \(AppInfo.name) never sees your password or a key.").font(.system(size: 11.5)).foregroundStyle(.secondary) }
            if let provider = ai.provider {
                Section("What \(provider.name) can do now") {
                    ForEach([AIUse.overview, .freeUp, .ask]) { use in
                        Button { use.open(model) } label: {
                            HStack(spacing: 12) {
                                icon(use).frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) { Text(use == .ask ? "Ask in your own words" : use.name).fontWeight(.medium); Text(use.now(provider.name)).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                                Spacer(minLength: 0); Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                            }.padding(.vertical, 2).contentShape(.rect)
                        }.buttonStyle(.plain).accessibilityLabel(use == .ask ? "Ask in your own words" : use.name).accessibilityHint(use.now(provider.name))
                    }
                }
            }
            Section {
                // The whole line opens it. A disclosure group only answers to its small arrow.
                Button { withAnimation(still ? nil : Theme.quick) { open.toggle() } } label: {
                    HStack { Text("What gets sent"); Spacer(); Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0)) }.contentShape(.rect)
                }.buttonStyle(.plain).accessibilityLabel("What gets sent").accessibilityValue(open ? "Open" : "Closed")
                if open {
                    ForEach(AIUse.allCases) { use in fact(use.name, use.sends) { icon(use) } }
                    fact("Everything else", "Nothing. No other tool sends anything to a provider.") { Image(systemName: "lock.fill").font(.system(size: 14)).foregroundStyle(.secondary) }
                }
            }
            Section {
                Button { showsApps = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "powerplug").font(.system(size: 16)).foregroundStyle(.secondary).frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) { Text("Connect to AI apps").fontWeight(.medium); Text("Use \(AppInfo.name)’s tools from Claude, Codex or Cursor.").font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                        Spacer(minLength: 0); Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                    }.padding(.vertical, 2).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityLabel("Connect to AI apps").accessibilityHint("Use \(AppInfo.name)’s tools from Claude, Codex or Cursor")
            }
        }
        .formStyle(.grouped).frame(width: 540, height: open ? 760 : ai.provider == nil ? 550 : 750)
        .task { if ai.stand == nil, Finders.fixture == nil { await ai.refresh() } }
    }

    @ViewBuilder private func icon(_ use: AIUse) -> some View { if let tool = use.tool { ToolIcon(tool, size: 26) } else if use == .overview { Image(systemName: "macbook").font(.system(size: 18)).foregroundStyle(.secondary) } }
    private func fact(_ title: String, _ text: String, @ViewBuilder _ icon: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            icon().frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text(title).fontWeight(.medium); Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 2).accessibilityElement(children: .combine)
    }
}

/// Connecting without leaving the page where it's wanted. Once one is connected it says so, and what to do with it.
struct ConnectSheet: View {
    let use: AIUse
    /// Starts what the person came for.
    var then: (@MainActor () -> Void)?
    @State var isDone = false
    @ObservedObject private var ai = AIModel.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Group { if isDone, let provider = ai.provider { done(provider) } else { choose } }.padding(24).frame(width: 500)
            .task { if ai.stand == nil, Finders.fixture == nil { await ai.refresh() } }
            .onChange(of: ai.connections) { withAnimation(still ? nil : Theme.quick) { isDone = true } }
    }
    private func done(_ provider: AIProvider) -> some View {
        VStack(spacing: 18) {
            VStack(spacing: 12) {
                Connected(name: provider.name)
                VStack(spacing: 4) {
                    Text("\(provider.name) is connected").font(.system(size: 20, weight: .bold))
                    Text(use.now(provider.name)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }.accessibilityElement(children: .combine)
            }
            // Pressing the button below sends it, so it's said once more.
            if then != nil { line("paperplane", "What it’s sent", use.sends).frame(maxWidth: .infinity, alignment: .leading) }
            HStack {
                Spacer()
                if let then { Button("Not Now") { dismiss() }.keyboardShortcut(.cancelAction); Button(use.go) { dismiss(); then() }.main().keyboardShortcut(.defaultAction) }
                else { Button("Done") { dismiss() }.main().keyboardShortcut(.defaultAction) }
            }.controlSize(.large)
        }
    }
    private var choose: some View {
        VStack(spacing: 18) {
            VStack(spacing: 10) {
                AITile()
                VStack(spacing: 4) {
                    Text(use.offer).font(.system(size: 20, weight: .bold)).multilineTextAlignment(.center)
                    Text(use.note).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }.accessibilityElement(children: .combine)
            }
            VStack(spacing: 0) {
                ForEach(Array(Providers.all.enumerated()), id: \.element.id) { i, one in if i > 0 { Divider() }; ProviderRows(only: one.id).padding(.vertical, 4) }
            }.padding(.horizontal, 14).card(12)
            VStack(alignment: .leading, spacing: 8) {
                line("paperplane", "What it’s sent", use.sends)
                line("lock", "Your sign-in", "You sign in on the provider’s own page. \(AppInfo.name) never sees your password or a key.")
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack { Text("You can change this in Settings.").font(.system(size: 11.5)).foregroundStyle(.secondary); Spacer(); Button("Not Now") { dismiss() }.keyboardShortcut(.cancelAction).controlSize(.large) }
        }
    }
    private func line(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).frame(width: 18).accessibilityHidden(true)
            (Text(title + ". ").fontWeight(.medium) + Text(text).foregroundStyle(.secondary)).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Offers to connect an AI, right where one would help.
struct ConnectAI: View {
    enum Look { case button, main, pill }
    var title = "Connect AI"
    let use: AIUse
    var look = Look.button
    var sparkle = false
    /// The menu bar panel closes when anything else opens, so from there it goes to Settings instead.
    var inSettings = false
    /// Starts what the person came for, from the sheet that says one is connected.
    var then: (@MainActor () -> Void)?
    @Environment(\.openSettings) private var openSettings
    @AppStorage("settingsPage", store: Kept.store) private var page = "general"
    var body: some View {
        Group {
            switch look {
            case .button: button { label }
            case .main: button { label }.main()
            case .pill: button { label.font(.system(size: 13, weight: .medium)).padding(.horizontal, 14).frame(height: 32).background(Theme.well, in: .capsule).contentShape(.capsule) }.buttonStyle(.plain)
            }
        }
    }
    private func button(@ViewBuilder _ label: () -> some View) -> some View {
        Button { if inSettings { page = "ai"; NSApp.activate(); openSettings() } else { AIModel.shared.offer = .init(use: use, then: then) } } label: { label() }.help("Connect Claude, ChatGPT or Copilot")
    }
    private var label: some View { HStack(spacing: 6) { if sparkle { Spark(size: 13).accessibilityHidden(true) }; Text(title) } }
}

/// Settings, always at the foot of the sidebar.
struct SettingsRow: View {
    @Environment(\.openSettings) private var openSettings
    @State private var over = false
    var body: some View {
        Button { NSApp.activate(); openSettings() } label: {
            HStack(spacing: 7) {
                Image(systemName: "gearshape").font(.system(size: 14)).foregroundStyle(Color.accentColor).frame(width: 21)
                Text("Settings").font(.system(size: 13)); Spacer(minLength: 4)
                Text("⌘,").font(.system(size: 11)).foregroundStyle(.tertiary)
            }.padding(.horizontal, 8.5).frame(height: 28).background(.primary.opacity(over ? 0.07 : 0), in: .rect(cornerRadius: 7, style: .continuous)).contentShape(.rect)
        }.buttonStyle(.plain).padding(.horizontal, 10).padding(.top, 6).onHover { over = $0 }.help("Settings (Command-Comma)").accessibilityLabel("Settings")
    }
}
