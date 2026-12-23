import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"
private let search = "messages.search"

/// The Lean sync core M5 plan's history rulings (decision 3), one test each on both targets: on `TelegramCoreTests` the
/// test pins today's behaviour (the defect the ruling removes), on `TelegramCoreTestsLeanSyncCore` the ruling. H-c (a
/// failed confirmation closes nothing and is retried by the machine) is `LeanSyncCoreHistoryTests`'; H-g (the
/// preloader's slots) is the machine's (`SyncCore/Tests/HistoryTests.lean`, the preloader's three slots) and
/// `LeanSyncCoreHistoryTests.testPreloadHoleIsFilledInItsSlot`; H-h moved to M5b (ledger, Task 8). Helpers are in
/// HistoryFillReconciliationTests.swift.
final class HistoryRulingsTests: StateSyncTestCase {
    private var corePath: Bool {
        return StateSyncFixture.useLeanSyncCore
    }

    private func entry(_ peerId: PeerId, threadId: Int64? = nil, direction: MessageHistoryViewRelativeHoleDirection, space: MessageHistoryHoleOperationSpace = .everywhere) -> MessageHistoryHolesViewEntry {
        return MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: threadId)), direction: direction, space: space, count: 100, userId: nil)
    }

    /// One fill of `entry`, as each path runs it: the old path's `fetchMessageHistoryHole`, or the hole shown to the
    /// history machine until the fill ends. Emits when it ends.
    private func fill(_ entry: MessageHistoryHolesViewEntry) -> Signal<Void, NoError> {
        if self.corePath {
            let stateManager: AccountStateManager = self.stateManager
            return Signal { subscriber in
                let disposable = stateManager.historyFillEnded(entry).start(next: { _ in
                    subscriber.putNext(Void())
                    subscriber.putCompletion()
                })
                stateManager.showHistoryHoles([entry], pendingReferences: nil)
                return disposable
            }
        }
        let hole: MessageHistoryViewPeerHole
        switch entry.hole {
        case let .peer(peerHole):
            hole = peerHole
        }
        return fetchMessageHistoryHole(accountPeerId: StateSyncFixture.accountPeerId, source: .network(self.network), postbox: self.fixture.postbox, peerInput: .direct(peerId: hole.peerId, threadId: hole.threadId), namespace: hole.namespace, direction: entry.direction, space: entry.space, count: entry.count)
        |> map { _ in Void() }
    }

    /// Ruling H-a: a fill whose request cannot be built (here a Saved Messages sublist whose sub-peer is not stored)
    /// ends, so its key is free for the next hole and its entry is asked again after the pause. Today it waits for ever
    /// (`.never()`), holding the key for the session.
    func testAFillThatCannotBeBuiltEnds() {
        self.launchIdle()
        let entry = self.entry(StateSyncFixture.accountPeerId, threadId: 777, direction: .range(start: self.messageId(StateSyncFixture.accountPeerId, Int32.max - 1), end: self.messageId(StateSyncFixture.accountPeerId, 1)))
        let ended = self.fixture.observe(self.fill(entry))
        if self.corePath {
            ended.wait(timeout: 5.0) { !$0.isEmpty }
        } else {
            Thread.sleep(forTimeInterval: 1.0)
            XCTAssertTrue(ended.values.isEmpty, "the old path's fill ended")
        }
        XCTAssertFalse(self.server.requestNames.contains(getHistory))
    }

    /// Ruling H-b: a fill whose views all went away cancels its request. Today it keeps running (the manager's stash is
    /// commented out), a confirmation included.
    func testAFillWhoseViewWentAwayIsCancelled() {
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.launchIdle()
        self.server.on(getHistory, .hold)

        let view = self.fixture.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 20, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: []).start()
        let (_, holesDisposable) = managedMessageHistoryHoles(accountPeerId: StateSyncFixture.accountPeerId, network: self.network, postbox: self.fixture.postbox, pendingReferences: PendingMessageReferences(), stateManager: self.corePath ? self.stateManager : nil)
        defer {
            holesDisposable.dispose()
        }
        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")
        let index = self.server.requests.lastIndex(where: { $0.name == getHistory })!

        view.dispose()
        if self.corePath {
            self.fixture.eventually(timeout: 5.0) {
                return self.server.cancelled.contains(index)
            }
        } else {
            Thread.sleep(forTimeInterval: 0.5)
            XCTAssertFalse(self.server.cancelled.contains(index), "the old path cancelled the fill")
        }
    }

    /// Ruling H-d: a page sent before a gap (here the account reset, which rebuilds the history it resets) writes
    /// nothing; its hole is asked again. Today it is stored and closes its range over what the reset left.
    func testAPageSentBeforeAResetWritesNothing() {
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.launchIdle()
        self.server.on(getHistory, .hold)
        self.server.always(Name.getDialogs, { _ in .result(StateSyncApi.dialogs()) })
        self.server.always(Name.getPinnedDialogs, { _ in .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 500, date: self.baseDate, seq: 10))) })
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 500)))
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)) })

        let entry = self.entry(peerId, direction: .range(start: self.messageId(peerId, Int32.max - 1), end: self.messageId(peerId, 1)))
        let ended = self.fixture.observe(self.fill(entry))
        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")

        self.stateManager.reset()
        self.fixture.eventually { self.fixture.accountState()?.state?.pts == 500 }
        XCTAssertTrue(self.server.release(getHistory, with: .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)]))))
        ended.wait(timeout: 10.0) { !$0.isEmpty }
        self.drainOperationQueue()

        if self.corePath {
            XCTAssertNil(self.fixture.message(self.messageId(peerId, 10)), "a page sent before the reset was written")
        } else {
            XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 10)))
        }
        self.stateManager.showHistoryHoles(Set(), pendingReferences: nil)
    }

    /// Ruling H-d, any writer: a hole added over the fill's range while its request was in flight (here a plain
    /// `addHole` over ids already in the hole, as a missed-id gap writes one, which leaves the hole table as it was)
    /// makes the page write nothing, and the hole stays to be asked again. Today the page is stored and the hole closed.
    func testAHoleAddedDuringTheFillIsNotClosed() {
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.launchIdle()
        self.server.on(getHistory, .hold)

        let entry = self.entry(peerId, direction: .range(start: self.messageId(peerId, Int32.max - 1), end: self.messageId(peerId, 1)))
        let ended = self.fixture.observe(self.fill(entry))
        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")

        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 5 ... 15)
        }
        XCTAssertTrue(self.server.release(getHistory, with: .result(StateSyncApi.messages([self.incomingMessage(10, from: 500, date: self.baseDate)]))))
        ended.wait(timeout: 10.0) { !$0.isEmpty }
        self.drainOperationQueue()

        let holes = self.fixture.transaction { transaction -> IndexSet in
            return transaction.getHoles(peerId: peerId, namespace: Namespaces.Message.Cloud)
        } ?? IndexSet()
        if self.corePath {
            XCTAssertNil(self.fixture.message(self.messageId(peerId, 10)), "a page sent before the hole was added was written")
            XCTAssertTrue(holes.contains(integersIn: 1 ..< Int(Int32.max - 1)), "the hole was closed: \(holes)")
        } else {
            XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 10)))
            XCTAssertFalse(holes.contains(10))
        }
        self.stateManager.showHistoryHoles(Set(), pendingReferences: nil)
    }

    /// Ruling H-e: every kind asks with `getHistory`'s bounds; an upward tag fill of `1 ... 1` asks up to and including
    /// its end (`max_id` 2). Today the other kinds send `max_id = end`, which leaves the end out.
    func testATagFillIncludesItsEndId() {
        let peerId = self.seedUserChat(500)
        self.launchIdle()
        self.server.always(search, { _ in .result(StateSyncApi.messages([])) })

        let entry = self.entry(peerId, direction: .range(start: self.messageId(peerId, 1), end: self.messageId(peerId, 1)), space: .tag(.photoOrVideo))
        let ended = self.fixture.observe(self.fill(entry))
        XCTAssertTrue(self.server.waitForRequest(search), "no fill was sent: \(self.server.requestNames)")
        ended.wait(timeout: 10.0) { !$0.isEmpty }

        let maxId: Int32 = self.corePath ? 2 : 1
        let expected = Api.functions.messages.search(flags: 0, peer: .inputPeerUser(.init(userId: 500, accessHash: 1)), q: "", fromId: nil, savedPeerId: nil, savedReaction: nil, topMsgId: nil, filter: .inputMessagesFilterPhotoVideo, minDate: 0, maxDate: 0, offsetId: 1, addOffset: -100, limit: 100, maxId: maxId, minId: 0, hash: 0).1.makeData()
        XCTAssertEqual(self.server.requests.first(where: { $0.name == search })?.payload, expected)
        self.stateManager.showHistoryHoles(Set(), pendingReferences: nil)
    }

    /// Ruling H-f: a thread context's hole is of its own peer and thread. Today a thread of another chat with the same
    /// id is taken for it.
    func testAThreadsHoleIsOfItsOwnChat() {
        let mine = self.messageId(PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(301)), 1).peerId
        let other = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(302))
        let otherEntry = self.entry(other, threadId: 5, direction: .range(start: self.messageId(other, 100), end: self.messageId(other, 1)))

        let found = replyThreadHoleEntry([otherEntry], peerId: mine, threadId: 5, matchesPeer: self.corePath)
        if self.corePath {
            XCTAssertNil(found, "another chat's thread was taken for this one's")
        } else {
            XCTAssertEqual(found, otherEntry)
        }
    }
}
