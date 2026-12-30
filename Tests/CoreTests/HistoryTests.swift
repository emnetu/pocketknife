import Foundation
import Testing
@testable import Core

@MainActor @Suite struct HistoryTests {
    private func folder() throws -> URL { let f = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true); return f }
    private func record(_ url: URL, days: Double = 0) throws -> History.Record { .init(tool: "compress-images", name: url.lastPathComponent, date: .now - days * 86_400, before: 900, after: 300, outputs: [try Output(url)]) }

    @Test func isThereNextTime() throws {
        let f = try folder(); defer { try? FileManager.default.removeItem(at: f) }
        let made = f.appendingPathComponent("a.jpg"), store = f.appendingPathComponent("list/activity.json"); try Data("x".utf8).write(to: made)
        let first = History(file: store); first.add(try record(made, days: 1)); first.add(try record(made, days: 100))
        let next = History(file: store)
        #expect(next.records.count == 1); #expect(next.records.first?.isStillThere == true); #expect(next.records.first?.saved == 600)
    }
    @Test func undoLeavesAFileThatTookItsPlace() throws {
        let f = try folder(); defer { try? FileManager.default.removeItem(at: f) }
        let made = f.appendingPathComponent("a.jpg"), other = f.appendingPathComponent("b.jpg"); try Data("x".utf8).write(to: made); try Data("mine".utf8).write(to: other)
        let list = History(file: nil), one = try record(made); list.add(one)
        try FileManager.default.removeItem(at: made); try FileManager.default.moveItem(at: other, to: made)
        #expect(!one.isStillThere); try list.undo(one)
        #expect(try String(contentsOf: made, encoding: .utf8) == "mine")
    }
    @Test func clearingForgetsTheListAndKeepsTheFiles() throws {
        let f = try folder(); defer { try? FileManager.default.removeItem(at: f) }
        let made = f.appendingPathComponent("a.jpg"), store = f.appendingPathComponent("activity.json"); try Data("x".utf8).write(to: made)
        let list = History(file: store); list.add(try record(made)); #expect(FileManager.default.fileExists(atPath: store.path)); list.clear()
        #expect(!FileManager.default.fileExists(atPath: store.path)); #expect(FileManager.default.fileExists(atPath: made.path))
    }
}
