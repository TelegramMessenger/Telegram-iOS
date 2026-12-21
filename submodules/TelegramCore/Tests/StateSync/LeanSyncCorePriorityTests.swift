import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The core path's priorities (Lean sync core M7, Tasks 7 and 9; the owner's rulings of 2026-11-02): every poll the
/// account machine starts is a catch-up that holds background work (preload, revalidation, read-state validations, the
/// outbox's background tags, resets of channels off the first page) until the first chat-list page is current or the
/// cap; nothing polls on foreground; the "Updating…" title follows `isUpdatingChatList`. Core target only.
final class LeanSyncCorePriorityTests: StateSyncTestCase {
    private let getHistory = "messages.getHistory"
    private var isUpdatingChatList: SignalRecorder<Bool>!

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's tests run on TelegramCoreTestsLeanSyncCore")
        try super.setUpWithError()
    }

    override func makeStateManager(shouldKeepOnlinePresence: Signal<Bool, NoError> = .single(false), applicationInForeground: Signal<Bool, NoError>? = nil, ignoresShortSentMessages: Bool = false) {
        super.makeStateManager(shouldKeepOnlinePresence: shouldKeepOnlinePresence, applicationInForeground: applicationInForeground, ignoresShortSentMessages: ignoresShortSentMessages)
        self.isUpdatingChatList = self.fixture.observe(self.stateManager.isUpdatingChatList)
    }

    private func probe() -> (held: Bool, phase: String, capReleases: Int) {
        return self.fixture.wait(self.stateManager.priorityProbe()) ?? (false, "none", 0)
    }

    private func preloadEntry(_ peerId: PeerId) -> MessageHistoryHolesViewEntry {
        let top = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max - 1)
        let bottom = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1)
        return MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: .range(start: top, end: bottom), space: .everywhere, count: 60, userId: nil)
    }

    private func addHole(_ peerId: PeerId) {
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
    }

    /// A warm store: the chat list's first hole (a fresh Postbox's, which the chat list fills after login) is gone.
    private func closeChatListHoles() {
        self.fixture.transaction { transaction -> Void in
            for hole in transaction.allChatListHoles(groupId: .root) {
                transaction.replaceChatListHole(groupId: .root, index: hole.index, hole: nil)
            }
        }
    }

    private func channelDialogs(_ channelId: Int64, topMessage: Int32, pts: Int32) -> Api.messages.PeerDialogs {
        return StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(channelId), topMessage: topMessage, pts: pts)],
            messages: [StateSyncApi.channelPost(id: topMessage, channelId: channelId, date: self.baseDate + 3)],
            chats: [StateSyncApi.broadcastChannel(id: channelId, title: "C\(channelId)")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )
    }

    private func resetChannels() -> [Int64] {
        return self.server.requests.compactMap { request -> Int64? in
            if case let .getPeerDialogs(peers) = decodeTruthRequest(name: request.name, payload: request.payload), peers.count == 1, case let .channel(id) = peers[0] {
                return id
            }
            return nil
        }
    }

    /// The catch-up's first page holds 20 chats: channel 301 (the newest) and 19 private chats; channels 302 and 303 are
    /// older than all of them, off the store's first page. The launch's difference names 301 and 302 too long; 303 is
    /// owed a reset from an earlier launch. A channel the catch-up names counts as on the first page (the owner's
    /// stopgap: the difference carries no top message for it), so 301's and 302's resets go at the chain's end and
    /// `chatListCurrent` (the title) waits for both; 303's waits until then.
    func testAChainNamedChannelIsOnThePageAndAnOwedOneWaits() {
        for i in 0 ..< 20 {
            let peerId = self.seedUserChat(Int64(500 + i))
            self.fixture.storeMessage(peerId: peerId, id: Int32(10 + i), timestamp: self.baseDate - 100 + Int32(i), authorId: peerId, text: "m")
        }
        let onPage = self.seedChannel(301, pts: 50, storedMessageId: nil)
        self.fixture.storeMessage(peerId: onPage, id: 10, timestamp: self.baseDate, authorId: nil, text: "new")
        let named = self.seedChannel(302, pts: 50, storedMessageId: nil)
        self.fixture.storeMessage(peerId: named, id: 10, timestamp: self.baseDate - 1000, authorId: nil, text: "old")
        let owed = self.seedChannel(303, pts: 50, storedMessageId: nil)
        self.fixture.storeMessage(peerId: owed, id: 10, timestamp: self.baseDate - 1001, authorId: nil, text: "old")
        self.closeChatListHoles()
        self.fixture.seedAccount(state: self.state(pts: 100), invalidatedChannels: [
            AuthorizedAccountState.InvalidatedChannel(peerId: owed, pts: nil, validityMarker: 1)
        ])
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 302, pts: 60), StateSyncApi.updateChannelTooLong(channelId: 301, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301"), StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .hold)
        self.server.on(Name.getPeerDialogs, .hold)
        self.server.on(Name.getPeerDialogs, .hold)
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs, count: 2))
        self.server.flush()
        self.managerQueueRoundTrip()
        XCTAssertEqual(Set(self.resetChannels()), [301, 302], "a channel the catch-up named waited, or the owed one went")
        XCTAssertTrue(self.probe().held)

        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(self.channelDialogs(self.resetChannels()[0], topMessage: 15, pts: 60))))
        self.server.flush()
        self.managerQueueRoundTrip()
        XCTAssertEqual(self.resetChannels().count, 2, "the owed reset went before the page was current")
        XCTAssertEqual(self.isUpdatingChatList.values.last, true, "the title was cleared before the named channel's reset")

        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(self.channelDialogs(self.resetChannels()[1], topMessage: 15, pts: 60))))
        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs, count: 3))
        XCTAssertEqual(self.resetChannels().last, 303)
        self.managerQueueRoundTrip()
        XCTAssertEqual(self.isUpdatingChatList.values.last, false, "the title was not cleared at chatListCurrent")
        // An owed reset is outside the account's context (as today): `idle` does not wait for it.
        XCTAssertFalse(self.probe().held)

        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(self.channelDialogs(303, topMessage: 15, pts: 60))))
        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue()
        XCTAssertEqual(self.isUpdatingChatList.values, [true, false])
        XCTAssertEqual(self.fixture.channelState(StateSyncFixture.channelPeerId(303))?.pts, 60)
        XCTAssertEqual(self.probe().capReleases, 0)
    }

    /// The server's top of a named channel (`updateChannelTooLong`'s `last_msg_id`/`last_msg_date`; the owner,
    /// 2026-11-03: "use the new updateChannelTooLong with the additional fields") ranks it against the store's first
    /// page: 301's top is the newest, so it is on the page; 302's is below the 20th chat, so its reset is background and
    /// waits for `chatListCurrent`; 304's update carries no top (an older server), so it is on the page, as M7a's
    /// stopgap had every named channel.
    func testANamedChannelIsRankedByItsServerTop() {
        for i in 0 ..< 20 {
            let peerId = self.seedUserChat(Int64(500 + i))
            self.fixture.storeMessage(peerId: peerId, id: Int32(10 + i), timestamp: self.baseDate - 100 + Int32(i), authorId: peerId, text: "m")
        }
        for (channelId, date) in [(Int64(301), self.baseDate - 1000), (302, self.baseDate - 1001), (304, self.baseDate - 1002)] {
            let peerId = self.seedChannel(channelId, pts: 50, storedMessageId: nil)
            self.fixture.storeMessage(peerId: peerId, id: 10, timestamp: date, authorId: nil, text: "old")
        }
        self.closeChatListHoles()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [
                StateSyncApi.updateChannelTooLong(channelId: 302, pts: 60, top: (id: 15, date: self.baseDate - 500)),
                StateSyncApi.updateChannelTooLong(channelId: 301, pts: 60, top: (id: 15, date: self.baseDate)),
                StateSyncApi.updateChannelTooLong(channelId: 304, pts: 60)
            ],
            chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301"), StateSyncApi.broadcastChannel(id: 302, title: "C302"), StateSyncApi.broadcastChannel(id: 304, title: "C304")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .hold)
        self.server.on(Name.getPeerDialogs, .hold)
        self.server.on(Name.getPeerDialogs, .hold)
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs, count: 2))
        self.server.flush()
        self.managerQueueRoundTrip()
        XCTAssertEqual(Set(self.resetChannels()), [301, 304], "a named channel was not ranked by its server top")
        XCTAssertTrue(self.probe().held)

        for channelId in self.resetChannels() {
            XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(self.channelDialogs(channelId, topMessage: 15, pts: 60))))
        }
        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs, count: 3))
        XCTAssertEqual(self.resetChannels().last, 302)
        self.managerQueueRoundTrip()
        XCTAssertEqual(self.isUpdatingChatList.values.last, false, "the title waited for the off-page channel's reset")

        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(self.channelDialogs(302, topMessage: 15, pts: 60))))
        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue()
        XCTAssertEqual(self.fixture.channelState(StateSyncFixture.channelPeerId(302))?.pts, 60)
        XCTAssertEqual(self.probe().capReleases, 0)
    }

    /// `syncCoreRankedFirstPage`'s edges: a pinned chat keeps its place whatever a named top says; a stored channel is
    /// placed by the later of its stored index and its top; the page is cut at `size`; a channel without a top is added.
    func testTheFirstPageRanksNamedChannelsByTheirTops() {
        func user(_ id: Int64) -> PeerId { return StateSyncFixture.userPeerId(id) }
        func channel(_ id: Int64) -> PeerId { return StateSyncFixture.channelPeerId(id) }
        func index(_ peerId: PeerId, _ id: Int32, _ date: Int32, pinned: UInt16? = nil) -> ChatListIndex {
            return ChatListIndex(pinningIndex: pinned, messageIndex: MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: date))
        }
        let store = [
            SyncCoreFirstPageEntry(peerId: channel(401), index: index(channel(401), 5, 10, pinned: 0)),
            SyncCoreFirstPageEntry(peerId: user(1), index: index(user(1), 9, 300)),
            SyncCoreFirstPageEntry(peerId: channel(402), index: index(channel(402), 7, 200)),
            SyncCoreFirstPageEntry(peerId: user(2), index: index(user(2), 8, 100))
        ]
        // 401 pinned keeps first place though its top is old; 402 stored at 200 rises by its top to 400; 403, not stored,
        // places at 150, above user 2; 404 at 50 falls below the cut of 4; 405 carries no top.
        let tops: [UInt64: SyncCoreChannelTop] = [
            401: SyncCoreChannelTop(id: 6, date: 20),
            402: SyncCoreChannelTop(id: 8, date: 400),
            403: SyncCoreChannelTop(id: 3, date: 150),
            404: SyncCoreChannelTop(id: 2, date: 50)
        ]
        XCTAssertEqual(syncCoreRankedFirstPage(store: store, named: [401, 402, 403, 404, 405], tops: tops, size: 4), [401, 402, 403, 405])
        // With nothing named, the store's own page.
        XCTAssertEqual(syncCoreRankedFirstPage(store: store, named: [], tops: [:], size: 4), [401, 402])
        // A top below a stored channel's own index leaves it where it is.
        XCTAssertEqual(syncCoreRankedFirstPage(store: store, named: [402], tops: [402: SyncCoreChannelTop(id: 1, date: 1)], size: 2), [401])
    }

    /// Layer 238: a named channel's `updateChannelTooLong` carries its last message (`last_message`, flags.2), which
    /// the difference's commit stores as the dialog's top; the channel ranks first on the page but is none of its
    /// channels, so the title waits only for 302's reset (on the page by its top, its update carrying no message), and
    /// 301's reset goes at the release (the owner, 2026-12-08: "defer getChannelDifference for these updates until after
    /// Updating status passes"). No read state comes with the stored post, so the difference's events at the chain's
    /// end leave it out, and the reset, whose top is newer, notifies only that top (as before layer 238); the reset still
    /// writes its pts, and its newer top leaves no id between the old history and it uncovered.
    func testANamedChannelWhoseMessageIsStoredWaitsForTheRelease() {
        for i in 0 ..< 20 {
            let peerId = self.seedUserChat(Int64(500 + i))
            self.fixture.storeMessage(peerId: peerId, id: Int32(10 + i), timestamp: self.baseDate - 100 + Int32(i), authorId: peerId, text: "m")
        }
        let carried = self.seedChannel(301, pts: 50, storedMessageId: nil)
        self.fixture.storeMessage(peerId: carried, id: 10, timestamp: self.baseDate - 1000, authorId: nil, text: "old")
        let plain = self.seedChannel(302, pts: 50, storedMessageId: nil)
        self.fixture.storeMessage(peerId: plain, id: 10, timestamp: self.baseDate - 1001, authorId: nil, text: "old")
        self.closeChatListHoles()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(40, from: 500)],
            otherUpdates: [
                StateSyncApi.updateChannelTooLong(channelId: 301, pts: 60, top: (id: 15, date: self.baseDate), lastMessage: StateSyncApi.channelPost(id: 15, channelId: 301, date: self.baseDate, text: "carried")),
                StateSyncApi.updateChannelTooLong(channelId: 302, pts: 60, top: (id: 15, date: self.baseDate - 1))
            ],
            chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301"), StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .hold)
        self.server.on(Name.getPeerDialogs, .hold)
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs, count: 1))
        self.server.flush()
        self.managerQueueRoundTrip()
        XCTAssertEqual(self.resetChannels(), [302], "the channel whose message was stored was reset before the release")
        XCTAssertTrue(self.probe().held)
        let stored = self.fixture.transaction { transaction -> (MessageIndex?, String?) in
            return (transaction.getPeerChatListIndex(carried)?.1.messageIndex, transaction.getMessage(self.messageId(carried, 15))?.text)
        }
        XCTAssertEqual(stored?.0?.id, self.messageId(carried, 15), "the dialog is not at the carried message")
        XCTAssertEqual(stored?.1, "carried")
        XCTAssertTrue(self.fixture.holes(peerId: carried).contains(integersIn: 11 ... 14), "the ids between the old history and the carried message are not under a hole")
        XCTAssertEqual(self.fixture.accountState()?.invalidatedChannels.map(\.peerId).contains(carried), true, "a kill before the deferred reset would lose it")
        XCTAssertEqual(self.isUpdatingChatList.values.last, true, "the title did not wait for the other channel's reset")
        // The difference's events go out at the chain's end, the deferred reset's wait notwithstanding, without the
        // carried post (one batch: had it been in them, it would be in the user's message's batch).
        self.waitForNotification(of: self.messageId(StateSyncFixture.userPeerId(500), 40))
        XCTAssertFalse(self.notifiedMessageIds().joined().contains(self.messageId(carried, 15)), "the carried post was notified before its channel's reset")

        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(self.channelDialogs(302, topMessage: 15, pts: 60))))
        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs, count: 2))
        XCTAssertEqual(self.resetChannels().last, 301)
        self.managerQueueRoundTrip()
        XCTAssertEqual(self.isUpdatingChatList.values.last, false, "the title waited for the deferred reset")
        XCTAssertEqual(self.isUpdating.values.last, true, "updating ended before the deferred reset")

        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(301), topMessage: 20, pts: 61)],
            messages: [StateSyncApi.channelPost(id: 20, channelId: 301, date: self.baseDate + 3)],
            chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        ))))
        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue()
        XCTAssertEqual(self.isUpdatingChatList.values, [true, false])
        XCTAssertEqual(self.fixture.channelState(carried)?.pts, 61)
        let holes = self.fixture.holes(peerId: carried)
        let stillStored = self.fixture.transaction { transaction -> Set<Int32> in
            return Set((11 ... 19).filter { transaction.messageExists(id: self.messageId(carried, $0)) })
        } ?? []
        for id in 11 ... 19 where !stillStored.contains(Int32(id)) {
            XCTAssertTrue(holes.contains(id), "id \(id) between the stored history and the reset's top is neither stored nor under a hole")
        }
        self.waitForNotification(of: self.messageId(carried, 20))
        XCTAssertEqual(self.notifiedMessageIds().joined().filter { $0 == self.messageId(carried, 20) }.count, 1, "the reset's top was not notified exactly once")
        XCTAssertFalse(self.notifiedMessageIds().joined().contains(self.messageId(carried, 15)), "the carried post below the reset's top was notified")
        XCTAssertEqual(self.probe().capReleases, 0)
    }

    /// The common case of the test above: the deferred reset's top is the carried post itself, so the reset stores it
    /// again, and the post is notified once, by the reset's commit, against the read state the reset brings (none came
    /// with the difference, whose events leave it out).
    func testAStoredTopTheResetConfirmsIsNotifiedOnce() {
        let carried = self.runCarriedTopThroughItsReset(readInboxMaxId: 0)
        XCTAssertEqual(self.notifiedMessageIds().joined().filter { $0 == self.messageId(carried, 15) }.count, 1, "the carried post was not notified exactly once")
        XCTAssertTrue(self.notifiedUnread(self.messageId(carried, 15)), "the carried post was not notified as unread")
    }

    /// The reset's read state covers the carried post (read on another device while the difference was in flight): the
    /// post is not notified as unread, as a reset's own read top is not.
    func testACarriedTopTheResetReadsIsNotNotified() {
        let carried = self.runCarriedTopThroughItsReset(readInboxMaxId: 15)
        XCTAssertFalse(self.notifiedUnread(self.messageId(carried, 15)), "a carried post the reset's read state covers was notified")
    }

    /// The two tests above: channel 301's carried post 15 is stored with a difference that also delivers a user's
    /// message (the batch its events would be in), then the deferred reset answers with 15 as its top and
    /// `readInboxMaxId`. Returns the channel's id once the reset's events went out.
    private func runCarriedTopThroughItsReset(readInboxMaxId: Int32, file: StaticString = #filePath, line: UInt = #line) -> PeerId {
        for i in 0 ..< 20 {
            let peerId = self.seedUserChat(Int64(500 + i))
            self.fixture.storeMessage(peerId: peerId, id: Int32(10 + i), timestamp: self.baseDate - 100 + Int32(i), authorId: peerId, text: "m")
        }
        let carried = self.seedChannel(301, pts: 50, storedMessageId: nil)
        self.fixture.storeMessage(peerId: carried, id: 10, timestamp: self.baseDate - 1000, authorId: nil, text: "old")
        self.closeChatListHoles()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(40, from: 500)],
            otherUpdates: [
                StateSyncApi.updateChannelTooLong(channelId: 301, pts: 60, top: (id: 15, date: self.baseDate), lastMessage: StateSyncApi.channelPost(id: 15, channelId: 301, date: self.baseDate, text: "carried"))
            ],
            chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .hold)
        self.fixture.resetStateManager()

        // Nothing else on the page waits: the hold is released and the deferred reset goes.
        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs, count: 1), file: file, line: line)
        XCTAssertEqual(self.resetChannels(), [301], file: file, line: line)
        self.waitForNotification(of: self.messageId(StateSyncFixture.userPeerId(500), 40), file: file, line: line)
        XCTAssertFalse(self.notifiedMessageIds().joined().contains(self.messageId(carried, 15)), "the carried post was notified with the difference's events", file: file, line: line)
        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(301), topMessage: 15, readInboxMaxId: readInboxMaxId, pts: 60)],
            messages: [StateSyncApi.channelPost(id: 15, channelId: 301, date: self.baseDate, text: "carried")],
            chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        ))), file: file, line: line)
        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue(file: file, line: line)
        XCTAssertEqual(self.fixture.channelState(carried)?.pts, 60, file: file, line: line)
        XCTAssertEqual(self.fixture.message(self.messageId(carried, 15))?.text, "carried", file: file, line: line)
        XCTAssertTrue(self.fixture.holes(peerId: carried).contains(integersIn: 11 ... 14), file: file, line: line)
        // The reset's commit hands the post to the notification read with its events, read or not.
        self.waitForNotification(of: self.messageId(carried, 15), file: file, line: line)
        XCTAssertEqual(self.probe().capReleases, 0, file: file, line: line)
        return carried
    }

    /// Whether `id` came in a notification entry flagged to notify: an unread message (a read one comes unflagged).
    private func notifiedUnread(_ id: MessageId) -> Bool {
        return self.notifications.values.contains(where: { batch in
            return batch.contains(where: { entry in entry.2 && entry.0.contains(where: { $0.id == id }) })
        })
    }

    /// `syncCoreRankedFirstPage` leaves out a channel whose top the commit stored (layer 238): it ranks, pushing the
    /// others down, but is none of the page's channels, in the store's page too.
    func testTheFirstPageLeavesOutAStoredTop() {
        func channel(_ id: Int64) -> PeerId { return StateSyncFixture.channelPeerId(id) }
        func index(_ peerId: PeerId, _ id: Int32, _ date: Int32) -> ChatListIndex {
            return ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: date))
        }
        let store = [
            SyncCoreFirstPageEntry(peerId: channel(401), index: index(channel(401), 5, 300)),
            SyncCoreFirstPageEntry(peerId: channel(402), index: index(channel(402), 7, 200))
        ]
        // 401's top was stored: it ranks first, but only 402 and 403 are the page's channels; 403's top is not stored.
        let tops: [UInt64: SyncCoreChannelTop] = [
            401: SyncCoreChannelTop(id: 6, date: 400, stored: true),
            403: SyncCoreChannelTop(id: 3, date: 250)
        ]
        XCTAssertEqual(syncCoreRankedFirstPage(store: store, named: [401, 403], tops: tops, size: 3), [403, 402])
        // At a size of 1, 401 alone ranks on the page, and the page has no channels.
        XCTAssertEqual(syncCoreRankedFirstPage(store: store, named: [401, 403], tops: tops, size: 1), [])
    }

    /// M7a's left-open note (the owner, 2026-11-03: "Then do the deferred core items"): a chat among the top 20 whose
    /// peer the store lacks still takes its place on the first page, so a hole far below the page is not above it
    /// (before, the page came up one short and any hole counted as above it, so that catch-up ended only at the cap).
    func testAChatWithoutItsPeerKeepsItsPlaceOnTheFirstPage() {
        for i in 0 ..< 19 {
            let peerId = self.seedUserChat(Int64(500 + i))
            self.fixture.storeMessage(peerId: peerId, id: Int32(10 + i), timestamp: self.baseDate - 100 + Int32(i), authorId: peerId, text: "m")
        }
        let withoutPeer = StateSyncFixture.userPeerId(600)
        self.fixture.seedChat(peerId: withoutPeer)
        self.fixture.storeMessage(peerId: withoutPeer, id: 50, timestamp: self.baseDate - 200, authorId: nil, text: "m")
        self.closeChatListHoles()
        let below = StateSyncFixture.userPeerId(501)
        self.fixture.transaction { transaction -> Void in
            transaction.addChatListHole(groupId: .root, hole: ChatListHole(index: MessageIndex(id: MessageId(peerId: below, namespace: Namespaces.Message.Cloud, id: 1), timestamp: self.baseDate - 100_000)))
        }
        guard let (entries, holeAbove) = self.fixture.transaction({ syncCoreFirstPage($0) }) else {
            return XCTFail("no transaction")
        }
        XCTAssertEqual(entries.count, 20, "the chat without its peer left the page")
        XCTAssertTrue(entries.contains(where: { $0.peerId == withoutPeer }))
        XCTAssertFalse(holeAbove, "a hole below the page counted as above it")
    }

    /// A preload hole the preloader gives while the launch's chain runs is not asked before the first page is current;
    /// then it is.
    func testAPreloadHoleFedDuringTheChainWaitsForChatListCurrent() {
        let peerId = self.seedUserChat(500)
        self.addHole(peerId)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .hold)
        self.server.onWorker(self.getHistory, .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)])))
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))

        self.stateManager.showPreloadHoles([self.preloadEntry(peerId)])
        self.managerQueueRoundTrip()
        self.server.flush()
        XCTAssertEqual(self.server.workerRequests.count, 0, "the preload fill went during the chain")
        XCTAssertTrue(self.probe().held)

        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.message(self.messageId(peerId, 10)) != nil
        }
        XCTAssertEqual(self.server.workerRequests.map(\.name), [self.getHistory])
        XCTAssertEqual(self.isUpdating.values, [true, false])
        XCTAssertEqual(self.isUpdatingChatList.values, [true, false])
        self.stateManager.showPreloadHoles([])
    }

    /// An `updatesTooLong` while the app runs is a catch-up too: a preload hole given during its chain waits for the
    /// first page; `isUpdating` and the title go true and false again.
    func testUpdatesTooLongHoldsBackgroundWorkAgain() {
        let peerId = self.seedUserChat(500)
        self.addHole(peerId)
        self.launchIdle()
        XCTAssertFalse(self.probe().held)
        self.server.on(Name.getDifference, .hold)
        self.server.onWorker(self.getHistory, .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)])))

        self.server.push(.updatesTooLong)
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        self.managerQueueRoundTrip()
        XCTAssertTrue(self.probe().held)
        self.stateManager.showPreloadHoles([self.preloadEntry(peerId)])
        self.managerQueueRoundTrip()
        self.server.flush()
        XCTAssertEqual(self.server.workerRequests.count, 0, "the preload fill went during the updatesTooLong chain")

        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10))))
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.message(self.messageId(peerId, 10)) != nil
        }
        self.isUpdating.wait { $0 == [true, false, true, false] }
        XCTAssertEqual(self.isUpdatingChatList.values, [true, false, true, false])
        XCTAssertFalse(self.probe().held)
        self.stateManager.showPreloadHoles([])
    }

    /// The cap: the first page's channel 301 is reset at the chain's end and its reset hangs, so the page is not current
    /// and the account not idle; the preload hole given during the chain waits for the cap's timer, which releases it;
    /// the title stays "Updating…" until the page is current.
    func testTheCapReleases() {
        let originalCap = SyncCoreHost.priorityCapMillis
        self.addTeardownBlock {
            SyncCoreHost.priorityCapMillis = originalCap
        }
        SyncCoreHost.priorityCapMillis = 400
        let peerId = self.seedUserChat(500)
        self.addHole(peerId)
        let channel = self.seedChannel(301, pts: 50, storedMessageId: nil)
        self.fixture.storeMessage(peerId: channel, id: 10, timestamp: self.baseDate, authorId: nil, text: "new")
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .hold)
        self.server.on(Name.getPeerDialogs, .hold)
        self.server.onWorker(self.getHistory, .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)])))
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
        self.stateManager.showPreloadHoles([self.preloadEntry(peerId)])
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 301, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        ))))
        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        self.server.flush()
        self.managerQueueRoundTrip()
        XCTAssertEqual(self.server.workerRequests.count, 0, "the preload fill went before the cap")

        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.message(self.messageId(peerId, 10)) != nil
        }
        XCTAssertEqual(self.server.workerRequests.map(\.name), [self.getHistory])
        XCTAssertEqual(self.probe().capReleases, 1)
        XCTAssertEqual(self.isUpdatingChatList.values, [true], "the title was cleared before the first page was current")

        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(self.channelDialogs(301, topMessage: 15, pts: 60))))
        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue()
        XCTAssertEqual(self.isUpdatingChatList.values, [true, false])
        self.stateManager.showPreloadHoles([])
    }

    /// The cap counts from the account's connection (launch sync time, Part 3): offline, what it would release could not
    /// go anyway, so it waits past its 400 ms; at the connection it runs, and releases the preload.
    func testTheCapWaitsForTheConnection() {
        let originalCap = SyncCoreHost.priorityCapMillis
        self.addTeardownBlock {
            SyncCoreHost.priorityCapMillis = originalCap
        }
        SyncCoreHost.priorityCapMillis = 400
        self.server.startsOffline = true
        self.network = Network.makeForTesting(engine: self.server, basePath: self.fixture.basePath + "/network-offline", encryptionProvider: UnusedEncryptionProvider())
        self.network.shouldKeepConnection.set(.single(true))
        let peerId = self.seedUserChat(500)
        self.addHole(peerId)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .hold)
        self.server.onWorker(self.getHistory, .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)])))
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
        self.stateManager.showPreloadHoles([self.preloadEntry(peerId)])
        Thread.sleep(forTimeInterval: 1.0)
        self.managerQueueRoundTrip()
        XCTAssertEqual(self.server.workerRequests.count, 0, "offline, the cap does not run")
        XCTAssertEqual(self.probe().capReleases, 0)

        self.server.setConnected(true)
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.message(self.messageId(peerId, 10)) != nil
        }
        XCTAssertEqual(self.probe().capReleases, 1)
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))
        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue()
        self.stateManager.showPreloadHoles([])
    }

    /// A first page with no hole above it: the chain's end makes it current at once, the release before any request
    /// beyond the chain's; the cap's timer, firing later, releases nothing.
    func testTheChainsEndReleasesAndTheCapIsStale() {
        let originalCap = SyncCoreHost.priorityCapMillis
        self.addTeardownBlock {
            SyncCoreHost.priorityCapMillis = originalCap
        }
        SyncCoreHost.priorityCapMillis = 300
        self.launchIdle()
        Thread.sleep(forTimeInterval: 0.5)
        self.managerQueueRoundTrip()
        XCTAssertEqual(self.probe().capReleases, 0)
        XCTAssertFalse(self.probe().held)
        XCTAssertEqual(self.probe().phase, "idle")
    }

    /// No foreground poll (the owner's ruling on M7 decision 3): coming to the foreground sends nothing and holds
    /// nothing; the stored state is read into the projection as before.
    func testAForegroundSendsNoRequest() {
        let foreground = ValuePromise<Bool>(false, ignoreRepeated: true)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager(applicationInForeground: foreground.get())
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        foreground.set(true)
        self.managerQueueRoundTrip()
        let _ = self.fixture.transaction { _ in }
        self.managerQueueRoundTrip()
        self.drainOperationQueue()
        foreground.set(false)
        foreground.set(true)
        self.managerQueueRoundTrip()
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertFalse(self.probe().held)
        XCTAssertEqual(self.isUpdating.values, [true, false])
        XCTAssertEqual(self.isUpdatingChatList.values, [true, false])
    }

    /// The review's finding 1: the preloader and an open thread's context show the same hole (the same key: its count
    /// too). During a catch-up the preload want is kept; the view's want goes to the machine, whose fill is held by the
    /// server; the view stops showing it. Its unwant must cancel the view's fill and leave the kept preload want, which
    /// goes at the release. (Before the fix the unwant removed the kept preload want and was itself swallowed: the
    /// view's fill hung on, and nothing went at the release.)
    func testAnotherSourcesUnwantKeepsTheHeldPreloadWant() {
        let peerId = self.seedUserChat(500)
        self.addHole(peerId)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .hold)
        self.server.on(self.getHistory, .hold)
        self.server.onWorker(self.getHistory, .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)])))
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))

        let preload = self.preloadEntry(peerId)
        let view = MessageHistoryHolesViewEntry(hole: preload.hole, direction: preload.direction, space: .everywhere, count: 60, userId: nil)
        self.stateManager.showPreloadHoles([preload])
        self.stateManager.showHistoryHoles([view], pendingReferences: nil)
        XCTAssertTrue(self.server.waitForRequest(self.getHistory), "the view's fill did not go")
        self.stateManager.showHistoryHoles(Set(), pendingReferences: nil)
        // The view's unwant waits out the grace (`historyUnwantGrace`, 1 s).
        self.fixture.eventually(timeout: SyncCoreHost.historyUnwantGrace + 3.0) {
            return self.server.cancelled.contains(where: { self.server.requests[$0].name == self.getHistory })
        }

        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))
        self.fixture.eventually(timeout: 5.0) {
            return self.server.workerRequests.contains(where: { $0.name == self.getHistory })
        }
        XCTAssertEqual(self.server.workerRequests.map(\.name), [self.getHistory], "the kept preload want was dropped by the view's unwant")
        self.stateManager.showPreloadHoles([])
    }

    /// The review's finding 2: a second `reset()` while the launch's chain runs queues a poll behind it; the chain's end
    /// then ends the cycle and starts the poll in one step (`[status idle, status catchingUp, readPollInputs]`). The new
    /// chain must be held and the title shown. (Before the fix the step's `idle` reached the machine after its
    /// `chainStarted` and released the new chain's hold.)
    func testAChainThatStartsWithTheLastOnesIdleIsHeld() {
        let peerId = self.seedUserChat(500)
        self.addHole(peerId)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .hold)
        self.server.on(Name.getDifference, .hold)
        self.server.onWorker(self.getHistory, .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)])))
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
        self.stateManager.reset()
        self.managerQueueRoundTrip()
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        self.managerQueueRoundTrip()
        XCTAssertTrue(self.isUpdating.values.contains(false), "the first cycle did not end before the second chain: \(self.isUpdating.values)")
        XCTAssertTrue(self.probe().held, "the second chain runs unheld")
        XCTAssertEqual(self.isUpdatingChatList.values.last, true, "the title is hidden during the second chain")
        self.stateManager.showPreloadHoles([self.preloadEntry(peerId)])
        self.managerQueueRoundTrip()
        self.server.flush()
        XCTAssertEqual(self.server.workerRequests.count, 0, "the preload fill went during the second chain")

        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10))))
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.message(self.messageId(peerId, 10)) != nil
        }
        self.drainOperationQueue()
        XCTAssertFalse(self.probe().held)
        self.stateManager.showPreloadHoles([])
    }

    /// The owner's "Agree with your guard": a core that is never launched (no `reset()`, as a supplementary account's)
    /// holds nothing: a preload hole given to it is asked at once.
    func testANeverLaunchedCoreHoldsNothing() {
        let peerId = self.seedUserChat(500)
        self.addHole(peerId)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.onWorker(self.getHistory, .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)])))
        self.stateManager.showPreloadHoles([self.preloadEntry(peerId)])
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.message(self.messageId(peerId, 10)) != nil
        }
        XCTAssertEqual(self.server.workerRequests.map(\.name), [self.getHistory])
        XCTAssertEqual(self.server.requestNames, [], "the core polled without a launch")
        XCTAssertFalse(self.probe().held)
        self.stateManager.showPreloadHoles([])
    }
}

/// The owner's "Add a guard": an outbox entry kept during a hold is given at the release when its log index is
/// still shown, a negative index (fed as 0) included.
final class SyncCoreOutboxStillShownTests: XCTestCase {
    func testANegativeLogIndexIsStillShown() {
        XCTAssertTrue(syncCoreOutboxStillShown([-3], first: 0), "an entry with a negative log index was not given back")
        XCTAssertTrue(syncCoreOutboxStillShown([0, 4], first: 4))
        XCTAssertFalse(syncCoreOutboxStillShown([5], first: 4))
        XCTAssertFalse(syncCoreOutboxStillShown(nil, first: 0))
        XCTAssertFalse(syncCoreOutboxStillShown([3], first: 0))
    }
}
