import XCTest
import Postbox
@testable import TelegramCore

/// A reply to an `EphemeralLocal` message is an ephemeral message to that message's bot (`ephemeralReplyBotPeerId`).
/// An ephemeral message from a bot the account never opened is stored without its author
/// (TelegramMessenger/Telegram-iOS#2415): the UI does not offer a reply to it (Reply, swipe to reply, Quote, the
/// keyboard shortcuts), and the send path does not send one (`unroutableEphemeralReplyTarget`): sent as a normal
/// message, a reply the user wrote for the bot alone would be visible to everyone in the chat.
final class EphemeralReplyBotPeerIdTests: XCTestCase {
    private let accountPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1000))
    private let botPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(9120))
    private let chatPeerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(337))

    private func message(namespace: MessageId.Namespace = Namespaces.Message.EphemeralLocal, id: Int32 = 1, incoming: Bool, author: Peer?, receiverId: Int64 = 1000) -> Message {
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: self.chatPeerId, namespace: namespace, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_000_000, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: "text", attributes: [EphemeralMessageAttribute(receiverId: receiverId)], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func bot() -> Peer {
        return StateSyncFixture.makeUser(id: self.botPeerId, accessHash: 1, firstName: "Bot")
    }

    private func enqueuedMessage(replyTo replyToMessageId: MessageId?) -> EnqueueMessage {
        return .message(text: "reply", attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: replyToMessageId.map { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) }, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
    }

    func testIncomingMessageGoesToItsStoredAuthor() {
        XCTAssertEqual(ephemeralReplyBotPeerId(self.message(incoming: true, author: self.bot()), accountPeerId: self.accountPeerId), self.botPeerId)
    }

    func testIncomingMessageWithoutAStoredAuthorCannotBeRepliedTo() {
        XCTAssertNil(ephemeralReplyBotPeerId(self.message(incoming: true, author: nil), accountPeerId: self.accountPeerId))
    }

    func testOutgoingMessageGoesToItsReceiver() {
        XCTAssertEqual(ephemeralReplyBotPeerId(self.message(incoming: false, author: nil, receiverId: 9120), accountPeerId: self.accountPeerId), self.botPeerId)
    }

    func testOnlyStoredEphemeralLocalMessagesHaveABot() {
        XCTAssertNil(ephemeralReplyBotPeerId(self.message(namespace: Namespaces.Message.Cloud, incoming: true, author: self.bot()), accountPeerId: self.accountPeerId))
        XCTAssertNil(ephemeralReplyBotPeerId(self.message(namespace: Namespaces.Message.EphemeralAnchored, incoming: true, author: self.bot()), accountPeerId: self.accountPeerId))
        XCTAssertNil(ephemeralReplyBotPeerId(self.message(id: -1, incoming: true, author: self.bot()), accountPeerId: self.accountPeerId))
    }

    func testAReplyToAnEphemeralLocalMessageIsNotSentAsANormalMessage() {
        let target = MessageId(peerId: self.chatPeerId, namespace: Namespaces.Message.EphemeralLocal, id: 1)
        XCTAssertEqual(unroutableEphemeralReplyTarget(self.enqueuedMessage(replyTo: target)), target)
    }

    func testOtherMessagesAreSent() {
        XCTAssertNil(unroutableEphemeralReplyTarget(self.enqueuedMessage(replyTo: nil)))
        XCTAssertNil(unroutableEphemeralReplyTarget(self.enqueuedMessage(replyTo: MessageId(peerId: self.chatPeerId, namespace: Namespaces.Message.Cloud, id: 1))))
    }
}
