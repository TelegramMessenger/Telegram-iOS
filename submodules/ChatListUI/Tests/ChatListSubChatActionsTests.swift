import XCTest
import TelegramCore
import AccountContext
@testable import ChatListUI

/// A row of a sub-chat list offered the actions of the peer's own chat (pin in the chat list, mute, archive, add to a
/// folder, mark it read), and its long-press preview opened that chat. A sub-chat offers what the server has for it:
/// a saved sub-chat is pinned and deleted, a channel's direct messages with a user are marked read or unread and
/// deleted (issue #215; Telegram Desktop's sublist menus offer the same).
final class ChatListSubChatActionsTests: XCTestCase {
    private let accountPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))
    private let monoforumPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(100))

    private func actions(_ location: ChatListControllerLocation, isAllThreadsRow: Bool = false, isPinned: Bool = false, isUnread: Bool = false) -> ChatListSubChatActions? {
        return chatListSubChatActions(deletion: chatListRowDeletion(location: location, accountPeerId: self.accountPeerId), isAllThreadsRow: isAllThreadsRow, isPinned: isPinned, isUnread: isUnread)
    }

    func testAChatListRowIsNotASubChat() {
        XCTAssertNil(self.actions(.chatList(groupId: .root)))
        XCTAssertNil(self.actions(.forum(peerId: self.monoforumPeerId)))
    }

    func testASavedSubChatIsPinnedAndDeleted() {
        let actions = self.actions(.savedMessagesChats(peerId: self.accountPeerId))
        XCTAssertEqual(actions?.trailingSwipe, [.pin, .delete])
        XCTAssertEqual(actions?.leadingSwipe, [])
        XCTAssertEqual(actions?.menu, [.pin, .delete])
    }

    func testAPinnedSavedSubChatIsUnpinned() {
        let actions = self.actions(.savedMessagesChats(peerId: self.accountPeerId), isPinned: true)
        XCTAssertEqual(actions?.trailingSwipe, [.unpin, .delete])
        XCTAssertEqual(actions?.menu, [.unpin, .delete])
    }

    func testAChannelDirectMessagesRowIsMarkedUnreadAndDeleted() {
        // No pin (the server keeps no pinned direct messages), no mute (no notification settings per sub-chat).
        let actions = self.actions(.savedMessagesChats(peerId: self.monoforumPeerId))
        XCTAssertEqual(actions?.trailingSwipe, [.delete])
        XCTAssertEqual(actions?.leadingSwipe, [.markAsUnread])
        XCTAssertEqual(actions?.menu, [.markAsUnread, .delete])
    }

    func testAnUnreadChannelDirectMessagesRowIsMarkedRead() {
        let actions = self.actions(.savedMessagesChats(peerId: self.monoforumPeerId), isPinned: true, isUnread: true)
        XCTAssertEqual(actions?.trailingSwipe, [.delete])
        XCTAssertEqual(actions?.leadingSwipe, [.markAsRead])
        XCTAssertEqual(actions?.menu, [.markAsRead, .delete])
    }

    func testTheSideListAllMessagesRowOffersNothing() {
        // It stands for the parent chat, whose own actions (delete it, leave the channel) are not the list's.
        let empty = ChatListSubChatActions(trailingSwipe: [], leadingSwipe: [], menu: [])
        XCTAssertEqual(self.actions(.savedMessagesChats(peerId: self.accountPeerId), isAllThreadsRow: true, isPinned: true, isUnread: true), empty)
        XCTAssertEqual(self.actions(.savedMessagesChats(peerId: self.monoforumPeerId), isAllThreadsRow: true, isUnread: true), empty)
    }
}
