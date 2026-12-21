import XCTest
@testable import DualVideoMessageCamera

/// The preview's "continue recording" is there only while the message has room for more: a message a minute long can't be
/// recorded on, so "play once" takes the button's place over Send.
@available(iOS 17.0, *)
final class DualVideoMessageContinueOfferTests: XCTestCase {
    func testAMinuteLongMessageOffersNoMore() {
        XCTAssertFalse(DualVideoMessageCameraController.offersToContinue(kept: 60.0))
        // (What the time limit's stop leaves: a frame or so either side of the minute.)
        XCTAssertFalse(DualVideoMessageCameraController.offersToContinue(kept: 59.96))
        XCTAssertFalse(DualVideoMessageCameraController.offersToContinue(kept: 60.04))
    }

    func testTheLastSecondIsNoRoomForAPart() {
        XCTAssertFalse(DualVideoMessageCameraController.offersToContinue(kept: 59.0))
        XCTAssertTrue(DualVideoMessageCameraController.offersToContinue(kept: 58.9))
        XCTAssertTrue(DualVideoMessageCameraController.offersToContinue(kept: 1.0))
    }

    func testPlayOnceIsOverContinueRecordingOrInItsPlace() {
        let resume = CGRect(x: 340.0, y: 700.0, width: 40.0, height: 40.0)
        XCTAssertEqual(DualVideoMessageCameraController.previewViewOnceFrame(resume: resume, offersToContinue: true), CGRect(x: 340.0, y: 644.0, width: 40.0, height: 40.0))
        XCTAssertEqual(DualVideoMessageCameraController.previewViewOnceFrame(resume: resume, offersToContinue: false), resume)
    }
}
