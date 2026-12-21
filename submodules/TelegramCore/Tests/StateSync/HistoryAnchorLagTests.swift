import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The derived anchor's lag (phase C2 Task 0): Postbox raised a chat's anchor to just below its lowest main hole only
/// around its next store and after a main hole's removal, and `setMessageHistoryAnchor` raised nothing, while the Lean
/// history model raises it after every write; in the window between, Postbox decided by the anchor as written. Since
/// phase C2 every anchor write raises it at once (Postbox's CLAUDE.md, "A history anchor per chat"). Each test drives a
/// host path into what was that window, or another write of an anchor, and asserts what the model keeps.
final class HistoryAnchorLagTests: StateSyncTestCase {
    private let rootHole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))

    private func anchor(_ peerId: PeerId) -> Int32? {
        return self.fixture.transaction { transaction in
            historyAnchorId(transaction: transaction, peerId: peerId)
        } ?? nil
    }

    private func inMainHole(_ peerId: PeerId, _ id: Int32) -> Bool {
        let holes = self.fixture.transaction { transaction in
            transaction.getHole(containing: self.messageId(peerId, id))
        } ?? [:]
        return holes[.everywhere] != nil
    }

    /// The old path's chat-list page (`writeFetchedChatListPage`) moves channel 340's pts from 10 to 11 with the dialog's
    /// top at 4, below the anchor 5 (post 5 deleted on the server, its deletion not pushed): `setHistoryAnchorForPtsJump`
    /// holes nothing (the anchor is above the top) and lowers the anchor to 4, while post 5 stays stored under no hole,
    /// so Postbox's derived anchor is still 5 (the model's never left it). The account reset then holes the channel's
    /// whole history in every space and, the channel at its answer's pts, writes no anchor. Post 6 delivered in order: the
    /// model clears its holes above its anchor 5, so 5 waits under the reset's hole for a fill to confirm it. Before phase
    /// C2 the anchor stayed at 4 until that store, whose raise the reset's hole stopped at 4, and it cleared the holes from 5
    /// up, 5's included; the page's anchor write now raises it back to 5 at once.
    func testAnAnchorLoweredByAChatListPageLetsInOrderDeliveryClearTheHoleAboveIt() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(340, pts: 10, storedMessageId: nil)
        for id: Int32 in 1 ... 5 {
            self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate + id, authorId: nil, text: "post \(id)", location: .InOrder)
        }
        self.fixture.removeAllHoles(peerId: channel)
        XCTAssertEqual(self.anchor(channel), 5, "precondition: the posts were delivered in order")

        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(340), topMessage: 4, pts: 11)],
            messages: [StateSyncApi.channelPost(id: 4, channelId: 340, date: self.baseDate + 4)],
            chats: [StateSyncApi.broadcastChannel(id: 340, title: "C340")],
            users: []
        )))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))))
        let finished: Signal<Bool, NoError> = fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: .root, hole: self.rootHole)
        |> map { _ -> Bool in }
        |> then(Signal<Bool, NoError>.single(true))
        XCTAssertEqual(self.fixture.wait(finished), true, "the page's fill did not complete")
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 11, "precondition: the page moved the channel's pts")

        // The account reset's write for a channel at its answer (`ResetState.swift`: every space holed, no anchor write).
        self.fixture.transaction { transaction -> Void in
            transaction.addHoleInEverySpace(peerId: channel, namespace: Namespaces.Message.Cloud, range: 1 ... (Int32.max - 1))
        }
        self.fixture.storeMessage(peerId: channel, id: 6, timestamp: self.baseDate + 6, authorId: nil, text: "post 6", location: .InOrder)

        XCTAssertTrue(self.inMainHole(channel, 5), "post 5, which the server may have deleted, lost the reset's hole to an in-order delivery: \(self.fixture.holes(peerId: channel))")
        XCTAssertEqual(self.anchor(channel), 6)
    }

    /// A channel's reset whose top (15) was deleted here while the answer was in flight stores no top, so the replay holes
    /// the channel from just above its anchor (10) to the end, and raises the anchor to the answer's top: the hole first,
    /// then the raise, which an anchor write now carries to its derived value at once. Raised before the hole, the anchor
    /// passed the posts stored above the top (16, 17: no hole above 15 yet) and stood above the hole the replay then added
    /// over them.
    func testAChannelResetRaisesTheAnchorOnlyAfterItsHoles() {
        let channel = self.seedChannel(341, pts: 50, storedMessageId: nil)
        self.fixture.seedAccount(state: self.state(pts: 100))
        for id: Int32 in 1 ... 10 {
            self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate + id, authorId: nil, text: "post \(id)", location: .InOrder)
        }
        for id: Int32 in 14 ... 17 {
            self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate + id, authorId: nil, text: "post \(id)", location: .Random)
        }
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 14 ... 17)
        }
        XCTAssertEqual(self.anchor(channel), 10, "precondition: 11 ... 13 holed")
        XCTAssertTrue(self.inMainHole(channel, 11), "precondition")

        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 341, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 341, title: "C341")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs), "no reset: \(self.server.requestNames)")
        let deleted = self.messageId(channel, 15)
        let mediaBox = self.fixture.postbox.mediaBox
        self.fixture.transaction { transaction -> Void in
            _internal_deleteMessages(transaction: transaction, mediaBox: mediaBox, ids: [deleted])
        }
        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(341), topMessage: 15, pts: 60)],
            messages: [StateSyncApi.channelPost(id: 15, channelId: 341, date: self.baseDate + 15)],
            chats: [StateSyncApi.broadcastChannel(id: 341, title: "C341")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        ))))
        self.fixture.eventually { self.fixture.channelState(channel)?.pts == 60 }
        self.drainOperationQueue()

        XCTAssertNil(self.fixture.message(deleted), "precondition: the reset stored no top")
        XCTAssertTrue(self.inMainHole(channel, 16) && self.inMainHole(channel, 17), "the reset's hole: \(self.fixture.holes(peerId: channel))")
        XCTAssertEqual(self.anchor(channel), 15, "the anchor passed the posts under the reset's hole")
    }

    /// Phase C2's H3: a channel without a `ChannelState` takes its dialog's top as its anchor with its new state
    /// (`setNewChannelStateFromDialogTop`: the pinned chats' sync, a folder's, the old path's chat-list page), but keeps an anchor above the top, which a fill to the
    /// top raised meanwhile: lowered below posts that wait under the account reset's hole (the server may have deleted
    /// them: nothing tells a channel without a state), it let in-order delivery from the state the same write gives the
    /// channel clear that hole over them (owner, 2026-12-02: "Change the app"). Channel 342: posts 1...10 anchored at 10,
    /// the reset's hole over every id, the dialog's top 5, post 11 in order.
    func testAStatelessChannelsDialogTopKeepsTheHoleOverWhatItStoresAbove() {
        let channel = self.seedChannel(342, pts: nil, storedMessageId: nil)
        for id: Int32 in 1 ... 10 {
            self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate + id, authorId: nil, text: "post \(id)", location: .Random)
        }
        self.fixture.removeAllHoles(peerId: channel)
        self.fixture.transaction { transaction -> Void in
            // A fill to the top's raise, then the account reset's hole (a channel keeps its anchor).
            setHistoryAnchor(transaction: transaction, peerId: channel, anchor: .id(10))
            transaction.addHoleInEverySpace(peerId: channel, namespace: Namespaces.Message.Cloud, range: 1 ... (Int32.max - 1))
        }
        XCTAssertEqual(self.anchor(channel), 10, "precondition")
        XCTAssertTrue((6 ... 10).allSatisfy { self.inMainHole(channel, $0) }, "precondition: the reset's hole")

        self.fixture.transaction { transaction -> Void in
            setNewChannelStateFromDialogTop(transaction: transaction, peerId: channel, pts: 20, topMessageId: 5)
        }
        XCTAssertEqual(self.anchor(channel), 10, "the dialog's top lowered the anchor")
        XCTAssertEqual(self.fixture.channelState(channel)?.synchronizedUntilMessageId, 10, "the state's mirror is not the anchor")
        self.fixture.storeMessage(peerId: channel, id: 11, timestamp: self.baseDate + 11, authorId: nil, text: "post 11", location: .InOrder)

        XCTAssertTrue((6 ... 10).allSatisfy { self.inMainHole(channel, $0) }, "posts 6...10 lost the reset's hole: \(self.fixture.holes(peerId: channel))")
    }

    /// The same write over an anchor below the top raises it to the top with the ids between the anchor and the top holed
    /// in every space (R1: what the channel missed since the fill must stay under a hole); what the anchor proved is not
    /// holed again (owner, 2026-12-13). Channel 343: posts 1...3 anchored at 3, the dialog's top 8 stored.
    func testAStatelessChannelsDialogTopRaisesALowerAnchorOverItsHole() {
        let channel = self.seedChannel(343, pts: nil, storedMessageId: nil)
        for id: Int32 in 1 ... 3 {
            self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate + id, authorId: nil, text: "post \(id)", location: .Random)
        }
        self.fixture.removeAllHoles(peerId: channel)
        self.fixture.transaction { transaction -> Void in
            setHistoryAnchor(transaction: transaction, peerId: channel, anchor: .id(3))
        }
        self.fixture.storeMessage(peerId: channel, id: 8, timestamp: self.baseDate + 8, authorId: nil, text: "top", location: .UpperHistoryBlock)
        self.fixture.transaction { transaction -> Void in
            setNewChannelStateFromDialogTop(transaction: transaction, peerId: channel, pts: 20, topMessageId: 8)
        }

        XCTAssertEqual(self.anchor(channel), 8)
        XCTAssertEqual(self.fixture.channelState(channel)?.synchronizedUntilMessageId, 8)
        XCTAssertTrue((4 ... 7).allSatisfy { self.inMainHole(channel, $0) }, "what the channel missed below its top is under no hole: \(self.fixture.holes(peerId: channel))")
        XCTAssertFalse((1 ... 3).contains { self.inMainHole(channel, $0) }, "what the anchor proved was holed again: \(self.fixture.holes(peerId: channel))")
    }

    /// Test 6's seed 200 (2026-12-13): a channel without a state or an anchor, posts 1...3 under no hole, its dialog's top 8
    /// stored, and posts 12 and 14 stored above the top with no main hole between (closed by a fill). The old path's page
    /// wrote the channel's new state (the top as its mirror) before it read the anchor, and Postbox reads a channel's
    /// anchor through that mirror and raises what it reads: the read was 14, above the top, so nothing was holed below
    /// the top, and the media tab kept no hole over 4...7 under an anchor of 14. The anchor is now read first: the whole
    /// history below the top is holed in every space (from 1: there was no anchor).
    func testAStatelessChannelsDialogTopReadsTheAnchorBeforeTheStatesMirror() {
        let channel = self.seedChannel(344, pts: nil, storedMessageId: nil)
        for id: Int32 in [1, 2, 3, 8, 12, 14] {
            self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate + id, authorId: nil, text: "post \(id)", location: .Random)
        }
        self.fixture.removeAllHoles(peerId: channel)
        self.fixture.transaction { transaction -> Void in
            setHistoryAnchor(transaction: transaction, peerId: channel, anchor: .none)
        }
        XCTAssertNil(self.anchor(channel), "precondition")

        self.fixture.transaction { transaction -> Void in
            setNewChannelStateFromDialogTop(transaction: transaction, peerId: channel, pts: 20, topMessageId: 8)
        }

        let photoHoles = self.fixture.transaction { transaction in
            transaction.getHoles(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .tag(.photoOrVideo), in: 1 ... 20)
        } ?? IndexSet()
        XCTAssertTrue((1 ... 7).allSatisfy { self.inMainHole(channel, $0) }, "the history below the top is under no hole: \(self.fixture.holes(peerId: channel))")
        XCTAssertTrue((1 ... 7).allSatisfy { photoHoles.contains($0) }, "the media tab has no hole below the top: \(photoHoles)")
        XCTAssertEqual(self.anchor(channel), 14, "the anchor is the top, raised over the posts stored above it")
    }
}
