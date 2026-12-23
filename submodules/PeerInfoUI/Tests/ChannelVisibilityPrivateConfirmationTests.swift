import Foundation
import XCTest
import PeerInfoUI

/// A save of Channel/Group Type that clears the chat's editable username releases it for anyone to take, so the save
/// asks first, naming that username: by switching to Private, or by emptying the link field while Public is selected.
/// Nothing is released, and nothing is asked, in any other case.
final class ChannelVisibilityPrivateConfirmationTests: XCTestCase {
    func test_makingAPublicChatPrivate_confirmsReleasingItsUsername() {
        // A Private save submits an empty address name for a chat that has an editable username.
        XCTAssertEqual(channelVisibilityUsernameReleasedBySave(editableUsername: "durov_test", submittedAddressName: ""), "durov_test")
    }

    func test_savingAnAlreadyPrivateChat_doesNotConfirm() {
        XCTAssertNil(channelVisibilityUsernameReleasedBySave(editableUsername: nil, submittedAddressName: nil))
        XCTAssertNil(channelVisibilityUsernameReleasedBySave(editableUsername: "", submittedAddressName: nil))
    }

    func test_keepingAPublicChatsUsername_doesNotConfirm() {
        XCTAssertNil(channelVisibilityUsernameReleasedBySave(editableUsername: "durov_test", submittedAddressName: nil))
    }

    func test_makingAPrivateChatPublic_doesNotConfirm() {
        XCTAssertNil(channelVisibilityUsernameReleasedBySave(editableUsername: nil, submittedAddressName: "new_name"))
    }

    func test_renamingAPublicChat_doesNotConfirm() {
        XCTAssertNil(channelVisibilityUsernameReleasedBySave(editableUsername: "durov_test", submittedAddressName: "new_name"))
    }
}

/// The confirmation names the link it removes in bold: the alert's text is markdown, with `t.me/<username>` (the
/// username argument of the formatted string and the `t.me/` before it) between `**`.
final class ChannelVisibilityPrivateConfirmationTextTests: XCTestCase {
    private func usernameRange(_ username: String, in text: String) -> NSRange {
        return (text as NSString).range(of: username)
    }

    func test_theReleasedLink_isBold() {
        let text = "Your channel's public link t.me/durov_test will be removed, and this username will become available to anyone. Continue?"
        XCTAssertEqual(
            channelVisibilityPrivateConfirmationMarkdownText(text, usernameRanges: [usernameRange("durov_test", in: text)]),
            "Your channel's public link **t.me/durov_test** will be removed, and this username will become available to anyone. Continue?"
        )
    }

    func test_aTranslationWithoutTheLinkPrefix_boldsTheUsername() {
        let text = "Le nom durov_test sera libéré."
        XCTAssertEqual(
            channelVisibilityPrivateConfirmationMarkdownText(text, usernameRanges: [usernameRange("durov_test", in: text)]),
            "Le nom **durov_test** sera libéré."
        )
    }

    func test_theLinkAtTheStartOfTheText_isBold() {
        let text = "t.me/durov_test will be removed."
        XCTAssertEqual(
            channelVisibilityPrivateConfirmationMarkdownText(text, usernameRanges: [usernameRange("durov_test", in: text)]),
            "**t.me/durov_test** will be removed."
        )
    }

    func test_everyMentionOfTheUsername_isBold() {
        let text = "t.me/durov_test: durov_test will be free."
        let nsText = text as NSString
        let ranges = [NSRange(location: 5, length: 10), nsText.range(of: "durov_test", options: .backwards)]
        XCTAssertEqual(
            channelVisibilityPrivateConfirmationMarkdownText(text, usernameRanges: ranges),
            "**t.me/durov_test**: **durov_test** will be free."
        )
    }

    func test_aRangeOutsideTheText_leavesItPlain() {
        let text = "t.me/durov_test will be removed."
        XCTAssertEqual(channelVisibilityPrivateConfirmationMarkdownText(text, usernameRanges: [NSRange(location: NSNotFound, length: 0)]), text)
        XCTAssertEqual(channelVisibilityPrivateConfirmationMarkdownText(text, usernameRanges: [NSRange(location: 30, length: 10)]), text)
    }

    func test_aTextWithoutTheUsername_staysPlain() {
        let text = "Your channel's public link will be removed."
        XCTAssertEqual(channelVisibilityPrivateConfirmationMarkdownText(text, usernameRanges: []), text)
    }
}
