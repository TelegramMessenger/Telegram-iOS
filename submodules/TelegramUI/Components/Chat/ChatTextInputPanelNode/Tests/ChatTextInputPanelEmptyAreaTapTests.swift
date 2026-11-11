import XCTest
import CoreGraphics
@testable import ChatTextInputPanelNode

/// A tap on the panel's empty area (beside a tall input field, above the attach and AI buttons) dismisses input as a
/// tap on the chat history does; the panel's own view took it and did nothing (#225). The frames are the panel's
/// controls as laid out on an iPhone 18 Pro with a seven-line draft: the field, the attach/AI capsule and the send
/// button inside the field.
final class ChatTextInputPanelEmptyAreaTapTests: XCTestCase {
    private let controlFrames: [CGRect] = [
        CGRect(x: 72.0, y: 0.0, width: 304.0, height: 182.0),
        CGRect(x: 26.0, y: 102.0, width: 40.0, height: 80.0),
        CGRect(x: 330.0, y: 142.0, width: 46.0, height: 40.0)
    ]

    func testATapLeftOfTheFieldAboveTheButtonsDismissesInput() {
        XCTAssertTrue(textInputPanelTapDismissesInput(location: CGPoint(x: 44.0, y: 35.0), controlFrames: self.controlFrames, isRecordingMedia: false))
    }

    func testATapRightOfTheFieldDismissesInput() {
        XCTAssertTrue(textInputPanelTapDismissesInput(location: CGPoint(x: 390.0, y: 80.0), controlFrames: self.controlFrames, isRecordingMedia: false))
    }

    func testATapInsideTheFieldDoesNotDismissInput() {
        XCTAssertFalse(textInputPanelTapDismissesInput(location: CGPoint(x: 74.0, y: 2.0), controlFrames: self.controlFrames, isRecordingMedia: false))
    }

    func testATapOnTheAttachAndAIButtonsDoesNotDismissInput() {
        XCTAssertFalse(textInputPanelTapDismissesInput(location: CGPoint(x: 46.0, y: 110.0), controlFrames: self.controlFrames, isRecordingMedia: false))
        XCTAssertFalse(textInputPanelTapDismissesInput(location: CGPoint(x: 46.0, y: 170.0), controlFrames: self.controlFrames, isRecordingMedia: false))
    }

    func testWhileRecordingATapOnTheEmptyAreaDoesNotDismissInput() {
        XCTAssertFalse(textInputPanelTapDismissesInput(location: CGPoint(x: 44.0, y: 35.0), controlFrames: self.controlFrames, isRecordingMedia: true))
    }
}
