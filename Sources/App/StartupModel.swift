import AppKit
import Core
import Registry
import SwiftUI

/// What starts by itself on this Mac, and which of it nobody seems to use. Everything is read and decided here, on this Mac.
@MainActor final class StartupModel: ObservableObject {
    static let shared = StartupModel()
    @Published private(set) var report: StartupReport?
    /// What was switched last, so it can be taken back.
    @Published private(set) var last: (use: StartupUse, on: Bool)?
    @Published var problem: String?
    @Published private(set) var changing: Set<String> = []
    @AppStorage("startup.order", store: Kept.store) var order = StartupReport.Order.memory
    /// Switched on since the last login. macOS hasn't started these yet.
    private var turnedOn: Set<String> = []

    // MARK: Looking

    /// Checks and pictures only ever see made-up items, and switching those changes nothing on this Mac.
    #if DEBUG
    private var staged: [StartupUse]? = Finders.fixture == nil ? nil : []
    func stage(_ all: [StartupUse]) { staged = all; last = nil; problem = nil; report = StartupReport(all, isLearning: true) }
    #endif
    private var pretends: Bool {
        #if DEBUG
        staged != nil
        #else
        false
        #endif
    }

    func look() async {
        #if DEBUG
        if let staged { report = StartupReport(staged, isLearning: true); return }
        #endif
        report = await StartupReport.look(fronts: fronts, turnedOn: turnedOn)
    }

    // MARK: Switching

    /// Only ever called by a click on this one item.
    func set(_ use: StartupUse, on: Bool) {
        guard !changing.contains(use.id) else { return }
        changing.insert(use.id); problem = nil
        Task {
            do { try await change(use, on); last = (use, on) } catch { problem = error.localizedDescription }
            await look(); changing.remove(use.id)
        }
    }
    private func change(_ use: StartupUse, _ on: Bool) async throws {
        #if DEBUG
        if staged != nil {
            guard use.item.canSwitch else { throw Problem("macOS only lets you switch this in System Settings.") }
            staged = staged?.map { var one = $0; if one.id == use.id { one.item.isOn = on; one.state = on ? .on : .off }; return one }; return
        }
        #endif
        try await use.item.set(on: on)
        if on { turnedOn.insert(use.id) } else { turnedOn.remove(use.id) }
    }
    func undo() { if let last { set(last.use, on: !last.on) } }
    func forget() { last = nil }

    // MARK: Which apps get looked at

    private static let key = "startup.fronts"
    private var fronts = Kept.store.data(forKey: key).flatMap { try? JSONDecoder().decode(FrontLog.self, from: $0) } ?? FrontLog()
    private var front: (id: String, since: Date)?, watchers: [NSObjectProtocol] = [], timer: Timer?

    /// Notes the day an app that opens at login was last in front for a while. macOS only says when an app was opened, and these open by themselves.
    func start() {
        guard watchers.isEmpty, !pretends else { return }
        front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map { ($0, .now) }
        watchers = [
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                MainActor.assumeIsolated { self?.note(id) }
            },
            NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.note(nil) } },
        ]
        let every = Timer(timeInterval: 1_800, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.watched() } }
        every.tolerance = 600; RunLoop.main.add(every, forMode: .common); timer = every
        watched()
    }
    private func note(_ next: String?) { save { settle(&$0) }; front = next.map { ($0, .now) } }
    private func watched() {
        let ids = Set(LoginList.items().filter(\.isOn).map(\.label))
        save { $0.watched(ids); settle(&$0) }
    }
    private func settle(_ log: inout FrontLog) { if let front, Date.now.timeIntervalSince(front.since) >= FrontLog.glance { log.front(front.id) } }
    private func save(_ change: (inout FrontLog) -> Void) {
        var log = fronts; change(&log); guard log != fronts else { return }
        fronts = log; if let data = try? JSONEncoder().encode(log) { Kept.store.set(data, forKey: Self.key) }
    }
}
