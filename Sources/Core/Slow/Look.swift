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
    public static func look(_ around: Surroundings, _ watch: Watch) async -> (list: [Running], watch: Watch) {
        async let jobs = ProcessReader.jobs()
        var around = around, watch = watch
        let ids = around.apps.compactMap(\.bundleID)
        let (snapshot, parents, scheduled, awake, open) = await Task.detached(priority: .utility) { (ProcessReader.read(), ProcessReader.parents(), ProcessReader.scheduled(), ProcessReader.keepingAwake(), Editors.open(ids)) }.value
        watch.add(snapshot)
        around.now = snapshot.date; around.jobs = await jobs; around.scheduled = scheduled; around.awake = awake; around.open = open.folders; around.quietEditor = open.quiet
        around.worked = watch.worked; around.busy = watch.busy
        let ready = around
        return (await Task.detached(priority: .utility) { Sorting.sort(snapshot, parents: parents, ready) }.value, watch)
    }
}
