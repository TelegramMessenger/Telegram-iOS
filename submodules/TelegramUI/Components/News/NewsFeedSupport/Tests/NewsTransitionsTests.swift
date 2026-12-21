import XCTest
import CoreGraphics
@testable import NewsFeedSupport

/// The cascade (Feed2 FeedRow.swift:104-112), the tab-switch shutter (FeedStore.swift:799-815) and Reload Feed.
final class NewsTransitionsTests: XCTestCase {
    /// A fresh feed that landed (`.replaced`) ends its skeleton at the next state that is not refreshing, even when the
    /// state that showed its refresh running was never taken (the review of 2026-12-16: the skeleton stayed for good).
    func testASettledReloadEndsAtTheNextIdleState() {
        var tracker = NewsReloadTracker()
        let token = tracker.begin(isLoading: false)
        XCTAssertFalse(tracker.observe(isLoading: false))
        tracker.settle(token: token)
        XCTAssertTrue(tracker.observe(isLoading: false))
        XCTAssertFalse(tracker.isActive)
    }

    func testSettlingAnOldReloadDoesNothing() {
        var tracker = NewsReloadTracker()
        let old = tracker.begin(isLoading: false)
        XCTAssertTrue(tracker.expire(token: old))
        let _ = tracker.begin(isLoading: false)
        tracker.settle(token: old)
        XCTAssertFalse(tracker.observe(isLoading: false))
        XCTAssertTrue(tracker.isActive)
    }

    // A fresh feed's reload is ended by its own answer only: a refresh it did not send (Reload Feed's, out offline) can
    // land under its skeleton, and ending it there showed the stored feed (the review of 2026-12-17).
    func testAHeldReloadIgnoresTheFeedsLoads() {
        var tracker = NewsReloadTracker()
        let _ = tracker.beginHeld()
        XCTAssertFalse(tracker.observe(isLoading: true))
        XCTAssertFalse(tracker.observe(isLoading: false))
        XCTAssertTrue(tracker.isActive)
    }

    func testAHeldReloadEndsAtTheFirstIdleStateAfterItSettles() {
        var tracker = NewsReloadTracker()
        let token = tracker.beginHeld()
        XCTAssertFalse(tracker.observe(isLoading: true))
        tracker.settle(token: token)
        XCTAssertFalse(tracker.observe(isLoading: true))
        XCTAssertTrue(tracker.observe(isLoading: false))
        XCTAssertFalse(tracker.isActive)
    }

    func testAHeldReloadExpires() {
        var tracker = NewsReloadTracker()
        let token = tracker.beginHeld()
        XCTAssertTrue(tracker.expire(token: token))
        XCTAssertFalse(tracker.isActive)
    }

    // The mockup counts its search and widget rows, so its first post waits two steps; ours does too.
    func testCascadeStartsTheFirstRowWhereTheMockupStartsItsFirstPost() {
        XCTAssertEqual(NewsCascade.delay(position: 0), 0.09, accuracy: 0.0001)
        XCTAssertEqual(NewsCascade.delay(position: 1), 0.135, accuracy: 0.0001)
        XCTAssertEqual(NewsCascade.delay(position: 6), 0.36, accuracy: 0.0001)
        XCTAssertEqual(NewsCascade.delay(position: 40), 0.36, accuracy: 0.0001)
    }

    // MARK: A floating avatar joins the cascade of the row it sits on

    func testAvatarCascadesWithTheRowItSitsOn() {
        // A run's avatar stuck at the header's edge sits over the run's second loaded row, the first one being above.
        let rows: [(index: Int, minY: CGFloat, maxY: CGFloat)] = [(3, -400.0, 120.0), (4, 120.0, 700.0), (5, 700.0, 1100.0)]
        XCTAssertEqual(newsCascadeAvatarRow(avatarMidY: 140.0, rows: rows), 4)
    }

    func testAvatarAtTheRunsTopCascadesWithItsFirstRow() {
        let rows: [(index: Int, minY: CGFloat, maxY: CGFloat)] = [(0, 100.0, 600.0), (1, 600.0, 900.0)]
        XCTAssertEqual(newsCascadeAvatarRow(avatarMidY: 126.0, rows: rows), 0)
    }

    func testAvatarOnNoRowCascadesWithTheRunsFirstRow() {
        let rows: [(index: Int, minY: CGFloat, maxY: CGFloat)] = [(2, 100.0, 600.0), (3, 600.0, 900.0)]
        XCTAssertEqual(newsCascadeAvatarRow(avatarMidY: 40.0, rows: rows), 2)
    }

    func testAvatarWithNoRowCascadesWithNone() {
        XCTAssertNil(newsCascadeAvatarRow(avatarMidY: 40.0, rows: []))
    }

    func testShutterSwapsWhenOpaqueAndClearsThirtyMillisecondsLater() {
        XCTAssertEqual(NewsShutter.swapDelay, NewsShutter.fadeInDuration)
        XCTAssertEqual(NewsShutter.fadeOutDelay - NewsShutter.swapDelay, 0.03, accuracy: 0.0001)
        XCTAssertEqual(NewsShutter.fadeOutDuration, 0.3)
    }

    func testANewerTransitionCancelsTheOlderOnesSteps() {
        let generation = NewsGeneration()
        let first = generation.begin()
        XCTAssertTrue(generation.isCurrent(first))
        let second = generation.begin()
        XCTAssertFalse(generation.isCurrent(first))
        XCTAssertTrue(generation.isCurrent(second))
    }

    func testReloadEndsWhenTheLoadItStartedEnds() {
        var tracker = NewsReloadTracker()
        tracker.begin(isLoading: false)
        XCTAssertTrue(tracker.isActive)
        // The request has not been reported yet: still waiting.
        XCTAssertFalse(tracker.observe(isLoading: false))
        XCTAssertFalse(tracker.observe(isLoading: true))
        XCTAssertTrue(tracker.observe(isLoading: false))
        XCTAssertFalse(tracker.isActive)
    }

    // A refresh already in flight is the reload's load.
    func testReloadJoinsALoadAlreadyInFlight() {
        var tracker = NewsReloadTracker()
        tracker.begin(isLoading: true)
        XCTAssertTrue(tracker.observe(isLoading: false))
        XCTAssertFalse(tracker.isActive)
    }

    // Offline the request is queued, not failed: a reload must still give the rows back.
    func testATimedOutReloadEndsEvenWithoutALoad() {
        var tracker = NewsReloadTracker()
        let token = tracker.begin(isLoading: false)
        XCTAssertTrue(tracker.expire(token: token))
        XCTAssertFalse(tracker.isActive)
    }

    func testAnExpiryFromAnEarlierReloadIsIgnored() {
        var tracker = NewsReloadTracker()
        let first = tracker.begin(isLoading: false)
        let second = tracker.begin(isLoading: true)
        XCTAssertFalse(tracker.expire(token: first))
        XCTAssertTrue(tracker.isActive)
        XCTAssertTrue(tracker.expire(token: second))
        XCTAssertFalse(tracker.isActive)
    }

    func testAnExpiryAfterTheReloadEndedDoesNothing() {
        var tracker = NewsReloadTracker()
        let token = tracker.begin(isLoading: true)
        XCTAssertTrue(tracker.observe(isLoading: false))
        XCTAssertFalse(tracker.expire(token: token))
    }

    func testIdleTrackerIgnoresStates() {
        var tracker = NewsReloadTracker()
        XCTAssertFalse(tracker.observe(isLoading: true))
        XCTAssertFalse(tracker.observe(isLoading: false))
        XCTAssertFalse(tracker.isActive)
    }
}
