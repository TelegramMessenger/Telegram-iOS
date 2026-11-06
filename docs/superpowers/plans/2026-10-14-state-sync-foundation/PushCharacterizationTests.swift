import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Pushed update batches (`collectUpdateGroups` / `processUpdateGroups`), pinned as they behave at
/// 171825ce49.
final class PushCharacterizationTests: StateSyncTestCase {
    /// Flow 4. An in-order pts push is applied with no request; pts advances, date stays.
    func testInOrderPushIsAppliedWithoutRequests() {
        let user = self.seedUserChat(200)
        self.launchIdle()

        self.server.push(StateSyncApi.updateShortMessage(id: 101, userId: 200, pts: 101, date: self.baseDate + 2))
        self.waitForNotification(of: self.messageId(user, 101))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 101)))
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 101, qts: 5, date: self.baseDate + 1, seq: 10))
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// Flow 5, part 1. With a pts hole in a batch the in-order prefix is applied and dispatched; after the
    /// gap wait a getDifference runs from the prefix's pts. The update after the hole is not kept: only the
    /// difference brings it.
    func testCommonPtsHoleAppliesPrefixThenPollsAfterGapWait() {
        let user = self.seedUserChat(200)
        self.launchIdle()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(103, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")],
            state: StateSyncApi.state(pts: 103, qts: 5, date: self.baseDate + 3, seq: 10)
        )))

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewMessage(self.incomingMessage(101, from: 200), pts: 101),
            StateSyncApi.updateNewMessage(self.incomingMessage(103, from: 200), pts: 103)
        ], date: self.baseDate + 2, seq: 0))

        self.isUpdating.wait { $0 == [true, false, true, false] }
        self.waitForNotification(of: self.messageId(user, 103))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(1, pts: 101, date: self.baseDate + 1, qts: 5)
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 101)))
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 103)))
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 103)
        XCTAssertEqual(self.notifiedMessageIds(), [[self.messageId(user, 101)], [self.messageId(user, 103)]])
    }

    /// Flow 5, part 2, pins Q5. Update groups that arrive while the gap wait is the last queued operation
    /// are merged into it and dropped when it times out into a getDifference. Here: an in-order post for a
    /// channel whose state is known, which outside the wait is stored with no request
    /// (ChannelSyncCharacterizationTests.testInOrderChannelPushIsStored).
    func testGroupsArrivingDuringGapWaitAreDropped() {
        let user = self.seedUserChat(200)
        let channel = self.seedChannel(300, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 10)))

        // processEvents for the prefix runs after the gap wait was queued behind it; its notification is
        // delivered on the manager's queue, where pushInline's groups join the queue at once.
        let prefixId = self.messageId(user, 101)
        let pushedIntoGap = Atomic<Bool>(value: false)
        let server: ScriptedServer = self.server
        let channelPost = StateSyncApi.updates([
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 11, channelId: 300, date: self.baseDate + 2), pts: 51)
        ], date: self.baseDate + 2, seq: 0)
        let trigger = self.stateManager.notificationMessages.start(next: { batch in
            let isPrefix = batch.contains(where: { entry in entry.0.contains(where: { $0.id == prefixId }) })
            if isPrefix && !pushedIntoGap.swap(true) {
                server.pushInline(channelPost)
            }
        })
        defer {
            trigger.dispose()
        }

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewMessage(self.incomingMessage(101, from: 200), pts: 101),
            StateSyncApi.updateNewMessage(self.incomingMessage(103, from: 200), pts: 103)
        ], date: self.baseDate + 2, seq: 0))

        self.isUpdating.wait { $0 == [true, false, true, false] }
        self.drainOperationQueue()

        XCTAssertTrue(pushedIntoGap.with { $0 })
        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        // Q5: the post is gone, and nothing asks the channel for it.
        XCTAssertNil(self.fixture.message(self.messageId(channel, 11)))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 50)
    }

    /// Flow 6, pins G2 (qts). An exact duplicate of the last applied qts update is classified as a hole,
    /// which costs the gap wait and a getDifference.
    func testQtsDuplicateIsTreatedAsAHole() {
        self.launchIdle(state: self.state(pts: 100, qts: 5))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 10)))

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewEncryptedMessage(chatId: 1, randomId: 1, date: self.baseDate + 2, qts: 5)
        ], date: self.baseDate + 2, seq: 0))

        self.isUpdating.wait { $0 == [true, false, true, false] }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(1, pts: 100, date: self.baseDate + 1, qts: 5)
    }

    /// Flow 6, seq variant, pins G2 (updatesCombined). An in-order updatesCombined (seq_start == local + 1)
    /// is encoded as range (seq, seq - seqStart) and classified as a hole.
    func testInOrderUpdatesCombinedIsTreatedAsAHole() {
        self.seedUserChat(200)
        self.launchIdle(state: self.state(pts: 100, seq: 10))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 11)))

        self.server.push(StateSyncApi.updatesCombined([StateSyncApi.updateUserTyping(userId: 200)], date: self.baseDate + 2, seqStart: 11, seq: 11))

        self.isUpdating.wait { $0 == [true, false, true, false] }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
    }

    /// Flow 7, pins Q4. A session reset in the same batch as a real update: the batch is applied and
    /// committed, then a getDifference is forced, and the batch's events are never dispatched (the
    /// difference does not bring them again, pts already moved).
    func testResetInBatchCommitsButDropsEvents() {
        let user = self.seedUserChat(200)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))

        // Both land in one batch behind the running poll.
        self.server.push(StateSyncApi.updateShortMessage(id: 101, userId: 200, pts: 101, date: self.baseDate + 2))
        self.server.pushSessionReset()
        self.server.flush()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 10)))
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))

        self.isUpdating.wait { $0 == [true, false, true, false] }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference])
        self.assertGetDifference(1, pts: 101, date: self.baseDate + 1, qts: 5)
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 101)))
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 101)
        // Q4: stored, never notified.
        XCTAssertTrue(self.notifications.values.isEmpty)
    }
}
