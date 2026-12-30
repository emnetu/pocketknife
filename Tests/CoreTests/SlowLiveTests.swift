import AppKit
import Foundation
import Testing
@testable import Core

@Suite struct SlowLiveTests {
    /// Prints what would be said about this Mac. It only looks. PK_LOOK=1
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PK_LOOK"] != nil)) func look() async {
        var around = Surroundings(); around.apps = await Surroundings.running(); around.front = await MainActor.run { NSWorkspace.shared.frontmostApplication?.bundleURL?.path }
        var watch = LoadWatch(), list: [Running] = []
        for i in 0..<3 {
            let start = Date.now; (list, watch) = await Surroundings.look(around, watch); print("look \(i): \(Int(-start.timeIntervalSinceNow * 1000)) ms")
            if i < 2 { try? await Task.sleep(for: .seconds(11)) }
        }
        let t = clock(); _ = ProcessReader.read(); print("one read: \(Double(clock() - t) / 1000) ms of processor")
        print(Sorting.opening(around)); print(watch.diagnose(list), ProcessReader.load())
        for one in list { print("\(one.group) | \(one.name) | \(one.members.count) | \(one.memory / 1_000_000) MB | \(String(format: "%.2f", watch.processor(one.members.map(\.key)) ?? -1)) cpu | \(String(format: "%.2f", watch.graphics(one.members.map(\.key)) ?? -1)) gpu | \(one.reason) | \(one.isApp ? "" : String(one.command.prefix(110)))") }
    }
}
