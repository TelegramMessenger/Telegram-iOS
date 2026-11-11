import XCTest
@testable import ChatTextInputPanelNode

/// The field's text keeps clear of the send button inside the field by that button's own width (#223: in a chat that
/// charges Stars per message the button shows the price, "★ 11250", and the text was inset by the width of the mic
/// button outside the field, so typed text and the caret ran under the price).
final class ChatTextInputActionControlsWidthTests: XCTestCase {
    // The plain send button's laid-out width (40 pt capsule + 3 pt on each side), and a "★ 11250" one.
    private let plainSendWidth: CGFloat = 46.0
    private let paidSendWidth: CGFloat = 112.0

    func testPlainSendButtonIsUnchanged() {
        XCTAssertEqual(chatTextInputActionControlsWidth(isAgentLayout: false, agentTextRightReserve: 0.0, sendButtonShown: true, sendButtonWidth: self.plainSendWidth), self.plainSendWidth)
    }

    func testPaidSendButtonReservesItsWholeWidth() {
        XCTAssertEqual(chatTextInputActionControlsWidth(isAgentLayout: false, agentTextRightReserve: 0.0, sendButtonShown: true, sendButtonWidth: self.paidSendWidth), self.paidSendWidth)
    }

    func testReserveFollowsTheButtonWhenThePriceGrows() {
        let shorter = chatTextInputActionControlsWidth(isAgentLayout: false, agentTextRightReserve: 0.0, sendButtonShown: true, sendButtonWidth: 80.0)
        let longer = chatTextInputActionControlsWidth(isAgentLayout: false, agentTextRightReserve: 0.0, sendButtonShown: true, sendButtonWidth: 122.0)
        XCTAssertEqual(longer - shorter, 42.0)
    }

    func testHiddenSendButtonReservesNothing() {
        XCTAssertEqual(chatTextInputActionControlsWidth(isAgentLayout: false, agentTextRightReserve: 0.0, sendButtonShown: false, sendButtonWidth: self.paidSendWidth), 0.0)
    }

    func testAgentComposerKeepsItsReserve() {
        XCTAssertEqual(chatTextInputActionControlsWidth(isAgentLayout: true, agentTextRightReserve: 52.0, sendButtonShown: true, sendButtonWidth: self.paidSendWidth), 52.0)
        XCTAssertEqual(chatTextInputActionControlsWidth(isAgentLayout: true, agentTextRightReserve: 52.0, sendButtonShown: false, sendButtonWidth: self.paidSendWidth), 52.0)
    }

    // A recorded voice or video draft's preview ends 8 pt short of the send button inside the field, whose width in a
    // paid chat is the price's.
    func testDraftPreviewBesideAPlainSendButtonIsUnchanged() {
        XCTAssertEqual(chatTextInputMediaPreviewWidth(fieldWidth: 300.0, sendButtonWidth: self.plainSendWidth), 246.0)
    }

    func testDraftPreviewKeepsClearOfAPaidSendButton() {
        let fieldWidth: CGFloat = 300.0
        let previewWidth = chatTextInputMediaPreviewWidth(fieldWidth: fieldWidth, sendButtonWidth: self.paidSendWidth)
        XCTAssertEqual(previewWidth, 180.0)
        XCTAssertEqual(fieldWidth - self.paidSendWidth - previewWidth, 8.0)
    }
}
