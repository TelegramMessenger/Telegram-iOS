import XCTest
import ReactionContextGeometry

// The opening picker's content clip and the glass bar it is clipped to (#207: the Saved Messages tag picker under the
// "Forwarded to Saved Messages" toast showed an empty bar for 2 s while its content waited for the bar).
final class ReactionContextContentClipTimingTests: XCTestCase {
    // The content opens on its own a frame or two after the bar's scheduled start, never 2 s later.
    func testTheContentOpensOnItsOwnSoonAfterTheBarsStart() {
        let delay = reactionContextContentClipDelay(barGrowthDelay: 0.11)
        XCTAssertGreaterThan(delay, 0.11)
        XCTAssertLessThanOrEqual(delay, 0.11 + 0.05)
    }

    // The bar's timer fires a few milliseconds after its scheduled delay, before the content has begun to open on its
    // own: the content restarts on the bar's animation from its source.
    func testABarStartingBeforeTheContentIsFollowed() {
        let contentClipStart = 10.0 + reactionContextContentClipDelay(barGrowthDelay: 0.11)
        XCTAssertTrue(reactionContextContentClipFollowsBar(barStart: 10.11, contentClipStart: contentClipStart))
        XCTAssertTrue(reactionContextContentClipFollowsBar(barStart: 10.125, contentClipStart: contentClipStart))
        XCTAssertTrue(reactionContextContentClipFollowsBar(barStart: 10.05, contentClipStart: contentClipStart))
    }

    // A main queue busy past the bar's delay starts the bar late: the content, already opening on its own, is not sent
    // back to its source to open again.
    func testALateBarIsNotFollowed() {
        let contentClipStart = 10.0 + reactionContextContentClipDelay(barGrowthDelay: 0.11)
        XCTAssertFalse(reactionContextContentClipFollowsBar(barStart: 10.16, contentClipStart: contentClipStart))
        XCTAssertFalse(reactionContextContentClipFollowsBar(barStart: 12.11, contentClipStart: contentClipStart))
    }
}
