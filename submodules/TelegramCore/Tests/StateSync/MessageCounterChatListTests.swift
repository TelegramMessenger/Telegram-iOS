import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The chat list's badges read the counter index (`chatListMessageCounterSummaryComponents`, `EngineChatList.Item`'s
/// `hasUnseenMentions` / `hasUnseenReactions` / `hasUnseenPollVotes`): a kind's flag is its key's count > 0. A local
/// read takes its message out of the key at once, so the read pending on the server is not subtracted again.
final class MessageCounterChatListTests: StateSyncTestCase {
    private func key(_ peerId: PeerId, _ kind: MessageCounterKind) -> MessageCounterKey {
        return MessageCounterKey(peerId: peerId, threadId: nil, kind: kind)
    }

    /// The seeded account's chat list is one hole (its window would show no chat): taken away, as a loaded list.
    private func loadChatList() {
        self.fixture.transaction { transaction -> Void in
            for hole in transaction.allChatListHoles(groupId: .root) {
                transaction.replaceChatListHole(groupId: .root, index: hole.index, hole: nil)
            }
        }
    }

    /// The chat list's row of `peerId`, as the chat list screen builds it.
    private func item(_ peerId: PeerId) -> EngineChatList.Item? {
        let view = self.fixture.wait(self.fixture.postbox.tailChatListView(groupId: .root, count: 50, summaryComponents: chatListMessageCounterSummaryComponents) |> map { $0.0 })
        return view.flatMap { EngineChatList($0, accountPeerId: StateSyncFixture.accountPeerId).items.first(where: { $0.renderedPeer.peerId == peerId }) }
    }

    /// An incoming unseen mention `id` of the chat with `peerId`.
    private func storeMention(_ peerId: PeerId, _ id: Int32) {
        let message = StoreMessage(id: self.messageId(peerId, id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate - 100 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "mention", attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
    }

    /// A read of mention `id` here, as the chat's read action makes it (`_internal_installInteractiveReadMessagesAction`):
    /// the mention pending, its consume action queued for the server.
    private func readMentionHere(_ peerId: PeerId, _ id: Int32) {
        let messageId = self.messageId(peerId, id)
        self.fixture.transaction { transaction -> Void in
            transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: messageId, action: ConsumePersonalMessageAction())
            transaction.updateMessage(messageId, update: { message in
                let attributes = message.attributes.map { attribute -> MessageAttribute in
                    if let attribute = attribute as? ConsumablePersonalMentionMessageAttribute {
                        return ConsumablePersonalMentionMessageAttribute(consumed: attribute.consumed, pending: true)
                    }
                    return attribute
                }
                return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: message.author?.id, text: message.text, attributes: attributes, media: message.media))
            })
        }
    }

    /// Each flag is its key's count: a mention and a poll vote counted, no reaction.
    func testAChatListItemShowsTheCounters() {
        self.launchIdle()
        self.loadChatList()
        let user = self.seedUserChat(200)
        self.storeMention(user, 10)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(self.key(user, .mention), holeUpperBound: 10, count: 1, confirmed: true, answerMessageIds: [])
            transaction.resetMessageCounter(self.key(user, .reaction), holeUpperBound: 10, count: 0, confirmed: true, answerMessageIds: [])
            transaction.resetMessageCounter(self.key(user, .pollVote), holeUpperBound: 10, count: 2, confirmed: true, answerMessageIds: [])
        }

        let item = self.item(user)
        XCTAssertEqual(item?.hasUnseenMentions, true)
        XCTAssertEqual(item?.hasUnseenReactions, false)
        XCTAssertEqual(item?.hasUnseenPollVotes, true)
    }

    /// Of two counted mentions, one read here (its consume still pending on the server) leaves one: the flag stays,
    /// the read counted once.
    func testAPendingReadIsCountedOnce() {
        self.launchIdle()
        self.loadChatList()
        let user = self.seedUserChat(200)
        self.storeMention(user, 8)
        self.storeMention(user, 9)
        // The answer's mentions, stored before it: counted members.
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(self.key(user, .mention), holeUpperBound: 9, count: 2, confirmed: true, answerMessageIds: [8, 9])
        }
        XCTAssertEqual(self.fixture.transaction { $0.getMessageCounterStats(self.key(user, .mention)) } ?? nil, MessageCounterStats(count: 2, knownMembers: 2, lowest: 8, confirmed: true))

        self.readMentionHere(user, 9)

        XCTAssertEqual(self.fixture.transaction { $0.getMessageCounterStats(self.key(user, .mention))?.count } ?? nil, 1)
        XCTAssertEqual(self.fixture.transaction { $0.getPendingMessageActionsSummary(peerId: user, type: .consumeUnseenPersonalMessage, namespace: Namespaces.Message.Cloud) } ?? nil, 1, "the read is still pending")
        XCTAssertEqual(self.item(user)?.hasUnseenMentions, true, "one mention left")

        self.readMentionHere(user, 8)

        XCTAssertEqual(self.item(user)?.hasUnseenMentions, false, "both read")
    }
}
