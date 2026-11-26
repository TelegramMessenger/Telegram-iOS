import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let readHistory = "messages.readHistory"
private let readDiscussion = "messages.readDiscussion"
private let getHistory = "messages.getHistory"

/// The core path's read state (M6a): the read-state operations the store holds (Postbox's synchronize-read-state table,
/// fed by `managedSynchronizePeerReadStates`; `PreferencesKeys.pendingThreadReads`, fed by `managedThreadReadPushes`) go
/// to the read state's machine, which sends each request once, at most three at once, backs a transient failure off
/// with the account's curve, and commits guarded by the store's local mark. Only on `TelegramCoreTestsLeanSyncCore`
/// (`LEAN_SYNC_CORE=1`).
final class LeanSyncCoreReadStateTests: StateSyncTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's tests run on TelegramCoreTestsLeanSyncCore")
        try super.setUpWithError()
    }

    private var manager: Disposable?

    override func tearDown() {
        self.manager?.dispose()
        self.manager = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// A private chat with user `userId` holding incoming messages 1 ... `top`, its history loaded, nothing read.
    private func chat(_ userId: Int64, top: Int32) -> PeerId {
        let peerId = self.seedUserChat(userId)
        for id in 1 ... top {
            self.fixture.storeMessage(peerId: peerId, id: id, timestamp: self.baseDate + id, authorId: peerId, text: "in \(id)")
        }
        self.fixture.removeAllHoles(peerId: peerId)
        self.fixture.seedReadState(peerId: peerId, maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: top, count: top)
        return peerId
    }

    /// Reads `peerId` locally up to message `id`, as opening it does: the local mark moves and a push is stored.
    private func readLocally(_ peerId: PeerId, _ id: Int32) {
        let index = self.fixture.message(self.messageId(peerId, id))!.index
        let stateManager = self.stateManager!
        self.fixture.transaction { transaction -> Void in
            _internal_applyMaxReadIndexInteractively(transaction: transaction, stateManager: stateManager, index: index)
        }
    }

    private func startManager() {
        self.manager = managedSynchronizePeerReadStates(network: self.network, postbox: self.fixture.postbox, stateManager: self.stateManager).start()
    }

    private func slot(_ peerId: PeerId) -> PeerReadStateSynchronizationOperation? {
        return self.fixture.wait(self.fixture.postbox.synchronizePeerReadStatesView() |> map { $0.operations[peerId] }) ?? nil
    }

    private func cloudReadState(_ peerId: PeerId) -> PeerReadState? {
        return self.fixture.transaction { transaction -> PeerReadState? in
            return transaction.getPeerReadStates(peerId)?.first(where: { $0.0 == Namespaces.Message.Cloud })?.1
        } ?? nil
    }

    private func readHistoryAnswer() -> ScriptedAnswer {
        return .result(Api.messages.AffectedMessages.affectedMessages(.init(pts: 100, ptsCount: 0)))
    }

    private func count(_ name: String) -> Int {
        return self.server.requestNames.filter { $0 == name }.count
    }

    /// The marks the requests named `name` sent, in order (`max_id` / `read_max_id` is each function's last field).
    private func sentMarks(_ name: String) -> [Int32] {
        return self.server.requests.filter { $0.name == name }.compactMap { request -> Int32? in
            let payload = request.payload
            guard payload.count >= 4 else {
                return nil
            }
            return payload.suffix(4).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        }
    }

    // MARK: - Tests

    /// A local read is pushed once (`messages.readHistory` with the local mark) and its slot settled.
    func testALocalReadIsPushedOnceAndItsSlotSettled() {
        self.launchIdle()
        let peerId = self.chat(200, top: 2)
        self.readLocally(peerId, 2)
        self.server.always(readHistory, { _ in self.readHistoryAnswer() })

        self.startManager()
        self.fixture.eventually { self.slot(peerId) == nil }
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertEqual(self.sentMarks(readHistory), [2], "not pushed once: \(self.server.requestNames)")
        guard case let .idBased(maxIncomingReadId, _, _, count, _)? = self.cloudReadState(peerId) else {
            XCTFail("no read state")
            return
        }
        XCTAssertEqual(maxIncomingReadId, 2)
        XCTAssertEqual(count, 0)
    }

    /// A transient failure puts the push back behind the account's backoff and frees its slot: with three pushes failing
    /// at once, the fourth chat's push goes out before any of them is asked again; then all are pushed and settled.
    func testATransientFailureIsRetriedAfterTheBackoffAndFreesTheSlot() {
        self.launchIdle()
        let peers = (1 ... 4).map { self.chat(Int64(200 + $0), top: Int32($0)) }
        for (index, peerId) in peers.enumerated() {
            self.readLocally(peerId, Int32(index + 1))
        }
        for _ in 0 ..< 3 {
            self.server.on(readHistory, .error(code: 500, text: "INTERNAL"))
        }
        self.server.always(readHistory, { _ in self.readHistoryAnswer() })

        self.startManager()
        self.fixture.eventually { peers.allSatisfy { self.slot($0) == nil } }

        let marks = self.sentMarks(readHistory)
        XCTAssertEqual(marks.count, 7, "not four pushes and three retries: \(marks)")
        if marks.count == 7 {
            let failed = Set(marks.prefix(3))
            XCTAssertEqual(failed.count, 3, "a chat was sent twice among the first three: \(marks)")
            XCTAssertFalse(failed.contains(marks[3]), "the freed slot did not go to the fourth chat first: \(marks)")
            XCTAssertEqual(Set(marks.suffix(3)), failed, "the failed pushes were not asked again: \(marks)")
        }
    }

    /// At most three requests at once: a fourth chat's push waits until one ends.
    func testAtMostThreeAtOnce() {
        self.launchIdle()
        let peers = (1 ... 4).map { self.chat(Int64(210 + $0), top: Int32($0)) }
        for (index, peerId) in peers.enumerated() {
            self.readLocally(peerId, Int32(index + 1))
        }
        self.server.always(readHistory, { _ in .hold })

        self.startManager()
        XCTAssertTrue(self.server.waitForRequest(readHistory, count: 3))
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(self.count(readHistory), 3, "not three at once: \(self.server.requestNames)")

        XCTAssertTrue(self.server.release(readHistory, with: self.readHistoryAnswer()))
        XCTAssertTrue(self.server.waitForRequest(readHistory, count: 4), "the fourth push did not go when one ended")
        while self.server.release(readHistory, with: self.readHistoryAnswer()) {
        }
        self.fixture.eventually { peers.allSatisfy { self.slot($0) == nil } }
    }

    /// A validation that finds the server behind the local mark pushes it (once), and does not validate again.
    func testAValidationFindingTheServerBehindPushes() {
        self.launchIdle()
        let peerId = self.chat(220, top: 3)
        self.fixture.seedReadState(peerId: peerId, maxIncomingReadId: 3, maxOutgoingReadId: 0, maxKnownId: 3, count: 0)
        self.fixture.transaction { transaction -> Void in
            transaction.setNeedsIncomingReadStateSynchronization(peerId)
        }
        self.server.always(getHistory, { _ in .result(StateSyncApi.messages([self.incomingMessage(3, from: 220, date: self.baseDate + 3)])) })
        self.server.always(Name.getPeerDialogs, { _ in .result(StateSyncApi.peerDialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(220), topMessage: 3, readInboxMaxId: 1, unreadCount: 2)], state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))) })
        self.server.always(readHistory, { _ in self.readHistoryAnswer() })

        self.startManager()
        self.fixture.eventually { self.slot(peerId) == nil }
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertEqual(self.count(Name.getPeerDialogs), 1, "validated again: \(self.server.requestNames)")
        XCTAssertEqual(self.sentMarks(readHistory), [3], "the local mark was not pushed: \(self.server.requestNames)")
        guard case let .idBased(maxIncomingReadId, _, _, count, _)? = self.cloudReadState(peerId) else {
            XCTFail("no read state")
            return
        }
        XCTAssertEqual(maxIncomingReadId, 3, "the server's mark was written over the local one")
        XCTAssertEqual(count, 0)
    }

    /// A push queued to sync after it (`thenSync`: the account reset keeps a local read the server has not got yet on a
    /// chat whose answer it re-checks) is validated once the push has committed, as the old path's synchronizer does, so
    /// the server's read state is written (its outgoing mark 2 here). The core path pushed, confirmed and asked nothing.
    func testAPushQueuedToSyncAfterItIsValidatedOnceItCommits() {
        self.launchIdle()
        let peerId = self.chat(240, top: 3)
        self.fixture.seedReadState(peerId: peerId, maxIncomingReadId: 3, maxOutgoingReadId: 0, maxKnownId: 3, count: 0)
        self.fixture.transaction { transaction -> Void in
            transaction.setNeedsIncomingReadStatePush(peerId, thenSync: true)
        }
        self.server.always(getHistory, { _ in .result(StateSyncApi.messages([self.incomingMessage(3, from: 240, date: self.baseDate + 3)])) })
        self.server.always(Name.getPeerDialogs, { _ in .result(StateSyncApi.peerDialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(240), topMessage: 3, readInboxMaxId: 3, readOutboxMaxId: 2, unreadCount: 0)], state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))) })
        self.server.always(readHistory, { _ in self.readHistoryAnswer() })

        self.startManager()
        self.fixture.eventually { self.count(Name.getPeerDialogs) == 1 && self.slot(peerId) == nil }
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertEqual(self.sentMarks(readHistory), [3], "the local mark was not pushed once: \(self.server.requestNames)")
        XCTAssertEqual(self.count(Name.getPeerDialogs), 1, "the push queued to sync after it was not validated once: \(self.server.requestNames)")
        guard case let .idBased(maxIncomingReadId, maxOutgoingReadId, _, count, _)? = self.cloudReadState(peerId) else {
            XCTFail("no read state")
            return
        }
        XCTAssertEqual(maxIncomingReadId, 3)
        XCTAssertEqual(maxOutgoingReadId, 2, "the server's read state was not written after the push")
        XCTAssertEqual(count, 0)
    }

    /// A chat read with no read state stored: Postbox queues a push to sync after it (`Push(thenSync: true)`) with
    /// nothing to push, and the chat is validated, as on the old path, so the server's read state is stored. The core path
    /// confirmed the push and asked nothing, leaving the chat without a read state.
    func testAPushWithNothingToPushQueuedToSyncAfterItIsValidated() {
        self.launchIdle()
        let peerId = self.seedUserChat(241)
        for id: Int32 in 1 ... 3 {
            self.fixture.storeMessage(peerId: peerId, id: id, timestamp: self.baseDate + id, authorId: peerId, text: "in \(id)")
        }
        self.fixture.removeAllHoles(peerId: peerId)
        XCTAssertNil(self.cloudReadState(peerId), "precondition: no read state stored")
        self.fixture.transaction { transaction -> Void in
            transaction.setNeedsIncomingReadStatePush(peerId, thenSync: true)
        }
        self.server.always(getHistory, { _ in .result(StateSyncApi.messages([self.incomingMessage(3, from: 241, date: self.baseDate + 3)])) })
        self.server.always(Name.getPeerDialogs, { _ in .result(StateSyncApi.peerDialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(241), topMessage: 3, readInboxMaxId: 2, readOutboxMaxId: 1, unreadCount: 1)], state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))) })
        self.server.always(readHistory, { _ in self.readHistoryAnswer() })

        self.startManager()
        self.fixture.eventually { self.count(Name.getPeerDialogs) == 1 && self.slot(peerId) == nil }
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertEqual(self.count(Name.getPeerDialogs), 1, "the chat without a read state was not validated once: \(self.server.requestNames)")
        guard case let .idBased(maxIncomingReadId, _, _, count, _)? = self.cloudReadState(peerId) else {
            XCTFail("the server's read state was not stored")
            return
        }
        XCTAssertEqual(maxIncomingReadId, 2)
        XCTAssertEqual(count, 1)
    }

    /// A validation's commit over a newer local mark writes nothing: the chat is read locally while `getPeerDialogs` is
    /// in flight, and the server's older state (read 1, nothing unread: a state the write's own keep-the-local-mark rule
    /// does not cover, so only the commit's guard keeps it out) is not stored; the newer mark is pushed.
    func testACommitOverANewerLocalMarkWritesNothing() {
        self.launchIdle()
        let peerId = self.chat(230, top: 3)
        self.fixture.transaction { transaction -> Void in
            transaction.setNeedsIncomingReadStateSynchronization(peerId)
        }
        self.server.always(getHistory, { _ in .result(StateSyncApi.messages([self.incomingMessage(3, from: 230, date: self.baseDate + 3)])) })
        self.server.on(Name.getPeerDialogs, .hold)
        self.server.always(readHistory, { _ in self.readHistoryAnswer() })

        self.startManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        self.readLocally(peerId, 3)
        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(StateSyncApi.peerDialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(230), topMessage: 3, readInboxMaxId: 1, unreadCount: 0)], state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10)))))
        self.fixture.eventually { self.slot(peerId) == nil }
        Thread.sleep(forTimeInterval: 0.3)

        guard case let .idBased(maxIncomingReadId, _, _, count, _)? = self.cloudReadState(peerId) else {
            XCTFail("no read state")
            return
        }
        XCTAssertEqual(maxIncomingReadId, 3, "the stale server state was written over the newer local mark")
        XCTAssertEqual(count, 0)
        XCTAssertEqual(self.sentMarks(readHistory), [3], "the newer local mark was not pushed: \(self.server.requestNames)")
    }

    /// A definite answer settles the slot (logged), not asked again.
    func testADefiniteAnswerSettlesTheSlot() {
        self.launchIdle()
        let peerId = self.chat(240, top: 2)
        self.readLocally(peerId, 2)
        self.server.always(readHistory, { _ in .error(code: 400, text: "PEER_ID_INVALID") })

        self.startManager()
        self.fixture.eventually { self.slot(peerId) == nil }
        Thread.sleep(forTimeInterval: 0.5)

        XCTAssertEqual(self.count(readHistory), 1, "a definite answer was asked again: \(self.server.requestNames)")
    }

    /// A thread read (`PendingThreadReads`) is a slot of its own: pushed via `messages.readDiscussion` with its mark, then
    /// dropped from the queue.
    func testAThreadReadIsPushedViaReadDiscussion() {
        self.launchIdle()
        let channel = self.seedChannel(300, pts: 10, storedMessageId: nil)
        self.fixture.transaction { transaction -> Void in
            addPendingThreadRead(transaction: transaction, peerId: channel, threadId: 5, maxId: 20)
        }
        self.server.always(readDiscussion, { _ in .result(Api.Bool.boolTrue) })

        let pushes = managedThreadReadPushes(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager).start()
        self.fixture.eventually {
            return self.fixture.transaction { transaction -> Bool in
                return (transaction.getPreferencesEntry(key: PreferencesKeys.pendingThreadReads)?.get(PendingThreadReads.self)?.items ?? []).isEmpty
            } ?? false
        }
        Thread.sleep(forTimeInterval: 0.3)
        pushes.dispose()

        XCTAssertEqual(self.sentMarks(readDiscussion), [20], "not pushed once with its mark: \(self.server.requestNames)")
    }

    // MARK: - Launch sync time, Part 4d: what is stored before the launch

    /// A launch whose getDifference the server holds, the manager made (and fed by the caller) before it.
    private func launchHeldAfterFeeding() {
        Thread.sleep(forTimeInterval: 0.3)
        self.managerQueueRoundTrip()
        self.server.on(Name.getDifference, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
    }

    private func releaseCatchUp() {
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))
    }

    /// A validation stored and fed before the core launched waits for the launch's catch-up to be released, as one fed
    /// during it does: before the main app's first launch the hold counts as on.
    func testAValidationStoredBeforeTheLaunchIsHeld() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        let peerId = self.chat(230, top: 3)
        self.fixture.transaction { transaction -> Void in
            transaction.setNeedsIncomingReadStateSynchronization(peerId)
        }
        self.server.always(getHistory, { _ in .result(StateSyncApi.messages([self.incomingMessage(3, from: 230, date: self.baseDate + 3)])) })
        self.server.always(Name.getPeerDialogs, { _ in .result(StateSyncApi.peerDialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(230), topMessage: 3, readInboxMaxId: 1, unreadCount: 2)], state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))) })
        self.startManager()
        self.launchHeldAfterFeeding()

        XCTAssertFalse(self.server.waitForRequest(Name.getPeerDialogs, timeout: 1.0), "held at the start: \(self.server.requestNames)")
        self.releaseCatchUp()
        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs), "sent at the release")
    }

    /// A read stored and fed before the core launched is an edit: it goes out during the launch's catch-up.
    func testAPushStoredBeforeTheLaunchGoesOutDuringTheCatchUp() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        let peerId = self.chat(231, top: 3)
        self.readLocally(peerId, 3)
        self.server.always(readHistory, { _ in self.readHistoryAnswer() })
        self.startManager()
        self.launchHeldAfterFeeding()

        XCTAssertTrue(self.server.waitForRequest(readHistory, timeout: 5.0), "pushed during the catch-up: \(self.server.requestNames)")
        XCTAssertEqual(self.sentMarks(readHistory), [3])
        self.releaseCatchUp()
    }
}
