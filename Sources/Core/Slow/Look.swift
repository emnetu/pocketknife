import AppKit
import Foundation

extension Surroundings {
    @MainActor public static func running() -> [App] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard let place = app.bundleURL?.path, app.activationPolicy != .prohibited else { return nil }
            return App(pid: app.processIdentifier, place: place, bundleID: app.bundleIdentifier, name: app.localizedName ?? URL(fileURLWithPath: place).deletingPathExtension().lastPathComponent, hasWindows: app.activationPolicy == .regular, launched: app.launchDate)
        }
    }

    /// What's running, sorted. The caller keeps the watch, and says what it has seen of the apps.
    /// `only` narrows it to programs a check has started, seen as if `later` had gone by.
    public static func look(_ around: Surroundings, _ watch: LoadWatch, only: Set<Int32>? = nil, later: TimeInterval = 0) async -> (list: [Running], watch: LoadWatch) {
        async let jobs = ProcessReader.jobs()
        var around = around, watch = watch
        let ids = around.apps.compactMap(\.bundleID)
        var (snapshot, parents, scheduled, awake, open) = await Task.detached(priority: .utility) { (ProcessReader.read(), ProcessReader.parents(), ProcessReader.scheduled(), ProcessReader.keepingAwake(), only == nil ? Editors.open(ids) : (folders: [], quiet: false)) }.value
        if let only { snapshot.processes.removeAll { !only.contains($0.pid) }; snapshot.others = [] }
        watch.add(snapshot)
        around.now = snapshot.date + later; let told = await jobs; around.jobs = told ?? [:]; around.knowsJobs = told != nil; around.scheduled = scheduled; around.awake = awake; around.open.formUnion(open.folders); around.quietEditor = open.quiet
        around.worked = watch.worked; around.seenWorking = watch.seenWorking; around.busy = watch.busy
        let ready = around, seen = snapshot, tree = parents
        return (await Task.detached(priority: .utility) { Sorting.sort(seen, parents: tree, ready) }.value, watch)
    }
}
