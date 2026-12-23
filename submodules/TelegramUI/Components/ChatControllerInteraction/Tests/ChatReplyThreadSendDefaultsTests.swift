import XCTest
import Foundation
import TelegramCore
import AccountContext
@testable import ChatControllerInteraction

final class ChatReplyThreadSendDefaultsTests: XCTestCase {
    private let accountPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1000))
    private let monoforumId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(2000))
    private let forumId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(3000))
    // Above Int32.max, as current user ids are: a sub-chat's thread id is the user's packed peer id.
    private let dmUserId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(7_000_000_000))

    // #264: a channel's Direct Messages sub-chat (opened from the side list or the list of chats) is keyed by the user's
    // peer id, not by a root message. A message sent there without a reply (the media picker's carry no thread id) must
    // name the sub-chat, or it reaches the monoforum with no sub-chat peer and fails; and it must not default to a reply
    // to the "root message" `effectiveMessageId` makes up by clamping the peer id into a message id.
    func testMonoforumSubChatDefaultsToItsThreadAndNoReply() {
        let thread = makeThread(peerId: monoforumId, threadId: dmUserId.toInt64(), isForumPost: true, isMonoforumPost: true)
        let defaults = chatReplyThreadSendDefaults(replyThreadMessage: thread, isMonoforum: true, accountPeerId: accountPeerId)
        XCTAssertEqual(defaults, ChatReplyThreadSendDefaults(threadId: dmUserId.toInt64(), replyToMessageId: nil))
    }

    // Some locations open a monoforum sub-chat without setting `isMonoforumPost` (`forumAwareNavigateLocation`); the
    // peer being a monoforum decides it all the same.
    func testMonoforumPeerDecidesWhenTheThreadIsNotFlagged() {
        let thread = makeThread(peerId: monoforumId, threadId: dmUserId.toInt64(), isForumPost: true, isMonoforumPost: false)
        let defaults = chatReplyThreadSendDefaults(replyThreadMessage: thread, isMonoforum: true, accountPeerId: accountPeerId)
        XCTAssertEqual(defaults, ChatReplyThreadSendDefaults(threadId: dmUserId.toInt64(), replyToMessageId: nil))
    }

    // Before the chat's peer has loaded the location's flag decides alone.
    func testMonoforumThreadFlagDecidesBeforeThePeerHasLoaded() {
        let thread = makeThread(peerId: monoforumId, threadId: dmUserId.toInt64(), isForumPost: true, isMonoforumPost: true)
        let defaults = chatReplyThreadSendDefaults(replyThreadMessage: thread, isMonoforum: false, accountPeerId: accountPeerId)
        XCTAssertEqual(defaults, ChatReplyThreadSendDefaults(threadId: dmUserId.toInt64(), replyToMessageId: nil))
    }

    // A forum topic is unchanged: its messages reply to the topic's root message, which places them in the topic.
    func testForumTopicRepliesToItsRootMessage() {
        let thread = makeThread(peerId: forumId, threadId: 42, isForumPost: true, isMonoforumPost: false)
        let defaults = chatReplyThreadSendDefaults(replyThreadMessage: thread, isMonoforum: false, accountPeerId: accountPeerId)
        XCTAssertEqual(defaults, ChatReplyThreadSendDefaults(threadId: nil, replyToMessageId: EngineMessage.Id(peerId: forumId, namespace: Namespaces.Message.Cloud, id: 42)))
    }

    // A channel post's comments are unchanged: they reply to the discussion message.
    func testCommentThreadRepliesToItsDiscussionMessage() {
        let thread = makeThread(peerId: forumId, threadId: 77, isForumPost: false, isMonoforumPost: false)
        let defaults = chatReplyThreadSendDefaults(replyThreadMessage: thread, isMonoforum: false, accountPeerId: accountPeerId)
        XCTAssertEqual(defaults, ChatReplyThreadSendDefaults(threadId: nil, replyToMessageId: EngineMessage.Id(peerId: forumId, namespace: Namespaces.Message.Cloud, id: 77)))
    }

    // A Saved Messages sub-chat is unchanged: also keyed by a peer id, so it names its thread and replies to nothing.
    func testSavedMessagesSubChatDefaultsToItsThread() {
        let thread = makeThread(peerId: accountPeerId, threadId: dmUserId.toInt64(), isForumPost: false, isMonoforumPost: false)
        let defaults = chatReplyThreadSendDefaults(replyThreadMessage: thread, isMonoforum: false, accountPeerId: accountPeerId)
        XCTAssertEqual(defaults, ChatReplyThreadSendDefaults(threadId: dmUserId.toInt64(), replyToMessageId: nil))
    }

    private func makeThread(peerId: EnginePeer.Id, threadId: Int64, isForumPost: Bool, isMonoforumPost: Bool) -> ChatReplyThreadMessage {
        return ChatReplyThreadMessage(
            peerId: peerId,
            threadId: threadId,
            channelMessageId: nil,
            isChannelPost: false,
            isForumPost: isForumPost,
            isMonoforumPost: isMonoforumPost,
            maxMessage: nil,
            maxReadIncomingMessageId: nil,
            maxReadOutgoingMessageId: nil,
            unreadCount: 0,
            initialFilledHoles: IndexSet(),
            initialAnchor: .automatic,
            isNotAvailable: false
        )
    }
}
