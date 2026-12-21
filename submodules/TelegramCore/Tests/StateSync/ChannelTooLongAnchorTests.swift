import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// A channel's too-long answer (finding F-1; Lean: `tooLongStore`, `HInv.tooLong`): the gap hole it adds starts just
/// above the channel's anchor (`synchronizedUntilMessageId`), and at 1 when the anchor is unknown. The newest stored
/// message is no anchor: a thread's fill, the pinned list or a reply target may have stored one newer than messages the
/// channel missed. Before the fix the hole started above it, and the missed messages were lost: never stored, under no
/// hole. Both targets share the replay, so the tests expect the same on both.
final class ChannelTooLongAnchorTests: StateSyncTestCase {
    private let channelId: Int64 = 330

    private func post(_ id: Int32) -> Api.Message {
        return StateSyncApi.channelPost(id: id, channelId: self.channelId, date: self.baseDate + id)
    }

    /// Channel 330 at pts 9 with posts 8 and 14 stored: 8 from its sync, 14 from another fill (posts 10 to 13 were made
    /// while it was behind), stored under its hole down to the anchor (R2; without one Postbox would read the range as
    /// complete and raise the anchor over it). A pushed post at pts 17 has a gap, the poll is answered too long (the dialog's
    /// top 14 at pts 16, the newest posts 14 and 13).
    private func runTooLong(anchor: Int32?) -> PeerId {
        let channel = self.seedChannel(self.channelId, pts: 9, storedMessageId: 8)
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 9, invalidatedPts: nil, synchronizedUntilMessageId: anchor))
            // The anchor is Postbox's (the state's id is its mirror), stored at post 8's store already.
            setHistoryAnchor(transaction: transaction, peerId: channel, anchor: anchor.map { .id($0) } ?? .none)
        }
        self.fixture.removeAllHoles(peerId: channel)
        self.fixture.storeMessage(peerId: channel, id: 14, timestamp: self.baseDate + 14, authorId: nil, text: "from a thread's fill", location: .Random)
        self.launchIdle()
        let chats = [StateSyncApi.broadcastChannel(id: self.channelId, title: "C330")]
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceTooLong(
            dialog: StateSyncApi.dialog(peer: StateSyncApi.peerChannel(self.channelId), topMessage: 14, pts: 16),
            messages: [self.post(14), self.post(13)],
            chats: chats
        )))
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 17)) })

        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(self.post(15), pts: 17)], date: self.baseDate + 15, seq: 0))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        self.drainOperationQueue()
        return channel
    }

    /// Channel `channelId` at pts 9 with posts `stored` stored, its anchor `anchor` and no hole. A pushed post at pts 17 has
    /// a gap, and the poll is answered too long: the dialog's top `top` at pts 16, with posts `top` and `top - 1`.
    private func runTooLong(channelId: Int64, stored: ClosedRange<Int32>, anchor: Int32, top: Int32) -> PeerId {
        let channel = self.seedChannel(channelId, pts: 9, storedMessageId: nil)
        for id in stored {
            self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate + id, authorId: nil, text: "stored", location: .Random)
        }
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 9, invalidatedPts: nil, synchronizedUntilMessageId: anchor))
            setHistoryAnchor(transaction: transaction, peerId: channel, anchor: .id(anchor))
        }
        self.fixture.removeAllHoles(peerId: channel)
        self.launchIdle()
        let post: (Int32) -> Api.Message = { id in
            StateSyncApi.channelPost(id: id, channelId: channelId, date: self.baseDate + id)
        }
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceTooLong(
            dialog: StateSyncApi.dialog(peer: StateSyncApi.peerChannel(channelId), topMessage: top, pts: 16),
            messages: [post(top), post(top - 1)],
            chats: [StateSyncApi.broadcastChannel(id: channelId, title: "C\(channelId)")]
        )))
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 17)) })

        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(post(stored.upperBound + 3), pts: 17)], date: self.baseDate + 20, seq: 0))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        self.drainOperationQueue()
        return channel
    }

    private func anchor(_ channel: PeerId) -> Int32? {
        return self.fixture.transaction { transaction in
            historyAnchorId(transaction: transaction, peerId: channel)
        } ?? nil
    }

    private func inHole(_ channel: PeerId, _ id: Int32) -> Bool {
        let holes = self.fixture.transaction { transaction in
            transaction.getHole(containing: self.messageId(channel, id))
        } ?? [:]
        return holes[.everywhere] != nil
    }

    func testWithoutAnAnchorTheHoleStartsAtOne() {
        let channel = self.runTooLong(anchor: nil)

        for id: Int32 in [1, 8, 10, 11, 12] {
            XCTAssertTrue(self.inHole(channel, id), "post \(id) is under no hole: \(self.fixture.holes(peerId: channel))")
        }
        XCTAssertEqual(self.fixture.channelState(channel)?.synchronizedUntilMessageId, 14)
    }

    func testTheHoleStartsAboveTheAnchor() {
        let channel = self.runTooLong(anchor: 8)

        for id: Int32 in [9, 10, 11, 12] {
            XCTAssertTrue(self.inHole(channel, id), "post \(id) is under no hole: \(self.fixture.holes(peerId: channel))")
        }
        XCTAssertFalse(self.inHole(channel, 8), "the hole reached below the anchor")
        XCTAssertEqual(self.fixture.channelState(channel)?.synchronizedUntilMessageId, 14)
    }

    /// A too-long answer stores its top and deletes nothing above it (a channel's post above the answer's top may be one a
    /// fill stored after the answer): the posts kept there wait under the channel's `invalidatedPts`, the answer's pts, for
    /// the history validation, and the anchor above the top is not lowered. Pins the host's rule the Lean M3 world departs
    /// from (it deletes above the top; phase C2's table, M3).
    func testATooLongAnswerKeepsAPostAboveItsTop() {
        let channel = self.runTooLong(channelId: 331, stored: 1 ... 7, anchor: 7, top: 5)

        let kept = self.fixture.transaction { transaction in
            [Int32(6), 7].filter { transaction.getMessage(self.messageId(channel, $0)) != nil }
        } ?? []
        XCTAssertEqual(kept, [6, 7], "a post above the answer's top was deleted")
        XCTAssertEqual(self.fixture.channelState(channel)?.invalidatedPts, 16)
        XCTAssertGreaterThanOrEqual(self.anchor(channel) ?? 0, 7, "the anchor came down to the answer's top")
    }

    /// A too-long answer only raises the anchor: one above the answer's top stays, and so does the state's mirror (phase
    /// C2's table, H2: the Lean history world's `synced := listMax server` could lower it).
    func testATooLongAnswerNeverLowersTheAnchor() {
        let channel = self.runTooLong(channelId: 332, stored: 1 ... 9, anchor: 9, top: 5)

        XCTAssertGreaterThanOrEqual(self.anchor(channel) ?? 0, 9, "the anchor came down to the answer's top")
        XCTAssertGreaterThanOrEqual(self.fixture.channelState(channel)?.synchronizedUntilMessageId ?? 0, 9, "the state's mirror came down")
    }

    /// A too-long answer stores its top `.UpperHistoryBlock`: above the anchor, with nothing stored above it, the holes from
    /// the top up go, in the main history and every tag; the answer's hole below the top stays (phase C2's table, H1: the
    /// Lean history world kept the holes above). Channel 333 at pts 9 with posts 1 to 4, anchored at 4, holed from 5 up in
    /// every space; a pushed `updateChannelTooLong` without a post, answered with the top 8 and post 7.
    func testATooLongAnswerClearsTheHolesAboveItsTop() {
        let channelId: Int64 = 333
        let channel = self.seedChannel(channelId, pts: 9, storedMessageId: nil)
        for id: Int32 in 1 ... 4 {
            self.fixture.storeMessage(peerId: channel, id: id, timestamp: self.baseDate + id, authorId: nil, text: "stored", location: .Random)
        }
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 9, invalidatedPts: nil, synchronizedUntilMessageId: 4))
            setHistoryAnchor(transaction: transaction, peerId: channel, anchor: .id(4))
        }
        self.fixture.removeAllHoles(peerId: channel)
        self.fixture.transaction { transaction -> Void in
            transaction.addHoleInEverySpace(peerId: channel, namespace: Namespaces.Message.Cloud, range: 5 ... (Int32.max - 1))
        }
        XCTAssertTrue(self.inHole(channel, 20), "precondition: holed from 5 up")
        self.launchIdle()
        let post: (Int32) -> Api.Message = { id in
            StateSyncApi.channelPost(id: id, channelId: channelId, date: self.baseDate + id)
        }
        let chats = [StateSyncApi.broadcastChannel(id: channelId, title: "C\(channelId)")]
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceTooLong(
            dialog: StateSyncApi.dialog(peer: StateSyncApi.peerChannel(channelId), topMessage: 8, pts: 16),
            messages: [post(8), post(7)],
            chats: chats
        )))
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 16)) })

        self.server.push(StateSyncApi.updates([StateSyncApi.updateChannelTooLong(channelId: channelId, pts: nil)], chats: chats, date: self.baseDate + 20, seq: 0))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        self.fixture.eventually { self.fixture.channelState(channel)?.pts == 16 }
        self.drainOperationQueue()

        XCTAssertTrue(self.inHole(channel, 5) && self.inHole(channel, 6), "the answer's hole below its top: \(self.fixture.holes(peerId: channel))")
        for id: Int32 in [9, 20] {
            let holes = self.fixture.transaction { transaction in
                transaction.getHole(containing: self.messageId(channel, id))
            } ?? [:]
            XCTAssertTrue(holes.isEmpty, "post \(id) is still under a hole above the top: \(holes)")
        }
        XCTAssertGreaterThanOrEqual(self.anchor(channel) ?? 0, 8)
    }
}
