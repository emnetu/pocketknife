import Darwin
import Foundation
import IOKit
import IOKit.pwr_mgt

/// One running program, as macOS describes it at one moment.
public struct ProcessFacts: Equatable, Sendable {
    /// A number macOS uses again once a program ends, so it only means something together with the start time.
    public struct Key: Hashable, Sendable { public let pid: Int32, seconds: Int, micros: Int32
        public init(pid: Int32, seconds: Int, micros: Int32) { self.pid = pid; self.seconds = seconds; self.micros = micros }
        public var started: Date { Date(timeIntervalSince1970: Double(seconds) + Double(micros) / 1e6) }
    }
    public var key: Key
    public var parent: Int32, user: UInt32
    public var path = "", arguments: [String] = [], folder: String?
    /// The terminal it's attached to, and when anything was last typed or shown there.
    public var terminal: Int32?, terminalUsed: Date?
    /// Memory as Activity Monitor counts it, and time used on the processor and graphics so far, in seconds.
    public var memory: Int64 = 0, cpu = 0.0, gpu = 0.0
    /// Right now it's running, or waiting for its turn on the processor. On an overloaded Mac a hard-working program can get no turns at all, so the time it used says nothing. This does.
    public var wantsTurn = false
    /// Seconds it spent running or waiting for a turn. macOS only counts a wait once it's over.
    public var wanted = 0.0
    /// Bytes read and written so far, and how often it had to wait for memory to come back from the disk.
    public var moved: Int64 = 0, pagesBack: Int64 = 0
    /// macOS didn't answer everything about it, so nothing may be concluded from what's missing.
    public var isPartial = false
    public var ports: [UInt16] = []
    /// Someone is connected to one of its ports.
    public var hasVisitors = false
    /// It's connected to another computer.
    public var reachesOut = false
    /// Its output goes to a file, or it was told to outlive its terminal. Both mean someone meant it to keep going.
    public var keepsLog = false, outlivesTerminal = false
    /// The launchd job it came from, which its children inherit. Nil when a person or an app started it.
    public var job: String?
    /// Started by a coding agent.
    public var byAgent = false
    public init(key: Key, parent: Int32, user: UInt32 = getuid()) { self.key = key; self.parent = parent; self.user = user }
    public var pid: Int32 { key.pid }
}

/// Everything about the Mac as a whole at one moment.
public struct MacLoad: Equatable, Sendable {
    public enum Pressure: Int, Sendable, Comparable { case normal = 1, high = 2, critical = 4
        public static func < (a: Pressure, b: Pressure) -> Bool { a.rawValue < b.rawValue }
    }
    public var pressure = Pressure.normal
    /// How much memory macOS says is still available, 0 to 1.
    public var available = 1.0
    /// Processor time since the Mac started, in ticks.
    public var busyTicks: UInt64 = 0, allTicks: UInt64 = 0
    /// How busy the graphics are right now, 0 to 1. Nil when this Mac doesn't say.
    public var graphics: Double?
    public init() {}
}

public struct Snapshot: Equatable, Sendable {
    public var date: Date, processes: [ProcessFacts], load: MacLoad
    /// Programs of macOS and other users: only their names and processor time, for explaining. They can never be chosen.
    public var others: [Other]
    public struct Other: Equatable, Sendable { public let pid: Int32, name: String, cpu: Double
        public init(pid: Int32, name: String, cpu: Double) { self.pid = pid; self.name = name; self.cpu = cpu }
    }
    public init(date: Date = .now, processes: [ProcessFacts], load: MacLoad = .init(), others: [Other] = []) { self.date = date; self.processes = processes; self.load = load; self.others = others }
}

public enum ProcessReader {
    /// Part of macOS, wherever it runs from. These are never listed as something to quit, whoever owns them.
    public static func isSystem(_ path: String) -> Bool {
        path.isEmpty || ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/", "/Library/Developer/PrivateFrameworks/", "/Library/Developer/CoreSimulator/"].contains { path.hasPrefix($0) }
    }
    static func isSystem(_ f: ProcessFacts) -> Bool { isSystem(f.path) || f.job?.hasPrefix("com.apple.") == true }

    public static func read(now: Date = .now) -> Snapshot {
        let table = all(), me = getuid(), graphics = graphicsTime()
        var mine: [ProcessFacts] = []
        for entry in table where entry.kp_eproc.e_ucred.cr_uid == me { if let facts = facts(entry, graphics) { mine.append(facts) } }
        return Snapshot(date: now, processes: mine, load: load(), others: others(table, mine: Set(mine.filter { !isSystem($0) }.map(\.pid))))
    }

    /// The same program as before, or nil if it has ended and its number belongs to something else.
    public static func again(_ key: ProcessFacts.Key) -> ProcessFacts? {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, key.pid]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_stat != UInt8(SZOMB), Self.key(info) == key else { return nil }
        return facts(info, [:])
    }

    /// Who started whom, for every program on the Mac.
    public static func parents() -> [Int32: Int32] { Dictionary(all().map { ($0.kp_proc.p_pid, $0.kp_eproc.e_ppid) }, uniquingKeysWith: { a, _ in a }) }

    // MARK: One program

    private static func key(_ info: kinfo_proc) -> ProcessFacts.Key { .init(pid: info.kp_proc.p_pid, seconds: info.kp_proc.p_starttime.tv_sec, micros: info.kp_proc.p_starttime.tv_usec) }

    private static func all() -> [kinfo_proc] {
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_ALL], size = 0
        for _ in 0..<4 {
            guard sysctl(&name, 3, nil, &size, nil, 0) == 0 else { return [] }
            size += 32 * MemoryLayout<kinfo_proc>.stride
            var list = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
            if sysctl(&name, 3, &list, &size, nil, 0) == 0 { return Array(list.prefix(size / MemoryLayout<kinfo_proc>.stride)).filter { $0.kp_proc.p_stat != UInt8(SZOMB) } }
        }
        return []
    }

    private static func facts(_ info: kinfo_proc, _ graphics: [Int32: Double]) -> ProcessFacts? {
        let pid = info.kp_proc.p_pid
        var f = ProcessFacts(key: key(info), parent: info.kp_eproc.e_ppid, user: info.kp_eproc.e_ucred.cr_uid)
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 { f.path = String(cString: buffer) }
        var usage = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &usage) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
        if ok == 0 {
            f.memory = Int64(usage.ri_phys_footprint); f.cpu = Double(usage.ri_user_time + usage.ri_system_time) * tick; f.wanted = Double(usage.ri_runnable_time) * tick
            f.moved = Int64(clamping: usage.ri_diskio_bytesread &+ usage.ri_diskio_byteswritten); f.pagesBack = Int64(clamping: usage.ri_pageins)
        }
        var task = proc_taskinfo()
        let told = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, Int32(MemoryLayout<proc_taskinfo>.size)) > 0
        f.wantsTurn = told && task.pti_numrunning > 0; f.isPartial = ok != 0 || !told
        f.gpu = graphics[pid] ?? 0
        guard !isSystem(f.path) else { return f }
        var place = proc_vnodepathinfo()
        if proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &place, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 {
            let folder = withUnsafeBytes(of: &place.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            f.folder = folder.isEmpty ? nil : folder
        }
        let device = info.kp_eproc.e_tdev
        if device != -1, let name = devname(device, S_IFCHR) {
            f.terminal = device
            var status = stat(); if stat("/dev/" + String(cString: name), &status) == 0 { f.terminalUsed = Date(timeIntervalSince1970: Double(max(status.st_atimespec.tv_sec, status.st_mtimespec.tv_sec))) }
        }
        f.outlivesTerminal = info.kp_proc.p_sigignore & (1 << (UInt32(SIGHUP) - 1)) != 0
        words(pid, into: &f)
        files(pid, into: &f)
        return f
    }

    private static let tick: Double = { var t = mach_timebase_info(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e9 }()

    /// Its command line, and three named things from its surroundings. The rest of those can hold keys, so nothing else is looked at or kept.
    private static func words(_ pid: Int32, into f: inout ProcessFacts) {
        var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return }
        let count = bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var at = 4
        func next() -> ArraySlice<UInt8>? { guard at < size else { return nil }; let start = at; while at < size, bytes[at] != 0 { at += 1 }; defer { at += 1 }; return bytes[start..<at] }
        _ = next(); while at < size, bytes[at] == 0 { at += 1 }
        for _ in 0..<max(0, count) { guard let word = next() else { return }; f.arguments.append(String(decoding: word, as: UTF8.self)) }
        let job = Array("XPC_SERVICE_NAME=".utf8), agents = ["CLAUDECODE=", "CODEX_SANDBOX=", "CURSOR_AGENT="].map { Array($0.utf8) }
        while let entry = next(), !entry.isEmpty {
            if entry.starts(with: job) {
                let label = String(decoding: entry.dropFirst(job.count), as: UTF8.self)
                if label != "0", !label.isEmpty, !label.hasPrefix("application.") { f.job = label }
            } else if agents.contains(where: { entry.starts(with: $0) }) { f.byAgent = true }
        }
    }

    private static func files(_ pid: Int32, into f: inout ProcessFacts) {
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0), each = MemoryLayout<proc_fdinfo>.stride
        guard needed > 0 else { f.isPartial = true; return }
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / each + 16)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &list, Int32(list.count * each))
        guard got > 0 else { f.isPartial = true; return }
        var calls: [(mine: UInt16, isHere: Bool)] = []
        for fd in list.prefix(Int(got) / each) {
            if fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
                var s = socket_fdinfo()
                guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &s, Int32(MemoryLayout<socket_fdinfo>.size)) > 0, s.psi.soi_kind == Int32(SOCKINFO_TCP) else { continue }
                let tcp = s.psi.soi_proto.pri_tcp, port = UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport))
                if tcp.tcpsi_state == Int32(TSI_S_LISTEN) { if !f.ports.contains(port) { f.ports.append(port) } }
                else if tcp.tcpsi_state == Int32(TSI_S_ESTABLISHED) { calls.append((port, isThisMac(tcp.tcpsi_ini))) }
            } else if fd.proc_fd == 1, fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var v = vnode_fdinfowithpath()
                guard proc_pidfdinfo(pid, 1, PROC_PIDFDVNODEPATHINFO, &v, Int32(MemoryLayout<vnode_fdinfowithpath>.size)) > 0 else { continue }
                f.keepsLog = v.pvip.vip_vi.vi_stat.vst_mode & S_IFMT == S_IFREG
            }
        }
        f.ports.sort()
        f.hasVisitors = calls.contains { f.ports.contains($0.mine) }
        f.reachesOut = calls.contains { !$0.isHere && !f.ports.contains($0.mine) }
    }
    private static func isThisMac(_ socket: in_sockinfo) -> Bool {
        if socket.insi_vflag & UInt8(INI_IPV4) != 0 { return UInt32(bigEndian: socket.insi_faddr.ina_46.i46a_addr4.s_addr) >> 24 == 127 }
        let address = withUnsafeBytes(of: socket.insi_faddr.ina_6) { Array($0) }
        return address.dropLast().allSatisfy { $0 == 0 } && address.last == 1 || address.prefix(13).elementsEqual([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255, 127])
    }

    // MARK: The whole Mac

    public static func load() -> MacLoad {
        var load = MacLoad()
        func number(_ name: String) -> Int32? { var value: Int32 = 0, size = 4; return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil }
        load.pressure = number("kern.memorystatus_vm_pressure_level").flatMap { .init(rawValue: Int($0)) } ?? .normal
        load.available = number("kern.memorystatus_level").map { Double($0) / 100 } ?? 1
        var ticks = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / 4)
        let host = mach_host_self(); defer { mach_port_deallocate(mach_task_self_, host) }
        if withUnsafeMutablePointer(to: &ticks, { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) } }) == KERN_SUCCESS {
            let t = ticks.cpu_ticks; load.busyTicks = UInt64(t.0) + UInt64(t.1) + UInt64(t.3); load.allTicks = load.busyTicks + UInt64(t.2)
        }
        accelerators { entry in
            let numbers = IORegistryEntryCreateCFProperty(entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any]
            if let part = numbers?["Device Utilization %"] as? Int { load.graphics = max(load.graphics ?? 0, Double(part) / 100) }
        }
        return load
    }

    private static func accelerators(_ each: (io_registry_entry_t) -> Void) {
        var found: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &found) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(found) }
        while case let entry = IOIteratorNext(found), entry != 0 { each(entry); IOObjectRelease(entry) }
    }

    /// Seconds each program has kept the graphics busy. The driver reports it, and it isn't documented, so it's only ever shown as an estimate.
    private static func graphicsTime() -> [Int32: Double] {
        var times: [Int32: Double] = [:]
        accelerators { device in
            var children: io_iterator_t = 0
            guard IORegistryEntryCreateIterator(device, kIOServicePlane, 0, &children) == KERN_SUCCESS else { return }
            defer { IOObjectRelease(children) }
            while case let client = IOIteratorNext(children), client != 0 {
                defer { IOObjectRelease(client) }
                guard let who = IORegistryEntryCreateCFProperty(client, "IOUserClientCreator" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
                      let pid = Int32(who.dropFirst(4).prefix { $0.isNumber }), let uses = IORegistryEntryCreateCFProperty(client, "AppUsage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [[String: Any]] else { continue }
                times[pid, default: 0] += uses.reduce(0) { $0 + (($1["accumulatedGPUTime"] as? NSNumber)?.doubleValue ?? 0) } / 1e9
            }
        }
        return times
    }

    /// macOS won't tell an ordinary app how busy its own programs are, but it does tell `ps`.
    private static func others(_ table: [kinfo_proc], mine: Set<Int32>) -> [Snapshot.Other] {
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps"); process.arguments = ["-Aceo", "pid=,time=,comm="]; process.environment = ["LC_ALL": "C"]
        process.standardOutput = out; process.standardError = FileHandle.nullDevice; process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); process.waitUntilExit()
        return text.split(separator: "\n").compactMap(other).filter { !mine.contains($0.pid) && $0.pid != process.processIdentifier }
    }
    static func other(_ line: Substring) -> Snapshot.Other? {
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count == 3, let pid = Int32(parts[0]) else { return nil }
        return .init(pid: pid, name: parts[2].trimmingCharacters(in: .whitespaces), cpu: seconds(parts[1]))
    }
    /// Minutes and seconds, with hours or days in front once there are enough.
    private static func seconds(_ text: Substring) -> Double {
        let days = text.split(separator: "-"), clock = (days.last ?? "").split(separator: ":").compactMap { Double($0) }
        return clock.reduce(0) { $0 * 60 + $1 } + (days.count == 2 ? (Double(days[0]) ?? 0) * 86_400 : 0)
    }

    /// What `ps` says about programs that aren't this person's: memory, processor time and age. Its memory figure counts differently, so it's only an estimate.
    static func estimates(_ pids: Set<Int32>) async -> [Int32: (memory: Int64, cpu: Double, age: Double)] {
        guard !pids.isEmpty, let text = try? await System.output("/bin/ps", ["-o", "pid=,rss=,time=,etime=", "-p", pids.sorted().map(String.init).joined(separator: ",")]) else { return [:] }
        return estimates(text)
    }
    static func estimates(_ text: String) -> [Int32: (memory: Int64, cpu: Double, age: Double)] {
        Dictionary(text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = Int32(parts[0]), let size = Int64(parts[1]) else { return nil }
            return (pid, (size * 1024, seconds(parts[2]), seconds(parts[3])))
        }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: Around them

    /// Programs that have asked macOS to stay awake: a call, music, a long export.
    public static func keepingAwake() -> Set<Int32> {
        var raw: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess, let all = raw?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        let kinds = ["PreventUserIdleSystemSleep", "PreventUserIdleDisplaySleep", "NoIdleSleepAssertion", "NoDisplaySleepAssertion", "PreventSystemSleep"]
        return Set(all.filter { $0.value.contains { kinds.contains($0["AssertType"] as? String ?? "") } }.map(\.key.int32Value))
    }

    /// Jobs launchd runs for this person, by the number of the program each one started. Nil when it didn't answer, which an overloaded Mac may not do in time.
    public static func jobs() async -> [Int32: String]? {
        guard let text = try? await System.output("/bin/launchctl", ["list"]), !text.isEmpty else { return nil }
        return Dictionary(text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t"); guard parts.count == 3, let pid = Int32(parts[0]), !parts[2].hasPrefix("application.") else { return nil }
            return (pid, String(parts[2]))
        }, uniquingKeysWith: { a, _ in a })
    }

    /// What's set up to start by itself, including the few that macOS starts for a person without listing them.
    public static func scheduled(in folders: [URL] = [URL.libraryDirectory.appending(path: "LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchDaemons")]) -> Set<String> {
        var found: Set<String> = []
        for folder in folders { for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "plist" {
            guard let data = try? Data(contentsOf: file), let job = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { continue }
            let words = [job["Program"] as? String].compactMap { $0 } + (job["ProgramArguments"] as? [String] ?? [])
            // Only a path that is this job's own says anything. A shell or an interpreter is shared by many.
            found.formUnion(words.filter { $0.hasPrefix("/") && !Known.shared.contains(URL(fileURLWithPath: $0).lastPathComponent) })
        } }
        return found
    }
}
