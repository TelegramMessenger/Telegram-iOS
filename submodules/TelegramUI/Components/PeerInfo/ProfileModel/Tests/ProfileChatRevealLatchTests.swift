import CoreGraphics
import XCTest
@testable import ProfileModel

/// The chat tabs' reveal while the look switch is dispatched: a layout in between (the tabs' own update, as a swipe is let
/// go) keeps the reveal on screen, so the switch animates on from where the swipe left it (the user, 2026-11-17: "the top
/// background alpha fades normally, but then animates from 0 again when letting go").
final class ProfileChatRevealLatchTests: XCTestCase {
    func test_aLayoutBeforeTheSwitchKeepsTheAppliedReveal() {
        var latch = ProfileChatRevealLatch()
        latch.apply(0.6)
        let generation = latch.beginSwitch()
        XCTAssertEqual(latch.reveal(computed: 1.0), 0.6)
        XCTAssertTrue(latch.endSwitch(generation))
        XCTAssertEqual(latch.reveal(computed: 0.0), 0.0)
    }

    func test_anOlderSwitchStandsDownForANewerOne() {
        var latch = ProfileChatRevealLatch()
        let first = latch.beginSwitch()
        let second = latch.beginSwitch()
        XCTAssertFalse(latch.endSwitch(first))
        XCTAssertTrue(latch.isSwitchPending)
        XCTAssertTrue(latch.endSwitch(second))
        XCTAssertFalse(latch.isSwitchPending)
    }

    func test_withoutASwitchTheComputedRevealApplies() {
        var latch = ProfileChatRevealLatch()
        latch.apply(0.3)
        XCTAssertEqual(latch.reveal(computed: 0.8), 0.8)
    }

    /// The final review's I1: a swipe let go on its own tab jumped back (a layout applied the tab's reveal at once).
    func test_aSwipeSettlingBackEasesTheRevealBack() {
        var latch = ProfileChatRevealLatch()
        latch.apply(0.6)
        XCTAssertEqual(latch.motion(computed: 1.0, isSwiping: false), .ease)
    }

    func test_aSwipeUnderWayFollowsTheFinger() {
        var latch = ProfileChatRevealLatch()
        latch.apply(1.0)
        XCTAssertEqual(latch.motion(computed: 0.7, isSwiping: true), .follow)
    }

    func test_anUnchangedRevealOrAPendingSwitchMovesNothing() {
        var latch = ProfileChatRevealLatch()
        latch.apply(1.0)
        XCTAssertEqual(latch.motion(computed: 1.0, isSwiping: false), .unchanged)
        latch.apply(0.6)
        let _ = latch.beginSwitch()
        XCTAssertEqual(latch.motion(computed: 1.0, isSwiping: false), .unchanged)
    }
}
