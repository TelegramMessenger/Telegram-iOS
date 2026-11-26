import XCTest
import CoreGraphics
@testable import NewsFeedSupport

/// The header's Compact / Expanded switch (MR !317's review): its animations, a change turned back mid-animation, when
/// the switch and the pinch may act, Reduce Motion, the glass hold, and the stored choice read while a save is out.
final class NewsDisplayModeSwitchTests: XCTestCase {
    // MARK: - The animations

    // Into Expanded the arrows turn inward (Collapse is what a tap then does); into Compact outward (Expand).
    func test_animationNames() {
        XCTAssertEqual(newsDisplayModeAnimationName(intoExpanded: true), "anim_expandtocollapse")
        XCTAssertEqual(newsDisplayModeAnimationName(intoExpanded: false), "anim_collapsetoexpand")
    }

    // MARK: - Turned back mid-animation (21-frame animations: 0...20)

    // Turned back as the old one starts, the arrows still show the old mode's rest, the new one's last frame.
    func test_turnedBackAtTheStart_startsAtTheEnd() {
        XCTAssertEqual(newsDisplayModeReverseStartFrame(reachedFrame: 0, reachedLastFrame: 20, lastFrame: 20), 20)
    }

    // Turned back as the old one ends, the new one plays whole.
    func test_turnedBackAtTheEnd_startsAtTheStart() {
        XCTAssertEqual(newsDisplayModeReverseStartFrame(reachedFrame: 20, reachedLastFrame: 20, lastFrame: 20), 0)
    }

    func test_turnedBackMidway_mirrorsTheFrame() {
        XCTAssertEqual(newsDisplayModeReverseStartFrame(reachedFrame: 10, reachedLastFrame: 20, lastFrame: 20), 10)
        XCTAssertEqual(newsDisplayModeReverseStartFrame(reachedFrame: 7, reachedLastFrame: 20, lastFrame: 20), 13)
        XCTAssertEqual(newsDisplayModeReverseStartFrame(reachedFrame: 13, reachedLastFrame: 20, lastFrame: 20), 7)
    }

    // Animations of different lengths map by progress.
    func test_unequalLengths_mapByProgress() {
        XCTAssertEqual(newsDisplayModeReverseStartFrame(reachedFrame: 5, reachedLastFrame: 10, lastFrame: 20), 10)
        XCTAssertEqual(newsDisplayModeReverseStartFrame(reachedFrame: 10, reachedLastFrame: 20, lastFrame: 10), 5)
        XCTAssertEqual(newsDisplayModeReverseStartFrame(reachedFrame: 3, reachedLastFrame: 10, lastFrame: 20), 14)
    }

    // An old animation whose length is not known yet (nothing drawn past frame 0) plays the new one from its start.
    func test_unknownLength_playsFromTheStart() {
        XCTAssertNil(newsDisplayModeReverseStartFrame(reachedFrame: 0, reachedLastFrame: 0, lastFrame: 20))
    }

    func test_startFrame_staysInTheNewAnimation() {
        XCTAssertEqual(newsDisplayModeReverseStartFrame(reachedFrame: 25, reachedLastFrame: 20, lastFrame: 20), 0)
        XCTAssertEqual(newsDisplayModeReverseStartFrame(reachedFrame: -3, reachedLastFrame: 20, lastFrame: 20), 20)
    }

    // MARK: - When the switch and the pinch act

    func test_switch_isAvailableAtRest() {
        XCTAssertTrue(newsDisplayModeSwitchIsAvailable(isSearchActive: false, isTabSwitching: false, isPagerDragging: false, pagerFraction: 0.0, isPagerSettling: false))
    }

    // Swipe from For you to Added and tap the switch while the release's spring slides For you out: the pages are
    // still moving, so the switch waits for them (For you's rows would switch at once beside Added's morph).
    func test_switch_waitsForThePagerSettle() {
        XCTAssertFalse(newsDisplayModeSwitchIsAvailable(isSearchActive: false, isTabSwitching: false, isPagerDragging: false, pagerFraction: 0.0, isPagerSettling: true))
    }

    func test_switch_isUnavailableWhileThePagesMove() {
        XCTAssertFalse(newsDisplayModeSwitchIsAvailable(isSearchActive: false, isTabSwitching: false, isPagerDragging: true, pagerFraction: 0.0, isPagerSettling: false), "a swipe's .began, before its fraction moves")
        XCTAssertFalse(newsDisplayModeSwitchIsAvailable(isSearchActive: false, isTabSwitching: false, isPagerDragging: false, pagerFraction: -0.3, isPagerSettling: false))
        XCTAssertFalse(newsDisplayModeSwitchIsAvailable(isSearchActive: false, isTabSwitching: true, isPagerDragging: false, pagerFraction: 0.0, isPagerSettling: false), "a tab's shutter")
        XCTAssertFalse(newsDisplayModeSwitchIsAvailable(isSearchActive: true, isTabSwitching: false, isPagerDragging: false, pagerFraction: 0.0, isPagerSettling: false))
    }

    // MARK: - Reduce Motion and the glass hold

    func test_arrows_animateOnlyWithoutReduceMotion() {
        XCTAssertTrue(newsDisplayModeArrowsAnimate(isAnimated: true, appReducesMotion: false, systemReducesMotion: false))
        XCTAssertFalse(newsDisplayModeArrowsAnimate(isAnimated: true, appReducesMotion: true, systemReducesMotion: false))
        // The system's Reduce Motion with the app's own setting off.
        XCTAssertFalse(newsDisplayModeArrowsAnimate(isAnimated: true, appReducesMotion: false, systemReducesMotion: true))
        XCTAssertFalse(newsDisplayModeArrowsAnimate(isAnimated: false, appReducesMotion: false, systemReducesMotion: false))
    }

    // Pop a chat back to News and pinch within the glass hold: the hold hands over first, so the arrows animate.
    func test_anAnimatedChange_handsTheGlassOverFirst() {
        XCTAssertTrue(newsDisplayModeChangeHandsOverGlassFirst(arrowsAnimate: true, isGlassHeld: true))
        XCTAssertFalse(newsDisplayModeChangeHandsOverGlassFirst(arrowsAnimate: true, isGlassHeld: false))
        XCTAssertFalse(newsDisplayModeChangeHandsOverGlassFirst(arrowsAnimate: false, isGlassHeld: true), "left to the hold's content comparison")
    }

    // MARK: - The stored choice

    func test_reports_firstAppliesAtOnce_laterMorph() {
        var reports = NewsDisplayModeReports()
        XCTAssertEqual(reports.reported(), .apply(animated: false))
        XCTAssertEqual(reports.reported(), .apply(animated: true))
    }

    func test_reports_ignoredWhileASaveIsOut() {
        var reports = NewsDisplayModeReports()
        XCTAssertEqual(reports.reported(), .apply(animated: false))
        reports.saveStarted()
        reports.saveStarted()
        XCTAssertEqual(reports.reported(), .ignore)
        reports.saveEnded()
        XCTAssertEqual(reports.reported(), .ignore, "one save still out")
        reports.saveEnded()
        XCTAssertEqual(reports.reported(), .apply(animated: true))
    }

    // A mode set before the first read reaches the screen: that read, dropped, still counts as the first, so a later
    // change from elsewhere morphs instead of snapping.
    func test_reports_aDroppedFirstReadCountsAsReceived() {
        var reports = NewsDisplayModeReports()
        reports.saveStarted()
        XCTAssertEqual(reports.reported(), .ignore)
        reports.saveEnded()
        XCTAssertEqual(reports.reported(), .apply(animated: true))
    }

    func test_reports_aSaveEndingTwiceNeverGoesNegative() {
        var reports = NewsDisplayModeReports()
        reports.saveEnded()
        reports.saveStarted()
        XCTAssertEqual(reports.reported(), .ignore)
    }
}
