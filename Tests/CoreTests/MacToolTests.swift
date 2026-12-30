import AppKit
import Foundation
import Testing
@testable import Core

@Suite struct MacToolTests {
    private func why(_ body: @autoclosure () throws -> Any) -> String { do { _ = try body(); return "" } catch { return error.localizedDescription } }
    /// A made-up app with made-up leftovers.
    private struct Box {
        let f: Fixture, apps: URL, library: URL
        init() throws { f = try Fixture(); apps = f.folder.resolvingSymlinksInPath().appendingPathComponent("Applications"); library = f.folder.resolvingSymlinksInPath().appendingPathComponent("Library") }
        func app(_ name: String, _ id: String, in folder: URL? = nil) throws -> InstalledApp {
            let url = (folder ?? apps).appendingPathComponent("\(name).app"), inside = url.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: inside.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleExecutable": "run", "CFBundlePackageType": "APPL"], format: .xml, options: 0).write(to: inside.appendingPathComponent("Info.plist"))
            try Data("#!/bin/sh\n".utf8).write(to: inside.appendingPathComponent("MacOS/run")); chmod(inside.appendingPathComponent("MacOS/run").path, 0o755)
            return try #require(InstalledApp(url))
        }
        func put(_ path: String) throws { let url = library.appendingPathComponent(path); try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try Data(count: 5_000).write(to: url) }
        func has(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    }

    @Test func uninstallFindsOnlyThisAppsFilesAndComesBack() async throws {
        let b = try Box(), app = try b.app("Harbour", "com.example.harbour"); _ = try b.app("Harbour Pro", "com.example.harbour.pro")
        let mine = ["Preferences/com.example.harbour.plist", "Application Support/com.example.harbour/data.db", "Caches/com.example.harbour/x", "Containers/com.example.harbour/y", "Preferences/ByHost/com.example.harbour.ABC.plist", "Saved Application State/com.example.harbour.savedState/w"]
        let maybe = ["Application Support/Harbour/notes.txt", "Group Containers/TEAM.com.example.harbour/z", "Containers/com.example.harbour.helper/h"]
        let others = ["Preferences/com.example.harbour.pro.plist", "Preferences/com.example.harbourmaster.plist", "Application Support/Harbour Pro/a", "Application Support/Other/Harbour/b", "Mail/com.example.harbour/c", "Keychains/com.example.harbour"]
        for path in mine + maybe + others { try b.put(path) }
        let tool = Uninstaller(library: b.library, apps: [b.apps]) { $0 == "com.example.harbour.pro" }
        let found = try await tool.find(app), names = Set(found.filter(\.sure).map { $0.file.path.components(separatedBy: b.f.folder.lastPathComponent + "/").last! })
        #expect(names == ["Applications/Harbour.app", "Library/Preferences/com.example.harbour.plist", "Library/Application Support/com.example.harbour", "Library/Caches/com.example.harbour", "Library/Containers/com.example.harbour", "Library/Preferences/ByHost/com.example.harbour.ABC.plist", "Library/Saved Application State/com.example.harbour.savedState"], "\(names)")
        #expect(Set(found.filter { !$0.sure }.map { $0.file.url.lastPathComponent }) == ["Harbour", "TEAM.com.example.harbour", "com.example.harbour.helper"])
        // A file slipped into the list that isn't the app's is refused, whatever the screen says.
        let stranger = FoundFile(path: b.library.appendingPathComponent("Mail/com.example.harbour").path, size: 1, disk: 1, modified: .now, opened: .now, hardLinks: 1, inCloud: false)
        let inside = FoundFile(path: app.url.appendingPathComponent("Contents/Info.plist").path, size: 1, disk: 1, modified: .now, opened: .now, hardLinks: 1, inCloud: false)
        let gone = await tool.trash(found.filter(\.sure).map(\.file) + [stranger, inside], of: app)
        #expect(gone.moved.count == 7); #expect(gone.refused.map(\.path) == [stranger.path, inside.path]); #expect(!b.has(app.url))
        for path in others + maybe { #expect(b.has(b.library.appendingPathComponent(path)), "\(path)") }
        let back = Remover().restore(gone); #expect(back.restored.count == 7 && back.failed.isEmpty)
        for path in mine { #expect(b.has(b.library.appendingPathComponent(path)), "\(path)") }
        #expect(b.has(app.url.appendingPathComponent("Contents/MacOS/run")))
        // And for good, from the Trash only.
        let again = await tool.trash([found[0].file], of: app), emptied = Remover().emptyFromTrash(again); #expect(emptied.left == 0); #expect(!b.has(again.moved[0].inTrash)); #expect(b.has(b.library.appendingPathComponent(mine[0])))
    }
    @Test func someAppsStay() async throws {
        let b = try Box(), tool = Uninstaller(library: b.library, apps: [b.apps]) { _ in false }
        let apple = try b.app("Notes", "com.apple.Notes"), elsewhere = try b.app("Desk", "com.example.desk", in: b.f.folder.appendingPathComponent("Desktop")), nested = try b.app("Helper", "com.example.helper", in: b.apps.appendingPathComponent("Big.app/Contents"))
        for (app, word) in [(apple, "part of macOS"), (elsewhere, "Applications folder"), (nested, "another app")] {
            let said = tool.refusal(app) ?? ""; #expect(said.contains(word), "\(said)")
            let moved = await tool.trash([FoundFile(path: app.url.path, size: 1, disk: 1, modified: .now, opened: .now, hardLinks: 1, inCloud: false)], of: app); #expect(moved.moved.isEmpty); #expect(b.has(app.url))
        }
        #expect(InstalledApp(URL(fileURLWithPath: "/System/Applications/Calculator.app")).flatMap(tool.refusal) != nil)
        #expect(InstalledApp.all(in: [b.apps]).map(\.name) == ["Notes"])
    }
    @Test func heldAppsAreExplainedAndLetThroughOne() async throws {
        let b = try Box(), app = try b.app("Loose", "com.example.loose"), run = app.url.appendingPathComponent("Contents/MacOS/run"), mark = "0083;00000000;Safari;"
        func hold(_ path: String) { _ = mark.withCString { setxattr(path, "com.apple.quarantine", $0, mark.utf8.count, 0, 0) } }
        let before = await AppCheck.look(app.url); #expect(before == AppCheck(isHeld: false, seal: .unsigned)); #expect(!before.canLetThrough)
        hold(app.url.path); hold(run.path)
        let held = await AppCheck.look(app.url); #expect(held.canLetThrough); #expect(held.explanation.contains("Nobody has signed"))
        try await AppCheck.letThrough(app.url)
        #expect(getxattr(app.url.path, "com.apple.quarantine", nil, 0, 0, 0) < 0 && getxattr(run.path, "com.apple.quarantine", nil, 0, 0, 0) < 0)
        // Sealed, then changed: never let through.
        try await Helper.run(URL(fileURLWithPath: "/usr/bin/codesign"), ["-s", "-", app.url.path]); try Data("#!/bin/sh\necho changed\n".utf8).write(to: run); hold(app.url.path)
        let broken = await AppCheck.look(app.url); #expect(broken.seal == .broken && !broken.canLetThrough)
        do { try await AppCheck.letThrough(app.url); Issue.record("a changed app was let through") } catch {}
        #expect(getxattr(app.url.path, "com.apple.quarantine", nil, 0, 0, 0) > 0)
        // The same when only a file beside the program changed.
        let other = try b.app("Sealed", "com.example.sealed"), extra = other.url.appendingPathComponent("Contents/Resources/a.txt")
        try FileManager.default.createDirectory(at: extra.deletingLastPathComponent(), withIntermediateDirectories: true); try Data("a".utf8).write(to: extra)
        try await Helper.run(URL(fileURLWithPath: "/usr/bin/codesign"), ["-s", "-", other.url.path]); hold(other.url.path)
        let sealed = await AppCheck.look(other.url); #expect(sealed.seal == .unsigned && sealed.canLetThrough, "\(sealed)")
        try Data("b".utf8).write(to: extra); let changed = await AppCheck.look(other.url); #expect(changed.seal == .broken, "\(changed)")
        let apple = await AppCheck.look(URL(fileURLWithPath: "/System/Applications/Calculator.app")); #expect({ if case .signed = apple.seal { true } else { false } }(), "\(apple)")
    }
    @Test func permissionsAreResetForOneAppOnly() throws {
        #expect(try Permissions.command("Camera", "com.example.app") == ["reset", "Camera", "com.example.app"])
        for bad in ["", "app", "com.example.app; ls", "-x.y"] { let said = why(try Permissions.command("All", bad)); #expect(bad == "-x.y" || !said.isEmpty, "\(bad)") }
        let kind = why(try Permissions.command("Everything", "com.example.app")); #expect(!kind.isEmpty)
    }
    @Test func hiddenSettingsComeBackAsTheyWere() throws {
        // A path keeps these out of the real Preferences folder.
        let f = try Fixture(), domain = f.folder.appendingPathComponent("settings").path, memory = try #require(UserDefaults(suiteName: f.folder.appendingPathComponent("memory").path))
        func read(_ key: String) -> Any? { CFPreferencesCopyValue(key as CFString, domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) }
        for setting in HiddenSetting.all {
            #expect(!setting.isOn(in: domain)); try setting.set(true, in: domain, memory: memory); #expect(setting.isOn(in: domain), "\(setting.id)")
            try setting.set(false, in: domain, memory: memory); #expect(read(setting.key) == nil, "\(setting.id)")
        }
        let delay = try #require(HiddenSetting.all.first { $0.id == "dock-delay" })
        CFPreferencesSetValue(delay.key as CFString, 0.7 as CFNumber, domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        try delay.set(true, in: domain, memory: memory); try delay.set(false, in: domain, memory: memory); #expect((read(delay.key) as? Double) == 0.7)
        #expect(Set(HiddenSetting.all.map(\.id)).count == HiddenSetting.all.count)
    }
    @Test func startupItemsAreReadWithTheirState() throws {
        let f = try Fixture()
        func plist(_ name: String, _ body: [String: Any]) throws { try PropertyListSerialization.data(fromPropertyList: body, format: .binary, options: 0).write(to: f.folder.appendingPathComponent(name)) }
        try plist("a.plist", ["Label": "com.example.a", "ProgramArguments": ["/usr/bin/true", "-x"], "RunAtLoad": true]); try plist("b.plist", ["Label": "com.example.b", "Program": "/bin/b", "KeepAlive": ["SuccessfulExit": false]]); try plist("c.plist", ["Label": "com.example.c", "StartInterval": 60]); _ = try f.text("d.plist", "junk")
        let off = StartupItem.off("\tdisabled services = {\n\t\t\"com.example.a\" => disabled\n\t\t\"com.example.b\" => enabled\n\t\t\"com.example.old\" => true\n\t}\n"); #expect(off == ["com.example.a", "com.example.old"])
        let items = StartupItem.read([(f.folder, .you)], off: off)
        #expect(items.map(\.label) == ["com.example.a", "com.example.b", "com.example.c"]); #expect(items.map(\.isOn) == [false, true, true]); #expect(items.map(\.startsAtLogin) == [true, true, false]); #expect(items[0].program == "/usr/bin/true")
    }
    @Test func batteryIsRead() throws {
        let raw: [String: Any] = ["DesignCapacity": 8579, "NominalChargeCapacity": 7726, "CycleCount": 257, "DesignCycleCount9C": 1000, "CurrentCapacity": 52, "MaxCapacity": 100, "IsCharging": false, "ExternalConnected": false, "BatteryData": ["AvgTimeToEmpty": 163]]
        #expect(Battery.read(raw, official: nil) == .init(capacity: 90, cycles: 257, madeFor: 1000, charge: 52, minutes: 163))
        let real = #"{"SPPowerDataType":[{"_name":"spbattery_information","sppower_battery_health_info":{"sppower_battery_cycle_count":257,"sppower_battery_health":"Good","sppower_battery_health_maximum_capacity":"87%"}}]}"#
        let normal = Battery.read(raw, official: Battery.official(real)); #expect(normal.capacity == 87 && normal.needsService == false)
        #expect(Battery.read(raw, official: ("Fair", "61%")).needsService == true)
        // Plugged in and full, the time left on battery means nothing.
        #expect(Battery.read(raw.merging(["ExternalConnected": true]) { $1 }, official: nil).minutes == nil); #expect(Battery.read([:], official: nil) == .init())
    }
    @Test func diskSpeedLeavesNothingBehind() async throws {
        let f = try Fixture(), result = try await DiskSpeed.measure(in: f.folder, megabytes: 64)
        #expect(result.write > 20 && result.read > 20, "\(result)"); #expect(try FileManager.default.contentsOfDirectory(atPath: f.folder.path).isEmpty)
    }
    @Test func networkAnswersAreRead() throws {
        let out = try NetworkSpeed.read(#"{"base_rtt":20.5,"dl_throughput":250000000,"ul_throughput":20000000,"responsiveness":600}"#); #expect(out == .init(down: 250, up: 20, delay: 20.5, busy: 100))
        let none = why(try NetworkSpeed.read("{\"error_code\":-1009}")); #expect(none.contains("connection"))
    }
    /// Uses the connection for about 20 seconds, so it only runs when asked for.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PK_LIVE_NETWORK"] != nil)) func networkIsMeasured() async throws { let out = try await NetworkSpeed.measure(); print("LIVE network", out); #expect(out.down > 0 && out.up > 0) }
    @Test func wifiNamesAndCodes() {
        #expect(WiFi.port("Hardware Port: Ethernet\nDevice: en3\n\nHardware Port: Wi-Fi\nDevice: en0\nEthernet Address: x") == "en0")
        #expect(WiFi.names("Preferred networks on en0:\n\tHarbour Guest\n\tCafé; 5G\n") == ["Harbour Guest", "Café; 5G"])
        #expect(WiFi.code(name: "Café; 5G", password: #"a:b\c"d,"#) == #"WIFI:T:WPA;S:Café\; 5G;P:a\:b\\c\"d\,;;"#); #expect(WiFi.code(name: "Open", password: "") == "WIFI:T:nopass;S:Open;;")
    }
    @Test func onlyWheelsTurnAround() throws {
        let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 3, wheel2: 0, wheel3: 0)), pad = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 30, wheel2: 0, wheel3: 0))
        let points = wheel.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        InputTap.reverse(wheel); #expect(wheel.getIntegerValueField(.scrollWheelEventDeltaAxis1) == -3); #expect(wheel.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -points)
        let was = pad.getIntegerValueField(.scrollWheelEventPointDeltaAxis1); InputTap.reverse(pad); #expect(pad.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == was)
    }
    @Test @MainActor func clipboardKeepsCopiesButNeverPasswords() {
        let board = NSPasteboard(name: .init("pocketknife.tests.\(UUID().uuidString)")), history = ClipboardHistory(board: board); defer { board.releaseGlobally() }
        func copy(_ text: String, secret: Bool = false) { board.clearContents(); board.setString(text, forType: .string); if secret { board.setString("", forType: .init("org.nspasteboard.ConcealedType")) }; history.look() }
        copy("one"); copy("two"); copy("hunter2", secret: true); copy("one")
        func texts() -> [String] { history.items.compactMap { if case .text(let t) = $0.content { t } else { nil } } }
        #expect(texts() == ["one", "two"]); history.copy(history.items[1]); #expect(board.string(forType: .string) == "two"); history.look(); #expect(texts() == ["two", "one"])
        board.clearContents(); board.writeObjects([URL(fileURLWithPath: "/tmp") as NSURL]); history.look(); #expect({ if case .files = history.items.first?.content { true } else { false } }())
        for i in 0..<150 { copy("n\(i)") }; #expect(history.items.count == 100); history.clear(); #expect(history.items.isEmpty)
    }
    @Test func awakeHoldsAndLetsGo() async throws {
        func held() async throws -> Bool { try await System.output("/usr/bin/pmset", ["-g", "assertions"]).contains("Pocketknife is keeping this Mac awake") }
        let awake = Wakefulness(); awake.start(screenToo: true); #expect(try await held()); awake.stop(); #expect(try await !held()); #expect(!awake.isOn)
    }
    @Test @MainActor func displaysListTheirCurrentSize() throws {
        for display in Displays.all() { #expect(display.modes.contains { $0.number == display.current }, "\(display.name)"); #expect(Set(display.modes.map(\.name)).count == display.modes.count) }
    }
    @Test func diskImagesEjectAndTheMacsOwnDiskIsNeverListed() async throws {
        let f = try Fixture(), image = f.folder.appendingPathComponent("t.dmg"), name = "PK\(Int.random(in: 1000...9999))", tool = URL(fileURLWithPath: "/usr/bin/hdiutil")
        try await Helper.run(tool, ["create", "-size", "2m", "-fs", "HFS+", "-volname", name, image.path]); try await Helper.run(tool, ["attach", "-noautoopen", image.path])
        let all = Volumes.removable(); #expect(!all.contains { $0.url.path == "/" })
        let mine = try #require(all.first { $0.name == name }); let failed = await Volumes.eject(mine); #expect(failed == nil, "\(failed ?? "")"); #expect(!FileManager.default.fileExists(atPath: mine.url.path))
    }
}
