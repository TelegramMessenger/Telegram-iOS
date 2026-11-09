import XCTest
import ReactionContextGeometry

// The opening picker's content clip and the glass bar it is clipped to (#207: the Saved Messages tag picker under the
// "Forwarded to Saved Messages" toast showed an empty bar for 2 s while its content waited for the bar).
final class ReactionContextContentClipTimingTests: XCTestCase {
    // The bar's timer fires a few milliseconds after its scheduled delay: the content restarts on the bar's animation.
    func testABarStartingOnTimeIsFollowed() {
        XCTAssertTrue(reactionContextContentClipFollowsBar(barStart: 10.11, contentClipStart: 10.11))
        XCTAssertTrue(reactionContextContentClipFollowsBar(barStart: 10.115, contentClipStart: 10.11))
        XCTAssertTrue(reactionContextContentClipFollowsBar(barStart: 10.05, contentClipStart: 10.11))
    }

    // A main queue busy past the bar's delay starts the bar late: the content, already opening on its own schedule, is
    // not put back at its source to wait for it, nor stepped back by a restart a frame or more into its opening.
    func testALateBarIsNotFollowed() {
        XCTAssertFalse(reactionContextContentClipFollowsBar(barStart: 10.12, contentClipStart: 10.11))
        XCTAssertFalse(reactionContextContentClipFollowsBar(barStart: 10.3, contentClipStart: 10.11))
        XCTAssertFalse(reactionContextContentClipFollowsBar(barStart: 12.11, contentClipStart: 10.11))
    }
}
