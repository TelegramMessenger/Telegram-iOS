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
