import AppKit
import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

/// Programs that come with macOS.
enum System {
    /// Everything it printed, and nil if it failed.
    static func output(_ program: String, _ arguments: [String], limit: Double = 20) async throws -> String {
        let lines = Lines()
        try await Helper.run(URL(fileURLWithPath: program), arguments, limit: limit) { lines.add($0) }
        return lines.all
    }
}

public enum Battery {
    /// Whatever the Mac says about it. What it doesn't say stays empty.
    public struct Health: Equatable, Sendable {
        /// How much it holds, out of 100 when it was new.
        public var capacity: Int?
        /// macOS's own verdict.
        public var needsService: Bool?
        public var cycles: Int?, madeFor: Int?
        public var charge: Int?, isCharging = false, isPluggedIn = false
        /// Until it's full or empty.
        public var minutes: Int?
        public init(capacity: Int? = nil, needsService: Bool? = nil, cycles: Int? = nil, madeFor: Int? = nil, charge: Int? = nil, isCharging: Bool = false, isPluggedIn: Bool = false, minutes: Int? = nil) {
            self.capacity = capacity; self.needsService = needsService; self.cycles = cycles; self.madeFor = madeFor; self.charge = charge; self.isCharging = isCharging; self.isPluggedIn = isPluggedIn; self.minutes = minutes
        }
    }

    public static func report() async throws -> Health {
        guard let raw = properties() else { throw Problem("This Mac has no battery.") }
        // The same figure System Settings shows, which is smoothed. The battery's own reading jumps about.
        let text = try? await System.output("/usr/sbin/system_profiler", ["SPPowerDataType", "-json"])
        return read(raw, official: text.flatMap(official))
    }

    static func properties() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var bag: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &bag, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return nil }
        return bag?.takeRetainedValue() as? [String: Any]
    }
    static func official(_ json: String) -> (health: String?, capacity: String?)? {
        guard let top = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], let parts = top["SPPowerDataType"] as? [[String: Any]] else { return nil }
        let info = parts.compactMap { $0["sppower_battery_health_info"] as? [String: Any] }.first
        return info.map { ($0["sppower_battery_health"] as? String, $0["sppower_battery_health_maximum_capacity"] as? String) }
    }

    static func read(_ raw: [String: Any], official: (health: String?, capacity: String?)?) -> Health {
        func number(_ key: String) -> Double? { (raw[key] as? NSNumber)?.doubleValue ?? ((raw["BatteryData"] as? [String: Any])?[key] as? NSNumber)?.doubleValue }
        var out = Health()
        let design = number("DesignCapacity"), now = number("NominalChargeCapacity") ?? number("AppleRawMaxCapacity")
        let measured = design.flatMap { d in now.map { min(100, Int((max(0, $0) / max(d, 1) * 100).rounded())) } }
        out.capacity = official?.capacity.flatMap { Int($0.filter(\.isNumber)) }.map { min(100, $0) } ?? measured
        out.needsService = official?.health.flatMap { ["Good": false, "Fair": true, "Poor": true, "Check Battery": true][$0] }
        out.cycles = number("CycleCount").map { Int($0) }
        out.madeFor = number("DesignCycleCount9C").flatMap { $0 > 0 ? Int($0) : nil }
        if let charge = number("CurrentCapacity"), let most = number("MaxCapacity"), most > 0 {
            out.charge = min(100, max(0, Int(charge / most * 100)))
            out.isCharging = raw["IsCharging"] as? Bool ?? false; out.isPluggedIn = raw["ExternalConnected"] as? Bool ?? false
            let minutes = number(out.isCharging ? "AvgTimeToFull" : "AvgTimeToEmpty").map { Int($0) } ?? 0
            if minutes > 0 && minutes < 6_000 && (out.isCharging || !out.isPluggedIn) { out.minutes = minutes }
        }
        return out
    }
}

public enum DiskSpeed {
    public struct Result: Equatable, Sendable { public let write: Double, read: Double }

    /// Megabytes a second, measured on a file it makes and then removes. macOS's memory cache is kept out of it.
    public static func measure(in folder: URL, megabytes: Int = 1_024, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Result {
        let room = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeIsReadOnlyKey])
        guard room.volumeIsReadOnly != true else { throw Problem("This disk can't be written to.") }
        let free = max(room.volumeAvailableCapacityForImportantUsage ?? 0, Int64(room.volumeAvailableCapacity ?? 0))
        guard free > Int64(megabytes) * 2_000_000 else { throw Problem("This disk needs at least \((megabytes * 2).formatted()) MB free for the test.") }
        return try await Task.detached(priority: .userInitiated) {
            let file = folder.appendingPathComponent(".pocketknife-speed-\(UUID().uuidString)")
            let handle = open(file.path, O_RDWR | O_CREAT | O_EXCL, 0o600)
            guard handle >= 0 else { throw Problem("This disk can't be written to.") }
            // The name goes at once, so nothing is left behind even if the app is stopped halfway.
            unlink(file.path)
            defer { close(handle) }
            _ = fcntl(handle, F_NOCACHE, 1)
            let piece = 8 << 20, count = max(1, megabytes / 8)
            var block: UnsafeMutableRawPointer?
            guard posix_memalign(&block, 16_384, piece) == 0, let block else { throw Problem("There isn't enough memory for the test.") }
            defer { free_(block) }
            // Random bytes, because some disks speed through zeros.
            arc4random_buf(block, piece)
            var start = ContinuousClock.now
            for i in 0..<count {
                try Task.checkCancellation()
                guard write(handle, block, piece) == piece else { throw Problem("The disk stopped accepting data.") }
                progress(Double(i + 1) / Double(count) / 2)
            }
            guard fcntl(handle, F_FULLFSYNC) == 0 || fsync(handle) == 0 else { throw Problem("The disk stopped accepting data.") }
            let writing = start.duration(to: .now)
            start = .now
            for i in 0..<count {
                try Task.checkCancellation()
                guard pread(handle, block, piece, off_t(i * piece)) == piece else { throw Problem("The disk couldn't be read.") }
                progress(0.5 + Double(i + 1) / Double(count) / 2)
            }
            let reading = start.duration(to: .now), total = Double(count * piece) / 1_000_000
            return Result(write: total / (writing / .seconds(1)), read: total / (reading / .seconds(1)))
        }.value
    }
    private static func free_(_ p: UnsafeMutableRawPointer) { Darwin.free(p) }
}

public enum NetworkSpeed {
    public struct Result: Equatable, Sendable { public let down: Double, up: Double, delay: Double?, busy: Double? }
    /// macOS's own test. It talks to Apple's servers and nothing else.
    public static func measure() async throws -> Result {
        do { return try read(await System.output("/usr/bin/networkQuality", ["-c", "-M", "20"], limit: 40)) } catch is HelperFailed { throw Problem("The test couldn't reach Apple's servers. Check the connection and try again.") }
    }
    static func read(_ json: String) throws -> Result {
        guard let start = json.firstIndex(of: "{"), let all = try? JSONSerialization.jsonObject(with: Data(json[start...].utf8)) as? [String: Any],
              let down = (all["dl_throughput"] as? NSNumber)?.doubleValue, let up = (all["ul_throughput"] as? NSNumber)?.doubleValue, down > 0 || up > 0 else { throw Problem("The test couldn't reach Apple's servers. Check the connection and try again.") }
        // Responsiveness comes as round trips a minute while the line is busy. A delay is easier to picture.
        let trips = (all["responsiveness"] as? NSNumber)?.doubleValue
        return Result(down: down / 1_000_000, up: up / 1_000_000, delay: (all["base_rtt"] as? NSNumber)?.doubleValue, busy: trips.flatMap { $0 > 0 ? 60_000 / $0 : nil })
    }
}

/// Stops the Mac from falling asleep, until told otherwise or the app quits.
public final class Wakefulness: @unchecked Sendable {
    private var held: IOPMAssertionID?
    public init() {}
    public var isOn: Bool { held != nil }
    @discardableResult public func start(screenToo: Bool) -> Bool {
        stop()
        var id = IOPMAssertionID(0)
        let kind = (screenToo ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep) as CFString
        guard IOPMAssertionCreateWithName(kind, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Pocketknife is keeping this Mac awake" as CFString, &id) == kIOReturnSuccess else { return false }
        held = id; return true
    }
    public func stop() { if let held { IOPMAssertionRelease(held) }; held = nil }
    deinit { stop() }
}

public enum Volumes {
    public struct Volume: Identifiable, Equatable, Sendable { public let url: URL, name: String, size: Int64, free: Int64; public var id: String { url.path } }
    /// Disks that can be taken out: drives, cards and disk images. Never the Mac's own.
    public static func removable() -> [Volume] {
        let keys: Set<URLResourceKey> = [.volumeIsInternalKey, .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsRootFileSystemKey, .volumeIsLocalKey, .volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes) ?? []).compactMap { url in
            guard let v = try? url.resourceValues(forKeys: keys), url.path.hasPrefix("/Volumes/"), v.volumeIsRootFileSystem != true, v.volumeIsLocal == true, v.volumeIsEjectable == true || v.volumeIsRemovable == true || v.volumeIsInternal != true else { return nil }
            return Volume(url: url, name: v.volumeLocalizedName ?? url.lastPathComponent, size: Int64(v.volumeTotalCapacity ?? 0), free: Int64(v.volumeAvailableCapacity ?? 0))
        }
    }
    /// Gives the reason if it couldn't.
    public static func eject(_ volume: Volume) async -> String? {
        await Task.detached {
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: volume.url); return nil } catch { return "“\(volume.name)” is still in use. Close anything open from it and try again." }
        }.value
    }
}

public enum WiFi {
    /// Networks this Mac has joined before. Reading the list needs no permission.
    public static func saved() async -> [String] {
        guard let ports = try? await System.output("/usr/sbin/networksetup", ["-listallhardwareports"]), let port = port(ports), let list = try? await System.output("/usr/sbin/networksetup", ["-listpreferredwirelessnetworks", port]) else { return [] }
        return names(list)
    }
    static func port(_ text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard let i = lines.firstIndex(where: { $0 == "Hardware Port: Wi-Fi" || $0 == "Hardware Port: AirPort" }), i + 1 < lines.count, lines[i + 1].hasPrefix("Device: ") else { return nil }
        return String(lines[i + 1].dropFirst(8))
    }
    static func names(_ text: String) -> [String] { text.components(separatedBy: "\n").dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    /// macOS shows its own window and asks for an administrator's password before it hands this over.
    public static func password(for name: String) async throws -> String {
        do {
            let word = try await System.output("/usr/bin/security", ["find-generic-password", "-D", "AirPort network password", "-a", name, "-w"], limit: 120).trimmingCharacters(in: .newlines)
            return word
        } catch let failed as HelperFailed {
            throw Problem(failed.status == 44 ? "There's no saved password for “\(name)” on this Mac. If iCloud Keychain holds it, look in the Passwords app." : "macOS didn't hand over the password.")
        }
    }
    /// What phones understand when they scan it.
    public static func code(name: String, password: String) -> String {
        func safe(_ s: String) -> String { s.reduce(into: "") { if "\\;,:\"".contains($1) { $0 += "\\" }; $0.append($1) } }
        return password.isEmpty ? "WIFI:T:nopass;S:\(safe(name));;" : "WIFI:T:WPA;S:\(safe(name));P:\(safe(password));;"
    }
}
