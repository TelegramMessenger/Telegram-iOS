import XCTest
import CoreGraphics

/// When a card's colours are sampled again from the page's gradient (`resampleCardBackgrounds`): the colours depend on a
/// card's top on screen only above the gradient's edge, so a card that stays below it is skipped. A bake parks every
/// card it records at its motion's destination colours, so a recorded card is forgotten: a catch that leaves it below the
/// edge must sample it again (plan 3's final review, Important 3).
final class ProfileCardResampleCacheTests: XCTestCase {
    private let card = ObjectIdentifier(NSObject.self)

    func testACardThatStaysBelowTheEdgeIsSkipped() {
        var cache = ProfileCardResampleCache(edgeY: 437.0)
        XCTAssertTrue(cache.needsResample(self.card, minY: 600.0, force: false))
        XCTAssertFalse(cache.needsResample(self.card, minY: 500.0, force: false))
        XCTAssertTrue(cache.needsResample(self.card, minY: 400.0, force: false), "above the edge")
        XCTAssertFalse(cache.needsResample(self.card, minY: 400.0, force: false), "unchanged")
        XCTAssertTrue(cache.needsResample(self.card, minY: 400.0, force: true))
    }

    func testARecordedCardIsSampledAgain() {
        var cache = ProfileCardResampleCache(edgeY: 437.0)
        XCTAssertTrue(cache.needsResample(self.card, minY: 600.0, force: false))
        cache.forget(self.card)
        XCTAssertTrue(cache.needsResample(self.card, minY: 500.0, force: false), "its model holds the bake's destination colours")
    }
}
