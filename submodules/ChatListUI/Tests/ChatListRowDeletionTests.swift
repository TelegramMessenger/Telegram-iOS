import XCTest
import TelegramCore
import AccountContext
@testable import ChatListUI

/// A row of a sub-chat list (a channel's direct messages, Saved Messages as chats) is keyed by the sub-chat's peer, a
/// user. Deleting it went the way of that user's own chat: it removed the account's private chat with the user, and
/// the channel's sub-chat, untouched locally and on the server, was back the next time the list opened (issue #215).
final class ChatListRowDeletionTests: XCTestCase {
    private let accountPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))
    private let monoforumPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(100))
    private let forumPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(200))

    func testAChannelDirectMessagesRowDeletesTheSubChatOfTheChannel() {
        XCTAssertEqual(chatListRowDeletion(location: .savedMessagesChats(peerId: self.monoforumPeerId), accountPeerId: self.accountPeerId), .monoforumSubChat(monoforumPeerId: self.monoforumPeerId))
    }

    func testASavedMessagesRowDeletesTheSavedSubChat() {
        XCTAssertEqual(chatListRowDeletion(location: .savedMessagesChats(peerId: self.accountPeerId), accountPeerId: self.accountPeerId), .savedMessagesSubChat)
    }

    func testAChatListRowDeletesThePeerChat() {
        XCTAssertEqual(chatListRowDeletion(location: .chatList(groupId: .root), accountPeerId: self.accountPeerId), .peerChat)
        XCTAssertEqual(chatListRowDeletion(location: .chatList(groupId: .archive), accountPeerId: self.accountPeerId), .peerChat)
    }

    func testAForumListRowDeletesThePeerChat() {
        // A forum's topics are deleted as threads (`deletePeerThread`); a peer row there is a chat of its own.
        XCTAssertEqual(chatListRowDeletion(location: .forum(peerId: self.forumPeerId), accountPeerId: self.accountPeerId), .peerChat)
    }
}
