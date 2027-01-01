import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let search = "messages.search"
private let getHistory = "messages.getHistory"

/// `updatePinnedMessages` holds only ids. A pin of a message the client has not stored must not be lost: the
/// message's place in the pinned list becomes a hole, which the chat fills from the server when it shows its pins.
/// Nor may an answer that was on its way when a pin arrived undo it (`recordRecentPin`).
/// Helpers are in HistoryFillReconciliationTests.swift.
final class PinnedMessagesUpdateTests: StateSyncTestCase {
    /// A chat with message 10 stored, its history below unknown and its pinned list known to be empty.
    private func seedChat() -> PeerId {
        self.launchIdle()
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [10], text: "text", tags: [])
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... 9)
            transaction.closeHistoryRange(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .tag(.pinned), range: 1 ... (Int32.max - 1))
        }
        XCTAssertNil(self.pinnedHole(peerId, 5))
        return peerId
    }

    private func pinnedHole(_ peerId: PeerId, _ id: Int32) -> ClosedRange<MessageId.Id>? {
        return self.historyFillHoleSpaces(containing: self.messageId(peerId, id))[.tag(.pinned)]
    }

    private func pushPin(_ ids: [Int32], pinned: Bool, pts: Int32 = 101) {
        self.server.push(StateSyncApi.updates([.updatePinnedMessages(.init(flags: pinned ? 1 : 0, peer: StateSyncApi.peerUser(500), messages: ids, pts: pts, ptsCount: 1))], date: self.baseDate + 20, seq: 0))
        self.drainOperationQueue()
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, pts)
    }

    func testAPinOfAStoredMessageIsAppliedWithoutAHole() {
        let peerId = self.seedChat()
        self.pushPin([10], pinned: true)

        XCTAssertEqual(self.historyFillTaggedIds(peerId, tag: .pinned), [self.messageId(peerId, 10)])
        XCTAssertNil(self.pinnedHole(peerId, 10))
    }

    func testAPinOfAMessageThatIsNotStoredLeavesAHoleOnlyAtItsPlace() {
        let peerId = self.seedChat()
        self.pushPin([5], pinned: true)

        XCTAssertEqual(self.pinnedHole(peerId, 5), 5 ... 5)
    }

    func testAnUnpinOfAMessageThatIsNotStoredLeavesNoHole() {
        let peerId = self.seedChat()
        self.pushPin([5], pinned: false)

        XCTAssertNil(self.pinnedHole(peerId, 5))
    }

    func testTheChatFetchesAPinThatWasNotStored() {
        let peerId = self.seedChat()
        self.pushPin([5], pinned: true)
        self.server.always(search, { _ in .result(StateSyncApi.messages([HistoryFillApi.pinnedPrivateMessage(id: 5, userId: 500, date: self.baseDate + 5)])) })

        let views = self.fixture.observe(self.fixture.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 20, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: .tag(.pinned), appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: []) |> map { $0.0 })
        views.wait { !$0.isEmpty }
        let (_, holesDisposable) = managedMessageHistoryHoles(accountPeerId: StateSyncFixture.accountPeerId, network: self.network, postbox: self.fixture.postbox, pendingReferences: PendingMessageReferences())
        defer {
            holesDisposable.dispose()
        }

        XCTAssertTrue(self.server.waitForRequest(search), "the pin was never asked for: \(self.server.requestNames)")
        self.fixture.eventually(timeout: 5.0) {
            return self.pinnedHole(peerId, 5) == nil
        }
        XCTAssertEqual(self.historyFillTaggedIds(peerId, tag: .pinned), [self.messageId(peerId, 5)])
    }

    /// Messages 5 and 6 are pinned and 7 is unpinned while a history request is in flight. Its answer, made before
    /// that, holds the old state of all three; 6 and 7 are stored already.
    func testAnOlderHistoryAnswerDoesNotUndoAPinOrAnUnpin() {
        self.launchIdle()
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [6], text: "text", tags: [])
        self.storeHistoryFillMessages(peerId: peerId, ids: [7], text: "text", tags: [.pinned])
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .hold)
        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId)))
        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")

        self.pushPin([5, 6], pinned: true)
        self.pushPin([7], pinned: false, pts: 102)
        XCTAssertEqual(self.historyFillTaggedIds(peerId, tag: .pinned), [self.messageId(peerId, 6)])
        XCTAssertTrue(self.server.release(getHistory, with: .result(StateSyncApi.messages([
            HistoryFillApi.pinnedPrivateMessage(id: 7, userId: 500, date: self.baseDate + 7),
            StateSyncApi.privateMessage(id: 6, peerUserId: 500, fromUserId: 500, date: self.baseDate + 6),
            StateSyncApi.privateMessage(id: 5, peerUserId: 500, fromUserId: 500, date: self.baseDate + 5)
        ]))))
        results.wait { !$0.isEmpty }

        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 5)))
        XCTAssertEqual(Set(self.historyFillTaggedIds(peerId, tag: .pinned)), Set([self.messageId(peerId, 5), self.messageId(peerId, 6)]))
    }

    /// An answer to a request sent after the pin is newer than it: the message was unpinned since.
    func testANewerHistoryAnswerReplacesAPin() {
        self.launchIdle()
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [6], text: "text", tags: [])
        self.addHistoryFillHole(peerId)
        self.pushPin([6], pinned: true)
        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 6, peerUserId: 500, fromUserId: 500, date: self.baseDate + 6)
        ])))

        let _ = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        XCTAssertEqual(self.historyFillTaggedIds(peerId, tag: .pinned), [])
    }
}
