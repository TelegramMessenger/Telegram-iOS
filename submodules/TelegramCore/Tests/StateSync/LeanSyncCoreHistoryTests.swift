import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"
private let getMessages = "messages.getMessages"

/// The core path's history (M5 Task 6): the holes the views show go to the history machine
/// (`AccountStateManager.showHistoryHoles`, which `ManagedMessageHistoryHoles` calls on the core path), which fills them
/// with one request each, confirms the stored messages an answer leaves out, retries a failure, and commits guarded by
/// what the host observed. Only on `TelegramCoreTestsLeanSyncCore` (`LEAN_SYNC_CORE=1`). Helpers are in
/// HistoryFillReconciliationTests.swift.
final class LeanSyncCoreHistoryTests: StateSyncTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's tests run on TelegramCoreTestsLeanSyncCore")
        try super.setUpWithError()
    }

    private func openChat(_ peerId: PeerId) -> SignalRecorder<MessageHistoryView> {
        let views = self.fixture.observe(self.fixture.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 20, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: []) |> map { $0.0 })
        return views
    }

    /// A shown hole is filled by the core: getHistory with the machine's bounds, its messages stored, the hole closed
    /// down to the page's oldest id, and the leftover below it filled next.
    func testShownHoleIsFilled() {
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.launchIdle()
        self.server.on(getHistory, .result(StateSyncApi.messages([
            self.incomingMessage(10, from: 500, date: self.baseDate),
            self.incomingMessage(20, from: 500, date: self.baseDate + 1)
        ])))
        // The leftover below the page's oldest id: empty, so it closes.
        self.server.always(getHistory, { _ in .result(StateSyncApi.messages([])) })

        let views = self.openChat(peerId)
        views.wait { !$0.isEmpty }
        let (_, holesDisposable) = managedMessageHistoryHoles(accountPeerId: StateSyncFixture.accountPeerId, network: self.network, postbox: self.fixture.postbox, pendingReferences: PendingMessageReferences(), stateManager: self.stateManager)
        defer {
            holesDisposable.dispose()
        }

        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.holes(peerId: peerId).isEmpty
        }
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 10)))
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 20)))
        // The view's first hole asked downward from the top to 1: getHistory's bounds from the machine.
        XCTAssertEqual(self.server.requests.first(where: { $0.name == getHistory })?.payload, HistoryFillApi.getHistoryPayload(peer: .inputPeerUser(.init(userId: 500, accessHash: 1)), offsetId: Int32.max, addOffset: 0, limit: 100, maxId: Int32.max, minId: 0))
        XCTAssertEqual(self.server.requestNames.filter { $0 == getHistory }.count, 2)
    }

    /// The old path's partial close (ManagedHistoryHolesLeftoverTests) on the core: 250 stored messages under a hole,
    /// the history cleared on the server. The first fill confirms the 200 nearest the top gone and closes down to the
    /// nearest one left over; the leftover is filled next and confirmed; every message goes and no hole is left.
    func testPartialCloseAndItsLeftoverAreConfirmed() {
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: Array(1 ... 250))
        self.addHistoryFillHole(peerId)
        self.launchIdle()
        self.server.always(getHistory, { _ in .result(StateSyncApi.messages([])) })
        self.server.always(getMessages, { _ in .result(StateSyncApi.messages([])) })

        let views = self.openChat(peerId)
        views.wait { !$0.isEmpty }
        let (_, holesDisposable) = managedMessageHistoryHoles(accountPeerId: StateSyncFixture.accountPeerId, network: self.network, postbox: self.fixture.postbox, pendingReferences: PendingMessageReferences(), stateManager: self.stateManager)
        defer {
            holesDisposable.dispose()
        }

        XCTAssertTrue(self.server.waitForRequest(getHistory, count: 2, timeout: 5.0), "the leftover was never fetched: \(self.server.requestNames)")
        XCTAssertEqual(self.server.requests.filter({ $0.name == getHistory }).last?.payload, HistoryFillApi.getHistoryPayload(peer: .inputPeerUser(.init(userId: 500, accessHash: 1)), offsetId: 51, addOffset: 0, limit: 100, maxId: 51, minId: 0))
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.holes(peerId: peerId).isEmpty
        }
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 1)))
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 250)))
        XCTAssertEqual(self.server.requestNames.filter { $0 != Name.getDifference }, [getHistory, getMessages, getHistory, getMessages])
    }

    /// A failing fill is asked again after the machine's backoff (not `historyFillRequestRetryingTransientErrors`), and
    /// then commits.
    func testFailingFillIsRetried() {
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.launchIdle()
        self.server.on(getHistory, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.on(getHistory, .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)])))
        self.server.always(getHistory, { _ in .result(StateSyncApi.messages([])) })

        let views = self.openChat(peerId)
        views.wait { !$0.isEmpty }
        let (_, holesDisposable) = managedMessageHistoryHoles(accountPeerId: StateSyncFixture.accountPeerId, network: self.network, postbox: self.fixture.postbox, pendingReferences: PendingMessageReferences(), stateManager: self.stateManager)
        defer {
            holesDisposable.dispose()
        }

        XCTAssertTrue(self.server.waitForRequest(getHistory, count: 2, timeout: 5.0), "the failed fill was not asked again")
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.message(self.messageId(peerId, 10)) != nil
        }
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.holes(peerId: peerId).isEmpty
        }
    }

    /// H-c: a confirmation that fails closes nothing; a transient failure backs the fill off, and the fill is asked
    /// again from its request, confirmed, and closes.
    func testFailedConfirmationClosesNothingAndIsAskedAgain() {
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [5])
        self.addHistoryFillHole(peerId)
        self.launchIdle()
        self.server.always(getHistory, { _ in .result(StateSyncApi.messages([])) })
        self.server.on(getMessages, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.always(getMessages, { _ in .result(StateSyncApi.messages([])) })

        let views = self.openChat(peerId)
        views.wait { !$0.isEmpty }
        let (_, holesDisposable) = managedMessageHistoryHoles(accountPeerId: StateSyncFixture.accountPeerId, network: self.network, postbox: self.fixture.postbox, pendingReferences: PendingMessageReferences(), stateManager: self.stateManager)
        defer {
            holesDisposable.dispose()
        }

        XCTAssertTrue(self.server.waitForRequest(getMessages))
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 5)), "a failed confirmation deleted its candidate")
        XCTAssertFalse(self.fixture.holes(peerId: peerId).isEmpty, "a failed confirmation closed the hole")
        XCTAssertTrue(self.server.waitForRequest(getMessages, count: 2, timeout: 5.0), "the fill was not asked again")
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.holes(peerId: peerId).isEmpty
        }
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 5)))
        XCTAssertEqual(self.server.requestNames.filter { $0 != Name.getDifference }, [getHistory, getMessages, getHistory, getMessages])
    }

    /// H-g: the preloader's holes are the machine's preload wants (`showPreloadHoles`, as `ChatHistoryPreloadManager`
    /// gives its first three): filled with its count, 60, and closed; a hole the preloader no longer gives is
    /// withdrawn, its slot freed.
    func testPreloadHoleIsFilledInItsSlot() {
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.launchIdle()
        // A preload fill asks through the background download session (the worker's), as the preloader's do.
        self.server.onWorker(getHistory, .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)])))

        let top = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max - 1)
        let bottom = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1)
        let entry = MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: .range(start: top, end: bottom), space: .everywhere, count: 60, userId: nil)
        self.stateManager.showPreloadHoles([entry])

        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.message(self.messageId(peerId, 10)) != nil
        }
        XCTAssertEqual(self.server.workerRequests.map(\.name).first, getHistory, "the preload fill did not go through the download session")
        XCTAssertEqual(self.server.workerRequestPayloads.first, HistoryFillApi.getHistoryPayload(peer: .inputPeerUser(.init(userId: 500, accessHash: 1)), offsetId: Int32.max, addOffset: 0, limit: 60, maxId: Int32.max, minId: 0))
        XCTAssertFalse(self.server.requestNames.contains(getHistory), "the preload fill went through the main session")
        self.stateManager.showPreloadHoles([])
    }

    /// Review Focus 3: the preloader never holds a view's fill. A preload fill held on the download session gives way
    /// when a view shows a hole of the same key: its request is cancelled, the view's getHistory goes out on the main
    /// session and is stored, and the preload's hole is asked again once the view's fill ends.
    func testAViewsHoleStopsAPreloadFillOnItsKey() {
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.launchIdle()
        self.server.onWorker(getHistory, .hold)
        self.server.on(getHistory, .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)])))
        self.server.always(getHistory, { _ in .result(StateSyncApi.messages([])) })

        let top = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max - 1)
        let bottom = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1)
        let hole: MessageHistoryViewHole = .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: nil))
        let preload = MessageHistoryHolesViewEntry(hole: hole, direction: .range(start: top, end: bottom), space: .everywhere, count: 60, userId: nil)
        let view = MessageHistoryHolesViewEntry(hole: hole, direction: .range(start: top, end: bottom), space: .everywhere, count: 100, userId: nil)
        self.stateManager.showPreloadHoles([preload])
        self.fixture.eventually(timeout: 5.0) {
            return self.server.workerRequests.contains(where: { $0.name == getHistory })
        }

        self.stateManager.showHistoryHoles([view], pendingReferences: nil)
        self.fixture.eventually(timeout: 5.0) {
            return self.server.workerCancelled.contains(0)
        }
        XCTAssertTrue(self.server.waitForRequest(getHistory), "the view's fill was not sent on the main session: \(self.server.requestNames)")
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.message(self.messageId(peerId, 10)) != nil
        }
        XCTAssertEqual(self.server.requests.first(where: { $0.name == getHistory })?.payload, HistoryFillApi.getHistoryPayload(peer: .inputPeerUser(.init(userId: 500, accessHash: 1)), offsetId: Int32.max, addOffset: 0, limit: 100, maxId: Int32.max, minId: 0))

        self.stateManager.showHistoryHoles(Set(), pendingReferences: nil)
        self.fixture.eventually(timeout: 5.0) {
            return self.server.workerRequests.filter({ $0.name == getHistory }).count == 2
        }
        self.stateManager.showPreloadHoles([])
    }

    private func bot(_ botId: PeerId, forum: Bool) -> TelegramUser {
        return TelegramUser(
            id: botId, accessHash: .personal(1), firstName: "Bot", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: BotUserInfo(flags: forum ? [.hasForum] : [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil
        )
    }

    /// The final review's M-1: a user's forum flag is read once, and a fill reads its peer again. A bot whose forum is
    /// turned off after the host read it gets its hole wanted again with the reconciling shape: the fill confirms the
    /// stored message its answer leaves out and closes the hole, instead of being guarded every 20 s.
    func testABotWhoseForumWentAwayIsConfirmedAndClosed() {
        let botId = StateSyncFixture.userPeerId(600)
        self.fixture.seedPeers([self.bot(botId, forum: true)])
        self.fixture.seedChat(peerId: botId)
        self.addHistoryFillHole(botId)
        self.launchIdle()
        self.server.always(getHistory, { _ in .result(StateSyncApi.messages([])) })
        self.server.always(getMessages, { _ in .result(StateSyncApi.messages([])) })

        // While the bot has a forum: its hole fills without a confirmation, and closes.
        let top = MessageId(peerId: botId, namespace: Namespaces.Message.Cloud, id: Int32.max - 1)
        let bottom = MessageId(peerId: botId, namespace: Namespaces.Message.Cloud, id: 1)
        let hole: MessageHistoryViewHole = .peer(MessageHistoryViewPeerHole(peerId: botId, namespace: Namespaces.Message.Cloud, threadId: nil))
        self.stateManager.showHistoryHoles([MessageHistoryHolesViewEntry(hole: hole, direction: .range(start: top, end: bottom), space: .everywhere, count: 100, userId: nil)], pendingReferences: nil)
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.holes(peerId: botId).isEmpty
        }
        XCTAssertFalse(self.server.requestNames.contains(getMessages))

        // The forum goes away; a stored message under a new hole is left out of the answer.
        self.fixture.seedPeers([self.bot(botId, forum: false)])
        self.storeHistoryFillMessages(peerId: botId, ids: [10])
        self.addHistoryFillHole(botId)
        let lower = MessageId(peerId: botId, namespace: Namespaces.Message.Cloud, id: Int32.max - 2)
        self.stateManager.showHistoryHoles([MessageHistoryHolesViewEntry(hole: hole, direction: .range(start: lower, end: bottom), space: .everywhere, count: 100, userId: nil)], pendingReferences: nil)
        self.fixture.eventually(timeout: 10.0) {
            return self.fixture.message(self.messageId(botId, 10)) == nil && !self.fixture.holes(peerId: botId).contains(10)
        }
        XCTAssertTrue(self.server.requestNames.contains(getMessages), "the stored message was not confirmed")
        self.stateManager.showHistoryHoles(Set(), pendingReferences: nil)
    }

    /// The final review's M-4: a cleared history (`resetPeerHoles`, the closure `managedMessageHistoryHoles` returns)
    /// ends the peer's pauses in the machine, so the hole the clear leaves is asked at once rather than after the 20 s
    /// pause of the entry whose fill just ended, as the old path's `resetPeer` forgets its completed entries.
    func testAClearedHistoryIsAskedWithoutThePause() {
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.launchIdle()
        self.server.always(getHistory, { _ in .result(StateSyncApi.messages([])) })

        let views = self.openChat(peerId)
        views.wait { !$0.isEmpty }
        let (resetPeerHoles, holesDisposable) = managedMessageHistoryHoles(accountPeerId: StateSyncFixture.accountPeerId, network: self.network, postbox: self.fixture.postbox, pendingReferences: PendingMessageReferences(), stateManager: self.stateManager)
        defer {
            holesDisposable.dispose()
        }
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.holes(peerId: peerId).isEmpty
        }
        let asked = self.server.requestNames.filter { $0 == getHistory }.count

        // The history is cleared: the same hole is back, and its entry is paused.
        self.addHistoryFillHole(peerId)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(self.server.requestNames.filter { $0 == getHistory }.count, asked, "the paused entry was asked again before the reset")
        resetPeerHoles(peerId)
        self.fixture.eventually(timeout: 5.0) {
            return self.server.requestNames.filter { $0 == getHistory }.count > asked && self.fixture.holes(peerId: peerId).isEmpty
        }
    }

    /// M5's simulator check: a commit that raced a gap (here a hole added over the held fill's range) writes nothing and
    /// is asked again after the account's backoff, not the 20 s pause. On the simulator, an unjoined channel's first poll
    /// answered too long while the channel's open-at-a-post fill was in flight, and the post showed a skeleton for 21 s.
    func testACommitThatRacedAGapIsAskedAgainAtOnce() {
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.launchIdle()
        self.server.on(getHistory, .hold)

        let top = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max - 1)
        let bottom = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1)
        let entry = MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: .range(start: top, end: bottom), space: .everywhere, count: 100, userId: nil)
        self.stateManager.showHistoryHoles([entry], pendingReferences: nil)
        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")

        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 5 ... 15)
        }
        self.server.always(getHistory, { _ in .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)])) })
        XCTAssertTrue(self.server.release(getHistory, with: .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)]))))
        // Asked again well inside the 20 s pause, and stored then.
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.message(self.messageId(peerId, 10)) != nil
        }
        XCTAssertEqual(self.server.requestNames.filter { $0 == getHistory }.count >= 2, true)
        self.stateManager.showHistoryHoles(Set(), pendingReferences: nil)
    }

    /// A channel with post 50 stored above a hole over 1...49, the hole's fill held, and a gap written while it is in
    /// flight: a hole added over the fill's range (`raisesInvalidatedPts`: with the channel's `invalidatedPts` raised
    /// past the page's pts, as a channel's too-long commit does). Returns the channel and whether posts 10 and 20 were
    /// stored by the time the fill ended.
    private func runStaleChannelPage(raisesInvalidatedPts: Bool, pagePts: Int32 = 60) -> (PeerId, Bool) {
        let channel = self.seedChannel(301, pts: 60, storedMessageId: nil)
        self.fixture.storeMessage(peerId: channel, id: 50, timestamp: self.baseDate + 50, authorId: nil, text: "fifty")
        self.fixture.removeAllHoles(peerId: channel)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... 49)
        }
        self.launchIdle()
        self.server.on(getHistory, .hold)

        let hole: MessageHistoryViewHole = .peer(MessageHistoryViewPeerHole(peerId: channel, namespace: Namespaces.Message.Cloud, threadId: nil))
        let entry = MessageHistoryHolesViewEntry(hole: hole, direction: .range(start: self.messageId(channel, 49), end: self.messageId(channel, 1)), space: .everywhere, count: 100, userId: nil)
        let ended = self.fixture.observe(self.stateManager.historyFillEnded(entry))
        self.stateManager.showHistoryHoles([entry], pendingReferences: nil)
        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")

        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 5 ... 15)
            if raisesInvalidatedPts {
                transaction.setPeerChatState(channel, state: ChannelState(pts: 70, invalidatedPts: 70, synchronizedUntilMessageId: nil))
            }
        }
        let posts = [StateSyncApi.channelPost(id: 10, channelId: 301, date: self.baseDate + 10), StateSyncApi.channelPost(id: 20, channelId: 301, date: self.baseDate + 20)]
        XCTAssertTrue(self.server.release(getHistory, with: .result(StateSyncApi.channelMessages(pts: pagePts, posts, chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")]))))
        ended.wait(timeout: 10.0) { !$0.isEmpty }
        self.drainOperationQueue()
        let stored = self.fixture.message(self.messageId(channel, 10)) != nil && self.fixture.message(self.messageId(channel, 20)) != nil
        self.stateManager.showHistoryHoles(Set(), pendingReferences: nil)
        return (channel, stored)
    }

    /// A channel's page sent before a gap writes when the gap raised the channel's `invalidatedPts` past the page's pts
    /// and the page's range ends at or below an id that already existed (the Lean model's `staleCloseOk`, proved safe in
    /// `history_agrees_always`): its posts are stored below `invalidatedPts`, so revalidation checks them when shown, and
    /// its range closes. An unjoined channel opened at a post no longer waits for a second request when its first poll
    /// answers too long meanwhile (M5's simulator check).
    func testAChannelPageSentBeforeAGapThatInvalidatedItWrites() {
        let (channel, stored) = self.runStaleChannelPage(raisesInvalidatedPts: true)
        XCTAssertTrue(stored, "the stale channel page wrote nothing")
        let version = self.fixture.message(self.messageId(channel, 20))?.attributes.compactMap { $0 as? ChannelMessageStateVersionAttribute }.first?.pts
        XCTAssertEqual(version, 60, "the stored post is not below the channel's invalidatedPts")
        XCTAssertFalse(self.fixture.holes(peerId: channel).contains(20), "the page's range was not closed")
    }

    /// ... and when the page was fetched after the gap's snapshot (its pts past the `invalidatedPts` the gap raised since
    /// the request went out): it reflects whatever the gap hid, so it writes and needs no revalidation.
    func testAChannelPageFetchedAfterTheGapsSnapshotWrites() {
        let (channel, stored) = self.runStaleChannelPage(raisesInvalidatedPts: true, pagePts: 80)
        XCTAssertTrue(stored, "a page newer than the gap wrote nothing")
        XCTAssertFalse(self.fixture.holes(peerId: channel).contains(20))
    }

    /// ... but not when the gap left `invalidatedPts` below the page (nothing would revalidate what it writes): it raced,
    /// writes nothing, and is asked again.
    func testAChannelPageSentBeforeAGapThatDidNotInvalidateItWritesNothing() {
        let (channel, stored) = self.runStaleChannelPage(raisesInvalidatedPts: false)
        XCTAssertFalse(stored, "a stale page wrote with nothing to revalidate it")
        XCTAssertTrue(self.fixture.holes(peerId: channel).contains(20))
    }

    /// An unjoined channel opened at a post (seen on the simulator): its resolve already set `invalidatedPts` to the pts
    /// then, the open's fill is in flight while the channel's first poll answers too long at that same pts, and the page
    /// comes back fetched after that snapshot. `invalidatedPts` does not rise, but the channel's own too-long commit
    /// moved its gap epoch: the page reflects whatever the gap hid, and writes.
    func testAChannelPageFetchedAfterTheChannelsTooLongWrites() {
        let channel = self.seedChannel(302, pts: 70, storedMessageId: nil)
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 70, invalidatedPts: 70, synchronizedUntilMessageId: nil))
        }
        self.fixture.storeMessage(peerId: channel, id: 50, timestamp: self.baseDate + 50, authorId: nil, text: "fifty")
        self.fixture.removeAllHoles(peerId: channel)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... 49)
        }
        self.launchIdle()
        self.server.on(getHistory, .hold)

        let hole: MessageHistoryViewHole = .peer(MessageHistoryViewPeerHole(peerId: channel, namespace: Namespaces.Message.Cloud, threadId: nil))
        let entry = MessageHistoryHolesViewEntry(hole: hole, direction: .range(start: self.messageId(channel, 49), end: self.messageId(channel, 1)), space: .everywhere, count: 100, userId: nil)
        let ended = self.fixture.observe(self.stateManager.historyFillEnded(entry))
        self.stateManager.showHistoryHoles([entry], pendingReferences: nil)
        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")

        // The channel's poll answers too long at the pts its state already holds: the core's too-long commit.
        let top = StateSyncApi.channelPost(id: 51, channelId: 302, date: self.baseDate + 51)
        let dialog = StateSyncApi.dialog(peer: .peerChannel(.init(channelId: 302)), topMessage: 51, pts: 70)
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceTooLong(dialog: dialog, messages: [top], chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")])))
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 70, timeout: 30)) })
        self.stateManager.channelWatched(channel)
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference, timeout: 5.0), "the channel was not polled")
        // Post 51 is stored by the too-long commit, in the transaction that moves the channel's gap epoch.
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.message(self.messageId(channel, 51)) != nil
        }
        XCTAssertEqual(self.fixture.channelState(channel)?.invalidatedPts, 70)
        self.drainOperationQueue()

        let posts = [StateSyncApi.channelPost(id: 10, channelId: 302, date: self.baseDate + 10), StateSyncApi.channelPost(id: 20, channelId: 302, date: self.baseDate + 20)]
        XCTAssertTrue(self.server.release(getHistory, with: .result(StateSyncApi.channelMessages(pts: 75, posts, chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")]))))
        ended.wait(timeout: 10.0) { !$0.isEmpty }
        self.drainOperationQueue()
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 20)), "a page fetched after the channel's too-long wrote nothing")
        self.stateManager.channelUnwatched(channel)
        self.stateManager.showHistoryHoles(Set(), pendingReferences: nil)
    }
}
