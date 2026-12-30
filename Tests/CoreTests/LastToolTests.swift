import AppKit
import Foundation
import PDFKit
import Registry
import Testing
@testable import Core

@Suite(.serialized) @MainActor struct LastToolTests {
    func keep(_ url: URL, _ name: String) throws { if let folder = ProcessInfo.processInfo.environment["PK_KEEP"] { let out = URL(fileURLWithPath: folder).appendingPathComponent(name); try? FileManager.default.removeItem(at: out); try FileManager.default.copyItem(at: url, to: out) } }

    @Test func slidesAndSheetsBecomePDFs() async throws {
        let f = try Fixture(), talk = try f.sample("Talk.pptx"), budget = try f.sample("Budget.xlsx")
        let deck = try await finish("office-to-pdf", [talk])
        #expect(deck.state == .done, "\(deck.state)")
        let slides = try #require(PDFDocument(url: made(deck))); try keep(made(deck), "talk.pdf")
        #expect(slides.pageCount == 2); #expect(slides.page(at: 0)?.string?.contains("Harbour plan") == true && slides.page(at: 1)?.string?.contains("Closes at five") == true)
        let size = try #require(slides.page(at: 0)?.bounds(for: .mediaBox).size); #expect(abs(size.width / size.height - 16 / 9.0) < 0.02)
        let book = try await finish("office-to-pdf", [budget])
        #expect(book.state == .done, "\(book.state)")
        let sheets = try #require(PDFDocument(url: made(book))), words = sheets.string ?? ""; try keep(made(book), "budget.pdf")
        #expect(sheets.pageCount >= 3 && words.contains("Rope 79") && words.contains("987.5") && words.contains("Åse") && words.contains("Crew"), "\(sheets.pageCount)")
        #expect(sheets.page(at: 0)?.bounds(for: .mediaBox).height ?? 0 > 700)
        let table = try f.text("Prices.csv", "Item,Price\n\"Rope, blue\",12\nSail,340\n"), csv = try await finish("office-to-pdf", [table])
        #expect(csv.state == .done, "\(csv.state)"); #expect(try PDFDocument(url: made(csv))?.string?.contains("Rope, blue") == true)
        let broken = f.folder.appendingPathComponent("Broken.pptx"); try Data("not slides".utf8).write(to: broken)
        guard case .failed(let why) = try await finish("office-to-pdf", [broken]).state else { Issue.record("a damaged file was accepted"); return }
        #expect(why.contains("Broken.pptx"), "\(why)")
    }
}
