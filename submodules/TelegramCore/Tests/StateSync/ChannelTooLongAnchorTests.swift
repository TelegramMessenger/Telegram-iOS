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
}
