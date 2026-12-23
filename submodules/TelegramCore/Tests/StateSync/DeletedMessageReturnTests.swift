import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"

/// The owner's rulings on M6b's gate triage (P1, P2, P3, P5; both paths): a message the app deleted or cleared does
/// not come back from an answer that predates the deletion, and a stored message the record of recent deletions holds
/// still validates. Found by the truth sessions' local deletions and clears (core/old small 141, 181, 211; core large
/// 30).
final class DeletedMessageReturnTests: StateSyncTestCase {
    private func post(_ id: Int32, channelId: Int64) -> Api.Message {
        return StateSyncApi.channelPost(id: id, channelId: channelId, date: self.baseDate + id)
    }

    // MARK: - P1: a channel reset's top messages go through the record of recent deletions

    /// P1 (core/old small 141): the channel's top post 15 is deleted locally while the reset's getPeerDialogs is in
    /// flight; the answer, produced before, still names it. The reset does not store it again. Before, a reset stored
    /// its top messages unfiltered, and the deletion's answer then moved the channel's pts over the post: a ghost.
    func testAChannelResetDoesNotStoreATopPostDeletedWhileItWasInFlight() {
        let channel = self.seedChannel(302, pts: 50, storedMessageId: 15)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 302, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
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
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(302), topMessage: 15, pts: 60)],
            messages: [self.post(15, channelId: 302)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        ))))
        self.fixture.eventually { self.fixture.channelState(channel)?.pts == 60 }
        self.drainOperationQueue()

        XCTAssertNil(self.fixture.message(deleted), "the reset stored again a post deleted while it was in flight")
    }

    // MARK: - P2: a local clear records the whole cleared range

    /// P2 (core/old small 181): a fill of the chat's history is in flight when the app clears the chat (its top, 20,
    /// is the only stored message); the answer brings 12 and 10, never stored here. Neither is stored: the clear
    /// recorded 1...20 as deleted. Before, it recorded only the messages it removed (20), and the fill wrote 12 and 10
    /// back under the cleared top.
    func testAFillInFlightDuringALocalClearStoresNothingUnderTheClearedTop() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        self.storeHistoryFillMessages(peerId: peerId, ids: [20])
        self.server.on(getHistory, .hold)

        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId, from: 19)))
        XCTAssertTrue(self.server.waitForRequest(getHistory), "no fill was sent: \(self.server.requestNames)")
        let _ = self.fixture.wait(_internal_clearHistoryInteractively(postbox: self.fixture.postbox, peerId: peerId, threadId: nil, type: .forLocalPeer))
        XCTAssertTrue(self.server.release(getHistory, with: .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 12, peerUserId: 500, fromUserId: 500, date: self.baseDate + 12),
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10)
        ]))))
        results.wait { !$0.isEmpty }

        XCTAssertNil(self.fixture.message(self.messageId(peerId, 12)), "the fill wrote a message back under the cleared top")
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 10)), "the fill wrote a message back under the cleared top")
    }

    // MARK: - P3: fills skip the ids of queued deletions

    /// P3 (core large 30): post 12, never stored, is in a queued deletion the record of recent deletions no longer
    /// holds (the record is per process: a relaunch empties it). A fill does not store it. Once the entry is gone (a
    /// definite refusal drops it), the next fill stores it. Before, the fill stored it while the deletion was queued,
    /// and the deletion's answer later moved the pts over it.
    func testAFillSkipsTheIdsOfAQueuedDeletionUntilTheEntryIsGone() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.addHistoryFillHole(peerId)
        let queued = self.messageId(peerId, 12)
        self.fixture.transaction { transaction -> Void in
            cloudChatAddRemoveMessagesOperation(transaction: transaction, peerId: peerId, threadId: nil, messageIds: [queued], type: .forEveryone)
            transaction.forgetRecentlyDeletedMessages(peerId: peerId)
        }
        let answer = StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 12, peerUserId: 500, fromUserId: 500, date: self.baseDate + 12),
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10)
        ])
        self.server.on(getHistory, .result(answer))
        let _ = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        XCTAssertNil(self.fixture.message(queued), "the fill stored a message whose deletion is queued")
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 10)))

        self.fixture.transaction { transaction -> Void in
            var indices: [Int32] = []
            transaction.operationLogEnumerateEntries(peerId: peerId, tag: OperationLogTags.CloudChatRemoveMessages, { entry in
                indices.append(entry.tagLocalIndex)
                return true
            })
            for index in indices {
                let _ = transaction.operationLogRemoveEntry(peerId: peerId, tag: OperationLogTags.CloudChatRemoveMessages, tagLocalIndex: index)
            }
            transaction.addHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 11 ... (Int32.max - 1))
        }
        self.server.on(getHistory, .result(answer))
        let _ = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        XCTAssertNotNil(self.fixture.message(queued), "with the entry gone the fill did not store the message")
    }

    // MARK: - P5: a stored message on the record of recent deletions still validates

    /// P5 (core small 211, old large 37): post 11 is stored below the channel's `invalidatedPts` although the record
    /// of recent deletions holds it (a refused deletion, the post stored again since). The validation's answer holds
    /// it, and the validation gives it the channel's pts. Before, the record made every round skip it, so it never
    /// validated and the view asked again for ever.
    func testAStoredPostOnTheRecordOfRecentDeletionsValidates() {
        let channel = self.seedChannel(301, pts: 60, storedMessageId: nil)
        self.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(channel, state: ChannelState(pts: 60, invalidatedPts: 60, synchronizedUntilMessageId: nil))
        }
        self.fixture.storeMessage(peerId: channel, id: 10, timestamp: self.baseDate, authorId: nil, text: "ten")
        self.fixture.storeMessage(peerId: channel, id: 11, timestamp: self.baseDate + 1, authorId: nil, text: "eleven")
        let recorded = self.messageId(channel, 11)
        self.fixture.transaction { transaction -> Void in
            transaction.deleteMessages([recorded], forEachMedia: nil)
        }
        self.fixture.storeMessage(peerId: channel, id: 11, timestamp: self.baseDate + 1, authorId: nil, text: "eleven")
        self.fixture.removeAllHoles(peerId: channel)
        self.server.always(getHistory, { _ in .result(StateSyncApi.channelMessages(pts: 60, [StateSyncApi.channelPost(id: 10, channelId: 301, date: self.baseDate), StateSyncApi.channelPost(id: 11, channelId: 301, date: self.baseDate + 1)], chats: [StateSyncApi.broadcastChannel(id: 301, title: "C301")])) })

        let validated: () -> Bool = {
            return self.fixture.message(recorded)?.attributes.contains(where: { $0 is ChannelMessageStateVersionAttribute }) == true
        }
        let queue = Queue(name: "DeletedMessageReturnTests")
        let contexts = HistoryViewStateValidationContexts(queue: queue, postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId)
        let location = ChatLocationInput.peer(peerId: channel, threadId: nil)
        let disposable = self.fixture.postbox.aroundMessageHistoryViewForLocation(location, anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 50, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(Namespaces.Message.allNonRegular), orderStatistics: [], additionalData: [.peerChatState(channel)]).start(next: { view, _, _ in
            queue.async {
                contexts.updateView(id: 1, view: view, location: location)
            }
        })
        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline && !validated() {
            self.server.flush()
            Thread.sleep(forTimeInterval: 0.01)
        }
        disposable.dispose()
        queue.sync {
            contexts.updateView(id: 1, view: nil, location: location)
        }

        XCTAssertTrue(self.server.requestNames.contains(getHistory), "the validation sent no getHistory: \(self.server.requestNames)")
        XCTAssertTrue(validated(), "a stored post on the record of recent deletions never validated")
        XCTAssertNotNil(self.fixture.message(recorded))
    }
}
