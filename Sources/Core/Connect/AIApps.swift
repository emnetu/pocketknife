import AppKit
import Foundation
import Registry

/// Another AI app on this Mac that can be told about this one's tools.
public enum AIApp: String, CaseIterable, Identifiable, Sendable {
    case claude, claudeCode, codex, cursor
    public var id: String { rawValue }
    public var name: String { switch self { case .claude: "Claude Desktop"; case .claudeCode: "Claude Code"; case .codex: "Codex"; case .cursor: "Cursor" } }
    /// What has to happen before it notices, once connected or disconnected.
    public var restart: String {
        switch self {
        case .claude: "Quit Claude and open it again."
        case .cursor: "Quit Cursor and open it again."
        case .claudeCode: "It works from the next session you start."
        case .codex: "It works from the next Codex session. Quit the ChatGPT app and open it again."
        }
    }
    var bundleID: String? { switch self { case .claude: "com.anthropic.claudefordesktop"; case .cursor: "com.todesktop.230313mzl4w4u92"; case .claudeCode, .codex: nil } }
    /// Where it keeps its settings, inside the home folder.
    var path: String { switch self { case .claude: "Library/Application Support/Claude/claude_desktop_config.json"; case .claudeCode: ".claude.json"; case .codex: ".codex/config.toml"; case .cursor: ".cursor/mcp.json" } }
    /// The two that come with a command of their own for this. It knows their format, and takes turns with sessions that are open.
    var command: String? { switch self { case .claudeCode: "claude"; case .codex: "codex"; case .claude, .cursor: nil } }
}

public enum AIAppState: Equatable, Sendable {
    /// Not on this Mac.
    case missing
    case off, on
    /// Connected to a copy of this app that has moved or gone.
    case elsewhere
    /// Its settings can't be read, or have something else under our name. Nothing is changed then.
    case trouble(String)
}

/// Connects and disconnects them. It adds or removes one entry, and copies the settings file first.
public struct AIApps: Sendable {
    public static let name = "pocketknife", helper = "pocketknife-mcp"
    public let home: URL, server: URL
    let find: @Sendable (String) -> URL?, look: @Sendable (String) -> URL?

    /// Tests give a made-up home folder, and say what's installed.
    public init(home: URL = Finders.fixture ?? .homeDirectory, server: URL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(AIApps.helper)"), find: (@Sendable (String) -> URL?)? = nil, look: (@Sendable (String) -> URL?)? = nil) {
        self.home = home; self.server = server
        self.look = look ?? { id in NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }
        self.find = find ?? { command in
            CLI(command: command).program ?? (command == "codex" ? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex")?.appendingPathComponent("Contents/Resources/codex-cli/bin/codex") : nil).flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil }
        }
    }

    /// The app itself, for its icon. Command-line tools have none.
    public func place(_ app: AIApp) -> URL? { app.bundleID.flatMap(look) }
    /// The settings file, by its real place, so a linked one stays a link.
    public func file(_ app: AIApp) -> URL { home.appendingPathComponent(app.path).resolvingSymlinksInPath() }
    private func isInstalled(_ app: AIApp) -> Bool { app.command.map { find($0) != nil } ?? (place(app) != nil) }

    /// Why this copy of the app shouldn't be written into anyone's settings. It would be gone again soon.
    public var problem: String? {
        let path = server.path
        guard FileManager.default.isExecutableFile(atPath: path) else { return "Part of \(AppInfo.name) is missing. Download it again." }
        return path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/") ? "Move \(AppInfo.name) to your Applications folder first, and open it from there." : nil
    }

    // MARK: What it says now

    public func state(_ app: AIApp) async -> AIAppState {
        guard isInstalled(app) else { return .missing }
        do {
            guard let command = try await current(app) else { return .off }
            if command == server.path { return .on }
            // Ours by its name, whichever copy of the app it's in. Anything else under this name was put there by someone else.
            return (command as NSString).lastPathComponent == Self.helper ? .elsewhere : .trouble("It already has something else called “\(Self.name)”, so nothing was changed.")
        } catch { return .trouble((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }
    }
    /// The program our entry starts, or nil without one.
    private func current(_ app: AIApp) async throws -> String? {
        guard FileManager.default.fileExists(atPath: file(app).path) else { return nil }
        if app == .codex {
            let (text, ok) = try await run(app, ["mcp", "get", Self.name, "--json"])
            guard ok else {
                // It fails the same way for a missing entry and for settings it can't read. Its own list tells those apart.
                guard try await run(app, ["mcp", "list", "--json"]).ok else { throw Problem("Codex can’t read its own settings, so nothing was changed.") }
                return nil
            }
            return (try? JSON.read(text))?["transport"].map { $0["command"]?.text ?? "" } ?? ""
        }
        guard let entry = try ConfigText.entry(Self.name, in: read(app)) else { return nil }
        return entry["command"]?.text ?? ""
    }
    private func read(_ app: AIApp) throws -> String {
        guard let data = FileManager.default.contents(atPath: file(app).path) else { throw Problem("macOS doesn’t let \(AppInfo.name) read \(app.name)’s settings.") }
        guard let text = String(data: data, encoding: .utf8) else { throw Problem("\(app.name)’s settings aren’t plain text.") }
        return text
    }

    // MARK: What would be added

    private func entry(_ app: AIApp?) -> JSON {
        switch app {
        case .claude: .map(["command": .string(server.path)])
        case .claudeCode: .map(["type": .string("stdio"), "command": .string(server.path), "args": .array([]), "env": .object([])])
        // Cursor asks for the type, and those that don't need it take it too.
        default: .map(["type": .string("stdio"), "command": .string(server.path)])
        }
    }
    /// The entry itself, exactly as it will be written.
    public func added(_ app: AIApp) -> String {
        app == .codex ? "[mcp_servers.\(Self.name)]\ncommand = \(JSON.quoted(server.path))" : "\(JSON.quoted(Self.name)): " + entry(app).written(indent: "  ")
    }
    /// For any app that isn't listed. Most read this form.
    public var setup: String { JSON.map([ConfigText.list: .object([.init(key: Self.name, value: entry(nil))])]).written(indent: "  ") }

    // MARK: Changing it

    /// Copies the settings, then adds our entry. Returns the copy, or nil when there were no settings yet.
    @discardableResult public func connect(_ app: AIApp) async throws -> URL? {
        if let problem { throw Problem(problem) }
        let now = await state(app)
        if case .trouble(let why) = now { throw Problem(why) }
        guard now != .missing else { throw Problem("\(app.name) isn’t on this Mac.") }
        guard now != .on else { return nil }
        let copy = try backUp(app)
        if app.command != nil {
            if now == .elsewhere { _ = try await run(app, remove(app)) }
            let done = try await run(app, ["mcp", "add"] + (app == .claudeCode ? ["--scope", "user"] : []) + [Self.name, "--", server.path])
            guard done.ok else { throw Problem("\(app.name) didn’t accept the change.") }
        } else { try change(app) { try ConfigText.adding(Self.name, entry(app), to: $0) } }
        guard await state(app) == .on else { throw Problem("\(app.name)’s settings didn’t keep the change. Quit it and try again.") }
        return copy
    }
    /// Takes out our entry, wherever it points, and nothing else.
    @discardableResult public func disconnect(_ app: AIApp) async throws -> URL? {
        let now = await state(app)
        if case .trouble(let why) = now { throw Problem(why) }
        guard now == .on || now == .elsewhere else { return nil }
        let copy = try backUp(app)
        if app.command != nil {
            guard try await run(app, remove(app)).ok else { throw Problem("\(app.name) didn’t accept the change.") }
        } else { try change(app) { try ConfigText.removing(Self.name, from: $0) } }
        guard await state(app) == .off else { throw Problem("\(app.name)’s settings didn’t keep the change. Quit it and try again.") }
        return copy
    }
    private func remove(_ app: AIApp) -> [String] { ["mcp", "remove"] + (app == .claudeCode ? ["--scope", "user"] : []) + [Self.name] }

    private func change(_ app: AIApp, _ edit: (String) throws -> String) throws {
        let file = file(app), isThere = FileManager.default.fileExists(atPath: file.path), before = isThere ? try read(app) : ""
        let after = try edit(before)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let next = file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString)")
        defer { unlink(next.path) }
        // A copy of the old one first, so the new one has its permissions and everything else macOS keeps with it.
        if isThere { try FileManager.default.copyItem(at: file, to: next) }
        if isThere { let handle = try FileHandle(forWritingTo: next); try handle.truncate(atOffset: 0); try handle.write(contentsOf: Data(after.utf8)); try handle.synchronize(); try handle.close() }
        else { guard FileManager.default.createFile(atPath: next.path, contents: Data(after.utf8), attributes: [.posixPermissions: 0o600]) else { throw Problem("\(app.name)’s settings couldn’t be saved.") } }
        // The app itself may have saved in the meantime, and that isn't ours to undo.
        guard isThere ? (try? read(app)) == before : !FileManager.default.fileExists(atPath: file.path) else { throw Problem("\(app.name) changed its settings just now. Try again.") }
        guard rename(next.path, file.path) == 0 else { throw Problem("\(app.name)’s settings couldn’t be saved.") }
    }

    /// Beside the original and with the same permissions, because settings can hold keys. The newest five stay.
    private func backUp(_ app: AIApp) throws -> URL? {
        let file = file(app), files = FileManager.default, folder = file.deletingLastPathComponent(), start = file.lastPathComponent + ".pocketknife-backup-"
        guard files.fileExists(atPath: file.path) else { return nil }
        let stamp = Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)", locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian)))
        var copy = folder.appendingPathComponent(start + stamp), n = 2
        while files.fileExists(atPath: copy.path) { copy = folder.appendingPathComponent("\(start)\(stamp)-\(n)"); n += 1 }
        do { try files.copyItem(at: file, to: copy) } catch { throw Problem("\(app.name)’s settings couldn’t be copied first, so nothing was changed.") }
        let old = ((try? files.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix(start) }.sorted().dropLast(5)
        for name in old { unlink(folder.appendingPathComponent(name).path) }
        return copy
    }

    private func run(_ app: AIApp, _ arguments: [String]) async throws -> (output: String, ok: Bool) {
        guard let command = app.command, let program = find(command) else { throw Problem("\(app.name) isn’t on this Mac.") }
        // Its own home folder decides which settings it changes, so a made-up one can never reach the real ones.
        let cli = CLI(command: command, extra: ["HOME": home.path]), lines = Lines(), place = try CLI.emptyFolder()
        defer { try? FileManager.default.removeItem(at: place) }
        do { try await Helper.run(program, arguments, environment: cli.environment, folder: place, limit: 30) { lines.add($0) }; return (lines.all, true) }
        catch is HelperFailed { return (lines.all, false) }
    }
}
