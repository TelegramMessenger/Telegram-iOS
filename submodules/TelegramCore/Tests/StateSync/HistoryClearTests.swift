import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"

/// The clears (P3 of the C4a.2 plan, `docs/superpowers/plans/2026-12-09-phase-c4a2-proved-index-every-rule.md`): the
/// interactive clear of a whole chat claims its history up to its top under the `deleteHistory` law; every other clear
/// claims nothing (D18 of the proved-store design): it holes where it deletes.
final class HistoryClearTests: StateSyncTestCase {
    /// Deleting a private chat claims nothing of its history (a basic group left keeps its history on the server, and so
    /// may a chat deleted here only): the history is holed up to its newest message. When the chat comes back with a new
    /// message, what lies below it is a hole, which the opened chat's view asks the server for. Before, the clear removed
    /// every hole: the chat came back with its new message alone, its history called complete.
    func testADeletedPrivateChatRefetchesWhenOpenedAgain() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [10, 20])
        self.fixture.removeAllHoles(peerId: peerId)
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryAnchor(peerId: peerId, namespace: Namespaces.Message.Cloud, anchor: .id(20))
        }
        let mediaBox = self.fixture.postbox.mediaBox
        // `_internal_removePeerChat`'s write for a private chat.
        self.fixture.transaction { transaction -> Void in
            transaction.updatePeerChatListInclusion(peerId, inclusion: .notIncluded)
            _internal_clearHistory(transaction: transaction, mediaBox: mediaBox, peerId: peerId, threadId: nil, namespaces: .all, claim: .none)
        }
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 20)))

        // The chat comes back: a new message, stored out of order above the anchor.
        self.storeHistoryFillMessages(peerId: peerId, ids: [30])

        XCTAssertEqual(self.fixture.holes(peerId: peerId).intersection(IndexSet(integersIn: 1 ... 29)), IndexSet(integersIn: 1 ... 29),
            "the deleted chat's history below its new message is not under a hole: the opened chat asks nothing")
    }

    /// A thread's clear claims nothing (P3): what it deleted goes under a hole, which an open chat fills at once, before
    /// the server has processed the clear. The fill's answer still holds the cleared messages: it stores neither, since
    /// the clear recorded what it removed as recently deleted (`RecentlyDeletedMessages`). A pin: the record predates P3.
    func testAFillAfterAThreadClearStoresNoClearedMessage() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [10, 20])
        self.storeHistoryFillMessages(peerId: peerId, ids: [12, 13], threadId: 5)
        self.fixture.removeAllHoles(peerId: peerId)
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryAnchor(peerId: peerId, namespace: Namespaces.Message.Cloud, anchor: .id(20))
        }
        let _ = self.fixture.wait(_internal_clearHistoryInteractively(postbox: self.fixture.postbox, peerId: peerId, threadId: 5, type: .forLocalPeer))
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 12)))
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 20)))

        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 13, peerUserId: 500, fromUserId: 500, date: self.baseDate + 13),
            StateSyncApi.privateMessage(id: 12, peerUserId: 500, fromUserId: 500, date: self.baseDate + 12),
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10)
        ])))
        let _ = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId, from: 19))

        XCTAssertNil(self.fixture.message(self.messageId(peerId, 12)), "the fill stored a cleared message again")
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 13)), "the fill stored a cleared message again")
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 10)))
    }
}
