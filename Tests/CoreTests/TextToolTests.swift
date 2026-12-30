import CoreImage
import Foundation
import Registry
import Testing
@testable import Core

@Suite struct TextToolTests {
    private func one(_ id: String, _ text: String..., settings: SettingValues = [:], now: Date = .now) throws -> [String: String] {
        let tool = try #require(Tools.find(id))
        return Dictionary(uniqueKeysWithValues: try TextTools.run(id, text, tool.defaults.merging(settings) { $1 }, now: now).map { ($0.title, $0.text) })
    }
    private func why(_ body: @autoclosure () throws -> Any) -> String { do { _ = try body(); return "" } catch { return error.localizedDescription } }

    @Test func jsonKeepsOrderAndNumbers() throws {
        let source = #"{"b":1.10,"a":[12345678901234567890,{"x":null}],"e":[],"t":"caf\u00e9 \ud83d\ude00\n"}"#
        #expect(try one("json-formatter", source)["Result"] == "{\n  \"b\": 1.10,\n  \"a\": [\n    12345678901234567890,\n    {\n      \"x\": null\n    }\n  ],\n  \"e\": [],\n  \"t\": \"café 😀\\n\"\n}")
        #expect(try one("json-formatter", "{\"b\": 1, \"a\": 2}", settings: ["indent": .text("none"), "sort": .flag(true)])["Result"] == #"{"a":2,"b":1}"#)
    }
    @Test func jsonMistakesSayWhere() {
        let comma = why(try JSON.read("{\n  \"a\": 1\n  \"b\": 2\n}")), extra = why(try JSON.read("[1] 2")), quote = why(try JSON.read("[\"a")), zero = why(try JSON.read("[01]"))
        #expect(comma.contains("comma") && comma.contains("line 3, character 3"), "\(comma)")
        #expect(extra.contains("extra")); #expect(quote.contains("quote")); #expect(zero.contains("01"))
        let deep = why(try JSON.read(String(repeating: "[", count: 5_000))); #expect(deep.contains("nested"))
        let edge = String(repeating: "[", count: 99) + "1" + String(repeating: "]", count: 99), back = (try? JSON.read(edge).written(indent: nil)) ?? "none"; #expect(back == edge)
        for bad in ["", "{,}", "[1,]", "{\"a\":}", "nul", "\"\\x\"", "\"\\u12\"", "-", "1.", "[1 2]"] { let said = why(try JSON.read(bad)); #expect(!said.isEmpty, "\(bad)") }
    }
    @Test func tablesGoBothWays() throws {
        let csv = "name;code;note\r\n\"Reise; über\";007;\"She said \"\"hi\"\"\nthen left\"\r\nBo;42;\r\n"
        let json = try CSV.toJSON(csv)
        #expect(json == .array([.object([.init(key: "name", value: .string("Reise; über")), .init(key: "code", value: .string("007")), .init(key: "note", value: .string("She said \"hi\"\nthen left"))]),
                                .object([.init(key: "name", value: .string("Bo")), .init(key: "code", value: .number("42")), .init(key: "note", value: .string(""))])]))
        let back = try CSV.from(json); #expect(back == "name,code,note\nReise; über,007,\"She said \"\"hi\"\"\nthen left\"\nBo,42,\n", "\(back)")
        #expect(try one("csv-json", #"[{"a":1},{"b":[2]}]"#)["CSV"] == "a,b\n1,\n,[2]\n")
    }
    @Test func base64BothWays() throws {
        #expect(try one("base64", "héllo?>")["Base64"] == "aMOpbGxvPz4=")
        #expect(try one("base64", "héllo?>~~", settings: ["web": .flag(true)])["Base64"] == "aMOpbGxvPz5-fg")
        for form in ["aMOpbGxvPz5-fg", "aMOpbGxvPz5+fg==", "data:text/plain;base64,aMOp\nbGxvPz5+fg=="] { #expect(try one("base64", form, settings: ["do": .text("decode")])["Text"] == "héllo?>~~") }
        let bad = why(try one("base64", "%%%", settings: ["do": .text("decode")])); #expect(bad.contains("valid"))
    }
    @Test func hashesMatchKnownAnswers() throws {
        let known = ["MD5": "900150983cd24fb0d6963f7d28e17f72", "SHA-1": "a9993e364706816aba3e25717850c26c9cd0d89d", "SHA-256": "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"]
        let text = try one("hash-generator", "abc"); for (name, value) in known { #expect(text[name] == value) }
        #expect(text["SHA-512"]?.hasPrefix("ddaf35a193617abacc417349ae204131") == true)
        // A file longer than one piece gives the same answer as macOS's own tool.
        let f = try Fixture(), file = f.folder.appendingPathComponent("Big.bin"); try Data((0..<9_000_001).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: file)
        let shasum = Process(), pipe = Pipe(); shasum.executableURL = URL(fileURLWithPath: "/usr/bin/shasum"); shasum.arguments = ["-a", "256", file.path]; shasum.standardOutput = pipe
        try shasum.run(); let said = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let mine = try TextTools.hashes(of: file).first { $0.title == "SHA-256" }?.text ?? "none"; #expect(said.hasPrefix(mine), "\(mine) \(said)")
    }
    @Test func tokensAreReadAndNeverVouchedFor() throws {
        let body = Data(#"{"sub":"1234","name":"Åse","exp":1516239022}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        let out = try one("jwt-decoder", "Bearer eyJhbGciOiJIUzI1NiJ9.\(body).abc")
        #expect(out["Header"]?.contains("HS256") == true); #expect(out["Contents"]?.contains("Åse") == true); #expect(out["Dates"]?.hasPrefix("Expired") == true); #expect(out["Signature"]?.hasPrefix("Not checked") == true)
        let bad = why(try one("jwt-decoder", "hello")); #expect(bad.contains("three parts"))
    }
    @Test func timesInEveryForm() throws {
        for form in ["1767225600", "1767225600000", "1767225600000000", "2026-01-01T00:00:00Z", "2026-01-01T01:00:00+01:00"] {
            let out = try one("timestamp-converter", form); #expect(out["Seconds"] == "1767225600", "\(form)"); #expect(out["ISO 8601"] == "2026-01-01T00:00:00Z")
        }
        #expect(try one("timestamp-converter", "-1")["ISO 8601"] == "1969-12-31T23:59:59Z")
        let day = try one("timestamp-converter", "2026-01-01")["Seconds"], midnight = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        #expect(day == String(Int(midnight.timeIntervalSince1970)))
        let bad = why(try one("timestamp-converter", "soup")); #expect(bad.contains("soup"))
    }
    @Test func changesAreShownLineByLine() throws {
        let out = try TextTools.run("diff-checker", ["a\nb\nc", "a\nB\nc\nd"]); let result = try #require(out.first)
        #expect(result.title == "2 added, 1 removed"); #expect(result.text == "  a\n- b\n+ B\n  c\n+ d", "\(result.text)")
        #expect(try TextTools.run("diff-checker", ["x", "x"]).first?.text == "The two are the same.")
    }
    @Test func patternsMatchAndNeverHang() throws {
        #expect(try one("regex-tester", #"(\w)(\d)?"#, "a1 b")["2 matches"] == "a1\n   Group 1: a\n   Group 2: 1\nb\n   Group 1: b\n   Group 2: ")
        #expect(try one("regex-tester", "^B", "a\nb", settings: ["case": .flag(true), "lines": .flag(true)]).keys.first == "1 match")
        #expect(try one("regex-tester", "z", "abc").keys.first == "No matches")
        let bad = why(try one("regex-tester", "(", "abc")); #expect(bad.contains("isn't complete"))
        let start = Date.now, slow = why(try one("regex-tester", "(a+)+$", String(repeating: "a", count: 40) + "b"))
        #expect(slow.contains("too long"), "\(slow)"); #expect(Date.now.timeIntervalSince(start) < 6)
    }
    @Test func linksLoseOnlyTheirTrackers() throws {
        let cases = ["https://example.com/a?utm_source=x&id=7&fbclid=abc#top": "https://example.com/a?id=7#top", "https://example.com/a?utm_source=x": "https://example.com/a",
                     "https://www.youtube.com/watch?v=abc&si=zzz&t=30": "https://www.youtube.com/watch?v=abc&t=30", "https://x.com/a/status/1?s=20&t=zz": "https://x.com/a/status/1", "https://example.com/?s=search&t=5": "https://example.com/?s=search&t=5",
                     "https://www.google.com/url?q=https%3A%2F%2Fexample.com%2Fp%3Futm_medium%3Dm%26k%3D1&sa=D": "https://example.com/p?k=1", "https://www.amazon.co.uk/Some-Mug/dp/B012345678/ref=sr_1_1?keywords=mug": "https://www.amazon.co.uk/dp/B012345678",
                     "https://example.com/?q=a%2Bb%20c": "https://example.com/?q=a%2Bb%20c"]
        for (from, to) in cases { let got = try TextTools.links(from); #expect(got == to, "\(from) became \(got)") }
        #expect(try TextTools.links("See https://example.com/?gclid=1 and (https://example.org/b?utm_id=2).") == "See https://example.com/ and (https://example.org/b).")
        let none = why(try TextTools.links("no links")); #expect(none.contains("no web link"))
    }
    @Test func hiddenCharactersAreFound() throws {
        let out = try one("unicode-inspector", "a\u{200B}b\u{00A0}c 👩‍💻")
        #expect(out["Hidden characters"]?.contains("Zero Width Space") == true); #expect(out["Hidden characters"]?.contains("No-Break Space") == true)
        #expect(out["Without them"] == "ab c 👩‍💻"); #expect(out["Code points"]?.contains("U+200B") == true)
        #expect(try one("unicode-inspector", "plain")["Hidden characters"] == "None")
    }
    @Test func wordsAreCounted() throws {
        let out = try one("word-counter", "It's a fine day. We sail at nine!\n\nThe harbour, the harbour.")
        #expect(out["Words"] == "12", "\(out)"); #expect(out["Sentences"] == "3"); #expect(out["Paragraphs"] == "2"); #expect(out["Used most"] == "harbour (2)")
        #expect(try one("word-counter", "我喜欢喝茶。")["Characters"] == "6")
    }
    @Test func casesChange() throws {
        let out = try one("case-converter", "the HTMLParser of version2 isn't here")
        #expect(out["Title Case"] == "The Htmlparser of Version2 Isn't Here"); #expect(out["camelCase"] == "theHtmlParserOfVersion2IsntHere"); #expect(out["snake_case"] == "the_html_parser_of_version2_isnt_here"); #expect(out["CONSTANT_CASE"] == "THE_HTML_PARSER_OF_VERSION2_ISNT_HERE")
        #expect(try one("case-converter", "HELLO THERE. i am ÉMILE")["Sentence case"] == "Hello there. I am émile")
    }
    @Test func qrCodesScan() throws {
        for text in ["https://example.com/ü?a=1", String(repeating: "long ", count: 300)] {
            guard case .picture(let data)? = try TextTools.run("qr-code", [text]).first?.style, let image = CIImage(data: data) else { Issue.record("no picture"); continue }
            let found = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])?.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
            #expect(found == [text.trimmingCharacters(in: .whitespaces)])
        }
        let bad = why(try TextTools.qr(String(repeating: "x", count: 4_000))); #expect(bad.contains("too much text"))
    }
    @Test func newThingsAreFreshAndWellFormed() throws {
        let four = try one("uuid-generator", settings: ["count": .number(50)])["UUIDs"]!.split(separator: "\n"); #expect(Set(four).count == 50)
        #expect(four.allSatisfy { $0.range(of: "^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$", options: .regularExpression) != nil })
        let early = TextTools.ordered(Date(timeIntervalSince1970: 1_000_000)), late = TextTools.ordered(Date(timeIntervalSince1970: 1_767_225_600)); #expect(early < late); #expect(Array(late)[14] == "7"); #expect(late.hasPrefix("019B76DA-A800"))
        for _ in 0..<200 {
            let word = try one("password-generator", settings: ["length": .number(12)])["Password"]!
            #expect(word.count == 12 && word.contains(where: \.isLowercase) && word.contains(where: \.isUppercase) && word.contains(where: \.isNumber) && word.contains { !$0.isLetter && !$0.isNumber } && !word.contains { "Il1O0o".contains($0) }, "\(word.count)")
        }
        let plain = try one("password-generator", settings: ["digits": .flag(false), "symbols": .flag(false), "length": .number(64)])["Password"]!; #expect(plain.count == 64 && plain.allSatisfy(\.isLetter))
        #expect(try one("lorem-ipsum", settings: ["unit": .text("words"), "count": .number(25)])["Text"]!.split(separator: " ").count == 25)
        #expect(try one("lorem-ipsum")["Text"]!.components(separatedBy: "\n\n").count == 3)
    }
    @Test func everyTextToolRunsAndEmptyIsQuiet() throws {
        for tool in Tools.working where tool.engine == .text {
            let boxes = TextTools.boxes(tool.id), empty = try TextTools.run(tool.id, boxes.map { _ in "" }, tool.defaults)
            #expect(empty.isEmpty == !boxes.isEmpty, "\(tool.id)")
        }
    }
    @Test func wordsComeOutOfDocuments() async throws {
        let f = try Fixture(), note = try f.text("Note.txt", "One two three"); #expect(try await Reading.text(of: note).contains("two three"))
    }
}
