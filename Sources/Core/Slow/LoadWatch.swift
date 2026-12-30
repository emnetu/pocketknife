import Foundation

/// What's really holding the Mac back.
public struct Diagnosis: Equatable, Sendable {
    public enum Problem: String, Sendable, CaseIterable { case memory, processor, graphics }
    /// Nil when nothing is.
    public var problem: Problem?
    /// The line that's using the most of it, and what macOS is doing when that's the reason.
    public var culprit: String?
    /// One line for each thing macOS is busy with. These are only ever explained.
    public var upkeep: [String] = []
    /// Averages while watching, 0 to 1. Nil until there's enough to go by.
    public var processor: Double?, graphics: Double?
    /// It hasn't watched long enough to call a load lasting.
    public var isSettling = true
    public init() {}
}

/// Remembers the last few minutes, because one busy moment means nothing.
public struct LoadWatch: Sendable {
    struct Sample { let date: Date, load: MacLoad, facts: [ProcessFacts.Key: ProcessFacts], cpu: [ProcessFacts.Key: Double], gpu: [ProcessFacts.Key: Double], others: [Int32: (name: String, cpu: Double)] }
    private var samples: [Sample] = []
    public private(set) var worked: [ProcessFacts.Key: Date] = [:], busy: [ProcessFacts.Key: Bool] = [:]
    /// When each program was last really at work, for the ones that were seen at it.
    public private(set) var seenWorking: [ProcessFacts.Key: Date] = [:]
    /// Load counts once it has lasted this long, and is judged over at most `span`.
    static let lasting: TimeInterval = 90, span: TimeInterval = 150
    /// More than this share of one core is real work rather than an idle program's heartbeat.
    static let work = 0.05
    /// Bytes a second, and trips to the disk for memory a second, that mean the same for a program that's held up by something other than the processor.
    static let moving = 100_000.0, fetching = 5.0
    let cores: Double
    public init(cores: Int = ProcessInfo.processInfo.activeProcessorCount) { self.cores = Double(cores) }

    public mutating func add(_ s: Snapshot) {
        // After sleep there's a hole, and an average across it would say nothing was happening.
        if let last = samples.last { if s.date.timeIntervalSince(last.date) > 180 { samples = []; busy = [:] } else if s.date <= last.date { return } }
        let sample = Sample(date: s.date, load: s.load, facts: Dictionary(s.processes.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a }), cpu: Dictionary(s.processes.map { ($0.key, $0.cpu) }, uniquingKeysWith: { a, _ in a }), gpu: Dictionary(s.processes.map { ($0.key, $0.gpu) }, uniquingKeysWith: { a, _ in a }), others: Dictionary(s.others.map { ($0.pid, ($0.name, $0.cpu)) }, uniquingKeysWith: { a, _ in a }))
        // Judged over ten seconds or more, so one blip between two quick looks doesn't count as work.
        if let before = samples.last(where: { s.date.timeIntervalSince($0.date) >= 10 }) ?? samples.first {
            let time = s.date.timeIntervalSince(before.date)
            for (key, f) in sample.facts {
                guard let was = before.facts[key], !f.isPartial, !was.isPartial else { busy[key] = nil; continue }
                // What it used, or would have used if it had been given a turn. Getting no turns is not the same as having nothing to do.
                let work = max(f.cpu - was.cpu, f.gpu - was.gpu, f.wanted - was.wanted) / time > Self.work
                let held = Double(f.moved - was.moved) / time > Self.moving || Double(f.pagesBack - was.pagesBack) / time > Self.fetching
                busy[key] = work || held || f.wantsTurn
                if busy[key] == true { worked[key] = s.date }
                // Every program wakes up for an instant now and then, so being caught at it once isn't proof of work. Twice running is.
                if work || held || f.wantsTurn && samples.last?.facts[key]?.wantsTurn == true { seenWorking[key] = s.date }
            }
        }
        let alive = Set(sample.cpu.keys); worked = worked.filter { alive.contains($0.key) }; busy = busy.filter { alive.contains($0.key) }; seenWorking = seenWorking.filter { alive.contains($0.key) }
        for key in alive where worked[key] == nil { worked[key] = s.date }
        samples.append(sample); samples.removeAll { s.date.timeIntervalSince($0.date) > Self.span }
    }

    /// Cores kept busy by these programs at every step of the last minute and a half, or nil when it hasn't been watched that long.
    /// The lowest step is what counts as lasting. The average is what's shown.
    private func steps(_ use: (Sample) -> Double) -> (least: Double, average: Double, lasts: Bool)? {
        guard let first = samples.first, let last = samples.last, samples.count > 1 else { return nil }
        var parts: [Double] = [], from = first
        for next in samples.dropFirst() where next.date.timeIntervalSince(from.date) >= 10 || next.date == last.date {
            let time = next.date.timeIntervalSince(from.date); if time >= 4 { parts.append(max(0, use(next) - use(from)) / time) }; from = next
        }
        guard let least = parts.min() else { return nil }
        let time = last.date.timeIntervalSince(first.date)
        return (least, max(0, use(last) - use(first)) / time, time >= Self.lasting)
    }
    public func processor(_ keys: [ProcessFacts.Key]) -> Double? { steps { s in keys.reduce(0) { $0 + (s.cpu[$1] ?? 0) } }?.average }
    public func graphics(_ keys: [ProcessFacts.Key]) -> Double? { steps { s in keys.reduce(0) { $0 + (s.gpu[$1] ?? 0) } }.map { min(1, $0.average) } }
    /// A load that never let up while it was watched.
    public func lastingProcessor(_ keys: [ProcessFacts.Key]) -> Double? { steps { s in keys.reduce(0) { $0 + (s.cpu[$1] ?? 0) } }.flatMap { $0.lasts && $0.least >= Self.heavy ? $0.average : nil } }
    /// Most of one core, for as long as it's been watched.
    static let heavy = 0.7

    public func diagnose(_ list: [Running]) -> Diagnosis {
        var d = Diagnosis()
        guard let now = samples.last else { return d }
        let ticks = Double(now.load.allTicks) - Double(samples[0].load.allTicks)
        if samples.count > 1, ticks > 0 { d.processor = (Double(now.load.busyTicks) - Double(samples[0].load.busyTicks)) / ticks }
        let shown = samples.compactMap(\.load.graphics)
        if !shown.isEmpty { d.graphics = shown.reduce(0, +) / Double(shown.count) }
        let lasts = now.date.timeIntervalSince(samples[0].date) >= Self.lasting
        d.isSettling = !lasts

        var upkeep: [String: Double] = [:]
        for (pid, one) in now.others { if let line = Self.upkeep(one.name), let part = steps({ $0.others[pid]?.cpu ?? one.cpu }), part.lasts, part.average > 0.3 { upkeep[line, default: 0] += part.average } }
        d.upkeep = upkeep.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)

        // Memory first: when it runs out everything else slows down too, and the processor is busy packing it.
        let heaviest = list.compactMap { r in lastingProcessor(r.members.map(\.key)).map { (r, $0) } }.max { $0.1 < $1.1 }
        let processorBusy = lasts && zip(samples, samples.dropFirst()).allSatisfy { a, b in b.load.allTicks > a.load.allTicks && Double(b.load.busyTicks &- a.load.busyTicks) / Double(b.load.allTicks - a.load.allTicks) > 0.5 }
        let graphicsBusy = lasts && !shown.isEmpty && shown.count == samples.count && shown.allSatisfy { $0 > 0.7 }
        if now.load.pressure >= .high { d.problem = .memory; d.culprit = list.max { $0.memory < $1.memory }?.name }
        else if processorBusy || heaviest.map({ $0.1 >= max(2, cores * 0.25) }) == true {
            d.problem = .processor
            let mac = upkeep.values.max() ?? 0
            d.culprit = mac > (heaviest?.1 ?? 0) ? nil : heaviest?.0.name
        } else if graphicsBusy { d.problem = .graphics; d.culprit = list.map { ($0, graphics($0.members.map(\.key)) ?? 0) }.filter { $0.1 > 0.2 }.max { $0.1 < $1.1 }?.0.name }
        else if let heaviest { d.problem = .processor; d.culprit = heaviest.0.name }
        return d
    }

    /// The jobs macOS does by itself, in one line each.
    static func upkeep(_ name: String) -> String? {
        switch name {
        case "mds", "mds_stores", "mdworker", "mdworker_shared", "corespotlightd", "mdbulkimport", "spotlightknowledged": "Spotlight is indexing your files, so search finds them. It finishes by itself."
        case "backupd", "backupd-helper": "Time Machine is making a backup. It finishes by itself."
        case "photoanalysisd", "photolibraryd", "mediaanalysisd", "mediaanalysisd-access": "Photos is going through your pictures. It finishes by itself, faster while the Mac is plugged in."
        case "softwareupdated", "installd", "system_installd", "mobileassetd", "UpdateBrainService": "macOS is getting an update ready. It finishes by itself."
        case "XprotectService", "XProtect", "XProtectRemediator", "syspolicyd", "trustd": "macOS is checking apps for anything harmful. It finishes by itself."
        case "cloudd", "bird", "fileproviderd", "nsurlsessiond": "iCloud is syncing. It finishes by itself."
        case "kernel_task": "macOS is holding the processor back so the Mac can cool down, or is busy with its own work."
        case "WindowServer": "macOS is drawing what’s on your screens. Fewer open windows or displays make it lighter."
        case "tccd", "launchd", "logd", "runningboardd", "contactsd", "suggestd", "siriknowledged", "intelligenceplatformd", "ReportCrash", "spindump", "diagnosticd": "macOS is busy with work of its own. It finishes by itself."
        default: nil
        }
    }
}
