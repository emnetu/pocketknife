import AppKit
import Foundation

/// Ends programs, gently first. Each one is looked up again just before, so a number that now belongs to something else is never touched.
public struct Quitter: Sendable {
    public struct Outcome: Equatable, Sendable {
        public var quit: [String] = [], forced: [String] = []
        /// Still there, with why.
        public var left: [Left] = []
        public struct Left: Equatable, Sendable { public let name: String, why: String }
        public init() {}
    }
    /// How long something gets to finish by itself.
    var patience: Double, slowPatience: Double
    /// Tests and checks may only ever end what they started.
    var only: (@Sendable (Int32) -> Bool)?
    public init(patience: Double = 6, slowPatience: Double = 15, only: (@Sendable (Int32) -> Bool)? = nil) { self.patience = patience; self.slowPatience = slowPatience; self.only = only }

    /// `now` sorts everything afresh. What was chosen goes only if it still belongs where it was when it was chosen.
    public func quit(_ chosen: [Running], now: @Sendable () async -> [Running]) async -> Outcome {
        var outcome = Outcome()
        let fresh = Dictionary(await now().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let alive = chosen.filter { one in one.members.contains { ProcessReader.again($0.key) != nil } }
        outcome.quit = chosen.filter { one in !alive.contains { $0.id == one.id } }.map(\.name)
        let results = await withTaskGroup(of: (String, End).self) { group in
            for one in alive {
                guard let current = fresh[one.id], Self.stillFits(one, current) else { outcome.left.append(.init(name: one.name, why: "It’s in use now, so it was left alone.")); continue }
                // Whatever has joined it since was judged together with it just now.
                group.addTask { (one.name, await end(current, slow: one.group == .onPurpose)) }
            }
            var all: [(String, End)] = []; for await one in group { all.append(one) }; return all
        }
        for (name, end) in results.sorted(by: { $0.0 < $1.0 }) {
            switch end {
            case .quit: outcome.quit.append(name)
            case .forced: outcome.quit.append(name); outcome.forced.append(name)
            case .left(let why): outcome.left.append(.init(name: name, why: why))
            }
        }
        return outcome
    }

    static func stillFits(_ chosen: Running, _ now: Running) -> Bool {
        guard now.root.key == chosen.root.key || chosen.members.contains(where: { $0.key == now.root.key }) else { return false }
        return switch chosen.group {
        case .leftover: now.group == .leftover || now.mayGo
        case .idle: now.group == .idle || now.group == .leftover
        case .onPurpose: now.group != .inUse
        case .inUse: false
        }
    }

    enum End: Equatable { case quit, forced, left(String) }

    func end(_ one: Running, slow: Bool) async -> End {
        if one.isApp {
            guard allowed(one.root.key), let app = NSRunningApplication(processIdentifier: one.root.pid) else { return .left("It couldn’t be reached.") }
            app.terminate()
            // An app that stays may be asking about unsaved work. That's never a reason to force it.
            return await gone([one.root], within: slowPatience) ? .quit : .left("It’s still open. It may be asking you something, such as whether to save.")
        }
        let members = one.members
        guard members.allSatisfy({ allowed($0.key) }) else { return .left("Part of it belongs to macOS or to someone else.") }
        send(SIGTERM, members[0])
        // Most programs end the ones they started. The rest are asked themselves.
        if await gone(members, within: min(1.5, patience)) { return .quit }
        for f in members.dropFirst() { send(SIGTERM, f) }
        if await gone(members, within: slow ? slowPatience : patience) { return .quit }
        for f in members { send(SIGKILL, f) }
        return await gone(members, within: 3) ? .forced : .left("It wouldn’t quit, even when forced.")
    }

    /// Yours, not part of macOS, not this app, and still the same program.
    private func allowed(_ key: ProcessFacts.Key) -> Bool {
        guard key.pid > 1, key.pid != getpid(), only?(key.pid) ?? true else { return false }
        // Something that has just ended by itself is no obstacle.
        guard let now = ProcessReader.again(key) else { return true }
        return now.user == getuid() && !ProcessReader.isSystem(now)
    }
    private func send(_ signal: Int32, _ f: ProcessFacts) {
        guard allowed(f.key), ProcessReader.again(f.key) != nil else { return }
        kill(f.pid, signal)
    }
    private func gone(_ all: [ProcessFacts], within seconds: Double) async -> Bool {
        let end = Date.now + seconds
        repeat { if all.allSatisfy({ ProcessReader.again($0.key) == nil }) { return true }; try? await Task.sleep(for: .milliseconds(100)) } while .now < end
        return all.allSatisfy { ProcessReader.again($0.key) == nil }
    }
}
