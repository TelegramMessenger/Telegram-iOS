import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Layer 234's `last_msg_id`/`last_msg_date` on `updateChannelTooLong`: the dialog of a channel waiting for its poll or
/// reset is sorted at the date of the message the update stands for, and goes back to its join date once the channel's
/// messages are stored. The tests of the raised date are the old path's and skip on the core path, which keeps the date
/// in memory for its first page and writes none of it (since layer 238 its app stores the message the update carries
/// instead, LeanSyncCorePriorityTests); the others run on every path, the last one layer 238's carried message naming
/// an unknown peer.
final class ChannelTooLongLastMessageTests: StateSyncTestCase {
    private func chatListIndex(_ peerId: PeerId) -> MessageIndex? {
        return self.fixture.transaction { transaction -> MessageIndex? in
            return transaction.getPeerChatListIndex(peerId)?.1.messageIndex
        } ?? nil
    }

    private func minTimestamp(_ peerId: PeerId) -> Int32? {
        return self.fixture.transaction { transaction -> Int32? in
            if case let .ifHasMessagesOrOneOf(_, _, minTimestamp) = transaction.getPeerChatListInclusion(peerId) {
                return minTimestamp
            }
            return nil
        } ?? nil
    }

    /// In a difference the channel is reset after the difference is replayed; until then the dialog sits at the
    /// date of the skipped message, and the reset that stores it puts the join date back.
    func testDifferenceSortsTheDialogAtTheLastMessageUntilTheResetStoresIt() throws {
        try XCTSkipIf(StateSyncFixture.useLeanSyncCore, "the core path ranks the channel by its in-memory top (syncCoreChannelTooLongTops) and writes nothing")
        let channel = self.seedChannel(302, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 302, pts: 60, top: (id: 15, date: self.baseDate + 3))],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .hold)
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        self.drainOperationQueue()
        XCTAssertEqual(self.chatListIndex(channel)?.timestamp, self.baseDate + 3)
        XCTAssertEqual(self.chatListIndex(channel)?.id.id, 0, "no message is stored for the skipped post yet")
        XCTAssertEqual(self.minTimestamp(channel), self.baseDate + 3)

        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(302), topMessage: 15, pts: 60)],
            messages: [StateSyncApi.channelPost(id: 15, channelId: 302, date: self.baseDate + 3)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        ))))

        self.isUpdating.wait { $0 == [true, false] }
        XCTAssertEqual(self.chatListIndex(channel)?.id, self.messageId(channel, 15))
        XCTAssertEqual(self.minTimestamp(channel), 1, "back to the join date the difference's channel carries")
    }

    /// A pushed update is polled before its batch is replayed, so nothing is raised: the stored post orders the dialog
    /// and the minimum timestamp ends where it started.
    func testPushedUpdateLeavesTheJoinDateOnceThePollStoresThePost() {
        let channel = self.seedChannel(300, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 52, newMessages: [
            StateSyncApi.channelPost(id: 11, channelId: 300, date: self.baseDate + 2),
            StateSyncApi.channelPost(id: 12, channelId: 300, date: self.baseDate + 2)
        ])))

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateChannelTooLong(channelId: 300, pts: 52, top: (id: 12, date: self.baseDate + 2))
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference])
        XCTAssertEqual(self.chatListIndex(channel)?.id, self.messageId(channel, 12))
        XCTAssertEqual(self.minTimestamp(channel), 0)
    }

    /// A reset that gets no answer still puts the join date back, so a dialog is never left sorted at a date no stored
    /// message has.
    func testFailedResetStillRestoresTheJoinDate() throws {
        try XCTSkipIf(StateSyncFixture.useLeanSyncCore, "the core path ranks the channel by its in-memory top (syncCoreChannelTooLongTops) and writes nothing")
        let channel = self.seedChannel(302, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 302, pts: 60, top: (id: 15, date: self.baseDate + 3))],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .hold)
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        self.drainOperationQueue()
        XCTAssertEqual(self.minTimestamp(channel), self.baseDate + 3)

        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .error(code: 500, text: "INTERNAL")))
        self.isUpdating.wait { $0 == [true, false] }
        XCTAssertEqual(self.minTimestamp(channel), 1)
        XCTAssertEqual(self.chatListIndex(channel)?.id, self.messageId(channel, 10))
    }

    /// Without the layer-234 fields nothing about the dialog changes before the reset.
    func testUpdateWithoutLastMessageLeavesTheDialogAlone() {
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
        self.drainOperationQueue()
        XCTAssertEqual(self.chatListIndex(channel)?.id, self.messageId(channel, 10))
        XCTAssertEqual(self.minTimestamp(channel), 1, "the join date the difference's channel carries")
    }

    /// An update the channel's pts already covers asks for no poll, so it does not move the dialog either: nothing
    /// would put the minimum back.
    func testUpdateSkippedByPtsDoesNotMoveTheDialog() {
        let channel = self.seedChannel(300, pts: 50, storedMessageId: 10)
        self.launchIdle()

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateChannelTooLong(channelId: 300, pts: 40, top: (id: 9, date: self.baseDate + 5))
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertEqual(self.chatListIndex(channel)?.id, self.messageId(channel, 10))
        XCTAssertEqual(self.minTimestamp(channel), 0)
    }

    /// Layer 238: a carried message naming a peer neither stored nor in the difference (its author here) does not make
    /// the replay refuse the difference (its peers are loaded, not required: a refused difference polls again at once,
    /// to the same refusal) and is not stored; the channel is reset as when the update carries none. Every path (the
    /// old one never stores a carried message).
    func testACarriedMessageNamingAnUnknownPeerIsNotStoredAndTheDifferenceApplies() {
        let channel = self.seedChannel(302, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 302, pts: 60, top: (id: 15, date: self.baseDate + 3), lastMessage: StateSyncApi.channelPost(id: 15, channelId: 302, date: self.baseDate + 3, text: "carried", fromUserId: 777))],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .hold)
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        self.drainOperationQueue()
        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getDifference }.count, 1, "the difference was refused and asked again")
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 101, "the difference was not applied")
        XCTAssertNil(self.fixture.message(self.messageId(channel, 15)), "a carried message naming an unknown peer was stored")

        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(302), topMessage: 15, pts: 60)],
            messages: [StateSyncApi.channelPost(id: 15, channelId: 302, date: self.baseDate + 3, text: "reset", fromUserId: 777)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            users: [StateSyncApi.user(id: 777)],
            state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate + 1, seq: 10)
        ))))
        self.isUpdating.wait { $0 == [true, false] }
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 60)
        XCTAssertEqual(self.fixture.message(self.messageId(channel, 15))?.text, "reset")
        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getDifference }.count, 1)
    }
}
