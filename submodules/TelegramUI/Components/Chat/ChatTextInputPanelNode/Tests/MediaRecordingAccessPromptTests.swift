import XCTest
import UIKit
import LegacyComponents
@testable import ChatTextInputPanelNode

/// A press on the record button while microphone (or camera) access is undetermined shows the system prompt, which
/// takes the touch away from the button. Recording used to start by itself once access was granted, with the panel
/// showing the press it no longer had (#170). Now nothing records after a prompt: the button goes back to idle and the
/// next press records.
final class MediaRecordingAccessPromptTests: XCTestCase {
    func testAccessGrantedWithoutAPromptBeginsRecording() {
        XCTAssertEqual(mediaRecordingAccessResolution(promptedForAccess: false, granted: true), .begin)
    }

    func testAccessGrantedAtAPromptDoesNotBeginRecording() {
        XCTAssertEqual(mediaRecordingAccessResolution(promptedForAccess: true, granted: true), .resetToIdle)
    }

    func testAccessDeniedAtAPromptResetsTheButton() {
        XCTAssertEqual(mediaRecordingAccessResolution(promptedForAccess: true, granted: false), .resetToIdle)
    }

    func testAccessAlreadyDeniedLeavesTheButtonToItsTouch() {
        XCTAssertEqual(mediaRecordingAccessResolution(promptedForAccess: false, granted: false), .leaveToTouch)
    }

    /// The button locks itself a second after its touch was cancelled; a prompt's cancel must not leave it locked, or
    /// the next press would end a recording that never began instead of starting one.
    func testCancelledInteractionClearsALock() {
        let delegate = MicButtonDelegate()
        let button = TGModernConversationInputMicButton(frame: CGRect(x: 0.0, y: 0.0, width: 40.0, height: 40.0))
        button.delegate = delegate

        button._commitLocked()
        XCTAssertTrue(button.locked)

        button.cancelInteraction()
        XCTAssertFalse(button.locked)
    }

    func testCancelledTouchLocksTheButtonLater() {
        let delegate = MicButtonDelegate()
        let button = TGModernConversationInputMicButton(frame: CGRect(x: 0.0, y: 0.0, width: 40.0, height: 40.0))
        button.delegate = delegate

        XCTAssertTrue(button.beginTracking(UITouch(), with: nil))
        XCTAssertEqual(delegate.beganCount, 1)
        button.cancelTracking(with: nil)

        self.waitPastTheCancelledTouchLock()
        XCTAssertEqual(delegate.lockedCount, 1)
        XCTAssertTrue(button.locked)
    }

    func testCancelledInteractionStopsTheCancelledTouchsLock() {
        let delegate = MicButtonDelegate()
        let button = TGModernConversationInputMicButton(frame: CGRect(x: 0.0, y: 0.0, width: 40.0, height: 40.0))
        button.delegate = delegate

        XCTAssertTrue(button.beginTracking(UITouch(), with: nil))
        button.cancelTracking(with: nil)
        button.cancelInteraction()

        self.waitPastTheCancelledTouchLock()
        XCTAssertEqual(delegate.lockedCount, 0)
        XCTAssertFalse(button.locked)
    }

    private func waitPastTheCancelledTouchLock() {
        let expectation = self.expectation(description: "past the cancelled touch's lock")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
            expectation.fulfill()
        }
        self.wait(for: [expectation], timeout: 5.0)
    }
}

private final class MicButtonDelegate: NSObject, TGModernConversationInputMicButtonDelegate {
    var beganCount = 0
    var lockedCount = 0

    func micButtonInteractionBegan() {
        self.beganCount += 1
    }

    func micButtonInteractionLocked() {
        self.lockedCount += 1
    }

    func micButtonShouldLock() -> Bool {
        return true
    }
}
