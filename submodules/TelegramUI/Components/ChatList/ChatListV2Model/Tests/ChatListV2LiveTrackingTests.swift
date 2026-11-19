import XCTest
import ChatListV2Model

/// The header's pinned tint follows the rows every frame while they move: during a drag, a flight or a deceleration,
/// and for an animated pass's duration (`ChatListV2ScreenComponent`'s tint link).
final class ChatListV2LiveTrackingTests: XCTestCase {
    func test_runsUntilThePassesEnd() {
        var tracking = ChatListV2LiveTracking()
        tracking.extend(until: 10.5)
        XCTAssertTrue(tracking.continues(at: 10.4, isMoving: false))
        XCTAssertFalse(tracking.continues(at: 10.6, isMoving: false))
    }

    func test_runsWhileTheListMoves_pastTheDeadline() {
        var tracking = ChatListV2LiveTracking()
        tracking.extend(until: 10.5)
        XCTAssertTrue(tracking.continues(at: 12.0, isMoving: true))
    }

    /// A shorter pass reported during a longer one does not cut the longer one short.
    func test_aShorterExtension_keepsTheLaterDeadline() {
        var tracking = ChatListV2LiveTracking()
        tracking.extend(until: 11.0)
        tracking.extend(until: 10.5)
        XCTAssertTrue(tracking.continues(at: 10.8, isMoving: false))
    }

    func test_nothingToTrack_stops() {
        let tracking = ChatListV2LiveTracking()
        XCTAssertFalse(tracking.continues(at: 1.0, isMoving: false))
    }
}

/// A list's offset report decides who sets the header's pinned tint this frame: one writer per frame.
final class ChatListV2PinnedTintActionTests: XCTestCase {
    /// An animated pass's report: the rows reach their place only as its animation runs, so the per-frame link follows it.
    func test_anAnimatedPass_isTrackedForItsDuration() {
        XCTAssertEqual(chatListV2PinnedTintAction(passDuration: 0.4, isTracking: false, linkRunning: false), .trackPass(duration: 0.4))
        XCTAssertEqual(chatListV2PinnedTintAction(passDuration: 0.4, isTracking: false, linkRunning: true), .trackPass(duration: 0.4))
    }

    /// A drag's frame is the truth: it sets the tint, and a running link stops (it would read the frame before).
    func test_aDragFrame_setsItAndStopsTheLink() {
        XCTAssertEqual(chatListV2PinnedTintAction(passDuration: nil, isTracking: true, linkRunning: true), .stopLinkAndSetNow)
        XCTAssertEqual(chatListV2PinnedTintAction(passDuration: nil, isTracking: true, linkRunning: false), .setNow)
    }

    /// An immediate report while a pass's animation runs (a data pass): the link's next frame sets it, from where the rows
    /// are drawn; setting it now from CoreList's frames (no row slides) would flicker.
    func test_anImmediateReport_duringATrackedPass_isLeftToTheLink() {
        XCTAssertEqual(chatListV2PinnedTintAction(passDuration: nil, isTracking: false, linkRunning: true), .leaveToLink)
    }

    func test_anImmediateReport_atRest_setsIt() {
        XCTAssertEqual(chatListV2PinnedTintAction(passDuration: nil, isTracking: false, linkRunning: false), .setNow)
    }
}
