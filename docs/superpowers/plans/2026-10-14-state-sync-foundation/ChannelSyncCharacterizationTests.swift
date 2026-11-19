import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Channel synchronization (gap polls, unknown channel state, resets during getDifference, view polls),
/// pinned as it behaves at 171825ce49.
final class ChannelSyncCharacterizationTests: StateSyncTestCase {
    /// Control for G1 and Q5. An in-order post for a channel whose state is known is stored with no request.
    func testInOrderChannelPushIsStored() {
        let channel = self.seedChannel(300, pts: 50, storedMessageId: 10)
        self.launchIdle()

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 11, channelId: 300, date: self.baseDate + 2), pts: 51)
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 11)))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 51)
    }

    /// Flow 8. A channel pts gap in a pushed batch is filled by one getChannelDifference inside the batch's
    /// operation; the result is replayed with verification.
    func testChannelPtsGapPollsChannelDifference() {
        let channel = self.seedChannel(300, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 52, newMessages: [
            StateSyncApi.channelPost(id: 11, channelId: 300, date: self.baseDate + 2),
            StateSyncApi.channelPost(id: 12, channelId: 300, date: self.baseDate + 2)
        ])))

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 12, channelId: 300, date: self.baseDate + 2), pts: 52)
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference])
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 11)))
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 12)))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 52)
        XCTAssertEqual(self.fixture.channelState(channel)?.synchronizedUntilMessageId, 12)
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// Flow 9, pins G1. An update for a member channel that has a stored message but no ChannelState is
    /// dropped, and no poll is scheduled: `channelsToPoll[peerId] = nil` on a `[PeerId: Int32?]` removes
    /// the key instead of adding one.
    func testUpdateForChannelWithoutStateIsDroppedWithoutPoll() {
        let channel = self.seedChannel(301, pts: nil, storedMessageId: 10)
        self.launchIdle()

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 11, channelId: 301, date: self.baseDate + 2), pts: 51)
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertNil(self.fixture.message(self.messageId(channel, 11)))
        XCTAssertNil(self.fixture.channelState(channel))
    }

    /// Flow 10, C1 shape, and Q12 (found while planning). An updateChannelTooLong inside a difference starts
    /// an asynchronous channel reset (one messages.getPeerDialogs per channel, an invalidated-channel
    /// record persisted first). The difference completes without it; isUpdating stays true until the reset
    /// is replayed, unverified, after which the record is cleared.
    ///
    /// Q12: that replay queues its events without starting the queue. With the queue otherwise idle,
    /// nothing runs, and a later operation waits too, until the second push afterwards: the first push
    /// appends an update batch (not started, the queue is not empty), the second merges into it, and the
    /// merge path calls startFirstOperation.
    func testChannelTooLongInDifferenceResetsChannelAfterTheDifference() {
        // The typing pushes at the end need a known user.
        self.seedUserChat(200)
        let channel = self.seedChannel(302, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 302, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .hold)
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        // The difference itself completes while the reset is held.
        self.drainOperationQueue()
        XCTAssertEqual(self.fixture.accountState()?.state?.date, self.baseDate + 1)
        XCTAssertEqual(self.isUpdating.values, [true])
        self.fixture.eventually {
            return self.fixture.accountState()?.invalidatedChannels.map { $0.peerId } == [channel]
        }

        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(302), topMessage: 15, pts: 60)],
            messages: [StateSyncApi.channelPost(id: 15, channelId: 302, date: self.baseDate + 3)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        ))))

        self.isUpdating.wait { $0 == [true, false] }
        self.significantUpdates.wait { $0.count == 1 }
        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getPeerDialogs])
        XCTAssertEqual(self.fixture.accountState()?.invalidatedChannels.count, 0)
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 15)))
        let channelState = self.fixture.channelState(channel)
        XCTAssertEqual(channelState?.pts, 60)
        XCTAssertEqual(channelState?.invalidatedPts, 60)
        XCTAssertEqual(channelState?.synchronizedUntilMessageId, 15)

        // Q12: a barrier added now does not run, and the reset's post is not notified.
        let barrier = self.fixture.observe(self.stateManager.addCustomOperation(Signal<Void, NoError>.single(Void())))
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertTrue(barrier.values.isEmpty, "Q12 no longer reproduces: the queue ran by itself")
        XCTAssertFalse(self.notifiedMessageIds().joined().contains(self.messageId(channel, 15)))

        self.server.push(StateSyncApi.updateShort(StateSyncApi.updateUserTyping(userId: 200), date: self.baseDate + 4))
        self.server.push(StateSyncApi.updateShort(StateSyncApi.updateUserTyping(userId: 200), date: self.baseDate + 4))
        barrier.wait { $0.count == 1 }
        self.waitForNotification(of: self.messageId(channel, 15))
    }

    /// Flow 11, pins C2. A view poll (pollChannelOnce, which keepPollingChannel restarts every `timeout`
    /// seconds) requests the reply target of a new post and then replays the state from BEFORE that
    /// resolution, so the fetched target is never stored. The target is requested although the snapshot
    /// could have known it (initialStoredMessages is empty in this path).
    func testViewPollDropsFetchedReplyTarget() {
        let channel = self.seedChannel(303, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 51, newMessages: [
            StateSyncApi.channelPost(id: 11, channelId: 303, date: self.baseDate + 2, replyToMessageId: 6)
        ])))
        self.server.on(Name.channelsGetMessages, .result(StateSyncApi.channelMessages(pts: 51, [
            StateSyncApi.channelPost(id: 6, channelId: 303, date: self.baseDate - 100)
        ])))

        let timeout = self.fixture.wait(pollChannelOnce(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, peerId: channel, stateManager: self.stateManager, delayCompletion: false))
        self.drainOperationQueue()

        XCTAssertEqual(timeout, 30)
        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference, Name.channelsGetMessages])
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 11)))
        // C2: fetched, then dropped.
        XCTAssertNil(self.fixture.message(self.messageId(channel, 6)))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 51)
    }
}
