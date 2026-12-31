import Foundation
import Registry
import Testing

/// The README says there are more than a hundred tools, and docs/tools.md names them, so both have to match the app.
struct ReadmeTests {
    @Test func countsAndNamesEveryToolThatWorks() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let readme = try String(contentsOf: root.appendingPathComponent("README.md"), encoding: .utf8)
        let list = try String(contentsOf: root.appendingPathComponent("docs/tools.md"), encoding: .utf8)
        // The developer tools count one by one, though they share a panel.
        #expect(readme.contains("\n100+ everyday tools") && Tools.working.count > 100, "The app has \(Tools.working.count)")
        #expect((Tools.ready + Tools.working).filter { !list.contains($0.name) }.map(\.name).isEmpty)
    }
}
