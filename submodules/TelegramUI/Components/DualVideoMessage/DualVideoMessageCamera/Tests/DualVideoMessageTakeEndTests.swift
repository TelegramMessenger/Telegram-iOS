import XCTest
@testable import DualVideoMessageCamera

final class DualVideoMessageTakeEndTests: XCTestCase {
    /// The finger lifted off a recording it still holds: what there is goes, with no preview.
    func testRelease() {
        XCTAssertEqual(DualVideoMessageTakeEnd.afterRelease(.kept), .send)
        XCTAssertEqual(DualVideoMessageTakeEnd.afterRelease(.discarded), .back)
        XCTAssertEqual(DualVideoMessageTakeEnd.afterRelease(.lost), .back)
    }

    /// A stop never sends.
    func testStop() {
        for earlier in [false, true] {
            XCTAssertEqual(DualVideoMessageTakeEnd.afterStop(.kept, earlierPartKept: earlier), .preview)
            for outcome in [DualVideoMessageStopOutcome.discarded, .lost] {
                XCTAssertEqual(DualVideoMessageTakeEnd.afterStop(outcome, earlierPartKept: earlier), earlier ? .preview : .back)
            }
        }
    }

    func testOnlyClosingThePaywallEndsARecordingUnderIt() {
        for request in DualVideoMessageEndRequest.allCases {
            for isHeld in [false, true] {
                XCTAssertEqual(request.isTaken(isHeld: isHeld, isPaywallUp: true), request == .paywallClosed, "\(request), held: \(isHeld)")
            }
            let needsTheFinger = request == .fingerLifted || request == .heldCancelled
            XCTAssertEqual(request.isTaken(isHeld: false, isPaywallUp: false), !needsTheFinger, "\(request)")
            XCTAssertTrue(request.isTaken(isHeld: true, isPaywallUp: false), "\(request)")
        }
    }
}
