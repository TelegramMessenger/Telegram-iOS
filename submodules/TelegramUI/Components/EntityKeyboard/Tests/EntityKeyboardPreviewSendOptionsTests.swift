import XCTest
import TelegramCore
import AccountContext
@testable import EntityKeyboard

final class EntityKeyboardPreviewSendOptionsTests: XCTestCase {
    private let accountPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))
    private let forumPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(2))

    private func topicLocation(peerId: EnginePeer.Id, threadId: Int64) -> ChatLocation {
        return .replyThread(message: ChatReplyThreadMessage(peerId: peerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false))
    }

    private func options(_ chatPeerId: EnginePeer.Id?, isMonoforum: Bool = false, hasPaidMessageStars: Bool = false) -> EntityKeyboardPreviewSendOptions {
        return EntityKeyboardPreviewSendOptions(chatPeerId: chatPeerId, accountPeerId: self.accountPeerId, isMonoforum: isMonoforum, hasPaidMessageStars: hasPaidMessageStars)
    }

    // Issue #305: a sticker long-pressed in a forum topic offered neither, as the keyboard got no peer for a topic.
    // The keyboard now gets the topic's group, and the topic gets the options a group gets.
    func testForumTopicOffersSilentAndSchedule() {
        let location = self.topicLocation(peerId: self.forumPeerId, threadId: 5)
        XCTAssertEqual(location.peerId, self.forumPeerId)
        XCTAssertEqual(self.options(location.peerId), self.options(ChatLocation.peer(id: self.forumPeerId).peerId))
        XCTAssertTrue(self.options(location.peerId).canSendSilently)
        XCTAssertTrue(self.options(location.peerId).canSchedule)
    }

    func testNoChatOffersNeither() {
        let options = self.options(nil)
        XCTAssertFalse(options.canSendSilently)
        XCTAssertFalse(options.canSchedule)
        XCTAssertNil(ChatLocation.customChatContents.peerId)
    }

    // Saved Messages and its per-peer chats: reminders, nothing to send silently.
    func testSavedMessagesSchedulesButDoesNotSendSilently() {
        for location in [ChatLocation.peer(id: self.accountPeerId), self.topicLocation(peerId: self.accountPeerId, threadId: 7)] {
            let options = self.options(location.peerId)
            XCTAssertFalse(options.canSendSilently)
            XCTAssertTrue(options.canSchedule)
        }
    }

    func testSecretChatDoesNotSendSilently() {
        let secretPeerId = EnginePeer.Id(namespace: Namespaces.Peer.SecretChat, id: EnginePeer.Id.Id._internalFromInt64Value(3))
        XCTAssertFalse(self.options(secretPeerId).canSendSilently)
    }

    // As in the composer's send menu: no scheduling where messages are paid for, nor in a channel's direct messages.
    func testPaidMessagesAndDirectMessagesDoNotSchedule() {
        XCTAssertFalse(self.options(self.forumPeerId, hasPaidMessageStars: true).canSchedule)
        XCTAssertTrue(self.options(self.forumPeerId, hasPaidMessageStars: true).canSendSilently)
        XCTAssertFalse(self.options(self.forumPeerId, isMonoforum: true).canSchedule)
        XCTAssertTrue(self.options(self.forumPeerId, isMonoforum: true).canSendSilently)
    }
}
