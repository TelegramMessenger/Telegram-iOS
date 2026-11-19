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

    func test_tablet_barHiddenWithZeroHeightFrame_isNotIgnoredAndNotTheBar() {
        // #219: iPadOS shows the bar from a zero-height frame at the bottom edge and hides it to that frame again
        // (begin {0, 1180, 820, 0}, end {0, 1111.5, 820, 68.5} on an iPad Air 11", iOS 27 simulator). The hiding frame
        // is empty, and Window1 dropped every empty frame on an iPad, so the bar's height stayed the input height: the
        // chat's input panel and the chat list's tab bar kept floating above a bar that was gone.
        let screenBounds = CGRect(x: 0.0, y: 0.0, width: 820.0, height: 1180.0)
        let shown = CGRect(x: 0.0, y: 1111.5, width: 820.0, height: 68.5)
        XCTAssertFalse(tabletIgnoresEmptyKeyboardFrame(shown, screenBounds: screenBounds, currentInputHeight: nil))
        XCTAssertTrue(isHardwareKeyboardBar(keyboardFrame: shown, deviceType: .tablet, responderHasInputViews: false))

        let hidden = CGRect(x: 0.0, y: 1180.0, width: 820.0, height: 0.0)
        XCTAssertFalse(tabletIgnoresEmptyKeyboardFrame(hidden, screenBounds: screenBounds, currentInputHeight: 68.5))
        XCTAssertFalse(isHardwareKeyboardBar(keyboardFrame: hidden, deviceType: .tablet, responderHasInputViews: false))
    }

    func test_tablet_zeroHeightFrameBelowTheScreen_isNotIgnored() {
        let screenBounds = CGRect(x: 0.0, y: 0.0, width: 1210.0, height: 834.0)
        XCTAssertFalse(tabletIgnoresEmptyKeyboardFrame(CGRect(x: 0.0, y: 834.0, width: 1210.0, height: 0.0), screenBounds: screenBounds, currentInputHeight: 68.5))
        XCTAssertFalse(tabletIgnoresEmptyKeyboardFrame(CGRect(x: 0.0, y: 900.0, width: 1210.0, height: 0.0), screenBounds: screenBounds, currentInputHeight: 337.0))
    }

    func test_tablet_zeroHeightFrameBelowTheScreen_withNoInputHeight_isStillIgnored() {
        // Nothing to clear: taken, it would only hand a pending size change the keyboard's transition.
        let screenBounds = CGRect(x: 0.0, y: 0.0, width: 1210.0, height: 834.0)
        XCTAssertTrue(tabletIgnoresEmptyKeyboardFrame(CGRect(x: 0.0, y: 834.0, width: 1210.0, height: 0.0), screenBounds: screenBounds, currentInputHeight: nil))
    }

    func test_tablet_zeroFrame_isStillIgnored() {
        // CGRect.zero and other empty frames off the bottom edge say nothing about where the keyboard is (probably an
        // undocked keyboard): they are ignored as before.
        let screenBounds = CGRect(x: 0.0, y: 0.0, width: 820.0, height: 1180.0)
        XCTAssertTrue(tabletIgnoresEmptyKeyboardFrame(CGRect(), screenBounds: screenBounds, currentInputHeight: 68.5))
        XCTAssertTrue(tabletIgnoresEmptyKeyboardFrame(CGRect(x: 0.0, y: 500.0, width: 820.0, height: 0.0), screenBounds: screenBounds, currentInputHeight: 68.5))
        XCTAssertTrue(tabletIgnoresEmptyKeyboardFrame(CGRect(x: 0.0, y: 1180.0, width: 0.0, height: 0.0), screenBounds: screenBounds, currentInputHeight: 68.5))
    }

    func test_tablet_barShownThenWillHide_resetsTheInputHeight() {
        // Should the bar's hide come with a frame that is ignored (CGRect.zero), the will-hide that UIKit posts with it
        // resets the bar's input height.
        let screenBounds = CGRect(x: 0.0, y: 0.0, width: 1210.0, height: 834.0)
        var state = HardwareKeyboardBarInputHeight()
        state.keyboardFrameTaken(isHardwareKeyboardBar: true, inputHeight: 68.5)
        XCTAssertTrue(state.isTaken)
        XCTAssertTrue(state.keyboardWillHide(keyboardFrame: CGRect(), screenBounds: screenBounds))
        XCTAssertFalse(state.isTaken)
        XCTAssertFalse(state.keyboardWillHide(keyboardFrame: CGRect(), screenBounds: screenBounds))

        state.keyboardFrameTaken(isHardwareKeyboardBar: true, inputHeight: 68.5)
        XCTAssertTrue(state.keyboardWillHide(keyboardFrame: CGRect(x: 0.0, y: 834.0, width: 1210.0, height: 68.5), screenBounds: screenBounds))
    }

    func test_tablet_willHideWithItsFrameOnScreen_keepsTheBar() {
        // The bar is never taken off from under a frame that is still on screen (#153's overlap).
        let screenBounds = CGRect(x: 0.0, y: 0.0, width: 1210.0, height: 834.0)
        var state = HardwareKeyboardBarInputHeight()
        state.keyboardFrameTaken(isHardwareKeyboardBar: true, inputHeight: 68.5)
        XCTAssertFalse(state.keyboardWillHide(keyboardFrame: CGRect(x: 0.0, y: 765.5, width: 1210.0, height: 68.5), screenBounds: screenBounds))
        XCTAssertTrue(state.isTaken)
    }

    func test_tablet_barHiddenByItsFrame_willHideChangesNothing() {
        var state = HardwareKeyboardBarInputHeight()
        state.keyboardFrameTaken(isHardwareKeyboardBar: true, inputHeight: 68.5)
        state.keyboardFrameTaken(isHardwareKeyboardBar: false, inputHeight: 0.0)
        XCTAssertFalse(state.keyboardWillHide(keyboardFrame: CGRect(), screenBounds: CGRect(x: 0.0, y: 0.0, width: 1210.0, height: 834.0)))
    }

    func test_softwareKeyboardOrIgnoredBar_willHideChangesNothing() {
        // A software keyboard's hide is its frame's business, as before; so is a bar that was not taken as the height.
        let screenBounds = CGRect(x: 0.0, y: 0.0, width: 1210.0, height: 834.0)
        var state = HardwareKeyboardBarInputHeight()
        state.keyboardFrameTaken(isHardwareKeyboardBar: false, inputHeight: 337.0)
        XCTAssertFalse(state.keyboardWillHide(keyboardFrame: CGRect(), screenBounds: screenBounds))
        state.keyboardFrameTaken(isHardwareKeyboardBar: true, inputHeight: 0.0)
        XCTAssertFalse(state.keyboardWillHide(keyboardFrame: CGRect(), screenBounds: screenBounds))
    }

    func test_tablet_barTaken_reappliesTheLayout() {
        // #219, the chat pane under the bar: the screen a navigation container shows while a keyboard is up is laid out
        // without the input height, which it gets with the window's next layout. Focusing its field posts the bar's
        // frame at the height the window already has, or after a hide in the same run-loop turn that nets out: either
        // way the window's layout is unchanged, and without a layout pass the chat stayed under the bar.
        XCTAssertTrue(hardwareKeyboardBarReappliesInputHeight(isHardwareKeyboardBar: true, inputHeight: 68.5))
    }

    func test_softwareKeyboardOrIgnoredBar_reappliesNothing() {
        XCTAssertFalse(hardwareKeyboardBarReappliesInputHeight(isHardwareKeyboardBar: false, inputHeight: 337.0))
        XCTAssertFalse(hardwareKeyboardBarReappliesInputHeight(isHardwareKeyboardBar: false, inputHeight: 44.0))
        XCTAssertFalse(hardwareKeyboardBarReappliesInputHeight(isHardwareKeyboardBar: true, inputHeight: 0.0))
    }

    func test_tablet_barHeightLeftAfterLogin_isStale() {
        // #219 after login: the code field's bar set 68.5pt, the authorization screen went away with no keyboard
        // notification the window took, and the main screens started with the bar's inset. Nothing in the window is
        // first responder any more, so no bar can be shown.
        XCTAssertTrue(tabletInputHeightIsStaleHardwareKeyboardBar(deviceType: .tablet, inputHeight: 68.5, hasFirstResponder: false))
        XCTAssertTrue(tabletInputHeightIsStaleHardwareKeyboardBar(deviceType: .tablet, inputHeight: 44.0, hasFirstResponder: false))
    }

    func test_tablet_barHeightWithAFirstResponder_isNotStale() {
        XCTAssertFalse(tabletInputHeightIsStaleHardwareKeyboardBar(deviceType: .tablet, inputHeight: 68.5, hasFirstResponder: true))
    }

    func test_softwareKeyboardOrNoHeightOrPhone_isNotStale() {
        XCTAssertFalse(tabletInputHeightIsStaleHardwareKeyboardBar(deviceType: .tablet, inputHeight: 337.0, hasFirstResponder: false))
        XCTAssertFalse(tabletInputHeightIsStaleHardwareKeyboardBar(deviceType: .tablet, inputHeight: nil, hasFirstResponder: false))
        XCTAssertFalse(tabletInputHeightIsStaleHardwareKeyboardBar(deviceType: .tablet, inputHeight: 0.0, hasFirstResponder: false))
        XCTAssertFalse(tabletInputHeightIsStaleHardwareKeyboardBar(deviceType: .phone, inputHeight: 68.5, hasFirstResponder: false))
    }
}
