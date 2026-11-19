import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let readStories = "stories.readStories"
private let readMessageContents = "messages.readMessageContents"
private let deleteMessages = "messages.deleteMessages"
private let saveDraft = "messages.saveDraft"
private let getPeerStories = "stories.getPeerStories"
private let saveAppLog = "help.saveAppLog"

/// The core path's outbox (M6b): the operation-log loops started in the main app feed their entries to the outbox's
/// machine, which sends each request once, one per slot and at most three at once, the pulls and the app log only when
/// nothing else is pending; backs a transient failure off with the account's curve; and commits from the host's record
/// of each answer, removing the entries the request carried. Only on `TelegramCoreTestsLeanSyncCore` (`LEAN_SYNC_CORE=1`).
final class LeanSyncCoreOutboxTests: StateSyncTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's tests run on TelegramCoreTestsLeanSyncCore")
        try super.setUpWithError()
    }

    // MARK: - Helpers

    private func count(_ name: String) -> Int {
        return self.server.requestNames.filter { $0 == name }.count
    }

    /// How many entries of `tag` are queued, over every peer.
    private func queued(_ tag: PeerOperationLogTag) -> Int {
        return self.fixture.wait(self.fixture.postbox.mergedOperationLogView(tag: tag, limit: 1000) |> take(1) |> map { $0.entries.count }) ?? -1
    }

    /// Runs a loop until the test ends.
    private func startLoop<T>(_ signal: Signal<T, NoError>) {
        let disposable = signal.start()
        self.addTeardownBlock {
            disposable.dispose()
        }
    }

    private func startViewedStoriesLoop() {
        self.startLoop(managedSynchronizeViewStoriesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
    }

    private func viewStory(_ peerId: PeerId, _ storyId: Int32) {
        self.fixture.transaction { transaction -> Void in
            _internal_addSynchronizeViewStoriesOperation(peerId: peerId, storyId: storyId, transaction: transaction)
        }
    }

    /// The stories each `stories.readStories` read up to, in order (`max_id` is its last field).
    private func readStoryMarks() -> [Int32] {
        return self.server.requests.filter { $0.name == readStories }.compactMap { request -> Int32? in
            let payload = request.payload
            guard payload.count >= 4 else {
                return nil
            }
            return payload.suffix(4).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        }
    }

    private func affectedMessages() -> ScriptedAnswer {
        return .result(Api.messages.AffectedMessages.affectedMessages(.init(pts: 100, ptsCount: 0)))
    }

    /// A private chat with user `userId` holding incoming messages 1 ... `top`.
    private func chat(_ userId: Int64, top: Int32) -> PeerId {
        let peerId = self.seedUserChat(userId)
        for id in 1 ... top {
            self.fixture.storeMessage(peerId: peerId, id: id, timestamp: self.baseDate + id, authorId: peerId, text: "in \(id)")
        }
        return peerId
    }

    private func addAppLogEvents(_ count: Int) {
        self.fixture.transaction { transaction -> Void in
            for index in 0 ..< count {
                _internal_addAppLogEvent(transaction: transaction, time: Date().timeIntervalSince1970, type: "test.\(index)", data: .dictionary([:]))
            }
        }
    }

    // MARK: - Tests

    /// An entry is sent once and removed from its log after the answer.
    func testAnEntryIsSentOnceAndRemovedAfterTheAnswer() {
        self.launchIdle()
        let peerId = self.chat(200, top: 1)
        let id = self.messageId(peerId, 1)
        self.server.always(readMessageContents, { _ in self.affectedMessages() })
        self.fixture.transaction { transaction -> Void in
            addSynchronizeConsumeMessageContentsOperation(transaction: transaction, messageIds: [id])
        }
        self.startLoop(managedSynchronizeConsumeMessageContentOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))

        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeConsumeMessageContents) == 0 }
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(self.count(readMessageContents), 1, "not sent once: \(self.server.requestNames)")
    }

    /// A transient failure puts the entry back behind the account's backoff and frees its slot: with three requests
    /// failing at once, the fourth peer's goes out before any of them is asked again, at least the backoff later; then all
    /// are sent and removed.
    func testATransientFailureIsRetriedAfterTheBackoffAndFreesTheSlot() {
        self.launchIdle()
        let peers = (1 ... 4).map { self.seedUserChat(Int64(200 + $0)) }
        let times = Atomic<[Double]>(value: [])
        for _ in 0 ..< 3 {
            self.server.on(readStories, { _ in
                let _ = times.modify { $0 + [CFAbsoluteTimeGetCurrent()] }
                return .error(code: 500, text: "INTERNAL")
            })
        }
        self.server.always(readStories, { _ in
            let _ = times.modify { $0 + [CFAbsoluteTimeGetCurrent()] }
            return .result([Int32]())
        })
        for (index, peerId) in peers.enumerated() {
            self.viewStory(peerId, Int32(11 + index))
        }
        self.startViewedStoriesLoop()

        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeViewStories) == 0 }
        let marks = self.readStoryMarks()
        XCTAssertEqual(marks.count, 7, "not four requests and three retries: \(marks)")
        if marks.count == 7 {
            let failed = Set(marks.prefix(3))
            XCTAssertEqual(failed.count, 3, "a peer was sent twice among the first three: \(marks)")
            XCTAssertFalse(failed.contains(marks[3]), "the freed slot did not go to the fourth peer first: \(marks)")
            XCTAssertEqual(Set(marks.suffix(3)), failed, "the failed requests were not asked again: \(marks)")
        }
        let stamps = times.with { $0 }
        if stamps.count == 7, let firstRetry = stamps.dropFirst(4).min(), let lastFailure = stamps.prefix(3).max() {
            XCTAssertGreaterThanOrEqual(firstRetry - lastFailure, 0.15, "asked again before the backoff: \(stamps)")
        }
    }

    /// A definite answer removes the entry (logged), and it is not asked again.
    func testADefiniteAnswerRemovesTheEntry() {
        self.launchIdle()
        let peerId = self.chat(200, top: 1)
        let id = self.messageId(peerId, 1)
        self.server.always(deleteMessages, { _ in .error(code: 400, text: "MESSAGE_DELETE_FORBIDDEN") })
        self.fixture.transaction { transaction -> Void in
            cloudChatAddRemoveMessagesOperation(transaction: transaction, peerId: peerId, threadId: nil, messageIds: [id], type: .forEveryone)
        }
        self.startLoop(managedCloudChatRemoveMessagesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))

        self.fixture.eventually { self.queued(OperationLogTags.CloudChatRemoveMessages) == 0 }
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(self.count(deleteMessages), 1, "a definite answer was asked again: \(self.server.requestNames)")
    }

    /// At most three keys at once: a fourth peer's request waits until one ends.
    func testAtMostThreeKeysAtOnce() {
        self.launchIdle()
        let peers = (1 ... 4).map { self.seedUserChat(Int64(210 + $0)) }
        self.server.always(readStories, { _ in .hold })
        for (index, peerId) in peers.enumerated() {
            self.viewStory(peerId, Int32(21 + index))
        }
        self.startViewedStoriesLoop()

        XCTAssertTrue(self.server.waitForRequest(readStories, count: 3))
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(self.count(readStories), 3, "not three at once: \(self.server.requestNames)")

        XCTAssertTrue(self.server.release(readStories, with: .result([Int32]())))
        XCTAssertTrue(self.server.waitForRequest(readStories, count: 4), "the fourth request did not go when one ended")
        while self.server.release(readStories, with: .result([Int32]())) {
        }
        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeViewStories) == 0 }
    }

    /// A tag that cancels a running entry when superseded (drafts): a newer draft of the chat cancels the request in
    /// flight, which never answers, and is sent after the tag's delay.
    func testASupersedingDraftCancelsTheRunningOne() {
        self.launchIdle()
        let peerId = self.chat(200, top: 1)
        self.server.on(saveDraft, .hold)
        self.server.always(saveDraft, { _ in .result(Api.Bool.boolTrue) })
        self.fixture.transaction { transaction -> Void in
            addSynchronizeChatInputStateOperation(transaction: transaction, peerId: peerId, threadId: nil)
        }
        self.startLoop(managedSynchronizeChatInputStateOperations(postbox: self.fixture.postbox, network: self.network, messageMediaPreuploadManager: MessageMediaPreuploadManager(), auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), stateManager: self.stateManager))
        XCTAssertTrue(self.server.waitForRequest(saveDraft, count: 1, timeout: 5.0))

        self.fixture.transaction { transaction -> Void in
            addSynchronizeChatInputStateOperation(transaction: transaction, peerId: peerId, threadId: nil)
        }
        XCTAssertTrue(self.server.waitForRequest(saveDraft, count: 2, timeout: 5.0), "the newer draft waited for the superseded one: \(self.server.requestNames)")
        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeChatInputStates) == 0 }
        XCTAssertFalse(self.server.release(saveDraft, with: .result(Api.Bool.boolTrue)), "the superseded request was not cancelled")
    }

    /// A tag that appends (deletions): a second deletion of the chat waits for the running one, which is not cancelled.
    func testAnAppendedDeletionWaitsForTheRunningOne() {
        self.launchIdle()
        let peerId = self.chat(200, top: 2)
        self.server.on(deleteMessages, .hold)
        self.server.always(deleteMessages, { _ in self.affectedMessages() })
        let first = self.messageId(peerId, 1)
        let second = self.messageId(peerId, 2)
        self.fixture.transaction { transaction -> Void in
            cloudChatAddRemoveMessagesOperation(transaction: transaction, peerId: peerId, threadId: nil, messageIds: [first], type: .forEveryone)
        }
        self.startLoop(managedCloudChatRemoveMessagesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        XCTAssertTrue(self.server.waitForRequest(deleteMessages, count: 1))

        self.fixture.transaction { transaction -> Void in
            cloudChatAddRemoveMessagesOperation(transaction: transaction, peerId: peerId, threadId: nil, messageIds: [second], type: .forEveryone)
        }
        XCTAssertFalse(self.server.waitForRequest(deleteMessages, count: 2, timeout: 1.5), "the second deletion did not wait: \(self.server.requestNames)")
        XCTAssertTrue(self.server.release(deleteMessages, with: self.affectedMessages()), "the running deletion was cancelled")
        XCTAssertTrue(self.server.waitForRequest(deleteMessages, count: 2))
        self.fixture.eventually { self.queued(OperationLogTags.CloudChatRemoveMessages) == 0 }
        XCTAssertEqual(self.count(deleteMessages), 2)
    }

    /// A pull (peer stories) waits until nothing else is pending.
    func testAPullWaitsUntilNothingElseIsPending() {
        self.launchIdle()
        let viewed = self.seedUserChat(200)
        let pulled = self.seedUserChat(201)
        self.server.on(readStories, .hold)
        let answer = Api.stories.PeerStories.peerStories(.init(stories: .peerStories(.init(flags: 0, peer: StateSyncApi.peerUser(201), maxReadId: nil, stories: [])), chats: [], users: []))
        self.server.always(getPeerStories, { _ in .result(answer) })
        self.viewStory(viewed, 5)
        self.fixture.transaction { transaction -> Void in
            _internal_addSynchronizePeerStoriesOperation(peerId: pulled, transaction: transaction)
        }
        self.startViewedStoriesLoop()
        self.startLoop(managedSynchronizePeerStoriesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        XCTAssertTrue(self.server.waitForRequest(readStories, count: 1))

        XCTAssertFalse(self.server.waitForRequest(getPeerStories, count: 1, timeout: 1.0), "the pull went while a change was pending: \(self.server.requestNames)")
        XCTAssertTrue(self.server.release(readStories, with: .result([Int32]())))
        XCTAssertTrue(self.server.waitForRequest(getPeerStories, count: 1), "the pull did not go once nothing else was pending")
        self.fixture.eventually { self.queued(OperationLogTags.SynchronizePeerStories) == 0 && self.queued(OperationLogTags.SynchronizeViewStories) == 0 }
    }

    /// The app log waits for its 30 s delay, which 50 queued entries end early: three events are not sent at once, and
    /// with 47 more the batch of 50 goes.
    func testTheAppLogFlushesAtFiftyEntries() {
        self.launchIdle()
        self.server.always(saveAppLog, { _ in .result(Api.Bool.boolTrue) })
        self.startLoop(managedSynchronizeAppLogEventsOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        self.addAppLogEvents(3)
        XCTAssertFalse(self.server.waitForRequest(saveAppLog, count: 1, timeout: 2.0), "sent before its delay: \(self.server.requestNames)")

        self.addAppLogEvents(47)
        XCTAssertTrue(self.server.waitForRequest(saveAppLog, count: 1, timeout: 5.0), "50 entries did not flush the app log")
        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeAppLogEvents) == 0 }
        XCTAssertEqual(self.count(saveAppLog), 1, "not one batch: \(self.server.requestNames)")
    }

    /// Fewer than 50 app log entries go after the 30 s delay.
    func testTheAppLogFlushesAfterThirtySeconds() {
        self.launchIdle()
        self.server.always(saveAppLog, { _ in .result(Api.Bool.boolTrue) })
        self.startLoop(managedSynchronizeAppLogEventsOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
        let start = CFAbsoluteTimeGetCurrent()
        self.addAppLogEvents(2)
        XCTAssertTrue(self.server.waitForRequest(saveAppLog, count: 1, timeout: 40.0), "the app log was not sent after its delay")
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertGreaterThanOrEqual(elapsed, 29.0, "sent before its 30 s delay")
        self.fixture.eventually { self.queued(OperationLogTags.SynchronizeAppLogEvents) == 0 }
        XCTAssertEqual(self.count(saveAppLog), 1)
    }
}
