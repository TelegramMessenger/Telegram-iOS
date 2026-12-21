import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let search = "messages.search"

/// A forum topic's tag spaces (its media tab, its pinned bar) are holed like every other space (D18 of the proved-store
/// design, `docs/superpowers/specs/2026-12-03-proved-store-design.md`): a view of one finds the hole its thread's first
/// touch seeded, asks a fill (`messages.search` with the topic as `top_msg_id`, `historyFillRequest`) and closes the
/// hole, on every path (`TelegramCoreTests`, `TelegramCoreTestsLeanSyncCore`, `TelegramCoreTestsOneMachine`). Before,
/// Postbox kept no hole there, so the view called what was stored complete and asked nothing.
final class ForumTopicMediaTabTests: StateSyncTestCase {
    private let forumId: Int64 = 320

    private func seedForum() -> PeerId {
        let peerId = StateSyncFixture.channelPeerId(self.forumId)
        let channel = StateSyncFixture.makeChannel(id: peerId, accessHash: 1, title: "F\(self.forumId)", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(channel, state: ChannelState(pts: 50, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: peerId)
        return peerId
    }

    private func openTopic(_ peerId: PeerId, threadId: Int64, tag: MessageTags) -> SignalRecorder<MessageHistoryView> {
        return self.fixture.observe(self.fixture.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: threadId), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 50, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: .tag(tag), appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: []) |> map { $0.0 })
    }

    private func topicHoles(_ peerId: PeerId, threadId: Int64, tag: MessageTags) -> IndexSet {
        return self.fixture.transaction { transaction -> IndexSet in
            return transaction.getHoles(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud, space: .tag(tag), in: 1 ... (Int32.max - 1))
        } ?? IndexSet()
    }

    /// Topic 5's media tab, opened with nothing of it stored: one search, the hole closed, the view loaded.
    func testATopicsTagViewFillsAndCloses() {
        let forum = self.seedForum()
        self.launchIdle()
        self.server.always(search, { _ in .result(StateSyncApi.channelMessages(pts: 50, [])) })

        let views = self.openTopic(forum, threadId: 5, tag: .photoOrVideo)
        views.wait { !$0.isEmpty }
        let (_, holesDisposable) = managedMessageHistoryHoles(accountPeerId: StateSyncFixture.accountPeerId, network: self.network, postbox: self.fixture.postbox, pendingReferences: PendingMessageReferences(), stateManager: self.stateManager)
        defer {
            holesDisposable.dispose()
        }

        XCTAssertTrue(self.server.waitForRequest(search), "the topic's media tab asked nothing: \(self.server.requestNames)")
        self.fixture.eventually(timeout: 5.0) {
            return self.topicHoles(forum, threadId: 5, tag: .photoOrVideo).isEmpty
        }
        views.wait { $0.last.map { !$0.isLoading } ?? false }
        XCTAssertEqual(self.server.requestNames.filter { $0 == search }.count, 1)
    }

    /// Topic 5's pinned bar: one search, and none when it is opened again.
    func testATopicsPinnedViewFillsOnce() {
        let forum = self.seedForum()
        self.launchIdle()
        self.server.always(search, { _ in .result(StateSyncApi.channelMessages(pts: 50, [])) })

        let (_, holesDisposable) = managedMessageHistoryHoles(accountPeerId: StateSyncFixture.accountPeerId, network: self.network, postbox: self.fixture.postbox, pendingReferences: PendingMessageReferences(), stateManager: self.stateManager)
        defer {
            holesDisposable.dispose()
        }
        let first = self.openTopic(forum, threadId: 5, tag: .pinned)
        XCTAssertTrue(self.server.waitForRequest(search), "the topic's pinned bar asked nothing: \(self.server.requestNames)")
        self.fixture.eventually(timeout: 5.0) {
            return self.topicHoles(forum, threadId: 5, tag: .pinned).isEmpty
        }
        first.wait { $0.last.map { !$0.isLoading } ?? false }

        let second = self.openTopic(forum, threadId: 5, tag: .pinned)
        second.wait { $0.last.map { !$0.isLoading } ?? false }
        self.drainOperationQueue()
        XCTAssertEqual(self.server.requestNames.filter { $0 == search }.count, 1, "the reopened pinned bar asked again")
    }
}
