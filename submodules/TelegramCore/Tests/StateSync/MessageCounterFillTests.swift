import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Filling a counter key's hole (`fillMessageCounterHole(postbox:network:accountPeerId:key:limit:)`, the spec's "Jump to
/// the next unseen"): one `getUnreadMentions` / `getUnreadReactions` / `getUnreadPollVotes` page bounded by the hole
/// (the one below the lowest known member, else the highest), its messages stored, its ids the key's members over what
/// it covers (the whole hole when the page is short, else from its lowest id up) and its count the key's, confirmed.
/// Transient errors are asked again. Both targets share it.
final class MessageCounterFillTests: StateSyncTestCase {
    private let channelId: Int64 = 330
    private let authorId: Int64 = 400
    private let getUnreadMentions = "messages.getUnreadMentions"

    private func key(_ peerId: PeerId, _ kind: MessageCounterKind) -> MessageCounterKey {
        return MessageCounterKey(peerId: peerId, threadId: nil, kind: kind)
    }

    private func stats(_ key: MessageCounterKey) -> MessageCounterStats? {
        return self.fixture.transaction { transaction -> MessageCounterStats? in
            return transaction.getMessageCounterStats(key)
        } ?? nil
    }

    private func holes(_ key: MessageCounterKey) -> [ClosedRange<MessageId.Id>] {
        return self.fixture.transaction { transaction -> [ClosedRange<MessageId.Id>] in
            return transaction.getMessageCounterHoles(key)
        } ?? []
    }

    /// A supergroup message mentioning the account, unread (`mentioned` flags.4, `media_unread` flags.5), from `authorId`.
    private func mention(_ id: Int32) -> Api.Message {
        let flags: Int32 = (1 << 4) | (1 << 5) | (1 << 8)
        return .message(.init(flags: flags, flags2: 0, id: id, fromId: StateSyncApi.peerUser(self.authorId), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(self.channelId), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: self.baseDate + id, message: "mention", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }

    /// `channelMessages` with the server's `count` of the key.
    private func page(count: Int32, _ messages: [Api.Message]) -> ScriptedAnswer {
        return .result(Api.messages.Messages.channelMessages(.init(flags: 0, pts: 50, count: count, offsetIdOffset: nil, messages: messages, topics: [], chats: [], users: [StateSyncApi.user(id: self.authorId, firstName: "Author")])))
    }

    private func seedKey(top: Int32, count: Int32) -> (PeerId, MessageCounterKey) {
        let channel = self.seedChannel(self.channelId, pts: 50, storedMessageId: nil)
        let key = self.key(channel, .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: top, count: count, confirmed: false, answerMessageIds: [])
        }
        return (channel, key)
    }

    private func fill(_ key: MessageCounterKey, limit: Int32, file: StaticString = #filePath, line: UInt = #line) {
        let finished: Signal<Bool, NoError> = fillMessageCounterHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, key: key, limit: limit)
        |> map { _ -> Bool in }
        |> then(Signal<Bool, NoError>.single(true))
        XCTAssertEqual(self.fixture.wait(finished, timeout: 30.0, file: file, line: line), true, "the fill did not complete", file: file, line: line)
    }

    /// The page lists the hole's members and carries the key's count: the members are known, the count is the server's,
    /// confirmed; the page asks exactly the hole (`max_id` its top + 1, `min_id` its bottom − 1), from its bottom up
    /// (`add_offset` −limit: the oldest first, the next unseen's).
    func testAFillListsTheMembersAndConfirms() {
        self.launchIdle()
        let (channel, key) = self.seedKey(top: 20, count: 3)
        self.server.on(self.getUnreadMentions, self.page(count: 2, [self.mention(15), self.mention(12)]))

        self.fill(key, limit: 100)

        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 2, knownMembers: 2, lowest: 12, confirmed: true))
        XCTAssertEqual(self.holes(key), [])
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 15)), "the page's messages are stored")
        let sent = self.server.requests.filter { $0.name == self.getUnreadMentions }
        XCTAssertEqual(sent.first?.payload, Api.functions.messages.getUnreadMentions(flags: 0, peer: .inputPeerChannel(.init(channelId: self.channelId, accessHash: 1)), topMsgId: nil, offsetId: 1, addOffset: -100, limit: 100, maxId: 21, minId: 0).1.makeData())
    }

    /// Plan 3 (a race the counters world found): a page asked for a hole after a read-all here zeroed the key (the core
    /// path's machine sends the range a jump gave it), answered before the server read all, takes nothing: the read-all
    /// settles the key. Before, its members came back.
    func testAPageUnderAQueuedReadAllTakesNothing() {
        self.launchIdle()
        let (channel, key) = self.seedKey(top: 20, count: 2)
        self.fixture.transaction { transaction -> Void in
            let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: channel, threadId: nil)
        }
        XCTAssertEqual(self.stats(key)?.count, 0)
        self.server.on(self.getUnreadMentions, self.page(count: 2, [self.mention(15), self.mention(12)]))

        let request = self.fixture.wait(requestMessageCounterFill(postbox: self.fixture.postbox, network: self.network, key: key, hole: 1 ... 20, limit: 100, mode: .once), timeout: 30.0)
        guard case let .answered(answer)? = request else {
            XCTFail("no page: \(String(describing: request))")
            return
        }
        XCTAssertEqual(self.fixture.wait(writeMessageCounterFill(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, answer: answer), timeout: 30.0), false)

        XCTAssertEqual(self.stats(key)?.count, 0)
        XCTAssertEqual(self.stats(key)?.knownMembers, 0)
    }

    /// A supergroup mention in forum topic `topic` (`reply_to` with `forum_topic` flags.3).
    private func topicMention(_ id: Int32, topic: Int32) -> Api.Message {
        let flags: Int32 = (1 << 3) | (1 << 4) | (1 << 5) | (1 << 8)
        return .message(.init(flags: flags, flags2: 0, id: id, fromId: StateSyncApi.peerUser(self.authorId), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(self.channelId), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: .messageReplyHeader(.init(flags: (1 << 3) | (1 << 4), replyToMsgId: topic, replyToPeerId: nil, replyFrom: nil, replyMedia: nil, replyToTopId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, todoItemId: nil, pollOption: nil, quoteRich: nil)), date: self.baseDate + id, message: "mention", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }

    /// A forum page's message of a topic not stored resolves the topic before it is stored, as a history fill's does
    /// (topic headers read the thread info while drawing): `getForumTopicsByID`, the topic info stored with it.
    func testAForumFillResolvesItsTopics() {
        self.launchIdle()
        let forum = StateSyncFixture.channelPeerId(self.channelId)
        let channel = StateSyncFixture.makeChannel(id: forum, accessHash: 1, title: "F", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(channel, state: ChannelState(pts: 50, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: forum)
        let key = self.key(forum, .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 20, count: 1, confirmed: false, answerMessageIds: [])
        }
        // Every page answered: the resolve stores the topic's top message (here the page's own) in a transaction of its
        // own, which moves the key, so the page is asked again once (then the topic is stored and nothing resolves).
        self.server.always(self.getUnreadMentions, { _ in self.page(count: 1, [self.topicMention(15, topic: 3)]) })
        self.server.always("messages.getForumTopicsByID", { _ in .result(Api.messages.ForumTopics.forumTopics(.init(flags: 0, topIcons: nil, count: 1, topics: [
            StateSyncApi.forumTopic(id: 3, peer: StateSyncApi.peerChannel(self.channelId), title: "three", topMessage: 15, unreadMentionsCount: 1)
        ], messages: [self.topicMention(15, topic: 3)], chats: [], users: [StateSyncApi.user(id: self.authorId, firstName: "Author")], pts: 50))) })

        // The topic messages' reply target is their topic root, asked as a history fill asks it (not found here).
        self.server.always("channels.getMessages", { _ in .result(Api.messages.Messages.channelMessages(.init(flags: 0, pts: 50, count: 0, offsetIdOffset: nil, messages: [], topics: [], chats: [], users: []))) })

        self.fill(key, limit: 100)

        XCTAssertEqual(self.server.requests.filter { $0.name == "messages.getForumTopicsByID" }.count, 1)
        XCTAssertLessThanOrEqual(self.server.requests.filter { $0.name == self.getUnreadMentions }.count, 2)
        XCTAssertEqual(self.stats(key)?.confirmed, true)
        XCTAssertNotNil(self.fixture.message(self.messageId(forum, 15)))
        XCTAssertNotNil(self.fixture.transaction { $0.getMessageHistoryThreadInfo(peerId: forum, threadId: 3) } ?? nil, "the topic info is stored with its message")
        XCTAssertEqual(self.stats(key)?.count, 1)
    }

    /// A full page that lists no message of the key (here, of another chat) says nothing about the hole: it covered
    /// the whole hole before, and the key's members in it were taken for none.
    func testAFullPageWithoutTheKeysIdsCoversNothing() {
        self.launchIdle()
        let (_, key) = self.seedKey(top: 20, count: 2)
        let otherChat: Api.Message = .message(.init(flags: (1 << 4) | (1 << 5) | (1 << 8), flags2: 0, id: 15, fromId: StateSyncApi.peerUser(self.authorId), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(self.channelId + 1), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: self.baseDate + 15, message: "mention", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
        self.server.on(self.getUnreadMentions, self.page(count: 2, [otherChat]))

        self.fill(key, limit: 1)

        XCTAssertEqual(self.holes(key), [1 ... 20])
        XCTAssertEqual(self.stats(key)?.knownMembers, 0)
        XCTAssertEqual(self.stats(key)?.count, 2)
    }

    /// A page shorter than its limit covers the whole hole.
    func testAShortPageFillsTheWholeHole() {
        self.launchIdle()
        let (_, key) = self.seedKey(top: 20, count: 1)
        self.server.on(self.getUnreadMentions, self.page(count: 1, [self.mention(18)]))

        self.fill(key, limit: 3)

        XCTAssertEqual(self.holes(key), [])
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 18, confirmed: true))
    }

    /// Final review (plan 2b), Important 3: a full page is the hole's oldest, so it covers from the hole's bottom up to
    /// its highest id of the key: the rest of the hole stays, and the next unseen (its lowest) is known after one page.
    /// Plan 5: it takes no count (the server's already counts a push in flight on an id the index knows outside the
    /// range, which would count again when applied): the key keeps its count, unconfirmed by the page's messages stored
    /// in its hole, and its confirmation sets the count.
    func testALongPageFillsFromTheHolesBottomUpToItsHighestId() {
        self.launchIdle()
        let (_, key) = self.seedKey(top: 20, count: 2)
        self.server.on(self.getUnreadMentions, self.page(count: 3, [self.mention(15), self.mention(12)]))

        self.fill(key, limit: 2)

        XCTAssertEqual(self.holes(key), [16 ... 20])
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 2, knownMembers: 2, lowest: 12, confirmed: false))
    }

    /// Plan 5: a short page of the lowest hole with another hole of the key left takes no count either (the server's
    /// already counts a push in flight on an id the index knows outside the range).
    func testAShortPageWithAnotherHoleLeftTakesNoCount() {
        self.launchIdle()
        let (_, key) = self.seedKey(top: 20, count: 3)
        self.fixture.transaction { transaction -> Void in
            transaction.fillMessageCounterHole(key, range: 5 ... 10, memberIds: [], count: nil)
        }
        XCTAssertEqual(self.holes(key), [1 ... 4, 11 ... 20])
        self.server.on(self.getUnreadMentions, self.page(count: 5, [self.mention(3)]))

        self.fill(key, limit: 100)

        XCTAssertEqual(self.holes(key), [11 ... 20])
        XCTAssertEqual(self.stats(key)?.count, 3)
        XCTAssertEqual(self.stats(key)?.confirmed, false)
    }

    /// Plan 5: a page's message read here and not acknowledged (its read pending) is left out of the page's members, as
    /// the counters world's fill leaves it out: the page, sent before the server had the read, counts it.
    func testAPageLeavesOutAMessageWhoseReadIsPending() {
        self.launchIdle()
        let (channel, key) = self.seedKey(top: 20, count: 2)
        let read = StoreMessage(id: MessageId(peerId: channel, namespace: Namespaces.Message.Cloud, id: 12), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 1, timestamp: self.baseDate + 12, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.userPeerId(self.authorId), text: "mention", attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: true)], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([read], location: .Random)
            transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: MessageId(peerId: channel, namespace: Namespaces.Message.Cloud, id: 12), action: ConsumePersonalMessageAction())
        }
        self.server.on(self.getUnreadMentions, self.page(count: 2, [self.mention(15), self.mention(12)]))

        self.fill(key, limit: 100)

        XCTAssertEqual(self.holes(key), [])
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 15, confirmed: false))
    }

    /// Batch 6: a page that raced a change of its key is asked again after the account's backoff (200 ms after the first
    /// race in a row), not at once: a key whose membership keeps changing asks no faster than that.
    func testARacedPageIsAskedAgainAfterABackoff() {
        self.launchIdle()
        let (_, key) = self.seedKey(top: 20, count: 2)
        self.server.on(self.getUnreadMentions, .hold)
        self.server.always(self.getUnreadMentions, { _ in self.page(count: 2, [self.mention(15), self.mention(12)]) })
        let done = Atomic<Bool>(value: false)
        let disposable = fillMessageCounterHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, key: key, limit: 100).start(completed: {
            let _ = done.swap(true)
        })
        defer {
            disposable.dispose()
        }
        XCTAssertTrue(self.server.waitForRequest(self.getUnreadMentions))
        self.fixture.transaction { transaction -> Void in
            transaction.setUnstoredMessageCounterMembership(key, id: 5, isMember: true)
        }
        let released = CFAbsoluteTimeGetCurrent()
        XCTAssertTrue(self.server.release(self.getUnreadMentions, with: self.page(count: 2, [self.mention(15), self.mention(12)])))

        XCTAssertTrue(self.server.waitForRequest(self.getUnreadMentions, count: 2))
        XCTAssertGreaterThanOrEqual(CFAbsoluteTimeGetCurrent() - released, 0.15, "asked again at once")
        self.fixture.eventually { done.with { $0 } }
    }

    /// A channel's page at pts 55 while the store is at 50 (a channel nobody polls may stay behind indefinitely) fills the
    /// hole at once, as any page: the jump it serves completes. It is noted (confirmed means exact, D5): a change of the
    /// key before the store catches up forgets it, which the confirmation tests pin.
    func testAChannelPageAheadOfTheStoreFillsAtOnce() {
        self.launchIdle()
        let (_, key) = self.seedKey(top: 20, count: 3)
        self.server.always(self.getUnreadMentions, { _ in .result(Api.messages.Messages.channelMessages(.init(flags: 0, pts: 55, count: 2, offsetIdOffset: nil, messages: [self.mention(15), self.mention(12)], topics: [], chats: [], users: [StateSyncApi.user(id: self.authorId, firstName: "Author")]))) })

        self.fill(key, limit: 100)

        XCTAssertEqual(self.server.requests.filter { $0.name == self.getUnreadMentions }.count, 1, "the page ahead of the store was asked again")
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 2, knownMembers: 2, lowest: 12, confirmed: true))
        let noted = self.fixture.transaction { transaction -> [MessageCounterKey] in
            transaction.setUnstoredMessageCounterMembership(key, id: 18, isMember: true)
            return transaction.takeMessageCounterKeysMovedBeforeCatchingUp(caughtUp: { _, _ in false })
        } ?? []
        XCTAssertEqual(noted, [key], "the page ahead of the store was not noted")
    }

    /// The hole filled is the one below the lowest known member, the next unseen's: here [1, 9] below 10, not the
    /// higher [11, 20].
    func testTheHoleBelowTheLowestMemberIsFilledFirst() {
        self.launchIdle()
        let (_, key) = self.seedKey(top: 20, count: 3)
        self.fixture.transaction { transaction -> Void in
            transaction.fillMessageCounterHole(key, range: 10 ... 10, memberIds: [10], count: nil)
        }
        XCTAssertEqual(self.holes(key), [1 ... 9, 11 ... 20])
        self.server.on(self.getUnreadMentions, self.page(count: 3, [self.mention(5)]))

        self.fill(key, limit: 100)

        XCTAssertEqual(self.holes(key), [11 ... 20])
        let sent = self.server.requests.filter { $0.name == self.getUnreadMentions }
        XCTAssertEqual(sent.first?.payload, Api.functions.messages.getUnreadMentions(flags: 0, peer: .inputPeerChannel(.init(channelId: self.channelId, accessHash: 1)), topMsgId: nil, offsetId: 1, addOffset: -100, limit: 100, maxId: 10, minId: 0).1.makeData())
    }

    /// Of several holes below the lowest known member, the lowest is filled first: the next unseen is the lowest member.
    func testTheLowestHoleIsFilledFirst() {
        self.launchIdle()
        let (_, key) = self.seedKey(top: 20, count: 3)
        self.fixture.transaction { transaction -> Void in
            transaction.fillMessageCounterHole(key, range: 5 ... 5, memberIds: [], count: nil)
            transaction.fillMessageCounterHole(key, range: 10 ... 10, memberIds: [10], count: nil)
        }
        XCTAssertEqual(self.holes(key), [1 ... 4, 6 ... 9, 11 ... 20])
        self.server.on(self.getUnreadMentions, self.page(count: 3, [self.mention(3)]))

        self.fill(key, limit: 100)

        XCTAssertEqual(self.holes(key), [6 ... 9, 11 ... 20])
        let sent = self.server.requests.filter { $0.name == self.getUnreadMentions }
        XCTAssertEqual(sent.first?.payload, Api.functions.messages.getUnreadMentions(flags: 0, peer: .inputPeerChannel(.init(channelId: self.channelId, accessHash: 1)), topMsgId: nil, offsetId: 1, addOffset: -100, limit: 100, maxId: 5, minId: 0).1.makeData())
    }

    /// A transient error is asked again until the server answers (never give up).
    func testAFillRetriesATransientError() {
        self.launchIdle()
        let (_, key) = self.seedKey(top: 20, count: 1)
        self.server.on(self.getUnreadMentions, .error(code: 500, text: "INTERNAL"))
        self.server.on(self.getUnreadMentions, self.page(count: 1, [self.mention(18)]))

        self.fill(key, limit: 100)

        XCTAssertEqual(self.server.requests.filter { $0.name == self.getUnreadMentions }.count, 2)
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 18, confirmed: true))
    }
}
