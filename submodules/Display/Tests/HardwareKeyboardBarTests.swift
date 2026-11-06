import XCTest
import UIKit
@testable import Display

final class HardwareKeyboardBarTests: XCTestCase {
    func test_tablet_hardwareKeyboardBar_isTheBar() {
        // Posted on iPad Air 11" (iOS 27 simulator, hardware keyboard) when a text field becomes first responder:
        // the frame spans the width while only a small floating button is drawn in the corner.
        XCTAssertTrue(isHardwareKeyboardBar(keyboardFrame: CGRect(x: 0.0, y: 1111.5, width: 820.0, height: 68.5), deviceType: .tablet, responderHasInputViews: false))
    }

    func test_tablet_hardwareKeyboardBarInLandscape_isTheBar() {
        XCTAssertTrue(isHardwareKeyboardBar(keyboardFrame: CGRect(x: 0.0, y: 751.5, width: 1180.0, height: 68.5), deviceType: .tablet, responderHasInputViews: false))
    }

    func test_tablet_softwareKeyboard_isNotTheBar() {
        // Posted on the same iPad without a hardware keyboard.
        XCTAssertFalse(isHardwareKeyboardBar(keyboardFrame: CGRect(x: 0.0, y: 843.0, width: 820.0, height: 337.0), deviceType: .tablet, responderHasInputViews: false))
    }

    func test_tablet_hiddenKeyboard_isNotTheBar() {
        XCTAssertFalse(isHardwareKeyboardBar(keyboardFrame: CGRect(x: 0.0, y: 1180.0, width: 820.0, height: 0.0), deviceType: .tablet, responderHasInputViews: false))
        XCTAssertFalse(isHardwareKeyboardBar(keyboardFrame: CGRect(), deviceType: .tablet, responderHasInputViews: false))
    }

    func test_tablet_shortFrameBelowTheThreshold_isTheBar() {
        XCTAssertTrue(isHardwareKeyboardBar(keyboardFrame: CGRect(x: 0.0, y: 1080.5, width: 820.0, height: 99.5), deviceType: .tablet, responderHasInputViews: false))
        XCTAssertFalse(isHardwareKeyboardBar(keyboardFrame: CGRect(x: 0.0, y: 1080.0, width: 820.0, height: 100.0), deviceType: .tablet, responderHasInputViews: false))
    }

    func test_tablet_inputAccessoryWithHardwareKeyboard_isNotTheBar() {
        // With a hardware keyboard a responder's input accessory view (the drawing editor's 44pt text bar) is drawn
        // across the bottom of the screen, and the posted frame is just as short as the bar's.
        XCTAssertFalse(isHardwareKeyboardBar(keyboardFrame: CGRect(x: 0.0, y: 1136.0, width: 820.0, height: 44.0), deviceType: .tablet, responderHasInputViews: true))
    }

    func test_phone_shortFrame_isNotTheBar() {
        // An iPhone with a hardware keyboard posts a zero-height frame; a phone's layout is left as it was.
        XCTAssertFalse(isHardwareKeyboardBar(keyboardFrame: CGRect(x: 0.0, y: 874.0, width: 402.0, height: 0.0), deviceType: .phone, responderHasInputViews: false))
        XCTAssertFalse(isHardwareKeyboardBar(keyboardFrame: CGRect(x: 0.0, y: 805.5, width: 402.0, height: 68.5), deviceType: .phone, responderHasInputViews: false))
    }

    func test_tablet_hardwareKeyboardBar_liftsInput() {
        // The reporter's iPad Pro 11" in landscape (1210 x 834pt): the expanded shortcut bar ("Paste from Telegram",
        // the language, dictation) is drawn with its top 68.5pt above the bottom, the frame posted for the bar. Its
        // frame is the input height, so the input panel sits above the bar instead of under it.
        let screenBounds = CGRect(x: 0.0, y: 0.0, width: 1210.0, height: 834.0)
        let keyboardFrame = CGRect(x: 0.0, y: 765.5, width: 1210.0, height: 68.5)
        XCTAssertTrue(isHardwareKeyboardBar(keyboardFrame: keyboardFrame, deviceType: .tablet, responderHasInputViews: false))
        XCTAssertTrue(hardwareKeyboardBarLiftsInput(keyboardFrame: keyboardFrame, screenBounds: screenBounds))
    }

    func test_tablet_hardwareKeyboardBarWithOnlyTheCornerButton_liftsInput() {
        // The simulator posts the same frame while it draws only the corner button: the app cannot tell the two
        // apart, and a covered input field is worse than an empty strip below it.
        let screenBounds = CGRect(x: 0.0, y: 0.0, width: 820.0, height: 1180.0)
        XCTAssertTrue(hardwareKeyboardBarLiftsInput(keyboardFrame: CGRect(x: 0.0, y: 1111.5, width: 820.0, height: 68.5), screenBounds: screenBounds))
    }

    func test_keyboardFrameLogLine_describesAttachedFullWidthFrame() {
        let line = keyboardFrameLogLine(
            name: "UIKeyboardWillChangeFrameNotification",
            keyboardFrame: CGRect(x: 0.0, y: 765.5, width: 1210.0, height: 68.5),
            screenBounds: CGRect(x: 0.0, y: 0.0, width: 1210.0, height: 834.0),
            windowSize: CGSize(width: 1210.0, height: 834.0),
            isHardwareKeyboardBar: true,
            inputHeight: 68.5
        )
        XCTAssertEqual(line, "UIKeyboardWillChangeFrameNotification frame=(0.0, 765.5, 1210.0, 68.5) screen=(1210.0, 834.0) window=(1210.0, 834.0) bottom=attached width=full bar=true inputHeight=68.5")
    }

    func test_keyboardFrameLogLine_describesFloatingPartialFrame() {
        let line = keyboardFrameLogLine(
            name: "UIKeyboardWillChangeFrameNotification",
            keyboardFrame: CGRect(x: 283.0, y: 765.5, width: 640.0, height: 50.0),
            screenBounds: CGRect(x: 0.0, y: 0.0, width: 1210.0, height: 834.0),
            windowSize: CGSize(width: 1210.0, height: 834.0),
            isHardwareKeyboardBar: true,
            inputHeight: 0.0
        )
        XCTAssertEqual(line, "UIKeyboardWillChangeFrameNotification frame=(283.0, 765.5, 640.0, 50.0) screen=(1210.0, 834.0) window=(1210.0, 834.0) bottom=floating(18.5) width=640.0/1210.0 bar=true inputHeight=0.0")
    }

    func test_keyboardFrameLogLine_describesHiddenFrame() {
        let line = keyboardFrameLogLine(
            name: "UIKeyboardWillChangeFrameNotification",
            keyboardFrame: CGRect(x: 0.0, y: 834.0, width: 1210.0, height: 68.5),
            screenBounds: CGRect(x: 0.0, y: 0.0, width: 1210.0, height: 834.0),
            windowSize: CGSize(width: 1210.0, height: 834.0),
            isHardwareKeyboardBar: true,
            inputHeight: 0.0
        )
        XCTAssertEqual(line, "UIKeyboardWillChangeFrameNotification frame=(0.0, 834.0, 1210.0, 68.5) screen=(1210.0, 834.0) window=(1210.0, 834.0) bottom=offscreen width=full bar=true inputHeight=0.0")
    }
}
