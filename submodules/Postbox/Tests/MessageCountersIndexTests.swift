import Foundation
import XCTest
@testable import Postbox

/// The counter index (unread mentions, reactions, poll votes): per key, the ids the server counts, holes of unknown
/// membership and stats, set through the transaction API. The rules are the spec's
/// (`docs/superpowers/specs/2026-11-10-unread-counters-design.md`, "Maintenance by the message table").
final class MessageCountersIndexTests: XCTestCase {
    private var fixture: PostboxFixture!
    private let key = MessageCounterKey(peerId: MessageHistoryTableFixture.peerId(1), threadId: nil, kind: .mention)

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "MessageCountersIndexTests")
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private func stats(_ key: MessageCounterKey) -> MessageCounterStats? {
        return self.fixture.transaction { transaction in
            return transaction.getMessageCounterStats(key)
        } ?? nil
    }

    private func holes(_ key: MessageCounterKey) -> [ClosedRange<MessageId.Id>] {
        return self.fixture.transaction { transaction in
            return transaction.getMessageCounterHoles(key)
        } ?? []
    }

    private func reset(holeUpperBound: MessageId.Id, count: Int32, answerMessageIds: [MessageId.Id] = []) {
        let key = self.key
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: holeUpperBound, count: count, confirmed: true, answerMessageIds: answerMessageIds)
        }
    }

    private func setMember(_ id: MessageId.Id, _ isMember: Bool) {
        let key = self.key
        self.fixture.transaction { transaction in
            transaction.setUnstoredMessageCounterMembership(key, id: id, isMember: isMember)
        }
    }

    private func changeMark() -> Int64 {
        return self.fixture.transaction { transaction in transaction.messageCounterChangeMark() } ?? -1
    }

    private func changed(_ key: MessageCounterKey, since mark: Int64) -> Bool {
        return self.fixture.transaction { transaction in transaction.messageCounterChanged(key, since: mark) } ?? false
    }

    /// Every key with stats that a filter takes, of every peer, a key written in the same transaction among them (a rule
    /// that forgets keys it cannot attribute reads them all; unread counters, "confirmed means exact").
    func testKeysWhereListsEveryKeyWithStatsTheFilterTakes() {
        let other = MessageCounterKey(peerId: MessageHistoryTableFixture.peerId(2), threadId: nil, kind: .reaction)
        let thread = MessageCounterKey(peerId: MessageHistoryTableFixture.peerId(2), threadId: 7, kind: .pollVote)
        let key = self.key
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 10, count: 1, confirmed: true, answerMessageIds: [])
            transaction.resetMessageCounter(other, holeUpperBound: 0, count: 0, confirmed: true, answerMessageIds: [])
        }
        let listed = self.fixture.transaction { transaction -> Set<MessageCounterKey> in
            transaction.resetMessageCounter(thread, holeUpperBound: 5, count: 2, confirmed: false, answerMessageIds: [])
            return Set(transaction.getMessageCounterKeys(where: { _ in true }))
        } ?? []
        XCTAssertEqual(listed, [key, other, thread])

        let reactions = self.fixture.transaction { transaction -> [MessageCounterKey] in
            return transaction.getMessageCounterKeys(where: { $0.kind == .reaction })
        } ?? []
        XCTAssertEqual(reactions, [other])
    }

    /// A write noted ahead of the store takes the key's version as its transaction commits: a reset counting nothing drops
    /// its holes at the commit, which is part of the write, not a move after it. The key is taken once it moves later; a
    /// note whose store caught up first is dropped and never taken (unread counters, "confirmed means exact", D5).
    func testAWriteAheadIsTakenWhenItsKeyMovesBeforeCatchingUp() {
        let key = self.key
        let other = MessageCounterKey(peerId: MessageHistoryTableFixture.peerId(2), threadId: nil, kind: .reaction)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 10, count: 0, confirmed: true, answerMessageIds: [])
            transaction.resetMessageCounter(other, holeUpperBound: 10, count: 1, confirmed: true, answerMessageIds: [])
            transaction.noteMessageCounterWriteAhead(key, answerPts: 55)
            transaction.noteMessageCounterWriteAhead(other, answerPts: 55)
        }
        let unmoved = self.fixture.transaction { transaction -> [MessageCounterKey] in
            return transaction.takeMessageCounterKeysMovedBeforeCatchingUp(caughtUp: { k, _ in k == other })
        } ?? []
        let moved = self.fixture.transaction { transaction -> [MessageCounterKey] in
            transaction.setUnstoredMessageCounterMembership(key, id: 12, isMember: true)
            transaction.setUnstoredMessageCounterMembership(other, id: 12, isMember: true)
            return transaction.takeMessageCounterKeysMovedBeforeCatchingUp(caughtUp: { _, _ in false })
        } ?? []
        XCTAssertEqual(unmoved, [], "a key that did not move after its write's commit was taken")
        XCTAssertEqual(moved, [key], "the moved key was not taken, or the caught-up note was")
    }

    /// A page takes the mark when its request goes out: a change of a key after it is seen, another key's is not.
    func testAChangeAfterTheMarkIsSeen() {
        let other = MessageCounterKey(peerId: MessageHistoryTableFixture.peerId(2), threadId: nil, kind: .mention)
        self.reset(holeUpperBound: 100, count: 3)
        let mark = self.changeMark()
        XCTAssertFalse(self.changed(self.key, since: mark))
        self.setMember(120, true)
        XCTAssertTrue(self.changed(self.key, since: mark))
        XCTAssertFalse(self.changed(other, since: mark))
        XCTAssertFalse(self.changed(self.key, since: self.changeMark()))
    }

    /// A read acknowledged by the server (`touchMessageCounter`) moves the key's version and is seen as a change, its
    /// stats as they were: an answer taken before it is raced.
    func testATouchMovesTheVersionOnly() {
        self.reset(holeUpperBound: 100, count: 3)
        let key = self.key
        let before = self.fixture.transaction { transaction in transaction.getMessageCounterVersion(key) } ?? nil
        let statsBefore = self.stats(key)
        let mark = self.changeMark()
        self.fixture.transaction { transaction in
            transaction.touchMessageCounter(key)
        }
        let after = self.fixture.transaction { transaction in transaction.getMessageCounterVersion(key) } ?? nil
        XCTAssertNotEqual(before, after)
        XCTAssertEqual(self.stats(key), statsBefore)
        XCTAssertEqual(self.holes(key), [1 ... 100])
        XCTAssertTrue(self.changed(key, since: mark))
    }

    /// A change in the transaction that checks is the checker's own (a page stores its top messages before it writes
    /// its counts): not seen until that transaction commits.
    func testAChangeInTheCheckingTransactionIsNotSeen() {
        self.reset(holeUpperBound: 100, count: 3)
        let mark = self.changeMark()
        let key = self.key
        let seenInside = self.fixture.transaction { transaction -> Bool in
            transaction.setUnstoredMessageCounterMembership(key, id: 120, isMember: true)
            return transaction.messageCounterChanged(key, since: mark)
        } ?? true
        XCTAssertFalse(seenInside)
        XCTAssertTrue(self.changed(self.key, since: mark))
    }

    /// A confirmation changes no membership or count: not a change.
    func testConfirmationIsNoChange() {
        self.reset(holeUpperBound: 100, count: 3)
        let mark = self.changeMark()
        let key = self.key
        self.fixture.transaction { transaction in
            transaction.setMessageCounterConfirmed(key, confirmed: false)
        }
        XCTAssertFalse(self.changed(self.key, since: mark))
    }

    /// Plan 2a, Task 1: the version moves with membership and count, not with confirmation (a confirmation request
    /// compares it to tell a raced answer).
    func testTheVersionMovesWithMembershipNotConfirmation() {
        let key = self.key
        self.reset(holeUpperBound: 100, count: 3)
        let afterReset = self.fixture.transaction { transaction in transaction.getMessageCounterVersion(key) } ?? nil
        self.setMember(120, true)
        let afterMember = self.fixture.transaction { transaction in transaction.getMessageCounterVersion(key) } ?? nil
        self.fixture.transaction { transaction in
            transaction.setMessageCounterConfirmed(key, confirmed: false)
        }
        let afterConfirm = self.fixture.transaction { transaction in transaction.getMessageCounterVersion(key) } ?? nil
        XCTAssertNotNil(afterReset)
        XCTAssertNotEqual(afterMember, afterReset)
        XCTAssertEqual(afterConfirm, afterMember)
    }

    func testAKeyWithoutStatsIgnoresEvents() {
        self.setMember(5, true)
        XCTAssertNil(self.stats(self.key))
    }

    func testAResetMakesOneHoleAndTheCount() {
        self.reset(holeUpperBound: 100, count: 3)
        XCTAssertEqual(self.stats(self.key), MessageCounterStats(count: 3, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.holes(self.key), [1 ... 100])
    }

    func testAnUnknownIdLearnedAsAMemberKeepsTheCountAndUnconfirms() {
        self.reset(holeUpperBound: 100, count: 3)
        self.setMember(50, true)
        XCTAssertEqual(self.stats(self.key), MessageCounterStats(count: 3, knownMembers: 1, lowest: 50, confirmed: false))
    }

    func testAMemberAboveTheHoleCountsOne() {
        self.reset(holeUpperBound: 100, count: 3)
        self.setMember(120, true)
        XCTAssertEqual(self.stats(self.key), MessageCounterStats(count: 4, knownMembers: 1, lowest: 120, confirmed: true))
    }

    func testAMemberThatStopsCountsMinusOne() {
        self.reset(holeUpperBound: 100, count: 3)
        self.setMember(120, true)
        self.setMember(120, false)
        XCTAssertEqual(self.stats(self.key)?.count, 3)
        XCTAssertNil(self.stats(self.key)?.lowest)
    }

    func testAnUnknownNonMemberInAHoleWithCountedMembersUnconfirms() {
        self.reset(holeUpperBound: 100, count: 3)
        self.setMember(60, false)
        XCTAssertEqual(self.stats(self.key)?.confirmed, false)
        XCTAssertEqual(self.stats(self.key)?.count, 3)
    }

    func testAnUnknownNonMemberInAHoleWithNothingUncountedStaysConfirmed() {
        let key = self.key
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 100, count: 1, confirmed: true, answerMessageIds: [90])
            transaction.setUnstoredMessageCounterMembership(key, id: 90, isMember: true)
        }
        self.setMember(60, false)
        XCTAssertEqual(self.stats(self.key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 90, confirmed: true))
    }

    func testRemovingTheLowestMemberMovesLowest() {
        self.reset(holeUpperBound: 0, count: 0)
        self.setMember(10, true)
        self.setMember(20, true)
        self.setMember(30, true)
        self.setMember(10, false)
        XCTAssertEqual(self.stats(self.key)?.lowest, 20)
        XCTAssertEqual(self.stats(self.key)?.count, 2)
    }

    func testFillingTheLastHoleMakesTheCountExact() {
        self.reset(holeUpperBound: 100, count: 5)
        self.setMember(40, true)
        let key = self.key
        self.fixture.transaction { transaction in
            transaction.fillMessageCounterHole(key, range: 1 ... 100, memberIds: [40], count: nil)
        }
        XCTAssertEqual(self.holes(self.key), [])
        XCTAssertEqual(self.stats(self.key)?.count, 1)
        XCTAssertEqual(self.stats(self.key)?.knownMembers, 1)
    }

    func testAFillWithACountConfirms() {
        self.reset(holeUpperBound: 100, count: 5)
        self.setMember(40, true)
        let key = self.key
        self.fixture.transaction { transaction in
            transaction.fillMessageCounterHole(key, range: 30 ... 100, memberIds: [40], count: 4)
        }
        XCTAssertEqual(self.holes(self.key), [1 ... 29])
        XCTAssertEqual(self.stats(self.key), MessageCounterStats(count: 4, knownMembers: 1, lowest: 40, confirmed: true))
    }

    func testAFillCountBelowTheKnownMembersUnconfirms() {
        self.reset(holeUpperBound: 0, count: 0)
        self.setMember(10, true)
        self.setMember(20, true)
        let key = self.key
        self.fixture.transaction { transaction in
            transaction.fillMessageCounterHole(key, range: 1 ... 5, memberIds: [], count: 1)
        }
        XCTAssertEqual(self.stats(self.key)?.confirmed, false)
        XCTAssertEqual(self.stats(self.key)?.knownMembers, 2)
    }
}
