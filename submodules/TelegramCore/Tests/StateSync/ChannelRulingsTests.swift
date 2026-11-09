import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The Lean sync core M3 plan's channel rulings (decision 3), one test each on both targets: on `TelegramCoreTests`
/// the test pins today's behaviour (the defect the ruling removes), on `TelegramCoreTestsLeanSyncCore` the ruling.
/// Decision 7 (a reset writes `invalidatedPts` at the dialog's pts, as `resetChannels` does) is pinned on both paths by
/// `ChannelSyncCharacterizationTests.testChannelTooLongInDifferenceResetsChannelAfterTheDifference` and
/// `LeanSyncCoreChannelTests`.
final class ChannelRulingsTests: StateSyncTestCase {
    private var corePath: Bool {
        return StateSyncFixture.useLeanSyncCore
    }

    private func post(_ id: Int32, channel: Int64, pts: Int32) -> Api.Updates {
        return StateSyncApi.updates([
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: id, channelId: channel, date: self.baseDate + 2), pts: pts)
        ], date: self.baseDate + 2, seq: 0)
    }

    private func dialogs(channel: Int64, top: Int32, pts: Int32) -> Api.messages.PeerDialogs {
        return StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(channel), topMessage: top, pts: pts)],
            messages: [StateSyncApi.channelPost(id: top, channelId: channel, date: self.baseDate + 3)],
            chats: [StateSyncApi.broadcastChannel(id: channel, title: "C\(channel)")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )
    }

    private func count(_ name: String) -> Int {
        return self.server.requestNames.filter { $0 == name }.count
    }

    /// Ruling: a failing (here unanswered) channel poll holds neither the account's queue nor another channel. Today a
    /// pushed batch polls its gapped channel inside the batch, and every later push waits behind it.
    func testAStalledChannelPollHoldsNeitherTheAccountNorAnotherChannel() {
        let user = self.seedUserChat(200)
        let stalled = self.seedChannel(320, pts: 50, storedMessageId: 10)
        let other = self.seedChannel(321, pts: 70, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .hold)

        self.server.push(self.post(12, channel: 320, pts: 52))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewMessage(self.incomingMessage(101, from: 200), pts: 101)
        ], date: self.baseDate + 2, seq: 0))
        self.server.push(self.post(11, channel: 321, pts: 71))

        if self.corePath {
            self.fixture.eventually {
                return self.fixture.message(self.messageId(user, 101)) != nil && self.fixture.message(self.messageId(other, 11)) != nil
            }
            XCTAssertEqual(self.fixture.channelState(other)?.pts, 71)
        } else {
            Thread.sleep(forTimeInterval: 1.0)
            XCTAssertNil(self.fixture.message(self.messageId(user, 101)), "the account's push waits behind the channel's poll")
            XCTAssertNil(self.fixture.message(self.messageId(other, 11)), "another channel's push waits behind it")
        }

        XCTAssertTrue(self.server.release(Name.getChannelDifference, with: .result(StateSyncApi.channelDifference(pts: 52, newMessages: [
            StateSyncApi.channelPost(id: 11, channelId: 320, date: self.baseDate + 1),
            StateSyncApi.channelPost(id: 12, channelId: 320, date: self.baseDate + 2)
        ]))))
        self.drainOperationQueue()
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 101)))
        XCTAssertNotNil(self.fixture.message(self.messageId(other, 11)))
        XCTAssertEqual(self.fixture.channelState(stalled)?.pts, 52)
    }

    /// Ruling: a channel reset that fails is retried until it commits, and the channel stays owed
    /// (`invalidatedChannels`) until then. Today the coordinator takes the failure as an empty answer: the channel is
    /// not reset and its record is cleared anyway (C6, "we never abandon syncing").
    func testAFailedChannelResetIsRetriedAndStaysOwed() {
        let channel = self.seedChannel(322, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 322, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 322, title: "C322")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.on(Name.getPeerDialogs, .result(self.dialogs(channel: 322, top: 15, pts: 60)))
        self.fixture.resetStateManager()

        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        if self.corePath {
            XCTAssertEqual(self.count(Name.getPeerDialogs), 2)
            XCTAssertEqual(self.fixture.channelState(channel)?.pts, 60)
            XCTAssertNotNil(self.fixture.message(self.messageId(channel, 15)))
        } else {
            XCTAssertEqual(self.count(Name.getPeerDialogs), 1)
            XCTAssertEqual(self.fixture.channelState(channel)?.pts, 50, "the failed reset was taken as done")
        }
        XCTAssertEqual(self.fixture.accountState()?.invalidatedChannels.count, 0)
    }

    /// Ruling (C4): a partial channel difference (`final` unset) is continued from the pts it reached. Today the
    /// flag is not read: the rest waits for the next reason to poll.
    func testAPartialChannelDifferenceIsContinued() {
        let channel = self.seedChannel(323, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 52, isFinal: false, newMessages: [
            StateSyncApi.channelPost(id: 11, channelId: 323, date: self.baseDate + 1),
            StateSyncApi.channelPost(id: 12, channelId: 323, date: self.baseDate + 1)
        ])))
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 54, newMessages: [
            StateSyncApi.channelPost(id: 13, channelId: 323, date: self.baseDate + 2),
            StateSyncApi.channelPost(id: 14, channelId: 323, date: self.baseDate + 2)
        ])))

        self.server.push(self.post(14, channel: 323, pts: 54))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        self.drainOperationQueue()

        if self.corePath {
            XCTAssertEqual(self.count(Name.getChannelDifference), 2)
            XCTAssertEqual(self.fixture.channelState(channel)?.pts, 54)
            XCTAssertNotNil(self.fixture.message(self.messageId(channel, 13)))
        } else {
            XCTAssertEqual(self.count(Name.getChannelDifference), 1)
            XCTAssertEqual(self.fixture.channelState(channel)?.pts, 52)
            XCTAssertNil(self.fixture.message(self.messageId(channel, 13)))
        }
    }

    /// Ruling (spec 7): CHANNEL_PRIVATE excludes the channel. A later difference naming it too long does not reset it,
    /// and what the store holds of it stays. Today nothing is excluded: the channel is reset again (and the reset's
    /// failure is swallowed).
    func testAPrivateChannelIsExcludedFromLaterResets() {
        let channel = self.seedChannel(324, pts: 50, storedMessageId: 10)
        self.launchIdle()
        let isUpdatingAtLaunch = self.isUpdating.values.count
        self.server.always(Name.getChannelDifference, { _ in .error(code: 400, text: "CHANNEL_PRIVATE") })
        self.server.always(Name.getPeerDialogs, { _ in .error(code: 400, text: "CHANNEL_PRIVATE") })
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 324, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 324, title: "C324")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )) })

        self.server.push(self.post(12, channel: 324, pts: 52))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        self.drainOperationQueue()
        if !self.corePath {
            // On the old path the poll's CHANNEL_PRIVATE starts a getDifference, whose too-long answer resets the
            // channel. A cycle with channel resets ends outside the operation queue (`ChannelResetCoordinator`), so the
            // drain does not wait for it: the reset below would land inside it.
            XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
            self.isUpdating.wait { $0.count > isUpdatingAtLaunch && $0.last == false }
        }
        let resetsBefore = self.count(Name.getPeerDialogs)
        let isUpdatingBefore = self.isUpdating.values.count
        self.fixture.resetStateManager()
        self.drainOperationQueue()
        self.isUpdating.wait { $0.count > isUpdatingBefore && $0.last == false }

        if self.corePath {
            XCTAssertEqual(self.count(Name.getPeerDialogs), resetsBefore, "an excluded channel was reset: \(self.server.requestNames)")
        } else {
            XCTAssertGreaterThan(self.count(Name.getPeerDialogs), resetsBefore)
        }
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 10)), "the store keeps what it held")
    }

    /// Ruling: every channel write is guarded by its own channel's state only. Another writer moving the channel while
    /// its poll runs rejects that channel's write, which polls again; the account's update pushed with it is applied.
    /// Today the batch replays the account's part and the channel's poll together, verified against one snapshot:
    /// the moved channel rejects the whole batch, and a getDifference follows.
    func testAMovedChannelRejectsOnlyItsOwnWrite() {
        let user = self.seedUserChat(200)
        let channel = self.seedChannel(325, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .hold)
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)) })

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewMessage(self.incomingMessage(101, from: 200), pts: 101),
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 12, channelId: 325, date: self.baseDate + 2), pts: 52)
        ], date: self.baseDate + 2, seq: 0))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        // Another writer (a chat-list fill, decision 4) moves the channel while its poll runs.
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 51, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        }
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifference(pts: 52, newMessages: [
            StateSyncApi.channelPost(id: 12, channelId: 325, date: self.baseDate + 2)
        ])) })
        XCTAssertTrue(self.server.release(Name.getChannelDifference, with: .result(StateSyncApi.channelDifference(pts: 52, newMessages: [
            StateSyncApi.channelPost(id: 11, channelId: 325, date: self.baseDate + 1),
            StateSyncApi.channelPost(id: 12, channelId: 325, date: self.baseDate + 2)
        ]))))
        self.drainOperationQueue()

        if self.corePath {
            XCTAssertNotNil(self.fixture.message(self.messageId(user, 101)))
            XCTAssertEqual(self.count(Name.getDifference), 1, "the account's part was rejected: \(self.server.requestNames)")
            XCTAssertEqual(self.count(Name.getChannelDifference), 2, "the rejected channel polls again")
            XCTAssertEqual(self.fixture.channelState(channel)?.pts, 52)
        } else {
            XCTAssertGreaterThan(self.count(Name.getDifference), 1, "the batch was rejected and polled")
        }
    }

    /// Ruling (C8): `channelDifferenceTooLong` without a dialog pts polls again. Today `pollChannel` asserts on it,
    /// which a DEBUG test process cannot survive: the old path is not run.
    func testATooLongAnswerWithoutAPtsPollsAgain() throws {
        try XCTSkipUnless(self.corePath, "the old path asserts on a too-long answer without a dialog pts (C8)")
        let channel = self.seedChannel(326, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceTooLong(
            dialog: StateSyncApi.dialog(peer: StateSyncApi.peerChannel(326), topMessage: 20, pts: nil),
            chats: [StateSyncApi.broadcastChannel(id: 326, title: "C326")]
        )))
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 52, newMessages: [
            StateSyncApi.channelPost(id: 11, channelId: 326, date: self.baseDate + 1),
            StateSyncApi.channelPost(id: 12, channelId: 326, date: self.baseDate + 2)
        ])))

        self.server.push(self.post(12, channel: 326, pts: 52))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference, count: 2))
        self.drainOperationQueue()

        XCTAssertEqual(self.count(Name.getChannelDifference), 2)
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 52)
    }
}
