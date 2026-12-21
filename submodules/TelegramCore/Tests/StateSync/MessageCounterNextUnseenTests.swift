import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The chat screen's jump buttons on the counter index (the spec's "Jump to the next unseen"): the next unseen is the
/// key's lowest member once no hole lies below it, a hole below it is filled first (`fillMessageCounterHole`), and an
/// empty key has none; the buttons' counts are the keys' counts.
final class MessageCounterNextUnseenTests: StateSyncTestCase {
    private let channelId: Int64 = 330
    private let authorId: Int64 = 400
    private let getUnreadMentions = "messages.getUnreadMentions"

    private func key(_ peerId: PeerId, _ kind: MessageCounterKind) -> MessageCounterKey {
        return MessageCounterKey(peerId: peerId, threadId: nil, kind: kind)
    }

    /// The jump's answer once it is no longer loading.
    private func next(_ key: MessageCounterKey, file: StaticString = #filePath, line: UInt = #line) -> NextUnseenMessage? {
        return self.fixture.wait(_internal_nextUnseenMessage(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, key: key) |> filter { $0 != .loading }, timeout: 20.0, file: file, line: line)
    }

    /// A supergroup message mentioning the account, unread, from `authorId`.
    private func mention(_ id: Int32) -> Api.Message {
        let flags: Int32 = (1 << 4) | (1 << 5) | (1 << 8)
        return .message(.init(flags: flags, flags2: 0, id: id, fromId: StateSyncApi.peerUser(self.authorId), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(self.channelId), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: self.baseDate + id, message: "mention", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }

    /// An incoming unseen mention `id` of the chat with `peerId`, stored.
    private func storeMention(_ peerId: PeerId, _ id: Int32) {
        let message = StoreMessage(id: self.messageId(peerId, id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate - 100 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "mention", attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
    }

    /// A key that knows all its members (no hole) jumps to the lowest, asking nothing.
    func testTheJumpGoesToTheLowest() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        self.storeMention(user, 8)
        self.storeMention(user, 9)
        let key = self.key(user, .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 9, count: 2, confirmed: true, answerMessageIds: [8, 9])
        }
        XCTAssertEqual(self.fixture.transaction { $0.getMessageCounterHoles(key) } ?? [0 ... 0], [])

        XCTAssertEqual(self.next(key), .message(self.messageId(user, 8)))
        XCTAssertEqual(self.server.requests.filter { $0.name == self.getUnreadMentions }.count, 0)
    }

    /// The lowest known member (15) has a hole below it: the hole is filled first, and the jump goes to the lower
    /// member the fill found (12).
    func testTheJumpFillsTheHoleBelowTheLowestFirst() {
        self.launchIdle()
        let channel = self.seedChannel(self.channelId, pts: 50, storedMessageId: nil)
        let key = self.key(channel, .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 20, count: 2, confirmed: true, answerMessageIds: [])
            transaction.setUnstoredMessageCounterMembership(key, id: 15, isMember: true)
        }
        XCTAssertEqual(self.fixture.transaction { $0.getMessageCounterStats(key)?.lowest } ?? nil, 15)
        self.server.always(self.getUnreadMentions, { _ in .result(Api.messages.Messages.channelMessages(.init(flags: 0, pts: 50, count: 2, offsetIdOffset: nil, messages: [self.mention(15), self.mention(12)], topics: [], chats: [], users: [StateSyncApi.user(id: self.authorId, firstName: "Author")]))) })

        XCTAssertEqual(self.next(key), .message(self.messageId(channel, 12)))
        XCTAssertEqual(self.server.requests.filter { $0.name == self.getUnreadMentions }.count, 1)
    }

    /// Final review (plan 2b), Critical 1: an ordinary reply thread keeps no keys (`serverMessageCounterKinds`). A key of
    /// one with stats (an older build's conversion made such keys) shows no count and has no next; nothing is asked.
    func testAThreadThatKeepsNoKeysHasNoCountsAndNoNext() {
        self.launchIdle()
        let channel = self.seedChannel(self.channelId, pts: 50, storedMessageId: nil)
        let key = MessageCounterKey(peerId: channel, threadId: 7, kind: .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 20, count: 2, confirmed: false, answerMessageIds: [])
        }
        self.server.always(self.getUnreadMentions, { _ in .result(Api.messages.Messages.channelMessages(.init(flags: 0, pts: 50, count: 0, offsetIdOffset: nil, messages: [], topics: [], chats: [], users: []))) })

        let counts = self.fixture.wait(_internal_unseenMessageCounterCounts(postbox: self.fixture.postbox, peerId: channel, threadId: 7))
        XCTAssertEqual(counts?.mentionCount, 0)
        XCTAssertEqual(self.next(key), NextUnseenMessage.none)
        XCTAssertEqual(self.server.requests.filter { $0.name == self.getUnreadMentions }.count, 0)
    }

    /// A key that counts nothing has no next (the button's read-all then runs); nothing is asked.
    func testAnEmptyKeyHasNoNext() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user, .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 10, count: 0, confirmed: true, answerMessageIds: [])
        }

        XCTAssertEqual(self.next(key), NextUnseenMessage.none)
        XCTAssertEqual(self.server.requests.filter { $0.name == self.getUnreadMentions }.count, 0)
    }

    /// The buttons' counts are the keys' counts; a read pending on the server is not subtracted (the key has already
    /// let it go).
    func testTheButtonsCountTheIndex() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        self.storeMention(user, 8)
        self.storeMention(user, 9)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(self.key(user, .mention), holeUpperBound: 9, count: 2, confirmed: true, answerMessageIds: [8, 9])
            transaction.resetMessageCounter(self.key(user, .reaction), holeUpperBound: 9, count: 3, confirmed: true, answerMessageIds: [])
            transaction.resetMessageCounter(self.key(user, .pollVote), holeUpperBound: 9, count: 1, confirmed: true, answerMessageIds: [])
        }
        // A read of mention 9 here: the key lets it go at once, its consume still pending.
        self.fixture.transaction { transaction -> Void in
            transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: self.messageId(user, 9), action: ConsumePersonalMessageAction())
            transaction.updateMessage(self.messageId(user, 9), update: { message in
                let attributes = message.attributes.map { attribute -> MessageAttribute in
                    if let attribute = attribute as? ConsumablePersonalMentionMessageAttribute {
                        return ConsumablePersonalMentionMessageAttribute(consumed: attribute.consumed, pending: true)
                    }
                    return attribute
                }
                return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: message.author?.id, text: message.text, attributes: attributes, media: message.media))
            })
        }

        let counts = self.fixture.wait(_internal_unseenMessageCounterCounts(postbox: self.fixture.postbox, peerId: user, threadId: nil))
        XCTAssertEqual(counts?.mentionCount, 1)
        XCTAssertEqual(counts?.reactionCount, 3)
        XCTAssertEqual(counts?.pollVoteCount, 1)
    }
}
