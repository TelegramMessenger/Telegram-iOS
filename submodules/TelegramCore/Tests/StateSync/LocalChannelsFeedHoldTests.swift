import Foundation
import XCTest
import SwiftSignalKit
import Postbox
@testable import TelegramCore

private let getHistory = "messages.getHistory"

/// The Added feed built on the device (accounts without the server's feed) opens a Postbox history view per followed
/// channel, and the app's hole loader fills an open view's holes with `messages.getHistory`. News is loaded before it
/// is shown (the tab bar preloads it) with its feeds held: until it is released the device-built feed's views fill no
/// hole, so a News that is never opened sends nothing.
final class LocalChannelsFeedHoldTests: StateSyncTestCase {
    func testAHeldFeedFillsNoHoleUntilItIsReleased() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(700))
        self.fixture.seedChannel(StateSyncFixture.makeChannel(id: channel, accessHash: 1, title: "C"), state: ChannelState(pts: 50, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: channel)
        // The channel is in the chat list (a fresh store's list is one hole), with a stored post under a hole over its
        // whole history, as after a reset: its history view asks for that hole to be filled.
        self.fixture.storeMessage(peerId: channel, id: 100, timestamp: self.baseDate + 100, authorId: nil, text: "post")
        self.fixture.transaction { transaction -> Void in
            for hole in transaction.allChatListHoles(groupId: .root) {
                transaction.replaceChatListHole(groupId: .root, index: hole.index, hole: nil)
            }
            transaction.addHole(peerId: channel, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        let (_, holesDisposable) = managedMessageHistoryHoles(accountPeerId: StateSyncFixture.accountPeerId, network: self.network, postbox: self.fixture.postbox, pendingReferences: PendingMessageReferences())

        let queue = Queue()
        var feed: LocalChannelsFeedContextImpl?
        queue.sync {
            feed = LocalChannelsFeedContextImpl(queue: queue, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, requestsHeld: true)
        }
        guard let stateSignal = feed?.stateSignal else {
            XCTFail("no feed")
            return
        }
        // The first window goes out once every channel's view has answered: the channel's view is open.
        let states = self.fixture.observe(stateSignal)
        states.wait { $0.contains(where: { !$0.isLoadingInitial }) }

        XCTAssertFalse(self.server.waitForRequest(getHistory, count: 1, timeout: 2.0), "a held feed's view filled a hole: \(self.server.requestNames)")

        queue.async {
            feed?.releaseRequests()
        }
        XCTAssertTrue(self.server.waitForRequest(getHistory, count: 1), "the released feed's view did not fill its hole: \(self.server.requestNames)")

        holesDisposable.dispose()
        queue.sync {
            feed = nil
        }
    }
}
