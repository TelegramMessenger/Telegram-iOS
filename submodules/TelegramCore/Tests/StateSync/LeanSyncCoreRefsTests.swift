import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getMessages = "messages.getMessages"

/// The core path stores first (M7b, the plan's "M7b addendum", approved 2026-11-03): a difference slice commits before
/// what its messages reference is fetched; the reference is a persisted follow-up (A4) the reference follow-ups' machine
/// fetches afterwards, through the record of recent deletions and absent-only. Only on `TelegramCoreTestsLeanSyncCore`.
final class LeanSyncCoreRefsTests: StateSyncTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's tests run on TelegramCoreTestsLeanSyncCore")
        try super.setUpWithError()
    }

    private func pending() -> [PendingSyncReferences.Item] {
        return self.fixture.transaction { transaction in
            return transaction.getPreferencesEntry(key: PreferencesKeys.pendingSyncReferences)?.get(PendingSyncReferences.self)?.items ?? []
        } ?? []
    }

    private func launchWithReply(_ userId: Int64, target: Int32) -> PeerId {
        let peerId = self.seedUserChat(userId)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(newMessages: [
            StateSyncApi.privateMessage(id: 20, peerUserId: userId, fromUserId: userId, date: self.baseDate + 50, replyToMessageId: target)
        ], state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate + 50, seq: 10))))
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 60, seq: 10)) })
        return peerId
    }

    /// The slice commits while its reply target's request is held: the message is stored, its target a persisted
    /// follow-up; the answer stores the target and settles the follow-up.
    func testASliceCommitsBeforeItsReplyTarget() {
        let peerId = self.launchWithReply(300, target: 5)
        self.server.on(getMessages, .hold)
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(getMessages), "no follow-up: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 20)), "the slice waited for its reply target")
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 5)))
        XCTAssertEqual(self.pending().map(\.target), [5])
        XCTAssertTrue(self.server.release(getMessages, with: .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 5, peerUserId: 300, fromUserId: 300, date: self.baseDate - 10)
        ]))))
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.message(self.messageId(peerId, 5)) != nil && self.pending().isEmpty
        }
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 5)))
        XCTAssertEqual(self.pending().count, 0)
    }

    /// A kill between the commit and its follow-up loses nothing: the next launch reads the persisted follow-up and asks
    /// again (A4).
    func testAKillBetweenCommitAndFollowUpAsksAgainAtLaunch() {
        let peerId = self.launchWithReply(301, target: 6)
        self.server.on(getMessages, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(getMessages))
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 20)))

        // The kill: the manager goes with its held request; a new one over the same store.
        self.server.dropHeld()
        self.stateManager = nil
        self.fixture.releaseStateManager()
        self.makeStateManager()
        self.server.always(getMessages, { _ in .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 6, peerUserId: 301, fromUserId: 301, date: self.baseDate - 10)
        ])) })
        self.fixture.resetStateManager()
        self.fixture.eventually(timeout: 10.0) {
            return self.fixture.message(self.messageId(peerId, 6)) != nil
        }
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 6)), "the follow-up was lost to the kill: \(self.server.requestNames)")
        self.fixture.eventually(timeout: 5.0) { self.pending().isEmpty }
    }

    /// A target the update stream stored while the follow-up was in flight is not written over (absent-only, A9).
    func testAStoredTargetIsNotOverwritten() {
        let peerId = self.launchWithReply(302, target: 7)
        self.server.on(getMessages, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(getMessages))
        self.fixture.storeMessage(peerId: peerId, id: 7, timestamp: self.baseDate - 10, authorId: peerId, text: "newer")
        XCTAssertTrue(self.server.release(getMessages, with: .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 7, peerUserId: 302, fromUserId: 302, date: self.baseDate - 10, text: "older")
        ]))))
        self.fixture.eventually(timeout: 5.0) { self.pending().isEmpty }
        XCTAssertEqual(self.fixture.message(self.messageId(peerId, 7))?.text, "newer")
    }

    /// A definite refusal ends the follow-up: settled, nothing stored, asked once.
    func testADefiniteRefusalSettlesTheFollowUp() {
        let peerId = self.launchWithReply(303, target: 8)
        self.server.always(getMessages, { _ in .error(code: 400, text: "MSG_ID_INVALID") })
        self.fixture.resetStateManager()
        self.fixture.eventually(timeout: 5.0) {
            return self.server.requestNames.contains(getMessages) && self.pending().isEmpty
        }
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 8)))
        XCTAssertEqual(self.server.requestNames.filter { $0 == getMessages }.count, 1)
    }

    /// A pushed channel post replying to a post the store lacks: the channel commit stores it first and registers the
    /// target as a follow-up (`channels.getMessages` with `inputMessageReplyTo`).
    func testAPushedChannelPostRegistersItsReplyTarget() {
        let channel = self.seedChannel(310, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 51, [
            StateSyncApi.channelPost(id: 4, channelId: 310, date: self.baseDate - 100)
        ])) })
        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 11, channelId: 310, date: self.baseDate + 2, replyToMessageId: 4), pts: 51)
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 11)))
        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.message(self.messageId(channel, 4)) != nil
        }
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 4)), "the pushed post's reply target was not followed up: \(self.server.requestNames)")
    }

    /// One level (M7b; owner, 2026-11-03: "One level (Recommended)"): a follow-up stores its target without registering
    /// what the target references. 20 replies to 10, which replies to 5: one request (for 10), 10 stored, 5 not asked;
    /// nothing is left pending. Before, the stored target registered 5 and the chain was walked one round trip a link.
    func testAFollowUpStoresOneLevel() {
        let peerId = self.launchWithReply(306, target: 10)
        self.server.always(getMessages, { _ in .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 10, peerUserId: 306, fromUserId: 306, date: self.baseDate - 10, replyToMessageId: 5)
        ])) })
        self.fixture.resetStateManager()

        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.message(self.messageId(peerId, 10)) != nil && self.pending().isEmpty
        }
        self.drainOperationQueue()
        // Room for a second follow-up, had one been registered.
        let deadline = Date().addingTimeInterval(1.0)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 10)))
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 5)), "the target's own reply target was fetched")
        XCTAssertEqual(self.server.requestNames.filter { $0 == getMessages }.count, 1, "the chain was walked: \(self.server.requestNames)")
        XCTAssertEqual(self.pending().count, 0)
    }
}
