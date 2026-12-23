import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getReplies = "messages.getReplies"
private let getDiscussionMessage = "messages.getDiscussionMessage"

/// The thread opener on the core path (M5b Task 6, decision 2): its fill is the history machine's, for the opener source
/// (`AccountStateManager.fillOpenerHole`), and `getDiscussionMessage`'s transient errors are asked again (T-4). Only on
/// `TelegramCoreTestsLeanSyncCore` (`LEAN_SYNC_CORE=1`).
final class LeanSyncCoreOpenerTests: StateSyncTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's tests run on TelegramCoreTestsLeanSyncCore")
        try super.setUpWithError()
    }

    private func threadEntry(_ peerId: PeerId) -> MessageHistoryHolesViewEntry {
        return MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: 5)), direction: .range(start: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max - 1), end: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1)), space: .everywhere, count: 40, userId: nil)
    }

    private func fill(_ entry: MessageHistoryHolesViewEntry, occupied: Bool) -> FetchMessageHistoryHoleResult?? {
        return self.fixture.wait(self.stateManager.fillOpenerHole(entry, occupied: occupied), timeout: 10.0)
    }

    /// The opener's fill goes through the machine: one getReplies, its comment stored, the result handed back.
    func testTheOpenersFillIsTheMachines() {
        let group = self.seedChannel(400, pts: 20, storedMessageId: nil)
        self.launchIdle()
        // The comment's reply header names post 5, which the store fetches.
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 20, [])) })
        self.server.on(getReplies, .result(StateSyncApi.channelMessages(pts: 20, [StateSyncApi.channelPost(id: 7, channelId: 400, date: self.baseDate, replyToMessageId: 5)], chats: [StateSyncApi.broadcastChannel(id: 400, title: "G")])))

        let result = self.fill(self.threadEntry(group), occupied: true)

        XCTAssertNotNil(result ?? nil, "the opener's fill ended without a result")
        XCTAssertEqual(self.server.requestNames.filter { $0 == getReplies }.count, 1)
        XCTAssertNotNil(self.fixture.message(self.messageId(group, 7)), "the comment was not stored")
    }

    /// T-2: the server reported comments, and getReplies answers none; the fill closes nothing. Without the hint the same
    /// empty answer closes the whole range.
    func testAnEmptyAnswerOfAThreadWithCommentsClosesNothing() {
        let group = self.seedChannel(400, pts: 20, storedMessageId: nil)
        self.launchIdle()
        self.server.always(getReplies, { _ in .result(StateSyncApi.channelMessages(pts: 20, [], chats: [StateSyncApi.broadcastChannel(id: 400, title: "G")])) })

        let occupied = self.fill(self.threadEntry(group), occupied: true)
        XCTAssertEqual((occupied ?? nil)?.removedIndices.isEmpty, true, "an empty answer closed a thread the server reported comments for")

        let plain = self.fill(self.threadEntry(group), occupied: false)
        XCTAssertEqual((plain ?? nil)?.removedIndices.isEmpty, false, "the control: an empty answer closes the range")
    }

    /// M-2: an opener fill that closed nothing (an empty page of a thread with comments) pauses its entry for 20 s; a reopen
    /// at the same anchor asks at once instead of waiting the pause out, as the old path's opener did.
    func testAReopenAfterAFillThatClosedNothingAsksAtOnce() {
        let group = self.seedChannel(400, pts: 20, storedMessageId: nil)
        self.launchIdle()
        self.server.always(getReplies, { _ in .result(StateSyncApi.channelMessages(pts: 20, [], chats: [StateSyncApi.broadcastChannel(id: 400, title: "G")])) })

        let first = self.fill(self.threadEntry(group), occupied: true)
        XCTAssertEqual((first ?? nil)?.removedIndices.isEmpty, true, "precondition: the first fill closed nothing")

        let second = self.fixture.wait(self.stateManager.fillOpenerHole(self.threadEntry(group), occupied: true), timeout: 5.0)
        XCTAssertNotNil(second ?? nil, "the reopen waited for the entry's pause")
        XCTAssertEqual(self.server.requestNames.filter { $0 == getReplies }.count, 2)
    }

    /// T-4: a transient getDiscussionMessage error is asked again after the backoff; a definite one ends it.
    func testATransientDiscussionErrorIsAskedAgain() {
        self.server.on(getDiscussionMessage, .error(code: 500, text: "INTERNAL"))
        self.server.on(getDiscussionMessage, .error(code: 400, text: "MSG_ID_INVALID"))
        let signal = replyThreadCoreDiscussionMessage(network: self.network, inputPeer: .inputPeerChannel(.init(channelId: 301, accessHash: 1)), messageId: MessageId(peerId: StateSyncFixture.channelPeerId(301), namespace: Namespaces.Message.Cloud, id: 5))
        let result = self.fixture.wait(signal, timeout: 10.0)

        XCTAssertNotNil(result, "the request never ended")
        XCTAssertNil(result ?? nil)
        XCTAssertEqual(self.server.requestNames.filter { $0 == getDiscussionMessage }.count, 2, "a transient error was not asked again, or a definite one was")
    }

    /// The opener's cache check (`replyThreadCachedWindow`) reads the thread around its anchor inside a transaction. That
    /// read showed its hole to the holes view for an instant, and the host, keeping a view's hole wanted for the unwant
    /// grace, sent a 100-message fill of it beside the opener's own (seen on the simulator before every core-path open).
    /// The read now tracks no holes (`Transaction.getMessagesHistoryViewState`): it sends nothing.
    func testTheOpenersCacheCheckSendsNothing() {
        let group = self.seedChannel(400, pts: 20, storedMessageId: nil)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: group, threadId: 5, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        self.launchIdle()
        self.server.always(getReplies, { _ in .result(StateSyncApi.channelMessages(pts: 20, [], chats: [StateSyncApi.broadcastChannel(id: 400, title: "G")])) })
        let (_, holesDisposable) = managedMessageHistoryHoles(accountPeerId: StateSyncFixture.accountPeerId, network: self.network, postbox: self.fixture.postbox, pendingReferences: PendingMessageReferences(), stateManager: self.stateManager)
        defer {
            holesDisposable.dispose()
        }

        let window = self.fixture.transaction { transaction in
            return replyThreadCachedWindow(transaction: transaction, peerId: group, threadId: 5, maxMessageId: 100, anchor: .around(50))
        }
        XCTAssertEqual(window?.isComplete, false, "the check no longer sees the thread's hole")
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            self.server.flush()
            Thread.sleep(forTimeInterval: 0.05)
        }

        XCTAssertEqual(self.server.requestNames.filter { $0 == getReplies }.count, 0, "the cache check's read sent a fill: \(self.server.requestNames)")
    }
}
