import CoreServices
import Foundation

/// Something that starts by itself: a file in the folders macOS reads at login, an app in its "Open at Login" list, or a helper an app registered.
public struct StartupItem: Identifiable, Equatable, Sendable {
    public enum Reach: String, Sendable { case you = "For you", everyone = "For everyone", system = "Runs in the background for the whole Mac" }
    /// Where macOS keeps it, which decides how it's switched.
    public enum Source: Sendable { case file, openAtLogin, registered }
    public let label: String, program: String, file: URL, reach: Reach, startsAtLogin: Bool
    public var isOn: Bool
    public var source = Source.file
    /// How often it runs, for the ones on a timer.
    public var every: TimeInterval?
    /// The apps it says it belongs to.
    public var belongsTo: [String] = []
    /// Everything it's started with.
    public var arguments: [String] = []
    /// macOS has it loaded since this login. Nil when that can't be told.
    public var isLoaded: Bool?
    /// The number of the program it has running, when there is one.
    public var pid: Int32?
    public var id: String { source == .registered ? label : file.path }
    /// Those for the whole Mac need an administrator, and the ones an app registered are kept by System Settings.
    public var canSwitch: Bool { reach != .system && source != .registered }

    public init(label: String, program: String, file: URL, reach: Reach, startsAtLogin: Bool, isOn: Bool) { self.label = label; self.program = program; self.file = file; self.reach = reach; self.startsAtLogin = startsAtLogin; self.isOn = isOn }

    public static let folders: [(URL, Reach)] = [(URL.homeDirectory.appendingPathComponent("Library/LaunchAgents"), .you), (URL(fileURLWithPath: "/Library/LaunchAgents"), .everyone), (URL(fileURLWithPath: "/Library/LaunchDaemons"), .system)]

    public static func all(folders: [(URL, Reach)] = folders) async -> [StartupItem] {
        async let mine = LaunchState.read("gui/\(getuid())"), whole = LaunchState.read("system")
        let (you, mac) = await (mine, whole)
        let files = read(folders.filter { $0.1 != .system }, state: you) + read(folders.filter { $0.1 == .system }, state: mac)
        let opened = await MainActor.run { LoginList.items() }
        return opened + files + (await registered(you, known: Set(files.map(\.label))))
    }

    static func read(_ folders: [(URL, Reach)], state: LaunchState?) -> [StartupItem] {
        folders.flatMap { folder, reach in
            ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "plist" }.sorted { $0.path < $1.path }.compactMap { file in
                guard let data = try? Data(contentsOf: file), let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any], let label = plist["Label"] as? String else { return nil }
                let words = plist["ProgramArguments"] as? [String] ?? [], program = plist["Program"] as? String ?? words.first ?? ""
                let keeps = plist["KeepAlive"].map { ($0 as? Bool) ?? true } ?? false
                // What was switched by hand counts before what the file says.
                let isOn = state?.off.contains(label) != true && (plist["Disabled"] as? Bool != true || state?.on.contains(label) == true)
                var item = StartupItem(label: label, program: program, file: file, reach: reach, startsAtLogin: (plist["RunAtLoad"] as? Bool ?? false) || keeps, isOn: isOn)
                item.arguments = words
                item.every = (plist["StartInterval"] as? NSNumber)?.doubleValue ?? (plist["StartCalendarInterval"] == nil ? nil : 86_400)
                item.belongsTo = plist["AssociatedBundleIdentifiers"] as? [String] ?? (plist["AssociatedBundleIdentifiers"] as? String).map { [$0] } ?? []
                let sessions = plist["LimitLoadToSessionType"] as? [String] ?? (plist["LimitLoadToSessionType"] as? String).map { [$0] }
                // One that's meant for another kind of session is never loaded in this one, and one that runs once is gone afterwards.
                if let state, sessions?.contains("Aqua") != false, plist["LaunchOnlyOnce"] as? Bool != true { item.isLoaded = state.loaded[label] != nil }
                item.pid = state?.loaded[label].flatMap { $0 > 0 ? $0 : nil }
                return item
            }
        }
    }

    /// Helpers that apps register with macOS themselves. They have no file in the folders, but macOS says which app each belongs to.
    private static func registered(_ state: LaunchState?, known: Set<String>) async -> [StartupItem] {
        var found: [StartupItem] = []
        for (label, pid) in (state?.loaded ?? [:]).sorted(by: { $0.key < $1.key }) where !known.contains(label) && !label.hasPrefix("com.apple.") && !label.hasPrefix("application.") {
            guard let text = try? await System.output("/bin/launchctl", ["print", "gui/\(getuid())/\(label)"], limit: 5), let parent = parent(text) else { continue }
            var item = StartupItem(label: label, program: "", file: URL(fileURLWithPath: "/"), reach: .you, startsAtLogin: true, isOn: true)
            item.source = .registered; item.belongsTo = [parent]; item.isLoaded = true; item.pid = pid > 0 ? pid : nil
            found.append(item)
        }
        return found
    }
    static func parent(_ text: String) -> String? {
        guard text.contains("managed_by = com.apple.xpc.ServiceManagement") else { return nil }
        return text.split(separator: "\n").lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.hasPrefix("parent bundle identifier = ") }.map { String($0.dropFirst("parent bundle identifier = ".count)) }
    }

    /// Takes effect at the next login. Whatever is switched off can always be switched back.
    public static func set(_ label: String, on: Bool) async throws {
        guard label.range(of: #"^[\w.-]+$"#, options: .regularExpression) != nil else { throw Problem("That item can't be switched.") }
        do { _ = try await System.output("/bin/launchctl", [on ? "enable" : "disable", "gui/\(getuid())/\(label)"]) } catch is HelperFailed { throw Problem("macOS wouldn't change “\(label)”.") }
    }
    public func set(on: Bool) async throws {
        guard canSwitch else { throw Problem("macOS only lets you switch this in System Settings.") }
        if source == .file { try await Self.set(label, on: on) } else { try await MainActor.run { try LoginList.set(file, on: on) } }
    }
}

/// What launchd has loaded, and what was switched on or off by hand.
struct LaunchState: Equatable, Sendable {
    /// Each label with the number of its program, or 0 while it isn't running.
    var loaded: [String: Int32] = [:], on: Set<String> = [], off: Set<String> = []

    /// Nil when macOS didn't answer, so nothing may be concluded from what's missing.
    static func read(_ domain: String) async -> LaunchState? {
        guard let text = try? await System.output("/bin/launchctl", ["print", domain]) else { return nil }
        let state = LaunchState(text); return state.loaded.isEmpty ? nil : state
    }
    init(_ text: String) {
        var part = ""
        for line in text.split(separator: "\n") {
            if line.hasPrefix("\t"), !line.hasPrefix("\t\t") { part = line.trimmingCharacters(in: .whitespaces); continue }
            if part == "services = {" {
                let words = line.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
                if words.count == 3, let pid = Int32(words[0]) { loaded[words[2].trimmingCharacters(in: .whitespaces)] = pid }
            } else if part == "disabled services = {" {
                let words = line.components(separatedBy: "\" => "); guard words.count == 2 else { continue }
                let label = words[0].trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "\"")))
                // Older versions say "true" for disabled.
                if ["disabled", "true"].contains(words[1].trimmingCharacters(in: .whitespaces)) { off.insert(label) } else { on.insert(label) }
            }
        }
    }
}

/// The apps under "Open at Login" in System Settings. macOS has no newer way for one app to read or change that list, so this uses the old one, which still works without asking for a permission.
@MainActor public enum LoginList {
    private static let removedKey = "startup.removed"

    /// What's in the list, and what was taken off it here, so that can be put back.
    public static func items(memory: UserDefaults = Kept.store) -> [StartupItem] {
        let now = list.apps().map(\.url), gone = (memory.stringArray(forKey: removedKey) ?? []).map { URL(fileURLWithPath: $0) }.filter { old in !now.contains { $0.path == old.path } && FileManager.default.fileExists(atPath: old.path) }
        return now.map { item($0, isOn: true) } + gone.map { item($0, isOn: false) }
    }
    private static func item(_ app: URL, isOn: Bool) -> StartupItem {
        let bundle = Bundle(url: app)
        var item = StartupItem(label: bundle?.bundleIdentifier ?? app.lastPathComponent, program: bundle?.executablePath ?? app.path, file: app, reach: .you, startsAtLogin: true, isOn: isOn)
        item.source = .openAtLogin; item.isLoaded = isOn; item.belongsTo = bundle?.bundleIdentifier.map { [$0] } ?? []
        return item
    }
    static func set(_ app: URL, on: Bool, memory: UserDefaults = Kept.store) throws {
        var removed = memory.stringArray(forKey: removedKey) ?? []
        // Written down first, so it can be put back whatever happens next.
        if !on, !removed.contains(app.path) { removed.append(app.path); memory.set(removed, forKey: removedKey) }
        let isThere = list.apps().contains { $0.url.path == app.path }
        guard isThere == on || (on ? list.add(app) : list.remove(app)), list.apps().contains(where: { $0.url.path == app.path }) == on else { throw Problem("macOS wouldn't change “\(app.deletingPathExtension().lastPathComponent)”. You can switch it in System Settings.") }
        if on { memory.set(removed.filter { $0 != app.path }, forKey: removedKey) }
    }

    /// Called through this so the build isn't full of warnings about the old functions.
    private static let list: any OldLoginList = SharedFileLoginList()
}
private protocol OldLoginList { func apps() -> [(url: URL, item: LSSharedFileListItem)]; func add(_ app: URL) -> Bool; func remove(_ app: URL) -> Bool }
private struct SharedFileLoginList: OldLoginList {
    @available(macOS, deprecated: 10.11) private var list: LSSharedFileList? { LSSharedFileListCreate(nil, kLSSharedFileListSessionLoginItems.takeUnretainedValue(), nil)?.takeRetainedValue() }
    @available(macOS, deprecated: 10.11) func apps() -> [(url: URL, item: LSSharedFileListItem)] {
        guard let list, let all = LSSharedFileListCopySnapshot(list, nil)?.takeRetainedValue() as? [LSSharedFileListItem] else { return [] }
        // Never brings up a question or connects a drive just to look.
        let quietly = LSSharedFileListResolutionFlags(kLSSharedFileListNoUserInteraction | kLSSharedFileListDoNotMountVolumes)
        return all.compactMap { item in (LSSharedFileListItemCopyResolvedURL(item, quietly, nil)?.takeRetainedValue() as URL?).map { ($0.standardizedFileURL, item) } }
    }
    @available(macOS, deprecated: 10.11) func add(_ app: URL) -> Bool {
        guard let list else { return false }
        // "At the end" is the number 2 dressed up as an object. Swift would try to hold on to it and crash, so it's passed as it is.
        typealias Insert = @convention(c) (UnsafeRawPointer, UnsafeRawPointer, UnsafeRawPointer?, UnsafeRawPointer?, UnsafeRawPointer, UnsafeRawPointer?, UnsafeRawPointer?) -> UnsafeRawPointer?
        let here = UnsafeMutableRawPointer(bitPattern: -2)
        guard let found = dlsym(here, "LSSharedFileListInsertItemURL") else { return false }
        let url = app as CFURL, last = UnsafeRawPointer(kLSSharedFileListItemLast.toOpaque())
        let made = withExtendedLifetime((list, url)) { unsafeBitCast(found, to: Insert.self)(Unmanaged.passUnretained(list).toOpaque(), last, nil, nil, Unmanaged.passUnretained(url).toOpaque(), nil, nil) }
        if let made { Unmanaged<AnyObject>.fromOpaque(made).release() }
        return made != nil
    }
    @available(macOS, deprecated: 10.11) func remove(_ app: URL) -> Bool {
        guard let list, let one = apps().first(where: { $0.url.path == app.path }) else { return false }
        return LSSharedFileListItemRemove(list, one.item) == noErr
    }
}
