import Foundation
import XCTest
@testable import Postbox

/// The message table keeps the counter index: every store, update and removal moves a key's members, holes and stats
/// by the spec's rules (`docs/superpowers/specs/2026-11-10-unread-counters-design.md`). A message is a member of the
/// kinds its `FixtureMedia` labels name (`counter:mention`, `counter:reaction`, `counter:pollVote`).
final class MessageCountersMaintenanceTests: XCTestCase {
    private var fixture: PostboxFixture!
    private let peerId = MessageHistoryTableFixture.peerId(1)
    private var chatMentions: MessageCounterKey {
        return MessageCounterKey(peerId: self.peerId, threadId: nil, kind: .mention)
    }

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "MessageCountersMaintenanceTests")
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private func message(_ id: MessageId.Id, timestamp: Int32? = nil, labels: [String] = [], text: String = "", threadId: Int64? = nil) -> StoreMessage {
        let media: [Media] = labels.enumerated().map { index, label in
            FixtureMedia(id: MediaId(namespace: 0, id: Int64(id) * 10 + Int64(index)), label: label)
        }
        return MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: self.peerId, namespace: PostboxFixture.messageNamespace, id: id), timestamp: timestamp ?? id, text: text, media: media, threadId: threadId)
    }

    private func stats(_ key: MessageCounterKey) -> MessageCounterStats? {
        return self.fixture.transaction { transaction in
            return transaction.getMessageCounterStats(key)
        } ?? nil
    }

    private func reset(_ key: MessageCounterKey, holeUpperBound: MessageId.Id, count: Int32, answerMessageIds: [MessageId.Id] = []) {
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: holeUpperBound, count: count, confirmed: true, answerMessageIds: answerMessageIds)
        }
    }

    private func store(_ messages: [StoreMessage]) {
        self.fixture.transaction { transaction in
            let _ = transaction.addMessages(messages, location: .Random)
        }
    }

    private func update(_ id: MessageId.Id, labels: [String], text: String) {
        let replacement = self.message(id, labels: labels, text: text)
        let messageId = replacement.id
        self.fixture.transaction { transaction in
            guard case let .Id(messageId) = messageId else {
                return
            }
            transaction.updateMessage(messageId, update: { current in
                return .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: current.threadId, timestamp: current.timestamp, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: text, attributes: [], media: replacement.media))
            })
        }
    }

    private func delete(_ ids: [MessageId.Id]) {
        let peerId = self.peerId
        self.fixture.transaction { transaction in
            transaction.deleteMessages(ids.map { MessageId(peerId: peerId, namespace: PostboxFixture.messageNamespace, id: $0) }, forEachMedia: nil)
        }
    }

    func testStoringAMemberAboveTheHoleCountsOne() {
        self.reset(self.chatMentions, holeUpperBound: 100, count: 2)
        self.store([self.message(120, labels: ["counter:mention"])])
        XCTAssertEqual(self.stats(self.chatMentions)?.count, 3)
        XCTAssertEqual(self.stats(self.chatMentions)?.lowest, 120)
    }

    func testTheResetsOwnAnswerMessageStaysConfirmed() {
        let key = self.chatMentions
        let answer = self.message(100, labels: ["counter:mention"])
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 1, confirmed: true, answerMessageIds: [100])
            let _ = transaction.addMessages([answer], location: .Random)
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 100, confirmed: true))
    }

    func testAnswerIdsLastOneTransaction() {
        self.reset(self.chatMentions, holeUpperBound: 100, count: 1, answerMessageIds: [100])
        self.store([self.message(100, labels: ["counter:mention"])])
        XCTAssertEqual(self.stats(self.chatMentions)?.confirmed, false)
    }

    func testReadingAStoredMemberCountsMinusOne() {
        let key = self.chatMentions
        let answer = self.message(100, labels: ["counter:mention"])
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 1, confirmed: true, answerMessageIds: [100])
            let _ = transaction.addMessages([answer], location: .Random)
        }
        self.update(100, labels: [], text: "")
        XCTAssertEqual(self.stats(key)?.count, 0)
        XCTAssertNil(self.stats(key)?.lowest)
    }

    func testAnUpdateKeepingMembershipMovesNothing() {
        self.reset(self.chatMentions, holeUpperBound: 0, count: 0)
        self.store([self.message(5, labels: ["counter:mention"])])
        let before = self.stats(self.chatMentions)
        XCTAssertEqual(before, MessageCounterStats(count: 1, knownMembers: 1, lowest: 5, confirmed: true))
        self.update(5, labels: ["counter:mention"], text: "edited")
        XCTAssertEqual(self.stats(self.chatMentions), before)
    }

    /// Final review (plan 2b), Important 2: a stored mention read elsewhere whose read never reached the app keeps its
    /// unseen attribute; once the server's count says 0 it is a known non-member. An update that leaves its kinds as they
    /// were (a reaction to it, an edit) does not count it again: an unseen attribute can be stale, a seen one cannot.
    func testAnUpdateOfAStaleUnseenMessageDoesNotCountItAgain() {
        let key = self.chatMentions
        self.store([self.message(5, labels: ["counter:mention"])])
        self.reset(key, holeUpperBound: 5, count: 0)
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))

        self.update(5, labels: ["counter:mention"], text: "reacted")

        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
    }

    /// An update that makes a known non-member one of the kind (a new reaction to a message seen before) counts it.
    func testAnUpdateThatGainsTheKindCountsIt() {
        let key = self.chatMentions
        self.reset(key, holeUpperBound: 0, count: 0)
        self.store([self.message(5)])

        self.update(5, labels: ["counter:mention"], text: "mention")

        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 5, confirmed: true))
    }

    func testARestoreWithANewTimestampKeepsTheMember() {
        let key = self.chatMentions
        let first = self.message(5, timestamp: 10, labels: ["counter:mention"])
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 1, confirmed: true, answerMessageIds: [5])
            let _ = transaction.addMessages([first], location: .Random)
        }
        self.store([self.message(5, timestamp: 20, labels: ["counter:mention"])])
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 5, confirmed: true))
    }

    func testDeletingAStoredMemberCountsMinusOne() {
        self.reset(self.chatMentions, holeUpperBound: 0, count: 0)
        self.store([self.message(5, labels: ["counter:mention"])])
        self.delete([5])
        XCTAssertEqual(self.stats(self.chatMentions)?.count, 0)
        XCTAssertEqual(self.stats(self.chatMentions)?.knownMembers, 0)
    }

    func testDeletingAnUnstoredIdInAHoleWithCountedMembersUnconfirms() {
        self.reset(self.chatMentions, holeUpperBound: 100, count: 2)
        self.delete([50])
        XCTAssertEqual(self.stats(self.chatMentions)?.confirmed, false)
        XCTAssertEqual(self.stats(self.chatMentions)?.count, 2)
    }

    /// An unstored id in a hole deleted while the count is the known members (nothing uncounted): the stats stay, but the
    /// version moves and the change is noted, so an answer taken before the delete (which counted the id) is raced.
    func testDeletingAnUnstoredIdInAHoleWithNothingUncountedMovesTheVersion() {
        let key = self.chatMentions
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 1, confirmed: false, answerMessageIds: [])
            transaction.setUnstoredMessageCounterMembership(key, id: 90, isMember: true)
        }
        let stats = self.stats(key)
        XCTAssertEqual(stats, MessageCounterStats(count: 1, knownMembers: 1, lowest: 90, confirmed: false))
        let version = self.fixture.transaction { transaction in transaction.getMessageCounterVersion(key) } ?? nil
        let mark = self.fixture.transaction { transaction in transaction.messageCounterChangeMark() } ?? -1
        self.delete([50])
        XCTAssertEqual(self.stats(key), stats)
        XCTAssertNotEqual(self.fixture.transaction { transaction in transaction.getMessageCounterVersion(key) } ?? nil, version)
        XCTAssertTrue(self.fixture.transaction { transaction in transaction.messageCounterChanged(key, since: mark) } ?? false)
        XCTAssertEqual(self.holes(key), [1 ... 100])
    }

    /// Unread counters plan 5: a confirmation that leaves the count at known members learned at other times keeps the
    /// holes (a stale member among them would hide a counted one there), its version as it was.
    func testAConfirmationAtTheKnownMembersKeepsTheHoles() {
        let key = self.chatMentions
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 1, confirmed: false, answerMessageIds: [])
            transaction.setUnstoredMessageCounterMembership(key, id: 90, isMember: true)
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 90, confirmed: false))
        let version = self.fixture.transaction { transaction in transaction.getMessageCounterVersion(key) } ?? nil
        self.fixture.transaction { transaction in
            transaction.setMessageCounterConfirmed(key, confirmed: true)
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 90, confirmed: true))
        XCTAssertEqual(self.holes(key), [1 ... 100])
        XCTAssertEqual(self.fixture.transaction { transaction in transaction.getMessageCounterVersion(key) } ?? nil, version)
    }

    /// A confirmation of a key that counts nothing drops the holes, so every id in them becomes a known non-member: the
    /// version moves and the change is noted, so an answer taken before it (which may have counted one of them, a delete
    /// of it now changing nothing) is raced.
    func testAConfirmationOfNothingDropsTheHolesAndMovesTheVersion() {
        let key = self.chatMentions
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 1, confirmed: false, answerMessageIds: [])
            transaction.setUnstoredMessageCounterMembership(key, id: 90, isMember: true)
            transaction.setUnstoredMessageCounterMembership(key, id: 90, isMember: false)
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: false))
        let version = self.fixture.transaction { transaction in transaction.getMessageCounterVersion(key) } ?? nil
        let mark = self.fixture.transaction { transaction in transaction.messageCounterChangeMark() } ?? -1
        self.fixture.transaction { transaction in
            transaction.setMessageCounterConfirmed(key, confirmed: true)
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.holes(key), [])
        XCTAssertNotEqual(self.fixture.transaction { transaction in transaction.getMessageCounterVersion(key) } ?? nil, version)
        XCTAssertTrue(self.fixture.transaction { transaction in transaction.messageCounterChanged(key, since: mark) } ?? false)
    }

    /// A reset whose own answer's members make up its count drops its hole at the transaction's end: count and members
    /// come from one answer.
    func testAResetWhoseAnswerMembersAreItsCountDropsItsHole() {
        let key = self.chatMentions
        self.reset(key, holeUpperBound: 100, count: 1)
        self.store([self.message(100, labels: ["counter:mention"])])
        XCTAssertEqual(self.holes(key), [1 ... 100])
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 1, confirmed: true, answerMessageIds: [100])
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 100, confirmed: true))
        XCTAssertEqual(self.holes(key), [])
    }

    func testAThreadMessageMovesBothKeysWhenBothHaveStats() {
        let threadKey = MessageCounterKey(peerId: self.peerId, threadId: 7, kind: .mention)
        self.reset(self.chatMentions, holeUpperBound: 100, count: 2)
        self.reset(threadKey, holeUpperBound: 100, count: 1)
        self.store([self.message(120, labels: ["counter:mention"], threadId: 7)])
        XCTAssertEqual(self.stats(self.chatMentions)?.count, 3)
        XCTAssertEqual(self.stats(threadKey)?.count, 2)
    }

    func testAThreadMessageWithoutThreadStatsMovesOnlyTheChatKey() {
        let threadKey = MessageCounterKey(peerId: self.peerId, threadId: 7, kind: .mention)
        self.reset(self.chatMentions, holeUpperBound: 100, count: 2)
        self.store([self.message(120, labels: ["counter:mention"], threadId: 7)])
        XCTAssertEqual(self.stats(self.chatMentions)?.count, 3)
        XCTAssertNil(self.stats(threadKey))
    }

    func testClearHistoryRemovesMembersAndHoles() {
        let key = self.chatMentions
        let peerId = self.peerId
        self.reset(key, holeUpperBound: 100, count: 3)
        self.store([self.message(120, labels: ["counter:mention"]), self.message(130, labels: ["counter:mention"])])
        self.fixture.transaction { transaction in
            transaction.clearHistory(peerId, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .all, forEachMedia: nil)
        }
        let holes = self.fixture.transaction { transaction in
            return transaction.getMessageCounterHoles(key)
        }
        XCTAssertEqual(holes, [])
        XCTAssertEqual(self.stats(key)?.count, 0)
        XCTAssertNil(self.stats(key)?.lowest)
    }

    /// Final review, Critical 1: a reset forgets what the key knew about stored messages, so the answer's own top message,
    /// stored before the reset and stored again with it, is a counted member, not a +1.
    func testAResetOverAStoredAnswerMessageCountsItOnce() {
        let key = self.chatMentions
        self.store([self.message(100, labels: ["counter:mention"])])
        let again = self.message(100, labels: ["counter:mention"])
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 1, confirmed: true, answerMessageIds: [100])
            let _ = transaction.addMessages([again], location: .Random)
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 100, confirmed: true))
        self.update(100, labels: [], text: "")
        XCTAssertEqual(self.stats(key)?.count, 0)
    }

    /// Final review, Critical 1: a stored mention inside a fresh hole is unknown to the key; read, it may have been counted.
    func testReadingAStoredMessageInsideAFreshHoleUnconfirms() {
        let key = self.chatMentions
        self.store([self.message(50, labels: ["counter:mention"])])
        self.reset(key, holeUpperBound: 100, count: 2)
        self.update(50, labels: [], text: "")
        XCTAssertEqual(self.stats(key)?.confirmed, false)
        XCTAssertEqual(self.stats(key)?.count, 2)
    }

    /// A confirmed key whose count is its known members has nothing uncounted in its holes: it keeps none.
    func testAConfirmedKeyWithNothingUncountedKeepsNoHoles() {
        let key = self.chatMentions
        self.reset(key, holeUpperBound: 100, count: 0)
        let holes = self.fixture.transaction { transaction in
            return transaction.getMessageCounterHoles(key)
        }
        XCTAssertEqual(holes, [])
        self.store([self.message(40, labels: ["counter:mention"])])
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 40, confirmed: true))
    }

    /// Final review, Important 2: a media-only update (`Transaction.updateMedia`, how a poll's results change) moves the
    /// counters too.
    func testAMediaUpdateMovesTheCounter() {
        let key = MessageCounterKey(peerId: self.peerId, threadId: nil, kind: .pollVote)
        self.reset(key, holeUpperBound: 0, count: 0)
        self.store([self.message(5, labels: ["counter:pollVote"])])
        XCTAssertEqual(self.stats(key)?.count, 1)
        let mediaId = MediaId(namespace: 0, id: 50)
        self.fixture.transaction { transaction in
            let _ = transaction.updateMedia(mediaId, update: FixtureMedia(id: mediaId, label: ""))
        }
        XCTAssertEqual(self.stats(key)?.count, 0)
        XCTAssertNil(self.stats(key)?.lowest)
    }

    /// Final review, Important 3: a thread's clear deletes the thread's unstored members too, which the chat key may count.
    /// Triage (plan 1's deferred minor): an update that gives a stored member another id (`updateMessage`'s merge case)
    /// moves its membership to the new id; the old id's entry goes, so the next unseen is the message that exists.
    func testAnUpdateThatChangesTheIdMovesTheMember() {
        let key = self.chatMentions
        let peerId = self.peerId
        self.reset(key, holeUpperBound: 0, count: 0)
        self.store([self.message(5, labels: ["counter:mention"])])
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 5, confirmed: true))
        self.fixture.transaction { transaction in
            transaction.updateMessage(MessageId(peerId: peerId, namespace: PostboxFixture.messageNamespace, id: 5), update: { current in
                return .update(StoreMessage(id: MessageId(peerId: peerId, namespace: PostboxFixture.messageNamespace, id: 6), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: current.threadId, timestamp: current.timestamp, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: current.text, attributes: [], media: current.media))
            })
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 6, confirmed: true))
    }

    /// Triage (plan 1's deferred minor): an unstored member listed twice in one delete leaves the count once.
    func testAnUnstoredIdListedTwiceInOneDeleteCountsOnce() {
        let key = self.chatMentions
        self.reset(key, holeUpperBound: 0, count: 0)
        self.fixture.transaction { transaction in
            transaction.setUnstoredMessageCounterMembership(key, id: 120, isMember: true)
            transaction.setUnstoredMessageCounterMembership(key, id: 121, isMember: true)
        }
        XCTAssertEqual(self.stats(key)?.count, 2)
        self.delete([120, 120])
        XCTAssertEqual(self.stats(key)?.count, 1)
        XCTAssertEqual(self.stats(key)?.knownMembers, 1)
    }

    /// Triage (plan 1's deferred minor): a thread's clear by timestamps unconfirms its chat's key and its own, not
    /// another topic's, whose messages it did not touch.
    func testAThreadClearByTimestampLeavesOtherTopicsConfirmed() {
        let threadKey = MessageCounterKey(peerId: self.peerId, threadId: 7, kind: .mention)
        let otherKey = MessageCounterKey(peerId: self.peerId, threadId: 8, kind: .mention)
        let peerId = self.peerId
        self.reset(self.chatMentions, holeUpperBound: 100, count: 2)
        self.reset(threadKey, holeUpperBound: 100, count: 1)
        self.reset(otherKey, holeUpperBound: 100, count: 1)
        self.fixture.transaction { transaction in
            transaction.clearHistory(peerId, threadId: 7, minTimestamp: 1, maxTimestamp: 50, namespaces: .all, forEachMedia: nil)
        }
        XCTAssertEqual(self.stats(self.chatMentions)?.confirmed, false)
        XCTAssertEqual(self.stats(threadKey)?.confirmed, false)
        XCTAssertEqual(self.stats(otherKey)?.confirmed, true, "another topic's messages were not cleared")
    }

    /// Triage (plan 5's deferred minor): a read here pending when its message is stored again under a new timestamp (a
    /// removal and an insert of one id) stays pending, so the read still reaches the server and the server's copy, from
    /// before it had the read, stays out of the count.
    func testARestoreWithANewTimestampKeepsAPendingRead() {
        let key = self.chatMentions
        let id = MessageId(peerId: self.peerId, namespace: PostboxFixture.messageNamespace, id: 5)
        let first = self.message(5, timestamp: 10, labels: ["counter:mention"])
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 1, confirmed: true, answerMessageIds: [5])
            let _ = transaction.addMessages([first], location: .Random)
        }
        self.fixture.transaction { transaction in
            transaction.setPendingMessageAction(type: FixturePendingRead.consumeMention, id: id, action: FixturePendingRead())
        }
        self.update(5, labels: [], text: "read here")
        XCTAssertEqual(self.stats(key)?.count, 0)

        self.store([self.message(5, timestamp: 20, labels: ["counter:mention"])])

        XCTAssertNotNil(self.fixture.transaction { $0.getPendingMessageAction(type: FixturePendingRead.consumeMention, id: id) } ?? nil)
        XCTAssertEqual(self.stats(key)?.count, 0)
    }

    /// Triage (plan 1's deferred minor): ids are at least 1, so any lower bound at or below 0 reads from the first id
    /// (keys order ids big-endian signed: a negative bound other than Int32.min sorted above every positive id).
    func testANonPositiveLowerBoundReadsEveryMember() {
        let key = self.chatMentions
        self.reset(key, holeUpperBound: 0, count: 0)
        self.fixture.transaction { transaction in
            transaction.setUnstoredMessageCounterMembership(key, id: 3, isMember: true)
            transaction.setUnstoredMessageCounterMembership(key, id: 7, isMember: true)
        }
        XCTAssertEqual(self.fixture.transaction { $0.getMessageCounterMembers(key, from: -5, limit: 0) } ?? [], [3, 7])
        XCTAssertEqual(self.fixture.transaction { $0.getMessageCounterMembers(key, from: 0, limit: 0) } ?? [], [3, 7])
    }

    /// A message whose read here is pending, stored again with its mention seen as `labels` say: the server's copy as a
    /// fill or an edit brings it.
    private func messageReadHerePending(_ id: MessageId.Id) {
        let key = self.chatMentions
        let messageId = MessageId(peerId: self.peerId, namespace: PostboxFixture.messageNamespace, id: id)
        let first = self.message(id, labels: ["counter:mention"])
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 1, confirmed: true, answerMessageIds: [id])
            let _ = transaction.addMessages([first], location: .Random)
            transaction.setPendingMessageAction(type: FixturePendingRead.consumeMention, id: messageId, action: FixturePendingRead())
        }
        self.update(id, labels: [], text: "read here")
    }

    private func storedLabels(_ id: MessageId.Id) -> [String] {
        let messageId = MessageId(peerId: self.peerId, namespace: PostboxFixture.messageNamespace, id: id)
        let message = self.fixture.transaction { $0.getMessage(messageId) } ?? nil
        return message?.media.compactMap { ($0 as? FixtureMedia)?.label } ?? []
    }

    /// Batch 5: a server copy of a message whose read here is pending (a fill's, an edit's) is stored as the read left
    /// it (the seed's `messageCounterKeptOutVersion`), not with the unseen attribute the server sent before it had the
    /// read: the UI shows it read.
    func testACopyStoredWhileItsReadIsPendingIsStoredSeen() {
        self.messageReadHerePending(5)

        self.store([self.message(5, labels: ["counter:mention"])])

        XCTAssertEqual(self.storedLabels(5), ["kept:mention"])
        XCTAssertEqual(self.stats(self.chatMentions)?.count, 0)
    }

    /// Batch 5: a rewrite of that stored copy (view counts: the stored attributes and media as they are) no longer
    /// unconfirms its key again, as it counts nothing.
    func testARewriteOfAKeptOutCopyLeavesTheKeyConfirmed() {
        let key = self.chatMentions
        let peerId = self.peerId
        self.messageReadHerePending(5)
        self.store([self.message(5, labels: ["counter:mention"])])
        self.fixture.transaction { transaction in
            transaction.setMessageCounterConfirmed(key, confirmed: true)
        }

        self.fixture.transaction { transaction in
            transaction.updateMessage(MessageId(peerId: peerId, namespace: PostboxFixture.messageNamespace, id: 5), update: { current in
                return .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: current.threadId, timestamp: current.timestamp, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "views", attributes: current.attributes, media: current.media))
            })
        }

        XCTAssertEqual(self.stats(key)?.confirmed, true)
    }

    func testAThreadClearUnconfirmsTheChatKey() {
        let threadKey = MessageCounterKey(peerId: self.peerId, threadId: 7, kind: .mention)
        let peerId = self.peerId
        self.reset(self.chatMentions, holeUpperBound: 100, count: 2)
        self.reset(threadKey, holeUpperBound: 100, count: 1)
        self.fixture.transaction { transaction in
            transaction.clearHistory(peerId, threadId: 7, minTimestamp: nil, maxTimestamp: nil, namespaces: .all, forEachMedia: nil)
        }
        XCTAssertEqual(self.stats(self.chatMentions)?.confirmed, false)
        XCTAssertEqual(self.stats(threadKey)?.count, 0)
    }

    /// Final review, Important 4: a deleted unstored id leaves a thread key that knew it as a member.
    func testAnUnstoredDeleteLeavesAThreadKeyThatHeldIt() {
        let threadKey = MessageCounterKey(peerId: self.peerId, threadId: 7, kind: .reaction)
        self.reset(threadKey, holeUpperBound: 0, count: 0)
        self.fixture.transaction { transaction in
            transaction.setUnstoredMessageCounterMembership(threadKey, id: 120, isMember: true)
        }
        XCTAssertEqual(self.stats(threadKey)?.count, 1)
        self.delete([120])
        XCTAssertEqual(self.stats(threadKey)?.count, 0)
        XCTAssertNil(self.stats(threadKey)?.lowest)
    }

    /// Plan 2a, Task 1: the reset's own top message, a non-member, was counted by the same answer: still confirmed.
    func testAResetsNonMemberAnswerStaysConfirmed() {
        let key = self.chatMentions
        let answer = self.message(100)
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 3, confirmed: true, answerMessageIds: [100])
            let _ = transaction.addMessages([answer], location: .Random)
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 3, knownMembers: 0, lowest: nil, confirmed: true))
    }

    /// Plan 2a, Task 1: a reset written after its answer's messages were stored (half the writers) learns them anyway.
    func testAResetAfterItsAnswerIsStoredLearnsTheAnswer() {
        let key = self.chatMentions
        let answer = self.message(100, labels: ["counter:mention"])
        self.fixture.transaction { transaction in
            let _ = transaction.addMessages([answer], location: .Random)
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 1, confirmed: true, answerMessageIds: [100])
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 100, confirmed: true))
    }

    private func holes(_ key: MessageCounterKey) -> [ClosedRange<MessageId.Id>] {
        return self.fixture.transaction { transaction in
            return transaction.getMessageCounterHoles(key)
        } ?? []
    }

    /// A reset written before its answer's messages are stored again (half TelegramCore's writers) learns the stale
    /// stored copy first. The answer's own copy, stored next in the same transaction, is what the count was taken with:
    /// it moves the membership, not the count, and the hole stays (the final review's issue 1: a read copy took the
    /// count to 0 and dropped the hole).
    func testAnAnswerReadSinceItsStaleCopyMovesNoCount() {
        let key = self.chatMentions
        self.store([self.message(100, labels: ["counter:mention"])])
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 1, confirmed: true, answerMessageIds: [100])
            let _ = transaction.addMessages([self.message(100, text: "read")], location: .Random)
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.holes(key), [1 ... 100])
    }

    /// The other way: the stale copy is no member, the answer's copy is one, counted once.
    func testAnAnswerThatBecameAMemberSinceItsStaleCopyIsCountedOnce() {
        let key = self.chatMentions
        self.store([self.message(100)])
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 2, confirmed: true, answerMessageIds: [100])
            let _ = transaction.addMessages([self.message(100, labels: ["counter:mention"], text: "mention")], location: .Random)
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 2, knownMembers: 1, lowest: 100, confirmed: true))
        XCTAssertEqual(self.holes(key), [1 ... 100])
    }

    func testAMessageOfOtherKindsMovesOnlyThoseKeys() {
        let reactions = MessageCounterKey(peerId: self.peerId, threadId: nil, kind: .reaction)
        self.reset(self.chatMentions, holeUpperBound: 100, count: 2)
        self.reset(reactions, holeUpperBound: 100, count: 1)
        self.store([self.message(120, labels: ["counter:reaction"])])
        XCTAssertEqual(self.stats(reactions)?.count, 2)
        XCTAssertEqual(self.stats(self.chatMentions)?.count, 2)
    }
}
