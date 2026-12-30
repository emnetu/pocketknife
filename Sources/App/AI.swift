import AppKit
import Core
import Registry
import SwiftUI

/// Which provider the person connected. Being signed in to a provider's tool isn't enough: nothing is sent until they connect it here.
@MainActor final class AIModel: ObservableObject {
    static let shared = AIModel()
    @Published var statuses: [String: AIStatus] = [:]
    @Published var signingIn: String?
    @Published var problems: [String: String] = [:]
    @AppStorage("aiProvider", store: Kept.store) private var chosen = ""
    /// Previews and tests put a stand-in here.
    var stand: AIProvider?

    /// Checks use this to act as someone who has connected nothing, without touching the real choice.
    var alone = false
    var provider: AIProvider? { stand ?? (alone ? nil : Providers.all.first { $0.id == chosen }) }
    /// Who answers Ask. Apple's model on this Mac does when nobody is connected, so Ask works without signing in to anything.
    var asker: AIProvider? { provider ?? (Writer.macProblem == nil ? MacProvider() : nil) }
    var staysHere: Bool { provider == nil }
    func isChosen(_ provider: AIProvider) -> Bool { chosen == provider.id }

    func refresh() async {
        await withTaskGroup(of: (String, AIStatus).self) { group in
            for provider in Providers.all { group.addTask { (provider.id, await provider.status()) } }
            for await (id, status) in group { statuses[id] = status }
        }
    }
    func use(_ provider: AIProvider) { chosen = provider.id }
    func disconnect() { chosen = "" }
    func signIn(_ provider: AIProvider) {
        signingIn = provider.id; problems[provider.id] = nil
        Task {
            do {
                try await provider.signIn()
                statuses[provider.id] = await provider.status()
                if case .signedIn = statuses[provider.id] { use(provider) }
            } catch { problems[provider.id] = error.localizedDescription }
            signingIn = nil
            NSApp.activate()
        }
    }
}

extension AIProvider {
    var tool: String { switch id { case "claude": "Claude Code"; case "chatgpt": "the Codex CLI"; default: "the GitHub Copilot CLI" } }
    var guide: URL {
        let pages = ["claude": "https://code.claude.com/docs/en/setup", "chatgpt": "https://developers.openai.com/codex/cli"]
        return URL(string: pages[id] ?? "https://docs.github.com/copilot/how-tos/set-up/install-copilot-cli")!
    }
    var button: String { id == "copilot" ? "Sign in with GitHub" : "Sign In" }
}

struct AISettings: View {
    @ObservedObject var ai = AIModel.shared
    var body: some View {
        Form {
            Section { ForEach(Providers.all, id: \.id) { row($0) } } header: {
                Text("Connect one to ask in plain words")
                Text("You sign in on the provider’s own page. \(AppInfo.name) never sees your password or a key.")
            }
            Section("What gets sent") {
                fact("sparkle.magnifyingglass", "Ask", "Your words, and the names, kinds and sizes of files you attach.")
                fact("sparkles", "Free Up Space", "The names, folders, sizes and dates of up to 200 files.")
                fact("tortoise", "What’s Slowing My Mac", "When you press the button: the names, commands, project names and load of programs. Passwords and keys are taken out first.")
                fact("list.bullet.indent", "Organize My Mac", "The names, folders, sizes, dates and kinds of up to 260 folders and files, and what you ask about them.")
                fact("gearshape.arrow.triangle.2.circlepath", "Rules", "The sentence you type and the names of your folders. For rules that judge, also the names, sizes, dates and kinds of new files as they arrive, and a few file names from each folder.")
                fact("doc.text", "Summarize and Ask a Document", "Nothing, unless you turn it on for a document. Then the text in it.")
                fact("lock", "Everything else", "Nothing. No other tool sends anything to a provider.")
            }
        }
        .formStyle(.grouped).frame(width: 520, height: 730)
        .task { if ai.stand == nil { await ai.refresh() } }
    }

    private func fact(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(Color.accentColor).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) { Text(title); Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }.padding(.vertical, 2)
    }

    private func row(_ provider: AIProvider) -> some View {
        let status = ai.statuses[provider.id], chosen = ai.isChosen(provider)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) { Text(provider.name).fontWeight(.medium); if chosen, case .signedIn = status { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true) } }
                Text(line(provider, status, chosen)).font(.system(size: 11.5)).foregroundStyle(ai.problems[provider.id] != nil ? AnyShapeStyle(Theme.alert) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if ai.signingIn == provider.id { ProgressView().controlSize(.small) } else {
                switch status {
                case nil: ProgressView().controlSize(.small)
                case .missing: Link("How to Install", destination: provider.guide)
                case .signedOut: Button(provider.button) { ai.signIn(provider) }
                case .signedIn where chosen: Button("Disconnect") { ai.disconnect() }
                case .signedIn: Button("Use \(provider.name)") { ai.use(provider) }
                }
            }
        }.padding(.vertical, 3)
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

/// Opens Settings on the AI page.
struct AISettingsLink: View {
    var title = "Connect AI"
    var primary = true
    var sparkle = false
    @AppStorage("settingsPage", store: Kept.store) private var page = "general"
    var body: some View {
        SettingsLink { if sparkle { Label { Text(title) } icon: { Spark(size: 13).accessibilityHidden(true) } } else { Text(title) } }.main(primary)
            .simultaneousGesture(TapGesture().onEnded { page = "ai"; NSApp.activate() })
    }
}
