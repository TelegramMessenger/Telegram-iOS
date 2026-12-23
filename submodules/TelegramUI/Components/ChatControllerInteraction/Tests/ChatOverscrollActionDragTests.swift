import XCTest
@testable import ChatControllerInteraction

final class ChatOverscrollActionDragTests: XCTestCase {
    /// The pull the action is for: the drag begins at rest and is released at full expansion.
    func testADragPulledToFullExpansionFires() {
        var drag = ChatOverscrollActionDrag(expandProgressAtBegin: 0.0, isLanding: false)
        drag.observe(expandProgress: 0.5)
        drag.observe(expandProgress: 1.0)
        XCTAssertTrue(drag.isArmed)
        XCTAssertTrue(drag.firesOnRelease(expandProgress: 1.0))
    }

    func testADragReleasedShortOfFullExpansionDoesNotFire() {
        var drag = ChatOverscrollActionDrag(expandProgressAtBegin: 0.0, isLanding: false)
        drag.observe(expandProgress: 0.98)
        XCTAssertFalse(drag.firesOnRelease(expandProgress: 0.98))
    }

    /// Caught while springing back from a partial pull and pulled on to full.
    func testADragCaughtPartlyExpandedAndPulledToFullFires() {
        var drag = ChatOverscrollActionDrag(expandProgressAtBegin: 0.6, isLanding: false)
        drag.observe(expandProgress: 1.0)
        XCTAssertTrue(drag.firesOnRelease(expandProgress: 1.0))
    }

    /// Issue #249: the chat opened from a notification with its newest messages standing hundreds of points above
    /// the input panel, which reads as the control at full with no finger down. A drag begun there and released
    /// without the expansion ever dropping below full must not take the user to the next channel, nor hold the edge
    /// open while the finger is down.
    func testADragThatBeganAtFullExpansionWithoutAPullIsNotArmed() {
        var drag = ChatOverscrollActionDrag(expandProgressAtBegin: 1.0, isLanding: false)
        XCTAssertFalse(drag.isArmed)
        drag.observe(expandProgress: 1.0)
        XCTAssertFalse(drag.isArmed)
        XCTAssertFalse(drag.firesOnRelease(expandProgress: 1.0))
    }

    /// The same drag pulls deliberately: back into range under the finger, then out to full again.
    func testADragThatBeganAtFullArmsOnceItDropsBelowFull() {
        var drag = ChatOverscrollActionDrag(expandProgressAtBegin: 1.0, isLanding: false)
        drag.observe(expandProgress: 0.4)
        XCTAssertTrue(drag.isArmed)
        drag.observe(expandProgress: 1.0)
        XCTAssertTrue(drag.firesOnRelease(expandProgress: 1.0))
    }

    /// The landing of an earlier release ("all caught up") holds the control at full; pulling again inside it
    /// restarts it as before.
    func testADragThatBeganInsideALandingFires() {
        let drag = ChatOverscrollActionDrag(expandProgressAtBegin: 1.0, isLanding: true)
        XCTAssertTrue(drag.isArmed)
        XCTAssertTrue(drag.firesOnRelease(expandProgress: 1.0))
    }
}
