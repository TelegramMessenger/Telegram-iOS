import XCTest
import UIKit
import LegacyMessageInputPanel

final class LegacyMessageInputPanelMaxHeightTests: XCTestCase {
    private func maxHeight(containerHeight: CGFloat, keyboardHeight: CGFloat, reservedKeyboardHeight: CGFloat? = nil, bottomInset: CGFloat, isEditing: Bool, isTextInputMode: Bool = true, isKeyboardHidden: Bool = false) -> CGFloat {
        return legacyMessageInputPanelMaxHeight(containerHeight: containerHeight, keyboardHeight: keyboardHeight, reservedKeyboardHeight: reservedKeyboardHeight ?? keyboardHeight, bottomInset: bottomInset, isEditing: isEditing, isTextInputMode: isTextInputMode, isKeyboardHidden: isKeyboardHidden)
    }

    // A caption that isn't being edited keeps to its one line.
    func testUnfocusedCaptionKeepsToOneLine() {
        XCTAssertEqual(self.maxHeight(containerHeight: 874.0, keyboardHeight: 0.0, bottomInset: 100.0, isEditing: false), 60.0)
    }

    // iPad with a hardware keyboard (issue #141): the caption is edited with no on-screen keyboard, so the keyboard height
    // is zero. It grows as lines are added, up to 100pt short of the toolbar it sits on.
    func testCaptionEditedWithoutOnScreenKeyboardGrows() {
        XCTAssertEqual(self.maxHeight(containerHeight: 834.0, keyboardHeight: 0.0, bottomInset: 96.0, isEditing: true), 834.0 - 96.0 - 100.0)
    }

    // With the on-screen keyboard up it grows up to 100pt short of the keyboard, as it always has.
    func testCaptionEditedAboveTheKeyboardGrowsUpToTheKeyboard() {
        XCTAssertEqual(self.maxHeight(containerHeight: 874.0, keyboardHeight: 336.0, bottomInset: 100.0, isEditing: true), 874.0 - 336.0 - 100.0)
    }

    // A keyboard shorter than the toolbar (iPad's shortcuts bar): the panel sits on the toolbar, so that is what it keeps
    // 100pt short of.
    func testKeyboardShorterThanTheToolbarKeepsShortOfTheToolbar() {
        XCTAssertEqual(self.maxHeight(containerHeight: 834.0, keyboardHeight: 55.0, bottomInset: 96.0, isEditing: true), 834.0 - 96.0 - 100.0)
    }

    // The emoji input takes the keyboard's place: the panel keeps short of the height reserved for it.
    func testEmojiInputKeepsShortOfTheReservedInputHeight() {
        XCTAssertEqual(self.maxHeight(containerHeight: 874.0, keyboardHeight: 0.0, reservedKeyboardHeight: 291.0, bottomInset: 100.0, isEditing: true, isTextInputMode: false, isKeyboardHidden: true), 874.0 - 291.0 - 100.0)
    }

    // Switching from the emoji input back to text: the keyboard is still marked hidden, so the panel keeps short of the
    // input reserved for it rather than dropping to one line.
    func testEmojiToTextPassKeepsShortOfTheReservedInputHeight() {
        XCTAssertEqual(self.maxHeight(containerHeight: 874.0, keyboardHeight: 0.0, reservedKeyboardHeight: 291.0, bottomInset: 100.0, isEditing: false, isKeyboardHidden: true), 874.0 - 291.0 - 100.0)
    }

    // A keyboard up for another field (a text sticker in the editor): the panel is limited by it, as it always has been.
    func testKeyboardOfAnotherFieldLimitsTheUnfocusedCaption() {
        XCTAssertEqual(self.maxHeight(containerHeight: 874.0, keyboardHeight: 336.0, bottomInset: 100.0, isEditing: false), 874.0 - 336.0 - 100.0)
    }

    // A tiny container never limits the panel below its one line.
    func testNeverBelowOneLine() {
        XCTAssertEqual(self.maxHeight(containerHeight: 200.0, keyboardHeight: 150.0, bottomInset: 0.0, isEditing: true), 60.0)
    }
}
