import Foundation

/// Which folders editors have open. Cursor and VS Code write that down for themselves, and it's read here and goes nowhere.
public enum Editors {
    static let telling = ["com.microsoft.VSCode": "Code", "com.microsoft.VSCodeInsiders": "Code - Insiders", "com.todesktop.230313mzl4w4u92": "Cursor", "com.vscodium": "VSCodium", "com.exafunction.windsurf": "Windsurf"]
    /// These don't say, so a project whose files changed today counts as open while one of them runs.
    static let quiet = ["com.apple.dt.Xcode", "dev.zed.Zed", "com.sublimetext.4", "com.sublimetext.3", "com.panic.Nova", "com.google.android.studio", "com.barebones.bbedit", "com.macromates.TextMate", "org.vim.MacVim"]

    public static func isQuiet(_ id: String) -> Bool { quiet.contains(id) || id.hasPrefix("com.jetbrains.") }

    public static func open(_ running: [String], support: URL = .applicationSupportDirectory) -> (folders: Set<String>, quiet: Bool) {
        var folders: Set<String> = [], isQuiet = running.contains(where: Self.isQuiet)
        for id in running { guard let name = telling[id] else { continue }
            guard let data = try? Data(contentsOf: support.appending(path: "\(name)/User/globalStorage/storage.json")), let found = read(data) else { isQuiet = true; continue }
            folders.formUnion(found)
        }
        return (folders, isQuiet)
    }
    static func read(_ data: Data) -> Set<String>? {
        guard let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let state = top["windowsState"] as? [String: Any] else { return nil }
        let windows = (state["openedWindows"] as? [[String: Any]] ?? []) + [state["lastActiveWindow"] as? [String: Any]].compactMap { $0 }
        return Set(windows.compactMap { ($0["folder"] as? String).flatMap(URL.init(string:)) }.filter(\.isFileURL).map(\.path))
    }
}
