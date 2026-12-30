@testable import Core
import Foundation
import Testing

@Suite struct PileTests {
    /// Letter, Letter on its side, and a page with no size, which counts as square.
    let pile = Pile([CGSize(width: 612, height: 792), CGSize(width: 792, height: 612), .zero, CGSize(width: 612, height: 792)])

    @Test func pagesFollowEachOther() {
        for width in [300.0, 570, 2280] {
            #expect(pile.top(0, width) == 0)
            for i in 1..<pile.count { #expect(abs(pile.top(i, width) - pile.top(i - 1, width) - pile.height(i - 1, width) - 12) < 1e-6) }
            #expect(abs(pile.total(width) - pile.top(3, width) - pile.height(3, width)) < 1e-6)
        }
    }

    @Test func findsThePage() {
        for i in 0..<pile.count { #expect(pile.page(at: pile.top(i, 570) + 1, 570) == i && pile.page(at: pile.top(i, 570) + pile.height(i, 570) + 5, 570) == i) }
        #expect(pile.page(at: -40, 570) == 0 && pile.page(at: 1e9, 570) == 3)
        #expect(pile.pages(from: 0, to: pile.top(1, 570) + 1, 570) == 0...1 && pile.pages(from: 10, to: -10, 570) == 0...0)
        let long = Pile(Array(repeating: CGSize(width: 612, height: 792), count: 5_000)); #expect(long.page(at: long.top(4_321, 570) + 3, 570) == 4_321)
    }

    @Test func aSpotStaysPutWhenItGrows() {
        for (page, part) in [(0, 0.0), (0, 0.5), (1, 0.25), (3, 1.0)] {
            let before = pile.top(page, 570) + part * pile.height(page, 570), after = pile.moved(before, from: 570, to: 1140)
            #expect(abs(after - pile.top(page, 1140) - part * pile.height(page, 1140)) < 1e-6)
        }
        // Between two pages it stays between them, and the gap doesn't grow.
        #expect(abs(pile.moved(pile.top(1, 570) - 4, from: 570, to: 1140) - (pile.top(1, 1140) - 4)) < 1e-6)
    }
}
