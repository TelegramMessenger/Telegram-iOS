import XCTest
import UIKit
import LegacyComponents
import ChatTextInputMediaRecordingButton

/// A tap on the recording button switches between voice and video, a hold records. The button dropped every press that
/// began within 0.4 s of the one before, however long it was then held: holding it right after switching to video did
/// nothing. Now only a second tap is dropped there.
final class MediaRecordingPressTests: XCTestCase {
    /// The Objective-C button with a delegate that takes its presses as the app's own does.
    private final class Host: NSObject, TGModernConversationInputMicButtonDelegate {
        let button = TGModernConversationInputMicButton(frame: CGRect(x: 0.0, y: 0.0, width: 40.0, height: 40.0))
        private let touch = UITouch()
        private let press = MediaRecordingButtonPress()
        /// The clock the presses are told apart by.
        var time = 100.0
        var switches = 0
        var recordings = 0

        override init() {
            super.init()
            self.button.delegate = self
        }

        func touchDown() -> Bool {
            return self.button.beginTracking(self.touch, with: nil)
        }

        func touchUp() {
            self.button.endTracking(self.touch, with: nil)
        }

        func tap() {
            // (A touch the button refuses gets no end, as with a real one.)
            if self.touchDown() {
                self.touchUp()
            }
        }

        func micButtonInteractionShouldBegin() -> Bool {
            return self.press.begin(at: self.time)
        }

        func micButtonInteractionBegan() {
            self.press.waitForHold { [weak self] in
                self?.recordings += 1
            }
        }

        func micButtonInteractionCancelled(_ velocity: CGPoint) {
            self.press.cancel()
        }

        func micButtonInteractionCompleted(_ velocity: CGPoint) {
            if self.press.endedAsTap() {
                self.switches += 1
            }
        }
    }

    private func hold() {
        let expectation = self.expectation(description: "held")
        DispatchQueue.main.asyncAfter(deadline: .now() + MediaRecordingButtonPress.holdTimeout + 0.1) {
            expectation.fulfill()
        }
        self.wait(for: [expectation], timeout: 5.0)
    }

    func testATapSwitchesAndAHoldRecords() {
        let host = Host()
        host.tap()
        XCTAssertEqual(host.switches, 1)
        host.time += 1.0
        XCTAssertTrue(host.touchDown())
        XCTAssertEqual(host.recordings, 0)
        self.hold()
        XCTAssertEqual(host.recordings, 1)
        host.touchUp()
        XCTAssertEqual(host.switches, 1)
    }

    func testAHoldRightAfterTheTapThatSwitchedRecords() {
        let host = Host()
        host.tap()
        host.time += 0.2
        XCTAssertTrue(host.touchDown())
        self.hold()
        XCTAssertEqual(host.recordings, 1)
        XCTAssertEqual(host.switches, 1)
    }

    func testADoubleTapSwitchesOnce() {
        let host = Host()
        host.tap()
        host.time += 0.2
        host.tap()
        XCTAssertEqual(host.switches, 1)
        // (Counted from the tap that switched, as before: the dropped one doesn't put the next one off.)
        host.time += 0.25
        host.tap()
        XCTAssertEqual(host.switches, 2)
    }

    func testAHoldAfterADoubleTapRecords() {
        let host = Host()
        host.tap()
        host.time += 0.15
        host.tap()
        host.time += 0.15
        XCTAssertTrue(host.touchDown())
        self.hold()
        XCTAssertEqual(host.recordings, 1)
        XCTAssertEqual(host.switches, 1)
    }

    func testAPressRightAfterARecordingsIsStillDropped() {
        let host = Host()
        XCTAssertTrue(host.touchDown())
        self.hold()
        host.touchUp()
        host.time += 0.35
        XCTAssertFalse(host.touchDown())
        host.time += 0.1
        XCTAssertTrue(host.touchDown())
        self.hold()
        XCTAssertEqual(host.recordings, 2)
    }

    func testAPressRightAfterAHoldThatFollowedATapIsDropped() {
        let host = Host()
        host.tap()
        host.time += 0.3
        XCTAssertTrue(host.touchDown())
        self.hold()
        host.touchUp()
        // (0.55 s after the tap, 0.25 s after the hold began.)
        host.time += 0.25
        XCTAssertFalse(host.touchDown())
        XCTAssertEqual(host.recordings, 1)
    }

    func testACancelledPressNeitherSwitchesNorRecords() {
        let press = MediaRecordingButtonPress()
        var recordings = 0
        XCTAssertTrue(press.begin(at: 100.0))
        press.waitForHold {
            recordings += 1
        }
        press.cancel()
        self.hold()
        XCTAssertEqual(recordings, 0)
        XCTAssertFalse(press.endedAsTap())
    }
}
