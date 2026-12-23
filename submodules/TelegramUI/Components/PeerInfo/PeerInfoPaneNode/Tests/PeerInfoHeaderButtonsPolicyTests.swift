import XCTest
import Postbox
import TelegramCore
import PeerInfoPaneNode

/// Whether a user's profile header has Search (opened from the chat with the user) or Message (anywhere else).
final class PeerInfoHeaderButtonsPolicyTests: XCTestCase {
    private let userId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))
    private let monoforumId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(3))

    // The chat with the user: no Message, the profile goes back to it.
    func test_openedFromTheUsersChat_isInTheUsersChat() {
        XCTAssertTrue(peerInfoHeaderIsInUserChat(isOpenedFromChat: true, sharedMediaFromForumTopic: nil))
    }

    // The chat list, a group's members, a contact list: Message.
    func test_notOpenedFromAChat_isNotInTheUsersChat() {
        XCTAssertFalse(peerInfoHeaderIsInUserChat(isOpenedFromChat: false, sharedMediaFromForumTopic: nil))
    }

    // #265: a channel's direct-messages thread with the user is the channel's chat, not the user's. Message opens the
    // user's own chat, as on Android and TDesktop.
    func test_openedFromAChannelsDirectMessagesThread_isNotInTheUsersChat() {
        XCTAssertFalse(peerInfoHeaderIsInUserChat(isOpenedFromChat: true, sharedMediaFromForumTopic: (self.monoforumId, self.userId.toInt64())))
    }
}
