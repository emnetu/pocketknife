import Foundation
import Testing
@testable import Core

@Suite struct MacAdviceTests {
    private let things = [MacThing(kind: .file, name: "Xcode.dmg", folder: "~/Downloads", bytes: 3_000_000_000, days: 90), .init(kind: .file, name: "old.zip", folder: "~/Downloads", bytes: 500_000_000, days: 200),
                          .init(kind: .project, name: "old-shop", folder: "~/Code", bytes: 700_000_000, days: 300), .init(kind: .startup, name: "com.example.helper")]
    private func said(_ text: String) throws -> MacAdvice { try MacAdvice.check(Data(text.utf8), sent: things, by: "Claude") }

    @Test func itCanOnlyPointAtWhatWasOnTheList() throws {
        let advice = try said(#"{"suggestions":[{"title":"Clear two installers","why":"You can get them again.","things":[0,1,99,-1]},{"title":"Archive the old shop","why":"Nothing changed in ten months.","things":[2,0,3]},{"title":"Made up","why":"No.","things":[42]},{"title":"Again","why":"No.","things":[0]}]}"#)
        #expect(advice.suggestions.map(\.title) == ["Clear two installers", "Archive the old shop"]); #expect(advice.suggestions.map(\.bytes) == [3_500_000_000, 700_000_000])
        // One suggestion opens one page, so it's about one kind of thing.
        #expect(advice.suggestions.map(\.kind.tool) == ["free-up-space", "archive-projects"]); #expect(advice.by == "Claude")
    }
    @Test func noneIsAFineAnswerAndNonsenseIsNot() throws {
        #expect(try said(#"{"suggestions":[]}"#).suggestions.isEmpty); #expect(throws: AIFailure.self) { try said("Sure! Here are some ideas.") }
        let many = "{\"suggestions\":[" + (0..<4).map { "{\"title\":\"\(String(repeating: "word ", count: 40))\($0)\",\"why\":\"\(String(repeating: "w ", count: 300))\",\"things\":[\($0)]}" }.joined(separator: ",") + "]}"
        #expect(try said(many).suggestions.allSatisfy { $0.title.count <= 71 && $0.why.count <= 161 })
    }
    @Test func onlyNamesFoldersSizesAndDatesGoAndNeverTooMany() throws {
        let many = (0..<500).map { MacThing(kind: .file, name: "f\($0)", bytes: 1_000_000) } + things; let sent = MacAdvice.sent(many)
        #expect(sent.filter { $0.kind == .file }.count == 80 && sent.filter { $0.kind == .project }.count == 1 && sent.last?.kind == .startup)
        let data = try MacAdvice.prompt(things, free: 50_000_000_000, total: 494_000_000_000, memoryIsLow: true).data
        let json = try #require(JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any]), items = try #require(json["things"] as? [[String: Any]])
        #expect(Set(json.keys) == ["diskGigabytes", "freeGigabytes", "memoryIsLow", "things"]); #expect(Set(items.flatMap(\.keys)) == ["id", "kind", "name", "folder", "megabytes", "daysUntouched"])
    }
    @Test func aProgramGoesWithoutItsCommandLineAndOneInUseDoesntGo() throws {
        var facts = ProcessFacts(key: .init(pid: 9, seconds: 1, micros: 0), parent: 1); facts.arguments = ["node", "server.js", "--token=abc123secret"]
        let left = try #require(MacThing(Running(id: "a", name: "node", members: [facts], group: .leftover, reason: "A dev server.")))
        #expect(left.kind == .program && left.note == "left over: A dev server." && !"\(left)".contains("abc123secret") && !"\(left)".contains("server.js"))
        #expect(MacThing(Running(id: "b", name: "Xcode", members: [facts], group: .inUse, reason: "In use.")) == nil)
    }
}
