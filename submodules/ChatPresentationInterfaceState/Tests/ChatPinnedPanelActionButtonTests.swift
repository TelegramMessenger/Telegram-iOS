import XCTest
import TelegramCore
import ChatPresentationInterfaceState

/// A pinned message with a single inline button shows it on the pinned panel. A button may be labelled by a custom
/// emoji (`style.iconFileId`) with or without text; the panel draws that emoji as the message's own button does.
final class ChatPinnedPanelActionButtonTests: XCTestCase {
    private func replyMarkup(_ buttons: [[ReplyMarkupButton]], flags: ReplyMarkupMessageFlags = .inline) -> ReplyMarkupMessageAttribute {
        return ReplyMarkupMessageAttribute(rows: buttons.map { ReplyMarkupRow(buttons: $0) }, flags: flags, placeholder: nil)
    }

    private func button(_ title: String, action: ReplyMarkupButtonAction = .url("https://t.me"), iconFileId: Int64? = nil) -> ReplyMarkupButton {
        return ReplyMarkupButton(title: title, titleWhenForwarded: nil, action: action, style: iconFileId.flatMap { ReplyMarkupButton.Style(color: nil, iconFileId: $0) })
    }

    func testCustomEmojiOnlyButtonKeepsItsIcon() {
        XCTAssertEqual(chatPinnedPanelActionButton(replyMarkup: self.replyMarkup([[self.button("", iconFileId: 42)]])), ChatPinnedPanelActionButton(title: "", iconFileId: 42, isStarsPayment: false))
    }

    func testCustomEmojiAndTextButtonKeepsBoth() {
        XCTAssertEqual(chatPinnedPanelActionButton(replyMarkup: self.replyMarkup([[self.button("Open", iconFileId: 42)]])), ChatPinnedPanelActionButton(title: "Open", iconFileId: 42, isStarsPayment: false))
    }

    func testPlainButtonHasNoIcon() {
        XCTAssertEqual(chatPinnedPanelActionButton(replyMarkup: self.replyMarkup([[self.button("Open")]])), ChatPinnedPanelActionButton(title: "Open", iconFileId: nil, isStarsPayment: false))
    }

    func testStarsPaymentButton() {
        XCTAssertEqual(chatPinnedPanelActionButton(replyMarkup: self.replyMarkup([[self.button("Pay ⭐️ 5", action: .payment)]])), ChatPinnedPanelActionButton(title: "Pay ⭐️ 5", iconFileId: nil, isStarsPayment: true))
    }

    func testOnlyASingleInlineButtonShows() {
        XCTAssertNil(chatPinnedPanelActionButton(replyMarkup: self.replyMarkup([[self.button("A"), self.button("B")]])))
        XCTAssertNil(chatPinnedPanelActionButton(replyMarkup: self.replyMarkup([[self.button("A")], [self.button("B")]])))
        XCTAssertNil(chatPinnedPanelActionButton(replyMarkup: self.replyMarkup([[self.button("A", iconFileId: 42)]], flags: [])))
    }

    func testTextOnlyLayoutIsUnchanged() {
        let layout = chatPinnedPanelActionButtonLayout(titleSize: CGSize(width: 50.0, height: 18.0), titleHasRTL: false, hasIcon: false)
        XCTAssertEqual(layout.size, CGSize(width: 70.0, height: 28.0))
        XCTAssertEqual(layout.titleFrame, CGRect(x: 10.0, y: 5.0, width: 50.0, height: 18.0))
        XCTAssertNil(layout.iconFrame)
    }

    func testShortTextKeepsTheMinimumWidth() {
        let layout = chatPinnedPanelActionButtonLayout(titleSize: CGSize(width: 10.0, height: 18.0), titleHasRTL: false, hasIcon: false)
        XCTAssertEqual(layout.size, CGSize(width: 40.0, height: 28.0))
        XCTAssertEqual(layout.titleFrame.minX, 15.0)
    }

    // The reported case: the label is the emoji alone, which is centred in the pill.
    func testIconOnlyIsCentred() {
        let layout = chatPinnedPanelActionButtonLayout(titleSize: .zero, titleHasRTL: false, hasIcon: true)
        XCTAssertEqual(layout.size, CGSize(width: 40.0, height: 28.0))
        XCTAssertEqual(layout.iconFrame, CGRect(x: 10.0, y: 4.0, width: 20.0, height: 20.0))
    }

    func testIconLeadsTheTitle() {
        let layout = chatPinnedPanelActionButtonLayout(titleSize: CGSize(width: 50.0, height: 18.0), titleHasRTL: false, hasIcon: true)
        XCTAssertEqual(layout.size, CGSize(width: 94.0, height: 28.0))
        XCTAssertEqual(layout.iconFrame, CGRect(x: 10.0, y: 4.0, width: 20.0, height: 20.0))
        XCTAssertEqual(layout.titleFrame, CGRect(x: 34.0, y: 5.0, width: 50.0, height: 18.0))
    }

    // The icon leads the title in reading order, so it follows it visually in RTL.
    func testIconFollowsAnRTLTitle() {
        let layout = chatPinnedPanelActionButtonLayout(titleSize: CGSize(width: 50.0, height: 18.0), titleHasRTL: true, hasIcon: true)
        XCTAssertEqual(layout.titleFrame, CGRect(x: 10.0, y: 5.0, width: 50.0, height: 18.0))
        XCTAssertEqual(layout.iconFrame, CGRect(x: 64.0, y: 4.0, width: 20.0, height: 20.0))
    }
}
