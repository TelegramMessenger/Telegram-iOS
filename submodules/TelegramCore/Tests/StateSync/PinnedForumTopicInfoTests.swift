import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getForumTopicsByID = "messages.getForumTopicsByID"

/// A topic pinned elsewhere that this device has not loaded yet: its info is asked for, so it shows at the top of a
/// topic list that is already loaded.
final class PinnedForumTopicInfoTests: StateSyncTestCase {
    /// A forum whose topic list is loaded down to a boundary, with topic 5 stored; topic 7 is below the boundary.
    private func seedForum(listLoaded: Bool = true) -> PeerId {
        let forum = StateSyncFixture.makeChannel(id: StateSyncFixture.channelPeerId(420), accessHash: 1, title: "F420", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(forum, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.transaction { transaction in
            if listLoaded {
                let state = PeerThreadCombinedState(validIndexBoundary: StoredPeerThreadCombinedState.Index(timestamp: 1000, threadId: 6, messageId: 30))
                transaction.setPeerThreadCombinedState(peerId: forum.id, state: StoredPeerThreadCombinedState(state))
            }
            storeFetchedForumThreads(transaction: transaction, accountPeerId: StateSyncFixture.accountPeerId, results: [(forum, FetchedForumThreads(forumTopics: self.answer(topicId: 5, topMessage: 50)))])
        }
        XCTAssertTrue(self.hasInfo(forum.id, 5), "precondition: topic 5 is stored")
        return forum.id
    }

    private func answer(topicId: Int32, topMessage: Int32) -> Api.messages.ForumTopics {
        let replyHeader = Api.MessageReplyHeader.messageReplyHeader(.init(flags: (1 << 3) | (1 << 4), replyToMsgId: topicId, replyToPeerId: nil, replyFrom: nil, replyMedia: nil, replyToTopId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, todoItemId: nil, pollOption: nil, quoteRich: nil))
        guard case let .message(message) = StateSyncApi.channelPost(id: topMessage, channelId: 420, date: self.baseDate + topMessage) else {
            fatalError()
        }
        message.flags |= 1 << 3
        message.replyTo = replyHeader
        return .forumTopics(.init(flags: 0, topIcons: nil, count: 1, topics: [StateSyncApi.forumTopic(id: topicId, peer: StateSyncApi.peerChannel(420), title: "T\(topicId)", topMessage: topMessage)], messages: [.message(message)], chats: [], users: [], pts: 10))
    }

    private func hasInfo(_ peerId: PeerId, _ threadId: Int64) -> Bool {
        return self.fixture.transaction { $0.getMessageHistoryThreadInfo(peerId: peerId, threadId: threadId) != nil } ?? false
    }

    private func pinnedTopics(_ peerId: PeerId) -> [Int64] {
        return self.fixture.transaction { $0.getPeerPinnedThreads(peerId: peerId) } ?? []
    }

    private func pendingTopics() -> [Int64] {
        return (self.fixture.transaction { transaction in
            return transaction.getPreferencesEntry(key: PreferencesKeys.pendingForumThreadInfos)?.get(PendingForumThreadInfos.self)?.items.map(\.threadId) ?? []
        } ?? []).sorted()
    }

    private func push(_ update: Api.Update) {
        self.server.push(StateSyncApi.updates([update], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()
    }

    private func pin(_ topicId: Int32, pinned: Bool = true) -> Api.Update {
        return .updatePinnedForumTopic(.init(flags: pinned ? (1 << 0) : 0, peer: StateSyncApi.peerChannel(420), topicId: topicId))
    }

    func testAPinnedTopicThatIsNotStoredIsFetched() {
        let forum = self.seedForum()
        self.launchIdle()
        self.server.on(getForumTopicsByID, .result(self.answer(topicId: 7, topMessage: 20)))

        self.push(self.pin(7))

        XCTAssertEqual(self.pinnedTopics(forum), [7])
        let retries = managedForumThreadInfoRetries(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network).start()
        defer {
            retries.dispose()
        }
        self.fixture.eventually(timeout: 5.0) {
            return self.hasInfo(forum, 7)
        }
        XCTAssertEqual(self.pinnedTopics(forum), [7])
        XCTAssertEqual(self.pendingTopics(), [])
        XCTAssertEqual(self.server.requestNames.filter { $0 == getForumTopicsByID }.count, 1)
    }

    func testAPinnedOrderAsksOnlyForTheTopicsThatAreNotStored() {
        let forum = self.seedForum()
        self.launchIdle()

        self.push(StateSyncApi.updatePinnedForumTopics(peer: StateSyncApi.peerChannel(420), order: [7, 5, 8]))

        XCTAssertEqual(self.pinnedTopics(forum), [7, 5, 8])
        XCTAssertEqual(self.pendingTopics(), [7, 8])
    }

    func testAStoredTopicAndAnUnpinAskForNothing() {
        let forum = self.seedForum()
        self.launchIdle()

        self.push(self.pin(5))
        self.push(self.pin(7, pinned: false))

        XCTAssertEqual(self.pinnedTopics(forum), [5])
        XCTAssertEqual(self.pendingTopics(), [])
    }

    func testAForumWhoseListWasNeverLoadedAsksForNothing() {
        let forum = self.seedForum(listLoaded: false)
        self.launchIdle()

        self.push(self.pin(7))

        XCTAssertEqual(self.pinnedTopics(forum), [7])
        XCTAssertEqual(self.pendingTopics(), [])
    }
}
