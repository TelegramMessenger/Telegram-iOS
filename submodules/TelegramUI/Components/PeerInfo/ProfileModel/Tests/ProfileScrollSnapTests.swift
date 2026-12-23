import CoreGraphics
import XCTest
@testable import ProfileModel

/// The released scroll's target (F §3.7: from inside the header's range the projection `scroll + 0.2·v` settles at rest
/// or hidden at the collapsed scroll's half, smooth(0.45); hidden is below the buttons, at the user's request 2026-11-11.
/// From above the hidden stop UIKit's own glide decides and decelerates there; C §3.4: within 32 pt of the pin it pins,
/// on UIKit's deceleration).
final class ProfileScrollSnapTests: XCTestCase {
    private func snap(offset: CGFloat, velocity: CGFloat = 0.0, proposedTarget: CGFloat? = nil, pinnedOffset: CGFloat? = 400.0, maxOffset: CGFloat = 2000.0) -> ProfileScrollSnap? {
        return profileScrollSnap(offset: offset, velocity: velocity, proposedTarget: proposedTarget ?? offset, collapsedScroll: 166.0, hiddenScroll: 265.0, pinnedOffset: pinnedOffset, maxOffset: maxOffset)
    }

    func test_snap_releasedNearTheTop_settlesAtRest() {
        XCTAssertEqual(self.snap(offset: 60.0), .settle(0.0))
    }

    func test_snap_releasedPastHalf_settlesHidden() {
        XCTAssertEqual(self.snap(offset: 90.0), .settle(265.0))
    }

    func test_snap_releasedWithTheButtonsShowing_settlesHidden() {
        XCTAssertEqual(self.snap(offset: 200.0), .settle(265.0))
        XCTAssertEqual(self.snap(offset: 264.0), .settle(265.0))
    }

    func test_snap_flingUp_settlesHidden() {
        XCTAssertEqual(self.snap(offset: 40.0, velocity: 500.0, proposedTarget: 290.0), .settle(265.0))
    }

    func test_snap_flingDown_settlesAtRest() {
        XCTAssertEqual(self.snap(offset: 150.0, velocity: -800.0, proposedTarget: 0.0), .settle(0.0))
    }

    func test_snap_nearThePin_pins() {
        XCTAssertEqual(self.snap(offset: 380.0), .decelerate(400.0))
    }

    func test_snap_betweenHiddenAndPin_free() {
        XCTAssertNil(self.snap(offset: 320.0))
    }

    func test_snap_downwardFlickFromAboveHidden_rests() {
        // From 500 at −600 pt/s UIKit's glide would stop near 50: from above the hidden stop that decides, and the page
        // must not rest half-drawn into the island (final review, Important 1).
        XCTAssertEqual(self.snap(offset: 500.0, velocity: -600.0, proposedTarget: 50.0, pinnedOffset: 800.0), .decelerate(0.0))
    }

    func test_snap_downwardFlickLandingPastHalf_settlesHidden() {
        XCTAssertEqual(self.snap(offset: 500.0, velocity: -600.0, proposedTarget: 120.0, pinnedOffset: 800.0), .decelerate(265.0))
    }

    // From 400 at −1000 pt/s the projection (200) is inside the header's range, but UIKit's glide (to −100) reaches the
    // top: a flick back to the top goes there, at the glide's own pace, not parked hidden nor sped up by a spring
    // (scoped review, Important 1 and 3).
    func test_snap_downwardFlickFromAboveHidden_followsUIKitsGlide() {
        XCTAssertEqual(self.snap(offset: 400.0, velocity: -1000.0, proposedTarget: -100.0, pinnedOffset: 800.0), .decelerate(0.0))
    }

    func test_snap_slowDownwardReleaseFromAboveHidden_glidesToHidden() {
        XCTAssertEqual(self.snap(offset: 300.0, velocity: -200.0, proposedTarget: 200.0, pinnedOffset: 800.0), .decelerate(265.0))
    }

    func test_snap_releasedAtHidden_staysThere() {
        XCTAssertNil(self.snap(offset: 265.0))
    }

    func test_snap_upwardFlickLandingNearThePin_pins() {
        // The projection (360) is 60 pt short of the pin (420), UIKit's target (400) is within 32 pt: it pins.
        XCTAssertEqual(self.snap(offset: 300.0, velocity: 300.0, proposedTarget: 400.0, pinnedOffset: 420.0), .decelerate(420.0))
    }

    func test_snap_hiddenPastThePin_settlesAtThePin() {
        // Tabs right under the buttons: the pin (250) is the page's end, before the hidden stop.
        XCTAssertEqual(self.snap(offset: 200.0, pinnedOffset: 250.0, maxOffset: 250.0), .settle(250.0))
        XCTAssertEqual(self.snap(offset: 240.0, pinnedOffset: 250.0, maxOffset: 250.0), .settle(250.0))
        XCTAssertEqual(self.snap(offset: 60.0, pinnedOffset: 250.0, maxOffset: 250.0), .settle(0.0))
    }

    /// Tabs that pin before the hidden stop end the page there: a fling whose projection reaches the pin glides to it on
    /// UIKit's deceleration, whose end hands the fling on to the tab (2c's deferred minor: the spring lost it).
    func test_snap_pinBeforeHidden_flingReachingThePin_decelerates() {
        XCTAssertEqual(self.snap(offset: 150.0, velocity: 1000.0, proposedTarget: 250.0, pinnedOffset: 250.0, maxOffset: 250.0), .decelerate(250.0))
        XCTAssertEqual(self.snap(offset: 240.0, velocity: 100.0, proposedTarget: 250.0, pinnedOffset: 250.0, maxOffset: 250.0), .decelerate(250.0))
        // The pin at the hidden stop itself.
        XCTAssertEqual(self.snap(offset: 100.0, velocity: 1200.0, proposedTarget: 265.0, pinnedOffset: 265.0, maxOffset: 265.0), .decelerate(265.0))
    }

    /// A release whose projection stops short of the pin still settles on the spring, so the header's morph shows.
    func test_snap_pinBeforeHidden_slowRelease_settles() {
        XCTAssertEqual(self.snap(offset: 150.0, velocity: 200.0, proposedTarget: 190.0, pinnedOffset: 250.0, maxOffset: 250.0), .settle(250.0))
        XCTAssertEqual(self.snap(offset: 150.0, velocity: -600.0, proposedTarget: 30.0, pinnedOffset: 250.0, maxOffset: 250.0), .settle(0.0))
    }

    func test_snap_upwardFlickFromInsideTheRange_nearThePin_pins() {
        // From 250 at 750 pt/s the projection (400) is at the pin: UIKit decelerates there, for the fling hand-off.
        XCTAssertEqual(self.snap(offset: 250.0, velocity: 750.0, proposedTarget: 625.0), .decelerate(400.0))
    }

    func test_snap_shortPage_settlesAtItsEnd() {
        XCTAssertEqual(self.snap(offset: 150.0, pinnedOffset: nil, maxOffset: 240.0), .settle(240.0))
    }

    // The settle's spring can pass its target when it starts fast toward it: the page never goes past its ends.
    func test_settleOffset_staysOnThePage() {
        XCTAssertEqual(profileSettleOffset(-3.0, maxOffset: 500.0), 0.0)
        XCTAssertEqual(profileSettleOffset(510.0, maxOffset: 500.0), 500.0)
        XCTAssertEqual(profileSettleOffset(200.0, maxOffset: 500.0), 200.0)
    }

    func test_contentHeight_shortPage_reachesHidden() {
        XCTAssertEqual(profileContentHeight(contentBottom: 700.0, panesMaxY: nil, viewportHeight: 874.0, collapsedScroll: 166.0, hiddenScroll: 265.0), 1139.0)
    }

    func test_contentHeight_withTabs_unchanged() {
        XCTAssertEqual(profileContentHeight(contentBottom: 700.0, panesMaxY: 2000.0, viewportHeight: 874.0, collapsedScroll: 166.0, hiddenScroll: 265.0), 2000.0)
    }

    func test_contentHeight_withTabs_reachesCollapsedNotHidden() {
        // The tabs' pin bounds a page with tabs: its floor stays the collapsed header.
        XCTAssertEqual(profileContentHeight(contentBottom: 700.0, panesMaxY: 900.0, viewportHeight: 874.0, collapsedScroll: 166.0, hiddenScroll: 265.0), 1040.0)
    }
}
