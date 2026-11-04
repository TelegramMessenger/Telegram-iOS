import XCTest
import PeerInfoUI

/// Saving Channel/Group Type as Private releases the chat's editable username for anyone to take, so the save asks
/// first, naming that username. Nothing is released, and nothing is asked, in any other case.
final class ChannelVisibilityPrivateConfirmationTests: XCTestCase {
    func test_makingAPublicChatPrivate_confirmsReleasingItsUsername() {
        XCTAssertEqual(channelVisibilityUsernameReleasedBySave(editableUsername: "durov_test", savesAsPrivate: true), "durov_test")
    }

    func test_savingAnAlreadyPrivateChat_doesNotConfirm() {
        XCTAssertNil(channelVisibilityUsernameReleasedBySave(editableUsername: nil, savesAsPrivate: true))
        XCTAssertNil(channelVisibilityUsernameReleasedBySave(editableUsername: "", savesAsPrivate: true))
    }

    func test_keepingOrMakingAChatPublic_doesNotConfirm() {
        XCTAssertNil(channelVisibilityUsernameReleasedBySave(editableUsername: "durov_test", savesAsPrivate: false))
        XCTAssertNil(channelVisibilityUsernameReleasedBySave(editableUsername: nil, savesAsPrivate: false))
    }
}
