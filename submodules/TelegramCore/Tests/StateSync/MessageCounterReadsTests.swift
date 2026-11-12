import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Local reads and the counter index (the spec's "Local reads"). Reading one mention marks it pending, which stops it
/// counting at once (−1, still confirmed). A read-all zeroes its key (no hole, no member) unconfirmed, and its
/// acknowledgement confirms the key only if nothing moved it since (its version); a chat's read-all zeroes its topics'
/// keys too, a topic's leaves the chat's count to a confirmation. The mentions' read-all reads the topic it was made in
/// (`messages.readMentions` with `top_msg_id`), and a channel's `affectedHistory` pts is the channel's. Both targets run
/// the operation loops through the path's own outbox.
final class MessageCounterReadsTests: StateSyncTestCase {
    private let readMentions = "messages.readMentions"
    private let readReactions = "messages.readReactions"

    private func key(_ peerId: PeerId, _ kind: MessageCounterKind) -> MessageCounterKey {
        return MessageCounterKey(peerId: peerId, threadId: nil, kind: kind)
    }

    private func key(_ peerId: PeerId, _ threadId: Int64, _ kind: MessageCounterKind) -> MessageCounterKey {
        return MessageCounterKey(peerId: peerId, threadId: threadId, kind: kind)
    }

    private func stats(_ key: MessageCounterKey) -> MessageCounterStats? {
        return self.fixture.transaction { transaction -> MessageCounterStats? in
            return transaction.getMessageCounterStats(key)
        } ?? nil
    }

    private func version(_ key: MessageCounterKey) -> Int32? {
        return self.fixture.transaction { transaction -> Int32? in
            return transaction.getMessageCounterVersion(key)
        } ?? nil
    }

    private func startLoop<T>(_ signal: Signal<T, NoError>) {
        let disposable = signal.start()
        self.addTeardownBlock {
            disposable.dispose()
        }
    }

    private func queued(_ peerId: PeerId, _ tag: PeerOperationLogTag) -> [PostboxCoding] {
        return self.fixture.transaction { transaction -> [PostboxCoding] in
            var result: [PostboxCoding] = []
            transaction.operationLogEnumerateEntries(peerId: peerId, tag: tag, { entry in
                result.append(entry.contents)
                return true
            })
            return result
        } ?? []
    }

    private func affectedHistory(pts: Int32, ptsCount: Int32) -> ScriptedAnswer {
        return .result(Api.messages.AffectedHistory.affectedHistory(.init(pts: pts, ptsCount: ptsCount, offset: 0)))
    }

    /// An incoming unseen mention `id` of the chat with `peerId` (of topic `threadId`), tagged as the server's would be.
    private func storeMention(_ peerId: PeerId, _ id: Int32, threadId: Int64? = nil) {
        let message = StoreMessage(id: self.messageId(peerId, id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: self.baseDate - 100 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "mention", attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
    }

    /// The key as an answer set it: one hole up to `top`, `count`, the stored `members` learned from the answer.
    private func seedCounter(_ key: MessageCounterKey, top: Int32, count: Int32, members: [Int32] = []) {
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: top, count: count, confirmed: true, answerMessageIds: members)
        }
    }

    private func seedForum(_ id: Int64) -> PeerId {
        let peerId = StateSyncFixture.channelPeerId(id)
        let channel = StateSyncFixture.makeChannel(id: peerId, accessHash: 1, title: "F\(id)", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(channel, state: ChannelState(pts: 50, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: peerId)
        return peerId
    }

    /// A chat with a mention read-all queued: 9 stored and known, count 3 under a hole up to 10.
    private func chatWithReadAllQueued() -> PeerId {
        let user = self.seedUserChat(200)
        self.storeMention(user, 9)
        self.seedCounter(self.key(user, .mention), top: 10, count: 3, members: [9])
        self.fixture.transaction { transaction -> Void in
            let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: user, threadId: nil)
        }
        return user
    }

    // MARK: - Whether a read-all is sent

    private func queuedMentionReadAlls(_ peerId: PeerId) -> [SynchronizeMarkAllUnseenPersonalMessagesOperation] {
        return self.queued(peerId, OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages).compactMap { $0 as? SynchronizeMarkAllUnseenPersonalMessagesOperation }
    }

    /// The key counts a mention the tag summary does not (it says 0): the read-all goes to the server, up to the chat's
    /// newest stored message. It was queued only while the tag summary counted.
    func testAReadAllOfOnlyStoredMentionsIsSent() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        self.storeMention(user, 9)
        self.seedCounter(self.key(user, .mention), top: 9, count: 1, members: [9])

        self.fixture.transaction { transaction -> Void in
            let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: user, threadId: nil)
        }

        XCTAssertEqual(self.queuedMentionReadAlls(user).map { $0.maxId }, [9])
    }

    /// A key no answer has set knows nothing: the read-all goes to the server (mentions, reactions and votes alike).
    func testAReadAllOfAKeyWithoutStatsIsSent() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 5, timestamp: self.baseDate, authorId: user, text: "plain")

        self.fixture.transaction { transaction -> Void in
            let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: user, threadId: nil)
            let _ = markAllReactionsAndPollVotesSeenInteractively(transaction: transaction, peerId: user, threadId: nil)
        }

        XCTAssertEqual(self.queuedMentionReadAlls(user).map { $0.maxId }, [5])
        XCTAssertEqual(self.queued(user, OperationLogTags.SynchronizeMarkAllUnseenReactions).count, 1)
        XCTAssertEqual(self.queued(user, OperationLogTags.SynchronizeMarkAllUnseenPollVotes).count, 1)
    }

    /// A key the server confirmed at 0 has nothing to read: nothing is sent.
    func testAReadAllOfAConfirmedEmptyKeyIsNotSent() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 5, timestamp: self.baseDate, authorId: user, text: "plain")
        self.seedCounter(self.key(user, .mention), top: 5, count: 0)

        self.fixture.transaction { transaction -> Void in
            let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: user, threadId: nil)
        }

        XCTAssertEqual(self.queuedMentionReadAlls(user).count, 0)
    }

    /// Plan 3: a read-all's acknowledgement confirms the key and moves its version, so an answer taken before the server
    /// read all is raced.
    func testAReadAllsAcknowledgementMovesTheVersion() {
        self.launchIdle()
        let user = self.chatWithReadAllQueued()
        let key = self.key(user, .mention)
        let version = self.fixture.transaction { transaction in transaction.getMessageCounterVersion(key) } ?? nil
        self.fixture.transaction { transaction -> Void in
            confirmMessageCounterReadAll(transaction: transaction, key: key, version: version)
        }
        XCTAssertEqual(self.stats(key)?.confirmed, true)
        XCTAssertNotEqual(self.fixture.transaction { transaction in transaction.getMessageCounterVersion(key) } ?? nil, version)
    }

    // MARK: - Local reads

    /// Reading one mention is −1 at once and leaves the key confirmed; nothing is asked.
    func testALocalMentionReadCountsMinusOneAtOnce() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        self.storeMention(user, 9)
        self.seedCounter(self.key(user, .mention), top: 10, count: 2, members: [9])
        XCTAssertEqual(self.stats(self.key(user, .mention)), MessageCounterStats(count: 2, knownMembers: 1, lowest: 9, confirmed: true))
        let requestsBefore = self.server.requests.count

        self.fixture.transaction { transaction -> Void in
            markMentionsSeenInteractively(transaction: transaction, ids: [self.messageId(user, 9)])
        }

        XCTAssertEqual(self.stats(self.key(user, .mention)), MessageCounterStats(count: 1, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.server.requests.count, requestsBefore)
    }

    // MARK: - Read-all

    /// A read-all zeroes the key, unconfirmed, and queues its operation with the key's version.
    func testReadAllZeroesTheKeyUnconfirmed() {
        self.launchIdle()
        let user = self.chatWithReadAllQueued()

        XCTAssertEqual(self.stats(self.key(user, .mention)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: false))
        let operations = self.queued(user, OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages).compactMap { $0 as? SynchronizeMarkAllUnseenPersonalMessagesOperation }
        XCTAssertEqual(operations.count, 1)
        XCTAssertNil(operations.first?.threadId)
        XCTAssertNotNil(operations.first?.counterVersion)
        XCTAssertEqual(operations.first?.counterVersion, self.version(self.key(user, .mention)))
    }

    /// The server's acknowledgement confirms the zeroed key.
    func testReadAllAcknowledgedConfirms() {
        self.launchIdle()
        let user = self.chatWithReadAllQueued()
        self.server.always(self.readMentions, { _ in self.affectedHistory(pts: 100, ptsCount: 0) })

        self.startLoop(managedSynchronizeMarkAllUnseenPersonalMessagesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))

        self.fixture.eventually { self.queued(user, OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages).isEmpty }
        XCTAssertEqual(self.stats(self.key(user, .mention)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
    }

    /// Triage (plan 2a's deferred minor): the key moved after a read-all (a member learned below its top) and is read
    /// all again at the same top: the queued read-all carries the version the second read left, so its acknowledgement
    /// confirms the key instead of leaving it to be asked again.
    func testARepeatedReadAllAtTheSameTopCarriesTheNewVersion() {
        self.launchIdle()
        let user = self.chatWithReadAllQueued()
        self.fixture.transaction { transaction -> Void in
            transaction.setUnstoredMessageCounterMembership(self.key(user, .mention), id: 5, isMember: true)
            let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: user, threadId: nil)
        }
        XCTAssertEqual(self.queuedMentionReadAlls(user).count, 1)
        XCTAssertEqual(self.queuedMentionReadAlls(user).first?.counterVersion, self.version(self.key(user, .mention)))
        self.server.always(self.readMentions, { _ in self.affectedHistory(pts: 100, ptsCount: 0) })

        self.startLoop(managedSynchronizeMarkAllUnseenPersonalMessagesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))

        self.fixture.eventually { self.queued(user, OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages).isEmpty }
        XCTAssertEqual(self.stats(self.key(user, .mention)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
    }

    /// A mention that arrives between the read-all and its acknowledgement moved the key: the acknowledgement does not
    /// confirm it (the read may or may not have covered it).
    func testReadAllAcknowledgedAfterANewMentionStaysUnconfirmed() {
        self.launchIdle()
        let user = self.chatWithReadAllQueued()
        self.server.on(self.readMentions, .hold)

        self.startLoop(managedSynchronizeMarkAllUnseenPersonalMessagesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        XCTAssertTrue(self.server.waitForRequest(self.readMentions))
        self.storeMention(user, 12)
        XCTAssertTrue(self.server.release(self.readMentions, with: self.affectedHistory(pts: 100, ptsCount: 0)))

        self.fixture.eventually { self.queued(user, OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages).isEmpty }
        Postbox.sharedQueue.sync {}
        XCTAssertEqual(self.stats(self.key(user, .mention)), MessageCounterStats(count: 1, knownMembers: 1, lowest: 12, confirmed: false))
    }

    /// A chat's read-all zeroes its topics' keys too; a topic's leaves the chat's key unconfirmed.
    func testAChatReadAllZeroesItsTopicsAndATopicsReadAllUnconfirmsTheChat() {
        self.launchIdle()
        let forum = self.seedForum(800)
        self.seedCounter(self.key(forum, .mention), top: 20, count: 4)
        self.seedCounter(self.key(forum, 3, .mention), top: 20, count: 2)
        self.seedCounter(self.key(forum, 5, .mention), top: 20, count: 2)

        self.fixture.transaction { transaction -> Void in
            let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: forum, threadId: 3)
        }
        XCTAssertEqual(self.stats(self.key(forum, 3, .mention)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: false))
        XCTAssertEqual(self.stats(self.key(forum, .mention))?.confirmed, false)
        XCTAssertEqual(self.stats(self.key(forum, .mention))?.count, 4, "only the server knows how many were the topic's")
        XCTAssertEqual(self.stats(self.key(forum, 5, .mention))?.count, 2)

        self.fixture.transaction { transaction -> Void in
            let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: forum, threadId: nil)
        }
        XCTAssertEqual(self.stats(self.key(forum, .mention)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: false))
        XCTAssertEqual(self.stats(self.key(forum, 5, .mention)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: false))
    }

    /// A read-all's acknowledgement moves the versions of the keys its local read moved, not only its own (plan 3's final
    /// review, issue 1): a topic's moves the chat's key, which it left unconfirmed; a chat's moves its topics' keys,
    /// which it zeroed. So an answer taken before the server read all and written after the acknowledgement is raced:
    /// otherwise the chat's equal pre-read count confirmed it. Another topic's key is not the topic read's.
    func testAReadAllsAcknowledgementMovesTheKeysItsReadMoved() {
        self.launchIdle()
        let forum = self.seedForum(800)
        self.seedCounter(self.key(forum, .mention), top: 20, count: 4)
        self.seedCounter(self.key(forum, 3, .mention), top: 20, count: 2)
        self.seedCounter(self.key(forum, 5, .mention), top: 20, count: 2)

        self.fixture.transaction { transaction -> Void in
            let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: forum, threadId: 3)
        }
        let chatBefore = self.version(self.key(forum, .mention))
        let otherTopicBefore = self.version(self.key(forum, 5, .mention))
        let topicVersion = self.version(self.key(forum, 3, .mention))
        self.fixture.transaction { transaction -> Void in
            confirmMessageCounterReadAll(transaction: transaction, key: self.key(forum, 3, .mention), version: topicVersion)
        }
        XCTAssertNotEqual(self.version(self.key(forum, .mention)), chatBefore, "the topic's read moved the chat's count")
        XCTAssertEqual(self.version(self.key(forum, 5, .mention)), otherTopicBefore, "another topic's key is not the read's")
        XCTAssertEqual(self.stats(self.key(forum, 3, .mention))?.confirmed, true)

        self.fixture.transaction { transaction -> Void in
            let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: forum, threadId: nil)
        }
        let topicBefore = self.version(self.key(forum, 5, .mention))
        let chatVersion = self.version(self.key(forum, .mention))
        self.fixture.transaction { transaction -> Void in
            confirmMessageCounterReadAll(transaction: transaction, key: self.key(forum, .mention), version: chatVersion)
        }
        XCTAssertNotEqual(self.version(self.key(forum, 5, .mention)), topicBefore, "the chat's read zeroed its topics")
        XCTAssertEqual(self.stats(self.key(forum, .mention))?.confirmed, true)
    }

    /// An ordinary reply thread keeps no key of its own, but its read-all moves the chat's count: the chat's key is
    /// unconfirmed (the final review's issue 4: it stayed confirmed and too high).
    func testAnOrdinaryThreadsReadAllUnconfirmsTheChatKey() {
        self.launchIdle()
        let channel = self.seedChannel(330, pts: 50, storedMessageId: nil)
        self.seedCounter(self.key(channel, .mention), top: 20, count: 2)
        XCTAssertEqual(self.stats(self.key(channel, .mention))?.confirmed, true)

        self.fixture.transaction { transaction -> Void in
            let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: channel, threadId: 7)
        }

        XCTAssertEqual(self.stats(self.key(channel, .mention))?.confirmed, false)
        XCTAssertEqual(self.stats(self.key(channel, .mention))?.count, 2)
        XCTAssertNil(self.stats(self.key(channel, 7, .mention)), "an ordinary thread keeps no key")
    }

    /// A topic's mentions read-all reads that topic: `messages.readMentions` with its `top_msg_id`, not the whole chat's
    /// mentions.
    func testReadAllMentionsInATopicSendsReadMentionsWithTheTopic() {
        self.launchIdle()
        let forum = self.seedForum(800)
        self.storeMention(forum, 9, threadId: 3)
        self.server.always(self.readMentions, { _ in self.affectedHistory(pts: 50, ptsCount: 0) })
        self.fixture.transaction { transaction -> Void in
            let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: forum, threadId: 3)
        }
        let operations = self.queued(forum, OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages).compactMap { $0 as? SynchronizeMarkAllUnseenPersonalMessagesOperation }
        XCTAssertEqual(operations.first?.threadId, 3)

        self.startLoop(managedSynchronizeMarkAllUnseenPersonalMessagesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))

        self.fixture.eventually { self.queued(forum, OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages).isEmpty }
        let sent = self.server.requests.filter { $0.name == self.readMentions }
        XCTAssertEqual(sent.count, 1, "requests: \(self.server.requestNames)")
        XCTAssertEqual(sent.first?.payload, Api.functions.messages.readMentions(flags: 1 << 0, peer: .inputPeerChannel(.init(channelId: 800, accessHash: 1)), topMsgId: 3).1.makeData())
        XCTAssertEqual(self.stats(self.key(forum, 3, .mention)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true), "the read-all set the topic's key; the acknowledgement confirmed it")
    }

    /// A channel's mentions read-all answers with the channel's pts: it moves the channel, not the account.
    func testAChannelReadAllPtsGoesToTheChannel() {
        self.launchIdle()
        let channel = self.seedChannel(330, pts: 50, storedMessageId: nil)
        self.storeMention(channel, 9, threadId: 1)
        self.server.always(self.readMentions, { _ in self.affectedHistory(pts: 51, ptsCount: 1) })
        self.fixture.transaction { transaction -> Void in
            let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: channel, threadId: nil)
        }

        self.startLoop(managedSynchronizeMarkAllUnseenPersonalMessagesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))

        self.fixture.eventually { self.fixture.channelState(channel)?.pts == 51 }
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 100)
    }

    /// The same for a reactions read-all, whose acknowledgement also confirms its key.
    func testAChannelReactionsReadAllPtsGoesToTheChannel() {
        self.launchIdle()
        let channel = self.seedChannel(330, pts: 50, storedMessageId: nil)
        self.seedCounter(self.key(channel, .reaction), top: 9, count: 1)
        self.server.always(self.readReactions, { _ in self.affectedHistory(pts: 51, ptsCount: 1) })
        self.fixture.transaction { transaction -> Void in
            let _ = markAllReactionsAndPollVotesSeenInteractively(transaction: transaction, peerId: channel, threadId: nil)
        }
        XCTAssertEqual(self.stats(self.key(channel, .reaction)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: false))

        self.startLoop(managedSynchronizeMarkAllUnseenReactionsOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))

        self.fixture.eventually { self.fixture.channelState(channel)?.pts == 51 }
        self.fixture.eventually { self.stats(self.key(channel, .reaction))?.confirmed == true }
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 100)
    }
}
