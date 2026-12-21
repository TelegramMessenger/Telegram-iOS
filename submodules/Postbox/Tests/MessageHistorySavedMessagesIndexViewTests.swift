import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// The saved-messages index view (Saved Messages' sidebar and topic list: each saved dialog's row, and "All Messages")
/// carries each dialog's top message. An edit of that message keeps its index, so the threads table, whose changes
/// reload the view, is not touched: the rows kept the old text until something else changed (#312).
final class MessageHistorySavedMessagesIndexViewTests: XCTestCase {
    private var fixture: PostboxFixture!

    private let accountPeerId = MessageHistoryTableFixture.peerId(960)
    private let sourcePeerId = MessageHistoryTableFixture.peerId(961)
    private let namespace = PostboxFixture.messageNamespace

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "MessageHistorySavedMessagesIndexViewTests")
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func messageId(_ id: Int32) -> MessageId {
        return MessageId(peerId: self.accountPeerId, namespace: self.namespace, id: id)
    }

    private func message(_ id: Int32, text: String) -> StoreMessage {
        return StoreMessage(id: self.messageId(id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: self.sourcePeerId.toInt64(), timestamp: 1000 + id, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: self.accountPeerId, text: text, attributes: [], media: [])
    }

    /// Saved messages with one dialog holding messages 1 ("First") and 2 ("Test"), its list loaded.
    private func seed() {
        self.fixture.transaction { transaction in
            transaction.updatePeersInternal([FixturePeer(id: self.accountPeerId, title: "Me"), FixturePeer(id: self.sourcePeerId, title: "Source")], update: { _, updated in updated })
            let _ = transaction.addMessages([self.message(1, text: "First"), self.message(2, text: "Test")], location: .Random)
            transaction.setMessageHistoryThreadInfo(peerId: self.accountPeerId, threadId: self.sourcePeerId.toInt64(), info: StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data()), summary: StoredMessageHistoryThreadInfo.Summary(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
            transaction.setPeerThreadCombinedState(peerId: self.accountPeerId, state: StoredPeerThreadCombinedState(data: CodableEntry(data: Data()), validIndexBoundary: StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: self.sourcePeerId.toInt64(), messageId: 1)))
        }
    }

    private func observe() -> PostboxFixture.Recorder<MessageHistorySavedMessagesIndexView> {
        return self.fixture.observe(.savedMessagesIndex(peerId: self.accountPeerId), as: MessageHistorySavedMessagesIndexView.self)
    }

    private func topText(_ view: MessageHistorySavedMessagesIndexView?) -> String? {
        return view?.items.first(where: { $0.id == self.sourcePeerId.toInt64() })?.topMessage?.text
    }

    // MARK: - Tests

    /// The edited text of the top message reaches the dialog's item.
    func testEditingTheTopMessageUpdatesItsItem() {
        self.seed()
        let recorder = self.observe()
        XCTAssertEqual(self.topText(recorder.waitForValues(count: 1).last), "Test")

        self.fixture.transaction { transaction in
            transaction.updateMessage(self.messageId(2), update: { _ in .update(self.message(2, text: "Changed")) })
        }

        XCTAssertEqual(self.topText(recorder.waitForValues(count: 2).last), "Changed")
    }

    /// An edit of a message below the top one leaves the view as it is: the next value is the top message's edit.
    func testEditingAnOlderMessageDoesNotReload() {
        self.seed()
        let recorder = self.observe()
        XCTAssertEqual(self.topText(recorder.waitForValues(count: 1).last), "Test")

        self.fixture.transaction { transaction in
            transaction.updateMessage(self.messageId(1), update: { _ in .update(self.message(1, text: "First edited")) })
        }
        self.fixture.transaction { transaction in
            transaction.updateMessage(self.messageId(2), update: { _ in .update(self.message(2, text: "Changed")) })
        }

        let values = recorder.waitForValues(count: 2)
        XCTAssertEqual(self.topText(values[1]), "Changed", "the older message's edit reloaded the view")
    }

    /// Deleting the top message makes the one before it the dialog's top message.
    func testDeletingTheTopMessageShowsThePreviousOne() {
        self.seed()
        let recorder = self.observe()
        XCTAssertEqual(self.topText(recorder.waitForValues(count: 1).last), "Test")

        self.fixture.transaction { transaction in
            transaction.deleteMessages([self.messageId(2)], forEachMedia: nil)
        }

        XCTAssertEqual(self.topText(recorder.waitForValues(count: 2).last), "First")
    }
}
