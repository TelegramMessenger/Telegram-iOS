import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The core path's chat list (M4 Task 6): the holes the views show go to the chat-list machine
/// (`AccountStateManager.showChatListHoles`, which `ManagedChatListHoles` calls on the core path), which fills them with
/// one request each, retries a failure, and commits a page guarded by its hole; a page's channel pts go to the channel
/// machine instead of the store. Only on `TelegramCoreTestsLeanSyncCore` (`LEAN_SYNC_CORE=1`).
final class LeanSyncCoreChatListTests: StateSyncTestCase {
    private let rootHole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's tests run on TelegramCoreTestsLeanSyncCore")
        try super.setUpWithError()
    }

    private func rootChatListHoles(_ groupId: PeerGroupId = .root) -> [ChatListHole] {
        return self.fixture.transaction { transaction -> [ChatListHole] in
            return transaction.allChatListHoles(groupId: groupId)
        } ?? []
    }

    private func page(user: Int64, top: Int32) -> Api.messages.Dialogs {
        return StateSyncApi.dialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(user), topMessage: top)],
            messages: [self.incomingMessage(top, from: user, date: self.baseDate)], users: [StateSyncApi.user(id: user, firstName: "U\(user)")])
    }

    private func pinnedNothing() {
        self.server.always(Name.getPinnedDialogs, { _ in .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))) })
    }

    private func show() {
        self.stateManager.showChatListHoles([ChatListHolesEntry(groupId: .root, hole: self.rootHole)])
    }

    /// A page lists a channel above its stored pts (the core path leaves the channel's pts to its machine), so the page's
    /// counts take updates the store has not applied yet: the channel's keys are written as any page's (an equal count
    /// confirms and keeps what they knew) and noted, so a change before the store catches up forgets them (confirmed
    /// means exact, D5).
    func testAPageAheadOfAChannelsStoreIsNoted() {
        let channel = self.seedChannel(301, pts: 50, storedMessageId: 20)
        let key = MessageCounterKey(peerId: channel, threadId: nil, kind: .mention)
        self.launchIdle()
        // The key's state is set during the session, after the launch, as a confirmation on screen would set it.
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 0, count: 0, confirmed: false, answerMessageIds: [])
            transaction.setUnstoredMessageCounterMembership(key, id: 15, isMember: true)
        }
        self.pinnedNothing()
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(301), topMessage: 20, pts: 70, unreadMentionsCount: 1)],
            messages: [StateSyncApi.channelPost(id: 20, channelId: 301, date: self.baseDate)],
            chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")])))
        self.server.on(Name.getChannelDifference, .hold)

        self.show()
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        self.drainOperationQueue()

        XCTAssertEqual(self.fixture.transaction { $0.getMessageCounterStats(key) } ?? nil, MessageCounterStats(count: 1, knownMembers: 1, lowest: 15, confirmed: true))
        let noted = self.fixture.transaction { transaction -> [MessageCounterKey] in
            transaction.setUnstoredMessageCounterMembership(key, id: 16, isMember: true)
            return transaction.takeMessageCounterKeysMovedBeforeCatchingUp(caughtUp: { _, _ in false })
        } ?? []
        XCTAssertEqual(noted, [key], "the page ahead of the store was not noted")
    }

    /// A shown hole is filled by the core: its page stores the chat's top and closes the hole. A channel the page lists
    /// above its stored pts is not moved by the page: the channel machine polls it (here held, so the store still has
    /// the old pts and no `invalidatedPts`), and its own commit moves it.
    func testShownHoleIsFilledAndAChannelsPtsIsTheChannelMachines() {
        let user = self.seedUserChat(200)
        let channel = self.seedChannel(301, pts: 50, storedMessageId: 20)
        self.launchIdle()
        self.pinnedNothing()
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10),
                      StateSyncApi.dialog(peer: StateSyncApi.peerChannel(301), topMessage: 20, pts: 70)],
            messages: [self.incomingMessage(10, from: 200, date: self.baseDate), StateSyncApi.channelPost(id: 20, channelId: 301, date: self.baseDate)],
            chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")], users: [StateSyncApi.user(id: 200, firstName: "U200")])))
        self.server.on(Name.getChannelDifference, .hold)

        self.show()
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        self.drainOperationQueue()

        XCTAssertNotNil(self.fixture.message(self.messageId(user, 10)))
        XCTAssertFalse(self.rootChatListHoles().contains(self.rootHole))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 50, "the page moved the channel's pts")
        XCTAssertNil(self.fixture.channelState(channel)?.invalidatedPts)
        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getDialogs }.count, 1)

        XCTAssertTrue(self.server.release(Name.getChannelDifference, with: .result(StateSyncApi.channelDifferenceEmpty(pts: 70))))
        self.drainOperationQueue()
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 70)
    }

    /// A failing page is asked again after the backoff (the machine's retry, not `retryRequest`'s), and then commits.
    func testFailingPageIsRetried() {
        let user = self.seedUserChat(200)
        self.launchIdle()
        self.pinnedNothing()
        self.server.on(Name.getDialogs, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.on(Name.getDialogs, .result(self.page(user: 200, top: 10)))

        self.show()
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs, count: 2, timeout: 5.0))
        self.fixture.eventually { self.fixture.message(self.messageId(user, 10)) != nil }
        XCTAssertFalse(self.rootChatListHoles().contains(self.rootHole))
    }

    /// The final review's I1: an account reset commits while the archive's page is in flight, and puts the archive's
    /// hole back at the same index. The page writes nothing (the reset epoch moved), and the hole is asked again.
    func testAPageSentBeforeAResetWritesNothingEvenOverTheSameIndex() {
        let user = self.seedUserChat(200)
        self.fixture.transaction { transaction -> Void in
            transaction.addChatListHole(groupId: Namespaces.PeerGroup.archive, hole: self.rootHole)
        }
        self.launchIdle()
        self.pinnedNothing()
        self.server.on(Name.getDialogs, .hold)
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 500)))
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)) })

        self.stateManager.showChatListHoles([ChatListHolesEntry(groupId: Namespaces.PeerGroup.archive, hole: self.rootHole)])
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        // A poll that the server answers too long: the account reset, which rebuilds the archive's hole in place.
        self.stateManager.reset()
        self.fixture.eventually { self.fixture.accountState()?.state?.pts == 500 }
        XCTAssertTrue(self.rootChatListHoles(Namespaces.PeerGroup.archive).contains(self.rootHole))

        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(self.page(user: 200, top: 10))))
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs, count: 3), "the archive's hole was not asked again")
        self.drainOperationQueue()
        XCTAssertNil(self.fixture.message(self.messageId(user, 10)), "a page sent before the reset was written")
    }

    /// Ruling (decision 3, D-f): a page over a hole that is gone by the time it commits (a reset rebuilt the holes)
    /// writes nothing.
    func testPageOverAGoneHoleWritesNothing() {
        let user = self.seedUserChat(200)
        self.launchIdle()
        self.pinnedNothing()
        self.server.on(Name.getDialogs, .hold)

        self.show()
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        self.fixture.transaction { transaction -> Void in
            transaction.replaceChatListHole(groupId: .root, index: self.rootHole.index, hole: nil)
        }
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(self.page(user: 200, top: 10))))
        self.drainOperationQueue()

        XCTAssertNil(self.fixture.message(self.messageId(user, 10)), "a page over a gone hole wrote its top")
    }
}
