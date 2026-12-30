import Foundation
import Registry
import Testing

/// The README says how many tools there are and names them, so it has to match the app.
struct ReadmeTests {
    @Test func namesEveryToolThatWorks() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let readme = try String(contentsOf: root.appendingPathComponent("README.md"), encoding: .utf8)
        #expect(readme.contains("\n\(Tools.ready.count) everyday tools"), "The app has \(Tools.ready.count)")
        #expect((Tools.ready + Tools.working).filter { !readme.contains($0.name) }.map(\.name).isEmpty)
    }
}
