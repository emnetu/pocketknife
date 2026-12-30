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
    var stand: AIProvider? { willSet { objectWillChange.send() } }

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
    /// Someone asked to connect one from a page. The window shows the sheet, because the button that asked goes as soon as one is connected.
    struct Offer: Identifiable { let id = UUID(); let use: AIUse; let then: (@MainActor () -> Void)? }
    @Published var offer: Offer?
    /// Goes up each time one is connected, so the sheet that asked for it can say so.
    @Published private(set) var connections = 0
    func use(_ provider: AIProvider) { chosen = provider.id; connections += 1 }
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
