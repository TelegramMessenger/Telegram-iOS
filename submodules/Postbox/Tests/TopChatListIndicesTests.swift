import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// `Transaction.getTopChatListIndices`: a chat list's top entries as stored, pinned first, each with its index whether or
/// not its peer is stored, and whether a hole lies among them. TelegramCore's core path reads its first page with it
/// (`syncCoreFirstPage`), where `getTopChatListEntries`, which leaves a chat without its peer out, made the page come up
/// short.
final class TopChatListIndicesTests: XCTestCase {
    private var fixture: PostboxFixture!

    private let namespace = PostboxFixture.messageNamespace

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "TopChatListIndicesTests")
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private func message(peerId: PeerId, id: Int32, timestamp: Int32) -> StoreMessage {
        return MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peerId, namespace: self.namespace, id: id), timestamp: timestamp, text: "m\(id)", flags: [.Incoming])
    }

    func testTheTopEntriesKeepAChatWithoutItsPeerAndNameAHoleAmongThem() {
        let withPeer = MessageHistoryTableFixture.peerId(900)
        let withoutPeer = MessageHistoryTableFixture.peerId(901)
        let pinned = MessageHistoryTableFixture.peerId(902)
        let older = MessageHistoryTableFixture.peerId(903)
        self.fixture.transaction { transaction in
            transaction.updatePeersInternal([FixturePeer(id: withPeer, title: "A"), FixturePeer(id: pinned, title: "P"), FixturePeer(id: older, title: "O")], update: { _, updated in updated })
            for peerId in [withPeer, withoutPeer, pinned, older] {
                transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            }
            let _ = transaction.addMessages([
                self.message(peerId: withPeer, id: 1, timestamp: 3000),
                self.message(peerId: withoutPeer, id: 1, timestamp: 2000),
                self.message(peerId: pinned, id: 1, timestamp: 100),
                self.message(peerId: older, id: 1, timestamp: 500)
            ], location: .Random)
            transaction.setPinnedItemIds(groupId: .root, itemIds: [.peer(pinned)])
            for hole in transaction.allChatListHoles(groupId: .root) {
                transaction.replaceChatListHole(groupId: .root, index: hole.index, hole: nil)
            }
        }

        func top(_ count: Int) -> (indices: [ChatListIndex], holeAmong: Bool) {
            return self.fixture.transaction { transaction in
                return transaction.getTopChatListIndices(groupId: .root, count: count)
            } ?? ([], false)
        }
        let top3 = top(3)
        XCTAssertEqual(top3.indices.map(\.messageIndex.id.peerId), [pinned, withPeer, withoutPeer])
        XCTAssertNotNil(top3.indices.first?.pinningIndex)
        XCTAssertFalse(top3.holeAmong)
        let entries = self.fixture.transaction { transaction in
            return transaction.getTopChatListEntries(groupId: .root, count: 3).map(\.peerId)
        } ?? []
        XCTAssertEqual(entries, [pinned, withPeer], "getTopChatListEntries is expected to leave the chat without its peer out")

        // A hole between the third and the fourth chat is among the top four, not among the top three.
        self.fixture.transaction { transaction in
            transaction.addChatListHole(groupId: .root, hole: ChatListHole(index: MessageIndex(id: MessageId(peerId: older, namespace: self.namespace, id: 2), timestamp: 1000)))
        }
        let top4 = top(4)
        XCTAssertTrue(top4.holeAmong)
        XCTAssertEqual(top4.indices.map(\.messageIndex.id.peerId), [pinned, withPeer, withoutPeer])
        XCTAssertFalse(top(3).holeAmong)
    }
}
