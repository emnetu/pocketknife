import Foundation

/// What common programs are, read from how they were started. Anything not here stays "not sure", which is never cleaned up.
enum Known {
    enum Kind: Equatable {
        /// Rebuilds or serves a project while someone works on it. It starts again with one command and keeps nothing.
        case devServer
        case agent(String)
        /// Something an agent starts for itself and talks to directly.
        case agentHelper
        /// Runs somebody's script. What the script does isn't known.
        case script
        /// Meant to wait or keep going, with what for.
        case waits(String)
    }

    /// Programs that run other programs or scripts, so their own name says little.
    static let runtimes: Set<String> = ["node", "python", "python3", "deno", "bun", "ruby", "perl", "php", "java", "npm", "npx", "pnpm", "yarn", "bunx", "uv", "uvx", "tsx", "ts-node", "docker", "docker-compose"]
    static let shells: Set<String> = ["sh", "bash", "zsh", "fish", "dash", "ksh", "tcsh", "login"]
    static let shared = runtimes.union(shells).union(["env", "open", "osascript", "sudo", "caffeinate"])

    static func base(_ word: String) -> String {
        var name = (word.split(separator: "/").last.map(String.init) ?? word).lowercased()
        for ending in [".js", ".mjs", ".cjs", ".py", ".rb", ".ts"] where name.hasSuffix(ending) { name = String(name.dropLast(ending.count)) }
        return name
    }
    static func isRuntime(_ name: String) -> Bool { runtimes.contains(name) || name.hasPrefix("python3.") }

    /// The words that say what it is: its own name, then what it was told to run. Options are left out.
    static func words(_ f: ProcessFacts) -> [String] {
        // Some programs replace their command line with one sentence, such as "next-server (v15.1)".
        let start = f.arguments.first ?? "", first = start.hasPrefix("/") ? start : start.split(separator: " ").first.map(String.init) ?? "", rest = f.arguments.dropFirst()
        var words = [base(first.isEmpty ? f.path : first)]
        let own = base(f.path); if isRuntime(own), own != words[0] { words.insert(own, at: 0) }
        for word in rest where !word.hasPrefix("-") && words.count < 6 { words.append(base(word)) }
        return words
    }
    static func isShell(_ f: ProcessFacts) -> Bool { shells.contains(base(f.path)) }
    /// A shell someone types into, rather than one running a script.
    static func isPrompt(_ f: ProcessFacts) -> Bool { isShell(f) && f.arguments.dropFirst().allSatisfy { $0.hasPrefix("-") && !($0.dropFirst().first != "-" && $0.contains("c")) } }

    private static let servers: Set<String> = ["vite", "next", "next-server", "nuxt", "nuxi", "webpack", "webpack-dev-server", "parcel", "astro", "gatsby", "remix", "react-scripts", "expo", "metro", "storybook", "start-storybook", "turbo", "esbuild", "rollup", "tsc", "tsserver", "nodemon", "ts-node-dev", "live-server", "http-server", "browser-sync", "http.server", "vitest", "jest", "watchman", "postcss", "tailwindcss", "sass", "hugo", "jekyll"]
    private static let tasks: Set<String> = ["dev", "start", "serve", "watch", "storybook", "develop", "preview"]
    private static let agents = ["claude": "Claude Code", "codex": "Codex", "copilot": "Copilot", "gemini": "Gemini CLI", "aider": "Aider", "opencode": "OpenCode", "cursor-agent": "Cursor Agent", "goose": "Goose", "amp": "Amp"]
    private static let waiters: [String: String] = [
        "ngrok": "Keeps a tunnel open to this Mac.", "cloudflared": "Keeps a tunnel open to this Mac.", "autossh": "Keeps a connection open.", "tailscaled": "Keeps this Mac on your private network.",
        "runner.listener": "Waiting for GitHub Actions jobs.", "gitlab-runner": "Waiting for GitLab jobs.", "buildkite-agent": "Waiting for Buildkite jobs.",
        "n8n": "Runs your n8n automations.", "node-red": "Runs your Node-RED automations.", "huginn": "Runs your automations.", "celery": "Waiting for jobs to run.", "pm2": "Keeps other programs running.",
        "postgres": "A database, ready for other programs.", "mysqld": "A database, ready for other programs.", "mariadbd": "A database, ready for other programs.", "redis-server": "A database, ready for other programs.", "mongod": "A database, ready for other programs.",
        "ollama": "Runs AI models for other programs.", "llama-server": "Runs AI models for other programs.", "syncthing": "Keeps your files in sync.", "rclone": "Moves files to or from the cloud.", "rsync": "Copying files.", "restic": "Backing up files.",
        "tmux": "Keeps your terminal sessions.", "screen": "Keeps your terminal sessions.", "caffeinate": "Keeps the Mac awake.", "ffmpeg": "Working on a video or sound.", "jupyter": "Holds the work in your notebooks.", "jupyter-lab": "Holds the work in your notebooks.", "jupyter-notebook": "Holds the work in your notebooks.", "ipykernel_launcher": "Holds the work in your notebooks.",
        "crond": "A scheduled job.", "cron": "A scheduled job.",
    ]
    static let syncApps: Set<String> = ["com.getdropbox.dropbox", "com.google.drivefs", "com.microsoft.OneDrive", "com.microsoft.OneDrive-mac", "com.box.desktop", "com.backblaze.Backblaze", "com.resilio.Sync", "com.nextcloud.desktopclient", "com.synology.CloudStationUI", "me.proton.drive"]
    static let containerApps: Set<String> = ["com.docker.docker", "dev.kdrag0n.MacVirt", "dev.orbstack.OrbStack", "io.podmandesktop.PodmanDesktop", "io.rancherdesktop.app"]

    static func kind(_ f: ProcessFacts) -> Kind? {
        let words = words(f), line = f.arguments.joined(separator: " ").lowercased(), own = Array(words.prefix(3))
        if let name = own.prefix(isRuntime(words[0]) ? 2 : 1).lazy.compactMap({ agents[$0] }).first, !words.contains("mcp") { return .agent(name) }
        if own.contains("stripe"), words.contains("listen") { return .waits("Waiting for Stripe webhooks.") }
        if own.contains("gh"), words.contains("webhook") { return .waits("Waiting for GitHub webhooks.") }
        if own.contains("smee") || own.contains("smee-client") { return .waits("Waiting for GitHub webhooks.") }
        // Only names of programs count here, never words in a file name or an address.
        if own.contains(where: { $0.contains("webhook") }) { return .waits(line.contains("github") ? "Waiting for GitHub webhooks." : "Waiting for webhooks.") }
        if let why = own.lazy.compactMap({ waiters[$0] }).first { return .waits(why) }
        if words[0] == "ssh" { return .waits("A connection to another computer.") }
        // Packages often call their program just "index.js", so the folders it's in count here.
        let places = f.arguments.prefix(4).enumerated().filter { $0.offset == 0 || !$0.element.hasPrefix("-") }.flatMap { $0.element.lowercased().split(separator: "/").suffix(5) }
        if places.contains(where: { $0 == "@modelcontextprotocol" || $0.split(whereSeparator: { "-_@.".contains($0) }).contains("mcp") }) { return .agentHelper }
        if ["npm", "pnpm", "yarn", "bun"].contains(where: own.contains), words.contains(where: { word in tasks.contains(where: { word == $0 || word.hasPrefix($0 + ":") }) }) { return .devServer }
        if own.contains("manage"), words.contains("runserver") { return .devServer }
        if own.contains(where: ["uvicorn", "flask", "rails", "puma"].contains), line.contains("--reload") || line.contains("--debug") { return .devServer }
        if own.contains("docker") || own.contains("docker-compose") { return words.contains("up") || words.contains("logs") ? .devServer : .script }
        if own.contains(where: servers.contains) { return words.contains("build") ? .script : .devServer }
        return isRuntime(words[0]) ? .script : nil
    }

    /// What to call it in a list: "npm run dev", "vite", "train.py".
    static func title(_ f: ProcessFacts) -> String {
        if case .agent(let name)? = kind(f) { return name }
        let words = words(f), plain = f.arguments.dropFirst().filter { !$0.hasPrefix("-") }.map { $0.split(separator: "/").last.map(String.init) ?? $0 }
        if ["npm", "pnpm", "yarn"].contains(where: words.prefix(2).contains) {
            let who = words.first { ["npm", "pnpm", "yarn"].contains($0) }!, rest = plain.drop { base($0).hasPrefix(who) }
            return Secrets.hide(([who] + rest.prefix(2)).joined(separator: " "))
        }
        if words.count > 1, isRuntime(words[0]) {
            guard let script = plain.first(where: { !isRuntime(base($0)) }) else { return words[0] }
            if servers.contains(base(script)) { return base(script) }
            // "index.js" says nothing. The folder it's in usually does.
            let whole = f.arguments.dropFirst().first { $0.hasSuffix("/" + script) } ?? "", folder = whole.split(separator: "/").dropLast().last { !["dist", "build", "src", "bin", "lib", "out"].contains($0) }
            return Secrets.hide(String((["index", "main", "server", "cli", "app", "start", "run"].contains(base(script)) ? folder.map(String.init) ?? script : script).prefix(40)))
        }
        return isRuntime(words[0]) || f.path.isEmpty ? words[0] : base(f.path).allSatisfy { $0.isNumber || $0 == "." } ? words[0] : URL(fileURLWithPath: f.path).lastPathComponent
    }
}
