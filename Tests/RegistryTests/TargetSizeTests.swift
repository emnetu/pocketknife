import Testing
@testable import Registry

@Suite struct TargetSizeTests {
    @Test(arguments: [("2.5 MB", 2.5), ("2,5mb", 2.5), ("10", 10), ("10 ", 10), (" 25MB", 25), ("800 KB", 0.8), ("800k", 0.8), ("1,500 KB", 1.5), ("1.2 GB", 1200), ("1 gig", 1000), (".5", 0.5), ("3.", 3), ("2.5\u{00A0}MB", 2.5)]) func readsWhatPeopleType(_ text: String, _ size: Double) { #expect(TargetSize.parse(text).map { abs($0 - size) < 1e-9 } == true, "\(text) gave \(String(describing: TargetSize.parse(text)))") }
    @Test(arguments: ["", "MB", "ten", "-5 MB", "0", "0 MB", "5 KB", "2.5.1", "3 TB", "50 GB", "10 MB please", "1e3"]) func refusesWhatIsnt(_ text: String) { #expect(TargetSize.parse(text) == nil, "\(text) gave \(String(describing: TargetSize.parse(text)))") }
    @Test func saysItBack() {
        for (size, words) in [(2.5, "2.5 MB"), (10, "10 MB"), (0.8, "800 KB"), (0.025, "25 KB"), (1200, "1.2 GB"), (100, "100 MB")] { #expect(TargetSize.parse(TargetSize.words(size)) == size); #expect(TargetSize.words(size).replacingOccurrences(of: ",", with: ".") == words) }
    }
    @Test(arguments: [("make this under 5 MB", 5.0), ("a 50 MB video to 10mb", 10), ("get it below 2,5 megabytes, it's 40 MB now", 2.5), ("less than 500kb please", 0.5), ("max 1 gb", 1000)]) func findsASizeInASentence(_ text: String, _ size: Double) { #expect(TargetSize.mentioned(in: text) == size) }
    @Test(arguments: ["make this small enough to email", "page 5 mbongo", "mp4 to mp3", "10 photos", "top 10 gbp"]) func doesntInventASize(_ text: String) { #expect(TargetSize.mentioned(in: text) == nil) }
    @Test func suggestsARoundSizeWellUnderTheFile() {
        for (bytes, size) in [(40_000_000, 25.0), (15_000_000, 10), (3_200_000, 2), (900_000, 0.5), (2_000_000_000, 1000), (20_000, 0.01)] { #expect(TargetSize.suggested(for: Int64(bytes)) == size) }
        for bytes in stride(from: 40_000, to: 9_000_000, by: 37_000) { #expect(TargetSize.bytes(TargetSize.suggested(for: Int64(bytes))) * 3 <= Int64(bytes) * 2 + 3) }
    }
    @Test func sharesOneEmailBetweenFiles() {
        #expect(TargetSize.share(14, among: [40_000_000]) == 14)
        #expect(TargetSize.share(14, among: [3_000_000, 4_000_000]) == nil)
        #expect(TargetSize.share(14, among: [20_000_000, 20_000_000]) == 7)
        // The small one stays as it is and leaves the others more room.
        #expect(TargetSize.share(14, among: [2_000_000, 20_000_000, 30_000_000]) == 6)
        for files in [[9_100_000, 8_000_000, 100_000], [5_000_000, 5_000_000, 5_000_000, 5_000_000, 5_000_000, 5_000_000, 5_000_000]] as [[Int64]] {
            let each = TargetSize.share(14, among: files)!
            #expect(files.reduce(0) { $0 + min($1, TargetSize.bytes(each)) } <= 14_000_000)
        }
    }
    @Test func theSuggestedWayOutAlwaysFits() { for bytes in stride(from: Int64(12_000), to: 80_000_000, by: 777_777) { #expect(TargetSize.bytes(TargetSize.reachable(bytes)) > bytes) } }

    @Test func everyCompressToolTakesATargetAndNothingElse() throws {
        for id in ["compress-video", "compress-images", "compress-pdf", "compress-audio"] {
            let tool = try #require(Tools.find(id)), setting = try #require(tool.sizeSetting)
            guard case .size(let picks) = setting.control else { continue }
            #expect(picks.contains(10) && picks.contains(25) && picks == picks.sorted() && picks.allSatisfy { setting.allows(.number($0)) }, "\(id)")
            #expect(!tool.settings.contains { $0.id == "quality" })
            #expect(throws: Tool.BadSetting(id: "target")) { try tool.checked(["target": .number(-1)]) }
            #expect(throws: Tool.BadSetting(id: "target")) { try tool.checked(["target": .text("2.5 MB")]) }
            #expect(tool.target(in: tool.defaults) == nil && tool.target(in: tool.settled(tool.defaults, for: [15_000_000, 40_000_000])) == 25)
            #expect(tool.target(in: tool.settled(["target": .number(3)], for: [40_000_000])) == 3)
        }
    }
    @Test func searchUnderstandsASize() { let hit = Finding.hits("make a photo less than 2mb").first; #expect(hit?.tool.id == "compress-images" && hit?.settings["target"] == .number(2)) }
}
