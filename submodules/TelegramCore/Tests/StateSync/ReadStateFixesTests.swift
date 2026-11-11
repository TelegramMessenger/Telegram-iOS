import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// M6's decision 0, the read-state defects fixed on both paths (`docs/superpowers/plans/2026-11-01-lean-sync-core-m6.md`,
/// "Defects found" R-1 to R-6): the read-state synchronizer (`synchronizePeerReadState`, its manager
/// `managedSynchronizePeerReadStates`), the writers of the server's read state, and thread reads.
final class ReadStateFixesTests: StateSyncTestCase {
    private let userId: Int64 = 200

    private var user: PeerId {
        return StateSyncFixture.userPeerId(self.userId)
    }

    // MARK: - Helpers

    /// A launched account (pts 100) with a private chat holding `incoming` incoming and `outgoing` outgoing messages,
    /// its history fully loaded, the server's read state `maxIncomingReadId` 0 and every incoming message unread.
    private func launchWithChat(incoming: [Int32], outgoing: [Int32] = []) {
        self.launchIdle()
        self.seedUserChat(self.userId)
        for id in incoming {
            self.fixture.storeMessage(peerId: self.user, id: id, timestamp: self.baseDate + id, authorId: self.user, text: "in \(id)")
        }
        for id in outgoing {
            self.fixture.storeMessage(peerId: self.user, id: id, timestamp: self.baseDate + id, authorId: StateSyncFixture.accountPeerId, text: "out \(id)", incoming: false)
        }
        self.fixture.removeAllHoles(peerId: self.user)
        let top = (incoming + outgoing).max() ?? 0
        self.fixture.seedReadState(peerId: self.user, maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: top, count: Int32(incoming.count))
    }

    /// Reads the chat locally up to message `id`, as opening it does: the local mark moves and a push is queued.
    private func readLocally(_ id: Int32) {
        let index = self.fixture.message(self.messageId(self.user, id))!.index
        let stateManager = self.stateManager!
        self.fixture.transaction { transaction -> Void in
            _internal_applyMaxReadIndexInteractively(transaction: transaction, stateManager: stateManager, index: index)
        }
    }

    /// The peer's queued read-state operation, as the manager sees it.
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

    /// Runs one synchronization of `peerId` to its end: "completed", or "retry" when it failed asking to be run again.
    private func synchronize(_ peerId: PeerId, push: Bool, validate: Bool, timeout: Double = 10.0, file: StaticString = #filePath, line: UInt = #line) -> String? {
        let signal: Signal<String, NoError> = synchronizePeerReadState(network: self.network, postbox: self.fixture.postbox, stateManager: self.stateManager, peerId: peerId, push: push, validate: validate)
        |> map { _ -> String in }
        |> then(Signal<String, PeerReadStateValidationError>.single("completed"))
        |> `catch` { _ -> Signal<String, NoError> in
            return .single("retry")
        }
        return self.fixture.wait(signal, timeout: timeout, file: file, line: line)
    }

    private func count(_ name: String) -> Int {
        return self.server.requestNames.filter { $0 == name }.count
    }

    // MARK: - R-1: a failed push is asked again

    /// R-1: a push whose `messages.readHistory` fails with a transient error is asked again with the backoff (it was
    /// swallowed: the server never got the mark and nothing retried it), and confirmed once it succeeds.
    func testAFailedPushIsAskedAgainWithTheBackoff() {
        self.launchWithChat(incoming: [1, 2])
        self.readLocally(2)
        XCTAssertEqual(self.slot(self.user), .Push(state: self.fixture.combinedReadState(self.user), thenSync: false))
        self.server.on("messages.readHistory", .error(code: 500, text: "INTERNAL"))
        self.server.on("messages.readHistory", self.readHistoryAnswer())

        XCTAssertEqual(self.synchronize(self.user, push: true, validate: false), "completed")

        XCTAssertEqual(self.count("messages.readHistory"), 2, "the failed push was not asked again: \(self.server.requestNames)")
        XCTAssertNil(self.slot(self.user))
    }

    /// R-1: a definite answer ends the push (logged), and the operation is confirmed.
    func testADefinitelyRejectedPushEnds() {
        self.launchWithChat(incoming: [1, 2])
        self.readLocally(2)
        self.server.on("messages.readHistory", .error(code: 400, text: "PEER_ID_INVALID"))

        XCTAssertEqual(self.synchronize(self.user, push: true, validate: false), "completed")

        XCTAssertEqual(self.count("messages.readHistory"), 1)
        XCTAssertNil(self.slot(self.user))
    }

    /// R-1: the verify step confirms only when the pushed mark covers the local one. A read over an outgoing message
    /// while the push was in flight moves the local mark and keeps the count; it was confirmed on the equal count and
    /// the newer mark's queued push erased.
    func testAPushIsNotConfirmedWhenTheLocalMarkMovedPastIt() {
        self.launchWithChat(incoming: [1], outgoing: [2])
        self.readLocally(1)
        self.server.on("messages.readHistory", .hold)

        let result = Atomic<String?>(value: nil)
        let disposable = (synchronizePeerReadState(network: self.network, postbox: self.fixture.postbox, stateManager: self.stateManager, peerId: self.user, push: true, validate: false)
        |> map { _ -> String in }
        |> then(Signal<String, PeerReadStateValidationError>.single("completed"))
        |> `catch` { _ -> Signal<String, NoError> in
            return .single("retry")
        }).start(next: { value in
            let _ = result.swap(value)
        })
        XCTAssertTrue(self.server.waitForRequest("messages.readHistory"))
        self.readLocally(2)
        guard case let .idBased(maxIncomingReadId, _, _, count, _)? = self.cloudReadState(self.user) else {
            XCTFail("no read state")
            return
        }
        XCTAssertEqual(maxIncomingReadId, 2)
        XCTAssertEqual(count, 0)
        XCTAssertTrue(self.server.release("messages.readHistory", with: self.readHistoryAnswer()))
        self.fixture.eventually { result.with { $0 } != nil }
        disposable.dispose()

        XCTAssertEqual(result.with { $0 }, "retry")
        guard case .Push? = self.slot(self.user) else {
            XCTFail("the newer mark's push was confirmed unsent: \(String(describing: self.slot(self.user)))")
            return
        }
    }

    // MARK: - R-2, R-3: a server read state behind the local mark keeps it, and its push

    /// Replays `operations` over the stored account state, verified, without the state manager.
    private func replay(_ operations: [AccountStateMutationOperation]) -> Bool {
        let snapshot = self.fixture.accountState()!.state!
        let initialState = AccountInitialState(state: snapshot, peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        var state = AccountMutableState(initialState: initialState, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        state.operations.append(contentsOf: operations)
        let finalState = AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false)
        let replayer = FinalStateReplayer(accountManager: self.fixture.accountManager, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, encryptionProvider: UnusedEncryptionProvider(), auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), messagesRemovedContext: MessagesRemovedContext())
        return self.fixture.transaction { transaction -> Bool in
            return replayer.applyReplay(finalState, policy: .verified, removePossiblyDeliveredMessagesUniqueIds: [:], transaction: transaction) != nil
        } ?? false
    }

    private func assertLocalMarkKeptAndPushed(_ maxIncomingReadId: Int32, count: Int32, file: StaticString = #filePath, line: UInt = #line) {
        guard case let .idBased(storedMaxIncomingReadId, _, _, storedCount, _)? = self.cloudReadState(self.user) else {
            XCTFail("no read state", file: file, line: line)
            return
        }
        XCTAssertEqual(storedMaxIncomingReadId, maxIncomingReadId, "the local mark was overwritten", file: file, line: line)
        XCTAssertEqual(storedCount, count, file: file, line: line)
        guard case .Push? = self.slot(self.user) else {
            XCTFail("the local mark's push was not kept: \(String(describing: self.slot(self.user)))", file: file, line: line)
            return
        }
    }

    /// R-2: the replay of a server read state behind the local mark keeps the mark, and its push. It queued a validation
    /// and reset the read state in the same transaction, which cleared the slot: nothing reconciled.
    func testAReplayedReadStateBehindTheLocalMarkKeepsItsPush() {
        self.launchWithChat(incoming: [1, 2, 3])
        self.readLocally(3)

        XCTAssertTrue(self.replay([.ResetReadState(peerId: self.user, namespace: Namespaces.Message.Cloud, maxIncomingReadId: 1, maxOutgoingReadId: 0, maxKnownId: 3, count: 2, markedUnread: false)]))

        self.assertLocalMarkKeptAndPushed(3, count: 0)
    }

    /// R-2: an inbox read update (with the account's pts) behind the local mark keeps the mark, its count and its push.
    func testAReplayedInboxReadBehindTheLocalMarkKeepsItsPush() {
        self.launchWithChat(incoming: [1, 2, 3])
        self.readLocally(3)

        XCTAssertTrue(self.replay([.ResetIncomingReadState(groupId: .root, peerId: self.user, namespace: Namespaces.Message.Cloud, maxIncomingReadId: 1, count: 2, pts: 100)]))

        self.assertLocalMarkKeptAndPushed(3, count: 0)
    }

    /// R-3: a chat-list page whose dialog is behind the local mark keeps the mark and its push. It overwrote both.
    func testAChatListPageBehindTheLocalMarkKeepsItAndItsPush() {
        self.launchWithChat(incoming: [1, 2, 3])
        self.readLocally(3)
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(self.userId), topMessage: 3, readInboxMaxId: 1, unreadCount: 2)], messages: [self.incomingMessage(3, from: self.userId, date: self.baseDate + 3)], users: [StateSyncApi.user(id: self.userId, firstName: "U\(self.userId)")])))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))))
        let rootHole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))

        let finished: Signal<Bool, NoError> = fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: .root, hole: rootHole)
        |> map { _ -> Bool in }
        |> then(Signal<Bool, NoError>.single(true))
        XCTAssertEqual(self.fixture.wait(finished), true)

        self.assertLocalMarkKeptAndPushed(3, count: 0)
    }

    /// R-2, R-3: validation that finds the server behind the local mark keeps the mark and queues its push; it asked to
    /// be run again at once, and found the server behind again.
    func testValidationThatFindsTheServerBehindPushes() {
        self.launchWithChat(incoming: [1, 2, 3])
        self.readLocally(3)
        self.server.on("messages.getHistory", .result(StateSyncApi.messages([self.incomingMessage(3, from: self.userId, date: self.baseDate + 3)])))
        self.server.on(Name.getPeerDialogs, .result(StateSyncApi.peerDialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(self.userId), topMessage: 3, readInboxMaxId: 1, unreadCount: 2)], state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))))

        XCTAssertEqual(self.synchronize(self.user, push: false, validate: true), "completed")

        self.assertLocalMarkKeptAndPushed(3, count: 0)
    }

    // MARK: - R-4: the manager's retries back off

    /// R-4: an operation that keeps failing (a validation whose `getPeerDialogs` answer leaves the chat out asks to be run
    /// again) runs again after the account's backoff (200 ms per failure, at most 5 s), not at once: it was a tight loop
    /// of two requests. Within 1.5 s the backoff allows rounds at about 0, 0.2, 0.6 and 1.2 s.
    func testTheManagersRetriesBackOff() {
        self.launchWithChat(incoming: [1, 2, 3])
        let history = StateSyncApi.messages([self.incomingMessage(3, from: self.userId, date: self.baseDate + 3)])
        let dialogs = StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))
        self.server.always("messages.getHistory", { _ in .result(history) })
        self.server.always(Name.getPeerDialogs, { _ in .result(dialogs) })
        self.fixture.transaction { transaction -> Void in
            transaction.setNeedsIncomingReadStateSynchronization(self.user)
        }

        let manager = managedSynchronizePeerReadStates(network: self.network, postbox: self.fixture.postbox, stateManager: self.stateManager).start()
        Thread.sleep(forTimeInterval: 1.5)
        manager.dispose()
        let rounds = self.count(Name.getPeerDialogs)

        XCTAssertGreaterThanOrEqual(rounds, 2, "the operation was not run again")
        XCTAssertLessThanOrEqual(rounds, 6, "the operation ran again without backing off: \(rounds) rounds in 1.5 s")
    }

    /// R-4, issue #217: an operation for a stored peer that cannot be named (`apiInputPeer` is nil: a user stored
    /// without an access hash) fails before any request, so the manager's backoff is all that paces it. In 13.2.1 it ran
    /// again at once: a profile of the App Store build had four threads spinning through `loadedPeerWithId`, the
    /// failure and the restart, about 120% CPU with no request in flight. It backs off instead, and is still pushed once
    /// the peer can be named (it does not give up).
    func testAnOperationForAPeerThatCannotBeNamedBacksOffAndIsPushedOnceItCanBe() {
        self.launchIdle()
        self.fixture.seedPeers([StateSyncFixture.makeUser(id: self.user, accessHash: nil, firstName: "U\(self.userId)")])
        self.fixture.seedChat(peerId: self.user)
        for id: Int32 in [1, 2] {
            self.fixture.storeMessage(peerId: self.user, id: id, timestamp: self.baseDate + id, authorId: self.user, text: "in \(id)")
        }
        self.fixture.removeAllHoles(peerId: self.user)
        self.fixture.seedReadState(peerId: self.user, maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 2, count: 2)
        self.readLocally(2)
        XCTAssertNotNil(self.slot(self.user))
        self.server.always("messages.readHistory", { _ in self.readHistoryAnswer() })

        let requestsBefore = self.server.requestNames
        let cpuBefore = processCPUTime()
        let manager = managedSynchronizePeerReadStates(network: self.network, postbox: self.fixture.postbox, stateManager: self.stateManager).start()
        Thread.sleep(forTimeInterval: 1.5)
        let cpu = processCPUTime() - cpuBefore

        XCTAssertLessThan(cpu, 0.5, "the operation ran again without backing off: \(cpu) s of CPU in 1.5 s")
        XCTAssertEqual(self.server.requestNames, requestsBefore, "a request went out for a peer that cannot be named")
        XCTAssertNotNil(self.slot(self.user), "the operation was dropped while the peer could not be named")

        self.fixture.seedPeers([StateSyncFixture.makeUser(id: self.user, accessHash: 1, firstName: "U\(self.userId)")])
        let user = self.user
        let confirmed = self.fixture.wait(self.fixture.postbox.synchronizePeerReadStatesView()
        |> filter { $0.operations[user] == nil }
        |> map { _ in true }
        |> take(1), timeout: 8.0)
        manager.dispose()

        XCTAssertEqual(confirmed, true, "the operation was not run again once the peer could be named")
        XCTAssertEqual(self.count("messages.readHistory"), 1, "\(self.server.requestNames)")
    }

    // MARK: - R-5: validation backs off, ends on a definite answer, ends for a missing peer

    /// R-5: a validation whose `getHistory` fails with a transient error asks it again with the backoff and applies the
    /// dialog's read state. Any error confirmed the operation without validating ("no dialog").
    func testValidationAsksAFailedGetHistoryAgain() {
        self.launchWithChat(incoming: [1, 2, 3])
        self.fixture.transaction { transaction -> Void in
            transaction.setNeedsIncomingReadStateSynchronization(self.user)
        }
        self.server.on("messages.getHistory", .error(code: 500, text: "INTERNAL"))
        self.server.on("messages.getHistory", .result(StateSyncApi.messages([self.incomingMessage(3, from: self.userId, date: self.baseDate + 3)])))
        self.server.on(Name.getPeerDialogs, .result(StateSyncApi.peerDialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(self.userId), topMessage: 3, readInboxMaxId: 3, unreadCount: 0)], state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))))

        XCTAssertEqual(self.synchronize(self.user, push: false, validate: true), "completed")

        XCTAssertEqual(self.count("messages.getHistory"), 2, "the failed getHistory was not asked again: \(self.server.requestNames)")
        guard case let .idBased(maxIncomingReadId, _, _, count, _)? = self.cloudReadState(self.user) else {
            XCTFail("no read state")
            return
        }
        XCTAssertEqual(maxIncomingReadId, 3, "the server's read state was not applied")
        XCTAssertEqual(count, 0)
        XCTAssertNil(self.slot(self.user))
    }

    /// R-5: a definite answer to validation's `getPeerDialogs` (CHANNEL_PRIVATE) ends the validation, logged.
    /// `retryRequest` asked it again for ever, and the chat's operation never ended.
    func testValidationEndsOnADefiniteGetPeerDialogsAnswer() {
        self.launchWithChat(incoming: [1, 2, 3])
        self.fixture.transaction { transaction -> Void in
            transaction.setNeedsIncomingReadStateSynchronization(self.user)
        }
        self.server.on("messages.getHistory", .result(StateSyncApi.messages([self.incomingMessage(3, from: self.userId, date: self.baseDate + 3)])))
        self.server.on(Name.getPeerDialogs, .error(code: 400, text: "CHANNEL_PRIVATE"))

        XCTAssertEqual(self.synchronize(self.user, push: false, validate: true, timeout: 3.0), "completed", "the validation did not end: \(self.server.requestNames)")

        XCTAssertEqual(self.count(Name.getPeerDialogs), 1)
        XCTAssertNil(self.slot(self.user))
    }

    /// R-5: an operation for a peer that is not stored ends (logged), without a request. It waited for the peer for ever
    /// (`loadedPeerWithId`).
    func testAnOperationForAPeerThatIsNotStoredEnds() {
        self.launchIdle()
        let missing = StateSyncFixture.userPeerId(999)
        self.fixture.transaction { transaction -> Void in
            transaction.setNeedsIncomingReadStateSynchronization(missing)
        }

        XCTAssertEqual(self.synchronize(missing, push: true, validate: true, timeout: 3.0), "completed", "the operation waited for the peer")

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertNil(self.slot(missing))
    }

    // MARK: - R-6: thread reads are kept and pushed until the server has them

    private let channelId: Int64 = 300

    private func pendingThreadReads() -> [PendingThreadReads.Item] {
        return self.fixture.transaction { transaction -> [PendingThreadReads.Item] in
            return transaction.getPreferencesEntry(key: PreferencesKeys.pendingThreadReads)?.get(PendingThreadReads.self)?.items ?? []
        } ?? []
    }

    private func queueThreadRead(_ peerId: PeerId, threadId: Int64, maxId: Int32) {
        self.fixture.transaction { transaction -> Void in
            addPendingThreadRead(transaction: transaction, peerId: peerId, threadId: threadId, maxId: maxId)
        }
    }

    /// R-6: a topic read whose `readDiscussion` fails with a transient error is asked again with the backoff, and
    /// dropped from the queue once the server has it. It was sent once and forgotten, so a failure lost it.
    func testAFailedThreadReadIsAskedAgain() {
        self.launchIdle()
        let channel = self.seedChannel(self.channelId, pts: 10, storedMessageId: nil)
        self.queueThreadRead(channel, threadId: 5, maxId: 20)
        self.server.on("messages.readDiscussion", .error(code: 500, text: "INTERNAL"))
        self.server.on("messages.readDiscussion", .result(Api.Bool.boolTrue))

        let pushes = managedThreadReadPushes(postbox: self.fixture.postbox, network: self.network).start()
        self.fixture.eventually { self.pendingThreadReads().isEmpty }
        pushes.dispose()

        XCTAssertEqual(self.count("messages.readDiscussion"), 2, "the failed read was not asked again: \(self.server.requestNames)")
    }

    /// R-6: a definite answer drops the read, logged.
    func testADefinitelyRejectedThreadReadIsDropped() {
        self.launchIdle()
        let channel = self.seedChannel(self.channelId, pts: 10, storedMessageId: nil)
        self.queueThreadRead(channel, threadId: 5, maxId: 20)
        self.server.on("messages.readDiscussion", .error(code: 400, text: "MSG_ID_INVALID"))

        let pushes = managedThreadReadPushes(postbox: self.fixture.postbox, network: self.network).start()
        self.fixture.eventually { self.pendingThreadReads().isEmpty }
        pushes.dispose()

        XCTAssertEqual(self.count("messages.readDiscussion"), 1)
    }

    /// R-6: the queue keeps the highest mark per thread; a higher read while one is in flight replaces it, and only the
    /// mark the server has is dropped.
    func testThreadReadsKeepTheHighestMark() {
        self.launchIdle()
        let channel = self.seedChannel(self.channelId, pts: 10, storedMessageId: nil)
        self.queueThreadRead(channel, threadId: 5, maxId: 20)
        self.queueThreadRead(channel, threadId: 5, maxId: 10)
        self.queueThreadRead(channel, threadId: 6, maxId: 7)
        XCTAssertEqual(self.pendingThreadReads(), [
            PendingThreadReads.Item(peerId: channel.toInt64(), threadId: 5, maxId: 20),
            PendingThreadReads.Item(peerId: channel.toInt64(), threadId: 6, maxId: 7)
        ])
        self.server.always("messages.readDiscussion", { _ in .hold })

        let pushes = managedThreadReadPushes(postbox: self.fixture.postbox, network: self.network).start()
        XCTAssertTrue(self.server.waitForRequest("messages.readDiscussion", count: 2))
        self.queueThreadRead(channel, threadId: 5, maxId: 30)
        XCTAssertTrue(self.server.waitForRequest("messages.readDiscussion", count: 3))
        self.fixture.eventually { self.server.heldNames.count == 2 }
        while self.server.release("messages.readDiscussion", with: .result(Api.Bool.boolTrue)) {
        }
        self.fixture.eventually { self.pendingThreadReads().isEmpty }
        pushes.dispose()

        let readDiscussions = self.server.requests.filter { $0.name == "messages.readDiscussion" }
        XCTAssertEqual(readDiscussions.count, 3)
        // `read_max_id` is the function's last field.
        let lastMaxId = readDiscussions.last.flatMap { request -> Int32? in
            let payload = request.payload
            guard payload.count >= 4 else {
                return nil
            }
            return payload.suffix(4).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        }
        XCTAssertEqual(lastMaxId, 30, "the higher mark was not sent: \(readDiscussions.map { $0.arguments })")
    }

    // MARK: - Old seed 1 of the iterate gate (2026-11-04): a newer read mark in a dialog the app throws away

    /// Waits up to 5 s for `condition`, without failing: the assertion after it says what was found.
    private func waitBriefly(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(5.0)
        while !condition() && Date() < deadline {
            usleep(20_000)
        }
    }

    /// The stored inbox mark of `peerId`'s cloud read state.
    private func storedInbox(_ peerId: PeerId) -> Int32? {
        if case let .idBased(maxIncomingReadId, _, _, _, _)? = self.cloudReadState(peerId) {
            return maxIncomingReadId
        }
        return nil
    }

    /// Channel 306 stored at pts 50 with posts 1-9 and its inbox mark at 7; the server's dialog has it at 9.
    private func seedChannelReadAtSeven() -> PeerId {
        let channel = self.seedChannel(306, pts: 50, storedMessageId: nil)
        for id in Int32(1) ... 9 {
            self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate - 100 + id, authorId: nil, text: "post \(id)")
        }
        self.fixture.seedReadState(peerId: channel, maxIncomingReadId: 7, maxOutgoingReadId: 0, maxKnownId: 9, count: 2)
        return channel
    }

    private func channelDialogAtNine(accountPts: Int32) -> Api.messages.PeerDialogs {
        return StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(306), topMessage: 9, readInboxMaxId: 9, unreadCount: 0, pts: 60)],
            messages: [StateSyncApi.channelPost(id: 9, channelId: 306, date: self.baseDate - 91)],
            chats: [StateSyncApi.broadcastChannel(id: 306, title: "C306")],
            state: StateSyncApi.state(pts: accountPts, qts: 5, date: self.baseDate + 1, seq: 10)
        )
    }

    /// Old seed 1 (owner, 2026-11-04: "Targeted tests first (Recommended)"), the app's side: with the synchronous
    /// channel reset (`ios_disable_parallel_channel_reset_v2`) the app's difference resets a too-long channel inline; the
    /// extension commits meanwhile, moving the account state, so the app's replay is refused and its next poll, from the
    /// new state, no longer names the channel. The dialog's newer inbox mark must still reach the store, or the channel be
    /// asked again.
    func testAChannelResetInARefusedReplayOfTheAppStillReachesTheStore() {
        let channel = self.seedChannelReadAtSeven()
        self.fixture.seedAppConfiguration(["ios_disable_parallel_channel_reset_v2": true])
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 306, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 306, title: "C306")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        let fixture = self.fixture!
        let movedState = self.state(pts: 101)
        let dialogs = self.channelDialogAtNine(accountPts: 101)
        self.server.always(Name.getPeerDialogs, { _ in
            // The extension's commit lands while the app's reset is in flight.
            fixture.seedAccount(state: movedState)
            return .result(dialogs)
        })
        self.server.always(Name.getDifference, { _ in
            return .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10))
        })

        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        let inbox = self.storedInbox(channel)
        let asked = self.count(Name.getPeerDialogs)
        XCTAssertTrue(inbox == 9 || asked >= 2, "the channel's newer inbox mark was lost with the refused replay: stored \(String(describing: inbox)), getPeerDialogs asked \(asked) time(s), requests \(self.server.requestNames)")
    }

    /// Old seed 1, the parallel channel reset (the default): the app's difference names a too-long channel, whose reset
    /// (`getPeerDialogs`) runs after the difference; another writer moves the channel's pts meanwhile, so the reset's
    /// commit is refused by its guard. The dialog's newer inbox mark must still reach the store, or the channel be asked
    /// again.
    func testAChannelResetRefusedByAMovedChannelStillReachesTheStore() {
        let channel = self.seedChannelReadAtSeven()
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 306, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 306, title: "C306")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        let fixture = self.fixture!
        let dialogs = self.channelDialogAtNine(accountPts: 100)
        let moved = Atomic<Bool>(value: false)
        self.server.always(Name.getPeerDialogs, { _ in
            if !moved.swap(true) {
                // Another writer's commit of the channel (its pts 50 -> 55) lands while the reset is in flight.
                fixture.transaction { transaction -> Void in
                    transaction.setPeerChatState(channel, state: ChannelState(pts: 55, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                }
            }
            return .result(dialogs)
        })
        self.server.always("updates.getChannelDifference", { _ in
            return .result(StateSyncApi.channelDifferenceEmpty(pts: 60))
        })
        self.server.always(Name.getDifference, { _ in
            return .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10))
        })

        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()
        self.waitBriefly { self.storedInbox(channel) == 9 || self.count(Name.getPeerDialogs) >= 2 }

        let inbox = self.storedInbox(channel)
        let asked = self.count(Name.getPeerDialogs)
        XCTAssertTrue(inbox == 9 || asked >= 2, "the channel's newer inbox mark was lost with the refused reset: stored \(String(describing: inbox)), getPeerDialogs asked \(asked) time(s), requests \(self.server.requestNames)")
    }

    /// Old seed 1, the read state's validation: its `getPeerDialogs` is answered with a newer inbox mark, but the
    /// validation is cancelled (its manager ended, as at a kill) before its custom operation applies it. The next manager
    /// must still bring the newer mark to the store, or ask again.
    func testAValidationCancelledBeforeItsCommitIsAskedAgain() {
        self.launchWithChat(incoming: [1, 2, 3])
        self.fixture.transaction { transaction -> Void in
            transaction.setNeedsIncomingReadStateSynchronization(self.user)
        }
        let history = StateSyncApi.messages([self.incomingMessage(3, from: self.userId, date: self.baseDate + 3)])
        let dialogs = StateSyncApi.peerDialogs(dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(self.userId), topMessage: 3, readInboxMaxId: 3, unreadCount: 0)], state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))
        self.server.always("messages.getHistory", { _ in .result(history) })
        self.server.on(Name.getPeerDialogs, .hold)
        self.server.always(Name.getPeerDialogs, { _ in .result(dialogs) })

        let first = managedSynchronizePeerReadStates(network: self.network, postbox: self.fixture.postbox, stateManager: self.stateManager).start()
        self.fixture.eventually { self.server.heldNames.contains(Name.getPeerDialogs) }
        first.dispose()
        let _ = self.server.release(Name.getPeerDialogs, with: .result(dialogs))
        self.drainOperationQueue()

        let second = managedSynchronizePeerReadStates(network: self.network, postbox: self.fixture.postbox, stateManager: self.stateManager).start()
        self.waitBriefly { self.storedInbox(self.user) == 3 }
        second.dispose()

        XCTAssertEqual(self.storedInbox(self.user), 3, "the validation's newer mark never reached the store: requests \(self.server.requestNames)")
    }
}

/// The process's CPU time so far, user and system, in seconds.
private func processCPUTime() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000.0
}
