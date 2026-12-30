import Foundation

/// Something that may still look for a file or folder in its old place after a move.
public struct OldPath: Equatable, Hashable, Sendable, Identifiable {
    /// The item that would move.
    public let item: Int
    /// What points at it, such as ".zshrc" or "Cursor".
    public let source: String
    public let note: String
    public var id: String { "\(item) \(source)" }
}

/// Looks for old paths on this Mac only. What's read here is compared and forgotten. None of it goes to a provider.
public enum OldPaths {
    private static let shells = [".zshrc", ".zprofile", ".zshenv", ".bashrc", ".bash_profile", ".profile", ".config/fish/config.fish", ".aliases", ".gitconfig", ".ssh/config", ".tmux.conf", ".vimrc", ".config/nvim/init.lua"]
    private static let apps = [("Library/Application Support/Code/User/globalStorage/storage.json", "VS Code"), ("Library/Application Support/Cursor/User/globalStorage/storage.json", "Cursor"), ("Library/Application Support/Windsurf/User/globalStorage/storage.json", "Windsurf"), ("Library/Application Support/Zed/settings.json", "Zed"), ("Library/Application Support/obsidian/obsidian.json", "Obsidian"), (".claude.json", "Claude Code"), (".codex/config.toml", "Codex")]
    private static let scripts: Set<String> = ["sh", "command", "zsh", "bash", "fish", "code-workspace", "plist"]

    /// Every item that changes place, and every folder that's emptied and goes. What's inside a moved folder goes along, so it isn't here.
    static func moving(_ map: FolderMap, _ settled: Settled) -> [(id: Int, old: URL)] {
        settled.steps.compactMap { step in switch step { case .move(let id), .empty(let id): (id, map[id].url); case .make: nil } }
    }

    public static func find(_ map: FolderMap, _ settled: Settled, home: URL = .homeDirectory) async -> [OldPath] {
        await Task.detached(priority: .userInitiated) {
            let home = home.resolvingSymlinksInPath().standardizedFileURL, moving = moving(map, settled); guard !moving.isEmpty else { return [] }
            var found: [OldPath] = []
            func look(_ file: URL, _ source: String, _ note: (String) -> String) {
                guard let text = read(file) else { return }
                for (id, old) in moving where mentions(text, old, home: home) && !found.contains(where: { $0.item == id && $0.source == source }) { found.append(.init(item: id, source: source, note: note("“\(map[id].name)”"))) }
            }
            for name in shells { look(home.appendingPathComponent(name), (name as NSString).lastPathComponent, { "Names \($0) by its old place, so a command or shortcut may stop working." }) }
            for (path, app) in apps { look(home.appendingPathComponent(path), app, { "Remembers where \($0) was. Open it again from its new place." }) }
            for folder in ["Library/LaunchAgents", "bin", ".local/bin"] {
                for file in files(home.appendingPathComponent(folder)) { look(file, file.lastPathComponent, { folder == "Library/LaunchAgents" ? "Starts something in \($0) in the background, from its old place." : "A script with the old place of \($0) in it." }) }
            }
            // Scripts that are in the map, wherever they are, and the ones right inside each project.
            for item in map.items {
                if item.kind == .file, scripts.contains(item.url.pathExtension.lowercased()) { look(item.url, item.name) { "A script with the old place of \($0) in it." } }
                if item.isProject { for file in files(item.url) where scripts.contains(file.pathExtension.lowercased()) { look(file, "\(item.name)/\(file.lastPathComponent)") { "A script with the old place of \($0) in it." } } }
            }
            // Links that point into something that moves.
            var links = map[0].weight.links
            for item in map.items where item.isFolder && !item.isWhole { for name in item.fixed { let url = item.url.appendingPathComponent(name); if let to = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) { links[url.path] = to } } }
            for (link, to) in links where !link.contains("/node_modules/") && !link.contains("/.git/") {
                let from = URL(fileURLWithPath: link).deletingLastPathComponent(), target = (to.hasPrefix("/") ? URL(fileURLWithPath: to) : from.appendingPathComponent(to)).standardizedFileURL.path
                for (id, old) in moving {
                    let holdsLink = link.hasPrefix(old.path + "/"), holdsTarget = target == old.path || target.hasPrefix(old.path + "/")
                    // A link with a relative path keeps working when both ends move together.
                    let breaks = to.hasPrefix("/") ? holdsTarget : holdsLink != holdsTarget
                    if breaks { let name = (link as NSString).lastPathComponent; if !found.contains(where: { $0.item == id && $0.source == name }) { found.append(.init(item: id, source: name, note: "A link into “\(map[id].name)” that will lead nowhere.")) } }
                }
            }
            for (id, old) in moving {
                // A folder that's emptied or renamed takes its projects along, so they're looked at too.
                for item in map.items where item.isProject && map.isInside(item.id, id) {
                    if ["venv", ".venv", "env"].contains(where: { MoveLog.exists(item.url.appendingPathComponent("\($0)/pyvenv.cfg")) }) { found.append(.init(item: id, source: item.name, note: "Has a Python environment that only works in its old place. Make it again after the move.")) }
                    let trees = item.url.appendingPathComponent(".git/worktrees"); var info = stat()
                    if !files(trees).isEmpty { found.append(.init(item: id, source: item.name, note: "Has Git worktrees. Run “git worktree repair” in it after the move.")) }
                    else if lstat(item.url.appendingPathComponent(".git").path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, read(item.url.appendingPathComponent(".git"))?.contains("/worktrees/") == true { found.append(.init(item: id, source: item.name, note: "A Git worktree. Run “git worktree repair” in it after the move.")) }
                }
                // Claude Code keeps its history under the folder's path, with every sign turned into a dash.
                let dashed = String(old.path.map { $0.isLetter || $0.isNumber ? $0 : "-" })
                if files(home.appendingPathComponent(".claude/projects")).contains(where: { $0.lastPathComponent == dashed || $0.lastPathComponent.hasPrefix(dashed + "-") }), !found.contains(where: { $0.item == id && $0.source == "Claude Code" }) { found.append(.init(item: id, source: "Claude Code", note: "Keeps past conversations by folder, so the ones about “\(map[id].name)” won’t show up in the new place.")) }
            }
            // One line for each thing that points somewhere: about the project itself, not every folder around it too.
            return found.filter { a in !found.contains { b in b.source == a.source && b.item != a.item && map.isInside(b.item, a.item) } }
        }.value
    }

    private static func files(_ folder: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }
    private static func read(_ url: URL) -> String? {
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size < 5_000_000, info.st_flags & 0x4000_0000 == 0, let data = try? Data(contentsOf: url) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Whether a text names this place, in any of the ways people and programs write one.
    static func mentions(_ text: String, _ old: URL, home: URL) -> Bool {
        var ways = [old.path, old.path.replacingOccurrences(of: " ", with: "\\ "), old.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? old.path]
        if old.path.hasPrefix(home.path + "/") { let rest = String(old.path.dropFirst(home.path.count)); for start in ["~", "$HOME", "${HOME}"] { ways += [start + rest, start + rest.replacingOccurrences(of: " ", with: "\\ ")] } }
        for way in Set(ways) {
            var from = text.startIndex
            while let hit = text.range(of: way, range: from..<text.endIndex) {
                // "~/dev" isn't in "~/dev-old".
                if hit.upperBound == text.endIndex || !(text[hit.upperBound].isLetter || text[hit.upperBound].isNumber || "-_.%".contains(text[hit.upperBound])) { return true }
                from = hit.upperBound
            }
        }
        return false
    }
}
