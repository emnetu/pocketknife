import AppKit
import CoreServices
import Foundation
import Registry

/// One thing that starts by itself, with what it uses and what macOS knows about how much it's needed.
public struct StartupUse: Identifiable, Equatable, Sendable {
    public enum State: Sendable { case on, off
        /// Set up to start, but macOS didn't load it at this login.
        case notStarted
    }
    public var item: StartupItem
    public var name: String
    /// The app it belongs to, for its icon.
    public var app: URL?
    public var state: State
    /// Why it can be turned off. Nil whenever there's any doubt.
    public var advice: String?
    /// Nothing speaks against turning it off, so it can be put forward as a choice. It says nothing about whether it's used.
    public var isChoice = false
    /// What it is, or what's known about its use.
    public var note: String
    /// Nil while it isn't running.
    public var memory: Int64?, processor: Double?
    /// Another way of counting memory, for programs macOS says little about.
    public var isEstimate = false
    public var id: String { item.id }
    public var isRunning: Bool { memory != nil }
    public init(item: StartupItem, name: String, app: URL? = nil, state: State = .on, advice: String? = nil, note: String = "", memory: Int64? = nil, processor: Double? = nil) { self.item = item; self.name = name; self.app = app; self.state = state; self.advice = advice; self.note = note; self.memory = memory; self.processor = processor }
}

public struct StartupReport: Equatable, Sendable {
    public enum Order: String, CaseIterable, Sendable { case memory = "Memory", processor = "Processor" }
    public var all: [StartupUse]
    /// The app hasn't been around long enough to know which apps get looked at.
    public var isLearning = false
    public init(_ all: [StartupUse], isLearning: Bool = false) { self.all = all; self.isLearning = isLearning }
    /// While nothing can fairly be called unused: the heaviest that can be turned off, to choose from. Apps that open at login and are closed again come after the running ones.
    public func choices(by order: Order) -> [StartupUse] { unused.isEmpty ? Array(Self.sort(kept.filter(\.isChoice), by: order).prefix(3)) : [] }
    /// What starts by itself and nobody seems to use.
    public var unused: [StartupUse] { all.filter { $0.state == .on && $0.advice != nil } }
    /// Everything else that starts by itself.
    public var kept: [StartupUse] { all.filter { $0.state == .on && $0.advice == nil } }
    public var off: [StartupUse] { all.filter { $0.state == .off } }
    public var notStarted: [StartupUse] { all.filter { $0.state == .notStarted } }

    /// The heaviest first, and what isn't running last.
    public static func sort(_ list: [StartupUse], by order: Order) -> [StartupUse] {
        func size(_ u: StartupUse) -> Double { order == .memory ? u.memory.map(Double.init) ?? -1 : u.processor ?? -1 }
        return list.sorted { a, b in size(a) != size(b) ? size(a) > size(b) : a.name.localizedStandardCompare(b.name) == .orderedAscending }
    }

    /// Reads everything as it is now. It only looks. `fronts` remembers when apps were in front, and `turnedOn` holds what was switched on since the last login.
    public static func look(fronts: FrontLog = FrontLog(), turnedOn: Set<String> = [], now: Date = .now) async -> StartupReport {
        let items = await StartupItem.all(), apps = await MainActor.run { Surroundings.running() }
        return await Task.detached(priority: .userInitiated) {
            let mine = ProcessReader.read(now: now).processes, parents = ProcessReader.parents(), awake = ProcessReader.keepingAwake()
            let whole = await ProcessReader.estimates(Set(items.compactMap { $0.reach == .system ? $0.pid : nil }))
            return StartupReport(items.map { item in
                var facts = StartupFacts(now: now, item: item)
                facts.look(running: apps)
                facts.programs = programs(of: item, app: facts.app, in: mine, parents: parents, apps: apps)
                facts.isAwake = facts.programs.contains { awake.contains($0.pid) }
                facts.quietDays = facts.bundleID.flatMap(fronts.quietDays)
                facts.wasTurnedOn = turnedOn.contains(item.id)
                var use = facts.judge()
                if item.reach == .system, let pid = item.pid, let e = whole[pid] { use.memory = e.memory; use.processor = e.age > 0 ? e.cpu / e.age : nil; use.isEstimate = true }
                return use
            }, isLearning: fronts.watchedDays < StartupFacts.quiet)
        }.value
    }

    /// The programs an item stands for: the app with its helpers, or what launchd started and everything that came from it.
    static func programs(of item: StartupItem, app: URL?, in all: [ProcessFacts], parents: [Int32: Int32], apps: [Surroundings.App]) -> [ProcessFacts] {
        var roots: Set<Int32> = []
        if item.source == .openAtLogin {
            // macOS can run an app from a hidden copy, so its identifier counts too.
            let id = item.belongsTo.first
            roots = Set(all.filter { $0.path.hasPrefix(item.file.path + "/") }.map(\.pid) + apps.filter { $0.bundleID != nil && $0.bundleID == id }.map(\.pid))
        } else if let pid = item.pid { roots = [pid] }
        guard !roots.isEmpty else { return [] }
        let byPid = Dictionary(all.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        return all.filter { f in
            var at = f.pid
            for _ in 0..<64 {
                if roots.contains(at) { return true }
                // What someone started from a prompt is theirs, not the terminal's.
                if let one = byPid[at], Known.isPrompt(one) { return false }
                guard let up = parents[at], up > 1, up != at else { return false }
                at = up
            }
            return false
        }
    }
}

/// Everything known about one item. The judging itself reads nothing, so it can be tested with made-up facts.
struct StartupFacts {
    var now: Date, item: StartupItem
    /// The app it belongs to, and whether that app is open.
    var app: URL?, appName: String?, bundleID: String?, isOpen = false
    var hasWindows = false
    /// Its program is certainly not on this Mac any more.
    var isGone = false
    /// So is the whole app it belongs to.
    var isAppGone = false
    /// The app has no windows of its own to open: it lives in the menu bar or out of sight.
    var isUnseen = false
    /// The file the innermost app around its program opens with.
    var mainProgram: String?
    /// When macOS last saw the app opened, and when anything the app saves last changed. Nil when that isn't known.
    var opened: Date?, changed: Date?
    /// On how many days in a row Pocketknife ran without this app being in front.
    var quietDays: Int?
    var programs: [ProcessFacts] = [], isAwake = false, wasTurnedOn = false

    /// Not opened for this long counts as not used. The dates of files say less, so those need longer.
    static let unopened: TimeInterval = 30 * 86_400, unchanged: TimeInterval = 90 * 86_400
    static let quiet = 14

    func judge() -> StartupUse {
        var use = StartupUse(item: item, name: name, app: app)
        use.state = !item.isOn ? .off : item.isLoaded == false ? (wasTurnedOn ? .on : .notStarted) : .on
        if !programs.isEmpty {
            use.memory = programs.reduce(0) { $0 + $1.memory }
            let age = now.timeIntervalSince(programs.map(\.key.started).min() ?? now)
            if age >= 10 { use.processor = programs.reduce(0) { $0 + $1.cpu } / age }
        }
        use.advice = advice; use.isChoice = isChoice
        use.note = wasTurnedOn && item.isLoaded != true ? "Starts again at your next login." : note
        return use
    }

    /// What to call it: the app whose main program it is, or the program itself.
    var name: String {
        if item.source == .openAtLogin { return item.file.deletingPathExtension().lastPathComponent }
        if item.source == .registered { return appName.map { "\($0) helper" } ?? item.label }
        // A shell or an interpreter says nothing about what it runs.
        var path = item.program
        if Known.shared.contains(Known.base(path)) || Known.isRuntime(Known.base(path)) { path = item.arguments.dropFirst().first { $0.hasPrefix("/") } ?? "" }
        let parts = path.split(separator: "/").map(String.init)
        guard let file = parts.last else { return item.label }
        if let app = parts.last(where: { $0.hasSuffix(".app") }).map({ String($0.dropLast(4)) }), file == mainProgram || file.lowercased() == app.lowercased() { return app }
        return file
    }

    private var isApple: Bool { item.label.hasPrefix("com.apple.") || bundleID?.hasPrefix("com.apple.") == true || ProcessReader.isSystem(item.program) && item.program.hasPrefix("/System/") }
    private var isOurs: Bool { bundleID == AppID.own || item.label.hasPrefix(AppID.own) }
    private var purpose: String? { StartupKnown.purpose(item, appName: appName, bundleID: bundleID) }

    /// It starts the app itself rather than some part of it.
    private var isItself: Bool { item.source == .openAtLogin || appName == name }
    private var gone: String { isAppGone && !isItself ? "\(appName ?? "Its app") isn’t on this Mac any more, so this has nothing to do." : "What it starts isn’t on this Mac any more." }

    /// Nothing depends on it, as far as can be seen.
    private var isHarmless: Bool {
        // Works without being seen, so not seeing it used says nothing.
        guard purpose == nil, !isAwake, programs.allSatisfy({ $0.ports.isEmpty && !$0.isPartial }) else { return false }
        // It runs, but macOS won't show an ordinary app what it's doing.
        guard item.pid == nil || !programs.isEmpty else { return false }
        // One that only runs when another program asks for it costs nothing until then.
        return (item.startsAtLogin || item.every != nil) && appName != nil
    }
    /// Safe to put forward, and worth it: it's running, or it's an app that opens at every login for nothing.
    private var isChoice: Bool {
        guard item.isOn, item.isLoaded != false, item.canSwitch, !isApple, !isOurs, !isGone, isHarmless else { return false }
        // Without a window nobody can tell whether it's busy talking to another computer.
        if !hasWindows, programs.contains(where: \.reachesOut) { return false }
        return !programs.isEmpty || item.source == .openAtLogin
    }

    /// The one reason it can go, when there is a clear one.
    var advice: String? {
        guard item.isOn, item.isLoaded != false, !isApple, !isOurs else { return nil }
        if isGone { return gone }
        guard isHarmless, let appName else { return nil }
        // Nobody opens a helper by hand, so when that last happened says nothing about it.
        guard !(isUnseen && isItself) else { return nil }
        if item.source == .openAtLogin, isOpen, hasWindows, let quietDays, quietDays >= Self.quiet { return "Opens at every login, but you haven’t looked at it on any of the \(quietDays) days \(AppInfo.name) has watched." }
        // An open app may be in use since the day it was opened, and what talks to other computers may be working.
        guard !isOpen, !programs.contains(where: \.reachesOut) else { return nil }
        let still = changed.map { now.timeIntervalSince($0) }
        if let opened {
            guard now.timeIntervalSince(opened) >= Self.unopened, still.map({ $0 >= Self.unopened }) ?? true else { return nil }
            return "You last opened \(appName) \(Self.ago(now.timeIntervalSince(opened)))."
        }
        if let changed, let still, still >= Self.unchanged { return "\(appName) hasn’t saved anything since \(Self.day(changed))." }
        return nil
    }

    /// What's known about it when there's no reason to turn it off.
    var note: String {
        if isGone { return gone }
        if let purpose { return purpose }
        if programs.contains(where: { !$0.ports.isEmpty }) { return "Other programs connect to it." }
        guard let appName else { return "macOS doesn’t say which app this belongs to." }
        let still = changed.flatMap { now.timeIntervalSince($0) >= Self.unchanged ? "hasn’t saved anything since \(Self.day($0))" : nil }
        if isItself {
            if isOpen { return hasWindows ? "Open now." : "Works in the menu bar or in the background." }
            // The date of an app that opens by itself is that of the last login.
            return still.map { "It \($0)." } ?? (item.source == .openAtLogin ? "Opens at login, but isn’t open now." : "Not open right now.")
        }
        if isOpen { return "Part of \(appName), which is open now." }
        if let opened { return "Part of \(appName), which you last opened \(Self.ago(now.timeIntervalSince(opened)))." }
        return still.map { "Part of \(appName), which \($0)." } ?? "Part of \(appName). macOS doesn’t say when you last opened it."
    }

    static func ago(_ seconds: TimeInterval) -> String {
        let days = Int(seconds / 86_400)
        return days < 1 ? "in the last day" : days < 2 ? "yesterday" : days < 60 ? "\(days) days ago" : days < 730 ? "\(days / 30) months ago" : "\(days / 365) years ago"
    }
    private static func day(_ date: Date) -> String { date.formatted(Date.FormatStyle(locale: Locale(identifier: "en_US")).month(.wide).year()) }

    // MARK: Reading

    mutating func look(running apps: [Surroundings.App], library: URL = .libraryDirectory) {
        find()
        if let place = app?.path { let one = apps.filter { $0.place == place || $0.bundleID != nil && $0.bundleID == bundleID }; isOpen = !one.isEmpty; hasWindows = one.contains(where: \.hasWindows) }
        if let app, !isGone {
            opened = MDItemCreateWithURL(nil, app as CFURL).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) } as? Date
            changed = bundleID.flatMap { Self.lastSaved($0, app.deletingPathExtension().lastPathComponent, in: library) }
        }
    }
    /// The app it belongs to, going by where its program is and by what it says itself.
    private mutating func find() {
        if item.source != .registered { isGone = Self.isMissing(item.source == .openAtLogin ? item.file.path : item.program) }
        if let end = item.program.range(of: ".app/") {
            let place = String(item.program[..<end.lowerBound]) + ".app"
            // An app kept in a data folder is a helper, unless it opens at login itself.
            if item.source == .openAtLogin || !place.contains("/Application Support/") { app = URL(fileURLWithPath: place) }
        }
        if let end = item.program.range(of: ".app/", options: .backwards) { mainProgram = Bundle(url: URL(fileURLWithPath: String(item.program[..<end.lowerBound]) + ".app"))?.executableURL?.lastPathComponent }
        if item.source == .openAtLogin { app = item.file }
        if app == nil || !FileManager.default.fileExists(atPath: app!.path), let other = item.belongsTo.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first { app = other }
        guard let app else { return }
        isAppGone = Self.isMissing(app.path)
        let info = Bundle(url: app)?.infoDictionary; isUnseen = ["LSUIElement", "LSBackgroundOnly"].contains { key in (info?[key] as? NSNumber)?.boolValue ?? (info?[key] as? NSString)?.boolValue ?? false }
        appName = app.deletingPathExtension().lastPathComponent; if appName?.hasSuffix(".us") == true { appName = String(appName!.dropLast(3)) }
        bundleID = Bundle(url: app)?.bundleIdentifier ?? item.belongsTo.first
    }
    /// True only when macOS says there's no such file. A drive that isn't connected, or a folder that can't be read, proves nothing.
    static func isMissing(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.hasPrefix("/Volumes/") else { return false }
        var info = stat(); return stat(path, &info) != 0 && errno == ENOENT
    }
    /// The last change to what an app saves under its own name. Nil when it keeps its things where macOS doesn't let others look, or has saved nothing.
    static func lastSaved(_ id: String, _ name: String, in library: URL) -> Date? {
        let files = FileManager.default
        guard id.contains("."), !files.fileExists(atPath: library.appendingPathComponent("Containers/\(id)").path) else { return nil }
        func date(_ url: URL) -> Date? { (try? files.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }
        // Every app with settings has this one. Without it the rest is too little to go by.
        guard var last = date(library.appendingPathComponent("Preferences/\(id).plist")) else { return nil }
        for place in ["Saved Application State/\(id).savedState", "HTTPStorages/\(id)", "HTTPStorages/\(id).binarycookies", "Caches/\(id)", "Application Support/\(id)", "Application Support/\(name)", "Logs/\(name)"] {
            let url = library.appendingPathComponent(place); guard let own = date(url) else { continue }
            last = max(last, own)
            // The date of a folder only says when something was added, so its files count too.
            for one in ((try? files.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []).prefix(500) { if let d = date(one) { last = max(last, d) } }
        }
        return last
    }
}
private enum AppID { static let own = AppInfo.bundleID }

/// Things that do their work without being seen. When in doubt a name belongs here, since all it does is keep something from being suggested.
enum StartupKnown {
    private static let kinds: [(words: [String], parts: [String], says: String)] = [
        (["backblaze", "backup", "carboncopy", "superduper", "chronosync", "crashplan", "timemachine", "acronis", "restic", "duplicati"], ["arq", "ccc", "bztransmit"], "Backs up your files."),
        (["sync", "dropbox", "onedrive", "googledrive", "drivefs", "nextcloud", "owncloud", "clouddrive", "protondrive", "pcloud", "icloud"], ["box", "mega"], "Keeps your files in sync."),
        (["1password", "onepassword", "bitwarden", "dashlane", "lastpass", "keepass", "strongbox", "enpass", "nordpass", "protonpass", "keychain", "authenticator", "yubi"], ["pass", "passwords"], "Looks after your passwords."),
        (["vpn", "wireguard", "tailscale", "zerotier", "openvpn", "tunnelblick", "surfshark", "mullvad", "cloudflare", "zscaler", "globalprotect", "anyconnect", "netskope"], ["warp"], "Looks after your connection."),
        (["antivirus", "malware", "crowdstrike", "falcon", "sentinel", "sophos", "norton", "mcafee", "avast", "bitdefender", "kaspersky", "intego", "littlesnitch", "little snitch", "objective-see", "objectivesee", "lulu", "blockblock", "santa", "cylance", "carbonblack", "defender", "firewall", "security", "gpgtools", "jamf", "kandji", "mosyle", "intune", "munki", "endpoint", "guard"], ["avg", "eset", "gpg", "mdm", "adguard"], "Helps protect or manage this Mac."),
        (["logitech", "logioptions", "karabiner", "bettertouch", "bettermouse", "linearmouse", "steermouse", "scrollreverser", "razer", "corsair", "steelseries", "elgato", "streamdeck", "wacom", "displaylink", "driver", "keyboard", "mouse", "trackpad", "touchpad", "printer", "scanner", "soundsource", "loopback", "blackhole", "audiodevice"], ["logi", "mos", "hid", "epson", "canon", "brother"], "Makes something connected to this Mac work."),
        (["hammerspoon", "raycast", "alfred", "rectangle", "textexpander", "keyboardmaestro", "swiftbar", "accessibility", "docker", "orbstack", "postgres", "mysql", "redis", "homebrew.mxcl", "ollama", "cloudflared", "webhook"], ["magnet", "cron"], "Works unseen while you use the Mac."),
    ]
    static func purpose(_ item: StartupItem, appName: String?, bundleID: String?) -> String? {
        // The account's own name can be in a path, and says nothing.
        let text = ([item.label, bundleID ?? "", appName ?? "", item.file.deletingPathExtension().lastPathComponent] + ([item.program] + item.arguments).map { $0.replacingOccurrences(of: NSHomeDirectory(), with: "") }).joined(separator: " ").lowercased()
        let tight = text.replacingOccurrences(of: " ", with: ""), parts = Set(text.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        if let id = bundleID, Known.syncApps.contains(id) { return "Keeps your files in sync." }
        // Updates mend security holes, so these stay unless their app is gone.
        if tight.contains("updat") || tight.contains("keystone") { return appName.flatMap { $0.lowercased().contains("updat") ? nil : "Keeps \($0) up to date." } ?? "Keeps its app up to date." }
        return kinds.first { kind in kind.words.contains { tight.contains($0) } || kind.parts.contains { parts.contains($0) } }?.says
    }
}

/// On which days this app was running, and when each app that opens at login was last in front for a while. Only those apps are remembered, only the day, and only on this Mac.
public struct FrontLog: Codable, Equatable, Sendable {
    private(set) var days: [Int] = [], last: [String: Int] = [:]
    /// In front for less than this doesn't count: an app can come forward by itself when it opens.
    public static let glance: TimeInterval = 20
    public init() {}
    private static func day(_ date: Date) -> Int { Calendar.current.ordinality(of: .day, in: .era, for: date) ?? 0 }

    /// Called now and then while the app runs. An app that's new to the list starts counting today.
    public mutating func watched(_ ids: Set<String>, now: Date = .now) {
        let today = Self.day(now); if days.last != today { days = Array((days + [today]).suffix(120)) }
        last = last.filter { ids.contains($0.key) }; for id in ids where last[id] == nil { last[id] = today }
    }
    public mutating func front(_ id: String, now: Date = .now) { if last[id] != nil { last[id] = Self.day(now) } }
    /// Days this app has been running at all.
    public var watchedDays: Int { days.count }
    /// Days this app was running since that one was last in front. Nil when it isn't followed.
    public func quietDays(_ id: String) -> Int? { last[id].map { seen in days.filter { $0 > seen }.count } }
}
