import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// A message stored again under another index (a re-store with a new timestamp) while a history view is open: the view
/// holds it exactly once, at its new index (#450). A space that can hold holes is ordered by message id when ids and
/// timestamps disagree (`OrderedHistoryViewEntries.fixMonotony`), and a lookup by index then missed the stale copy: the
/// view kept the message twice, the chat gave both rows one stable id, and CoreList trapped on the duplicate.
final class MessageHistoryViewRestoredMessageTests: XCTestCase {
    private var fixture: PostboxFixture!
    private let chat = FixturePeer(id: MessageHistoryTableFixture.peerId(730), title: "group")

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "MessageHistoryViewRestoredMessageTests")
        self.fixture.transaction { transaction in
            transaction.updatePeersInternal([self.chat], update: { _, updated in updated })
        }
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private var namespace: MessageId.Namespace {
        return MessageHistoryTableFixture.messageNamespace
    }

    private func messageId(_ id: Int32) -> MessageId {
        return MessageHistoryTableFixture.messageId(peer: 730, id: id)
    }

    private func message(_ id: Int32, timestamp: Int32) -> StoreMessage {
        return StoreMessage(id: self.messageId(id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: timestamp, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "message \(id)", attributes: [], media: [])
    }

    /// The messages with their timestamps, filled: the fixture's whole-history hole is removed.
    private func storeFilledHistory(_ timestamps: [(Int32, Int32)]) {
        self.fixture.transaction { transaction in
            let _ = transaction.addMessages(timestamps.map { self.message($0.0, timestamp: $0.1) }, location: .Random)
            transaction.closeHistoryRange(peerId: self.chat.id, threadId: nil, namespace: self.namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
    }

    private func restore(_ id: Int32, timestamp: Int32) {
        self.fixture.transaction { transaction in
            transaction.updateMessage(self.messageId(id), update: { _ in
                return .update(self.message(id, timestamp: timestamp))
            })
        }
    }

    /// The chat's view at its newest messages.
    private func observeNewest() -> PostboxFixture.Recorder<MessageHistoryView> {
        return self.fixture.observe(self.fixture.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: self.chat.id, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 20, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: []) |> map { $0.0 })
    }

    private func entries(_ view: MessageHistoryView) -> [String] {
        return view.entries.map { "\($0.message.id.id)@\($0.message.timestamp)" }
    }

    func testAMessageRestoredLaterIsShownOnceAtItsNewIndex() {
        self.storeFilledHistory([(1, 10), (2, 20), (3, 30), (4, 40), (5, 50)])
        let recorder = self.observeNewest()
        XCTAssertEqual(self.entries(recorder.waitForValues(count: 1).last!), ["1@10", "2@20", "3@30", "4@40", "5@50"])

        // Dated 60 it is out of order with its id, so the refilled space is ordered by id (`fixMonotony`).
        self.restore(4, timestamp: 60)
        XCTAssertEqual(self.entries(recorder.waitForValues(count: 2).last!), ["1@10", "2@20", "3@30", "4@60", "5@50"])
    }

    func testAMessageDatedOutOfOrderAndRestoredLaterIsShownOnceAtItsNewIndex() {
        // Message 4 is dated before message 2: ids and timestamps disagree, so the view orders the space by id.
        self.storeFilledHistory([(1, 10), (2, 20), (3, 30), (4, 15), (5, 50)])
        let recorder = self.observeNewest()
        XCTAssertEqual(recorder.waitForValues(count: 1).last!.entries.map(\.message.id.id).sorted(), [1, 2, 3, 4, 5])

        self.restore(4, timestamp: 60)
        let view = recorder.waitForValues(count: 2).last!
        XCTAssertEqual(view.entries.filter { $0.message.id.id == 4 }.map(\.message.timestamp), [60])
        XCTAssertEqual(view.entries.map(\.message.id.id).sorted(), [1, 2, 3, 4, 5])
    }

    func testAMessageDatedOutOfOrderAndRemovedLeavesTheView() {
        self.storeFilledHistory([(1, 10), (2, 20), (3, 30), (4, 15), (5, 50)])
        let recorder = self.observeNewest()
        XCTAssertEqual(recorder.waitForValues(count: 1).last!.entries.count, 5)

        self.fixture.transaction { transaction in
            transaction.deleteMessages([self.messageId(4)], forEachMedia: nil)
        }
        XCTAssertEqual(recorder.waitForValues(count: 2).last!.entries.map(\.message.id.id).sorted(), [1, 2, 3, 5])
    }
}
