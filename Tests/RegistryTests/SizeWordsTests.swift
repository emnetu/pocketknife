import Testing
@testable import Registry

@Suite struct SizeWordsTests {
    @Test(arguments: [("2.5 MB", 2_500_000), ("2.5mb", 2_500_000), ("25", 25_000_000), ("800 KB", 800_000), ("800k", 800_000), ("1.2 GB", 1_200_000_000), ("2,5 MB", 2_500_000), ("1,000 KB", 1_000_000), ("1,250.5 KB", 1_250_500), (" 10 megabytes ", 10_000_000), (".5", 500_000)] as [(String, Int64)])
    func reads(_ text: String, _ bytes: Int64) { #expect(SizeWords.bytes(text, comma: false) == bytes) }
    @Test func readsWhereACommaIsThePoint() { #expect(SizeWords.bytes("1,125 MB", comma: true) == 1_125_000 && SizeWords.bytes("1.000 KB", comma: true) == 1_000_000 && SizeWords.bytes("2.5 MB", comma: true) == 2_500_000) }
    @Test(arguments: ["", "MB", "big", "0", "-5", "10 miles", "2.5.x", "1 byte", "0.1 KB"]) func refuses(_ text: String) { #expect(SizeWords.bytes(text, comma: false) == nil) }
    @Test func whatItWritesItCanRead() { for n: Int64 in [2_500_000, 10_000_000, 800_000, 1_200_000_000, 999_000] { #expect(SizeWords.bytes(SizeWords.say(n)) == n) } }
}
