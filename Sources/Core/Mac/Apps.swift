import AppKit
import Foundation
import Security

public struct InstalledApp: Identifiable, Hashable, Sendable {
    public let url: URL, name: String, bundleID: String
    public var id: String { url.path }
    public init?(_ url: URL) {
        guard url.pathExtension == "app", let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, id.contains("."), !id.contains("/") else { return nil }
        self.url = url.standardizedFileURL; bundleID = id; name = url.deletingPathExtension().lastPathComponent
    }
    /// Apps people added themselves, a folder or two deep.
    public static func all(in folders: [URL] = [URL(fileURLWithPath: "/Applications"), URL.homeDirectory.appendingPathComponent("Applications")]) -> [InstalledApp] {
        func look(_ folder: URL, _ depth: Int) -> [InstalledApp] {
            ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []).flatMap { url -> [InstalledApp] in
                if url.pathExtension == "app" { return InstalledApp(url).map { [$0] } ?? [] }
                return depth > 0 && (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true ? look(url, depth - 1) : []
            }
        }
        return folders.flatMap { look($0, 1) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// An app and what it left in your Library. It proposes, a person confirms, and only then does anything move to the Trash.
public struct Uninstaller: Sendable {
    let library: URL, apps: [URL]
    /// Whether some other installed app uses this identifier.
    let isInstalled: @Sendable (String) -> Bool
    public init(library: URL = URL.homeDirectory.appendingPathComponent("Library"), apps: [URL] = [URL(fileURLWithPath: "/Applications"), URL.homeDirectory.appendingPathComponent("Applications")], isInstalled: @escaping @Sendable (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }) {
        self.library = library.resolvingSymlinksInPath(); self.apps = apps.map { $0.resolvingSymlinksInPath() }; self.isInstalled = isInstalled
    }

    /// Why this app has to stay, or nil.
    public func refusal(_ app: InstalledApp) -> String? {
        let path = app.url.resolvingSymlinksInPath().path
        if app.bundleID.hasPrefix("com.apple.") || path.hasPrefix("/System/") { return "“\(app.name)” is part of macOS." }
        if app.bundleID == Bundle.main.bundleIdentifier { return "To remove Pocketknife, quit it and drag it to the Trash." }
        guard apps.contains(where: { path.hasPrefix($0.path + "/") }) else { return "“\(app.name)” isn't in an Applications folder." }
        if app.url.deletingLastPathComponent().pathComponents.contains(where: { $0.hasSuffix(".app") }) { return "“\(app.name)” is part of another app." }
        return nil
    }
    public static func isRunning(_ app: InstalledApp) -> Bool { NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == app.bundleID && $0.bundleURL?.standardizedFileURL.path == app.url.path } }

    /// The places where macOS keeps one app's data under that app's own name.
    private static let places = ["Application Support", "Caches", "Preferences", "Preferences/ByHost", "Containers", "Application Scripts", "Group Containers", "Saved Application State", "HTTPStorages", "WebKit", "Logs", "Cookies", "LaunchAgents"]
    private static let endings = [".plist", ".savedState", ".binarycookies"]

    public func find(_ app: InstalledApp) async throws -> [Proposal] {
        if let why = refusal(app) { throw Problem(why) }
        return await Task.detached(priority: .userInitiated) {
            var found = [proposal(app.url, "The app", sure: true)].compactMap { $0 }
            for place in Self.places {
                let folder = library.appendingPathComponent(place)
                for url in ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).sorted(by: { $0.path < $1.path }) {
                    guard let sure = match(url.lastPathComponent, place, app) else { continue }
                    if let item = proposal(url, sure ? Self.reason(place) : "Its name matches, but check that nothing else uses it", sure: sure) { found.append(item) }
                }
            }
            return found
        }.value
    }
    /// True when the name can only be this app's, false when it probably is, nil when it isn't.
    func match(_ name: String, _ place: String, _ app: InstalledApp) -> Bool? {
        var bare = name
        for end in Self.endings where bare.hasSuffix(end) { bare = String(bare.dropLast(end.count)) }
        let id = app.bundleID.lowercased(), low = bare.lowercased()
        if low == id { return true }
        if low.hasPrefix(id + ".") {
            // Another app may simply have a longer name, as Chrome Canary does next to Chrome.
            if isInstalled(bare) { return nil }
            return place == "Preferences/ByHost"
        }
        if place == "Group Containers", low.hasSuffix("." + id) { return false }
        if ["Application Support", "Caches", "Logs"].contains(place), bare == app.name, !bare.hasPrefix("com.apple"), app.name.count > 2 { return false }
        return nil
    }
    private static func reason(_ place: String) -> String {
        switch place {
        case "Preferences", "Preferences/ByHost": "Its settings"
        case "Caches", "HTTPStorages", "WebKit", "Cookies": "Its temporary files"
        case "Logs": "Its logs"
        case "LaunchAgents": "Starts part of it at login"
        case "Saved Application State": "Its window positions"
        default: "Its data, which may include things you made in it"
        }
    }
    private func proposal(_ url: URL, _ reason: String, sure: Bool) -> Proposal? {
        var info = stat()
        guard lstat(url.path, &info) == 0, [S_IFREG, S_IFDIR].contains(info.st_mode & S_IFMT) else { return nil }
        let size = Self.size(url), dates = try? url.resourceValues(forKeys: [.contentModificationDateKey, .contentAccessDateKey])
        return Proposal(file: FoundFile(path: url.path, size: size, disk: size, modified: dates?.contentModificationDate ?? .distantPast, opened: dates?.contentAccessDate ?? .distantPast, hardLinks: 1, inCloud: false), reason: reason, sure: sure)
    }
    static func size(_ url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        func one(_ u: URL) -> Int64 { (try? u.resourceValues(forKeys: keys)).flatMap { $0.isRegularFile == true ? Int64($0.totalFileAllocatedSize ?? 0) : 0 } ?? 0 }
        var total = one(url)
        if let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) { for case let inside as URL in walk { total += one(inside) } }
        return total
    }

    /// Each item is judged again from scratch, because the list may be minutes old.
    public func trash(_ files: [FoundFile], of app: InstalledApp) async -> Removal {
        await Task.detached(priority: .userInitiated) {
            var result = Removal()
            if let why = refusal(app) ?? (Self.isRunning(app) ? "Quit “\(app.name)” first." : nil) { result.refused = files.map { ($0.path, why) }; return result }
            for file in files {
                let url = file.url.standardizedFileURL, parent = url.deletingLastPathComponent().resolvingSymlinksInPath().path
                let place = Self.places.first { library.appendingPathComponent($0).path == parent }
                var info = stat()
                guard url.path == app.url.path || place.map({ match(url.lastPathComponent, $0, app) != nil }) == true else { result.refused.append((file.path, "It doesn't belong to this app.")); continue }
                guard lstat(url.path, &info) == 0, [S_IFREG, S_IFDIR].contains(info.st_mode & S_IFMT) else { result.refused.append((file.path, "It can’t be found.")); continue }
                do {
                    var inTrash: NSURL?
                    try FileManager.default.trashItem(at: url, resultingItemURL: &inTrash)
                    if let inTrash = inTrash as URL? { result.moved.append(.init(original: url, inTrash: inTrash, size: file.size, frees: file.disk, inode: info.st_ino, device: info.st_dev)) }
                } catch { result.refused.append((file.path, "macOS wouldn’t move it. It may need an administrator.")) }
            }
            return result
        }.value
    }
}

/// "The app is damaged and can't be opened": what's really wrong, and letting one app through.
public struct AppCheck: Equatable, Sendable {
    public enum Seal: Equatable, Sendable { case signed(by: String, notarized: Bool), unsigned, broken }
    public let isHeld: Bool, seal: Seal

    public static func look(_ app: URL) async -> AppCheck {
        await Task.detached(priority: .userInitiated) { AppCheck(isHeld: getxattr(app.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0, seal: seal(app)) }.value
    }
    static func seal(_ app: URL) -> Seal {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return .broken }
        let status = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate), nil)
        // Signing leaves a record inside the app. A record without a signature means the program itself was replaced.
        if status == errSecCSUnsigned { return FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/_CodeSignature").path) ? .broken : .unsigned }
        guard status == errSecSuccess else { return .broken }
        var info: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        guard let leaf = ((info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first, let name = SecCertificateCopySubjectSummary(leaf) as String? else { return .unsigned }
        var rule: SecRequirement?
        SecRequirementCreateWithString("notarized" as CFString, [], &rule)
        return .signed(by: name, notarized: rule.map { SecStaticCodeCheckValidity(code, [], $0) == errSecSuccess } ?? false)
    }

    public var explanation: String {
        switch (isHeld, seal) {
        case (_, .broken): "Files inside this app don't match what its maker sealed. The download may be incomplete, or someone changed it. Download it again from its maker."
        case (false, _): "macOS isn't holding this app back. If it still won't open, download it again from its maker."
        case (true, .signed(let by, true)): "Signed by \(by) and checked by Apple. It should open normally."
        case (true, .signed(let by, false)): "Signed by \(by), but Apple hasn't checked it."
        case (true, .unsigned): "Nobody has signed this app, so there's no way to tell who made it or whether it was changed."
        }
    }
    /// Never offered when the contents don't match the seal.
    public var canLetThrough: Bool { isHeld && seal != .broken }

    /// Takes the download mark off this one app, so macOS skips its first-open check. The app asks before calling this.
    public static func letThrough(_ app: URL) async throws {
        guard InstalledApp(app) != nil else { throw Problem("“\(app.lastPathComponent)” isn't an app.") }
        guard await look(app).canLetThrough else { throw Problem("“\(app.lastPathComponent)” isn't being held back by its download mark.") }
        try await Task.detached {
            let inside = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.compactMap { ($0 as? URL)?.path } ?? []
            for path in inside + [app.path] where getxattr(path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0 {
                guard removexattr(path, "com.apple.quarantine", XATTR_NOFOLLOW) == 0 else { throw Problem("macOS wouldn't let this app be changed. Move it to your Applications folder and try again.") }
            }
        }.value
    }
}

public enum Permissions {
    public static let kinds: [(id: String, name: String)] = [("All", "Everything"), ("Camera", "Camera"), ("Microphone", "Microphone"), ("ScreenCapture", "Screen recording"), ("Accessibility", "Accessibility"), ("ListenEvent", "Watching the keyboard"), ("SystemPolicyAllFiles", "Full Disk Access"), ("SystemPolicyDesktopFolder", "Desktop folder"), ("SystemPolicyDocumentsFolder", "Documents folder"), ("SystemPolicyDownloadsFolder", "Downloads folder"), ("AppleEvents", "Controlling other apps"), ("Calendar", "Calendars"), ("AddressBook", "Contacts"), ("Photos", "Photos")]
    static func command(_ kind: String, _ bundleID: String) throws -> [String] {
        // An empty identifier would reset every app on the Mac.
        guard kinds.contains(where: { $0.id == kind }), bundleID.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9_-]+)+$"#, options: .regularExpression) != nil else { throw Problem("That app can't be reset.") }
        return ["reset", kind, bundleID]
    }
    /// The app will ask again the next time it needs this.
    public static func reset(_ kind: String, for app: InstalledApp) async throws {
        do { _ = try await System.output("/usr/bin/tccutil", command(kind, app.bundleID)) } catch is HelperFailed { throw Problem("macOS had nothing to reset for “\(app.name)”.") }
    }
}

/// Programs that start by themselves, from the folders macOS reads at login.
public struct StartupItem: Identifiable, Equatable, Sendable {
    public enum Reach: String, Sendable { case you = "For you", everyone = "For everyone", system = "Runs in the background for the whole Mac" }
    public let label: String, program: String, file: URL, reach: Reach, startsAtLogin: Bool
    public var isOn: Bool
    public var id: String { file.path }
    /// Those for the whole Mac need an administrator.
    public var canSwitch: Bool { reach != .system }

    public static func all(folders: [(URL, Reach)] = [(URL.homeDirectory.appendingPathComponent("Library/LaunchAgents"), .you), (URL(fileURLWithPath: "/Library/LaunchAgents"), .everyone), (URL(fileURLWithPath: "/Library/LaunchDaemons"), .system)]) async -> [StartupItem] {
        let off = off((try? await System.output("/bin/launchctl", ["print-disabled", "gui/\(getuid())"])) ?? "")
        return read(folders, off: off)
    }
    static func read(_ folders: [(URL, Reach)], off: Set<String>) -> [StartupItem] {
        folders.flatMap { folder, reach in
            ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "plist" }.sorted { $0.path < $1.path }.compactMap { file in
                guard let data = try? Data(contentsOf: file), let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any], let label = plist["Label"] as? String else { return nil }
                let program = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first ?? ""
                let keeps = plist["KeepAlive"].map { ($0 as? Bool) ?? true } ?? false
                return StartupItem(label: label, program: program, file: file, reach: reach, startsAtLogin: (plist["RunAtLoad"] as? Bool ?? false) || keeps, isOn: !off.contains(label) && plist["Disabled"] as? Bool != true)
            }
        }
    }
    static func off(_ text: String) -> Set<String> {
        Set(text.components(separatedBy: "\n").compactMap { line in
            let parts = line.components(separatedBy: "\" => ")
            guard parts.count == 2, ["disabled", "true"].contains(parts[1].trimmingCharacters(in: .whitespaces)) else { return nil }
            return parts[0].trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "\"")))
        })
    }
    /// Takes effect at the next login. The file stays, so it can always be switched back.
    public static func set(_ label: String, on: Bool) async throws {
        guard label.range(of: #"^[\w.-]+$"#, options: .regularExpression) != nil else { throw Problem("That item can't be switched.") }
        do { _ = try await System.output("/bin/launchctl", [on ? "enable" : "disable", "gui/\(getuid())/\(label)"]) } catch is HelperFailed { throw Problem("macOS wouldn't change “\(label)”.") }
    }
}
