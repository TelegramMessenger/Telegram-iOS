import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let search = "messages.search"

/// `updatePinnedMessages` holds only ids. A pin of a message the client has not stored must not be lost: the
/// message's place in the pinned list becomes a hole, which the chat fills from the server when it shows its pins.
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

    private func pushPin(_ ids: [Int32], pinned: Bool) {
        self.server.push(StateSyncApi.updates([.updatePinnedMessages(.init(flags: pinned ? 1 : 0, peer: StateSyncApi.peerUser(500), messages: ids, pts: 101, ptsCount: 1))], date: self.baseDate + 20, seq: 0))
        self.drainOperationQueue()
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 101)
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
}
