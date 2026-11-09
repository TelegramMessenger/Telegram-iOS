import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getSavedDialogs = "messages.getSavedDialogs"
private let getSavedDialogsByID = "messages.getSavedDialogsByID"
private let getForumTopics = "messages.getForumTopicsLegacy"

/// The core path's topic lists (M5c): the holes the views show go to the topic lists' machine
/// (`AccountStateManager.showTopicListHoles`, which `managedForumTopicListHoles` calls on the core path), which fills them
/// one page per peer, at most three at once; a page's left-out stored topics are confirmed and only those the server
/// deleted are removed; a page commits guarded by its boundary; a forum page's pts goes to the channel machine. Only on
/// `TelegramCoreTestsLeanSyncCore` (`LEAN_SYNC_CORE=1`).
final class LeanSyncCoreTopicListTests: StateSyncTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's tests run on TelegramCoreTestsLeanSyncCore")
        try super.setUpWithError()
    }

    private func user(_ id: PeerId, firstName: String) -> TelegramUser {
        return TelegramUser(
            id: id, accessHash: .personal(1), firstName: firstName, lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil
        )
    }

    private func seedForum(_ id: Int64, pts: Int32?) -> PeerId {
        let channel = StateSyncFixture.makeChannel(id: StateSyncFixture.channelPeerId(id), accessHash: 1, title: "F\(id)", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(channel, state: pts.map { ChannelState(pts: $0, invalidatedPts: nil, synchronizedUntilMessageId: nil) })
        return channel.id
    }

    private func boundary(_ peerId: PeerId) -> StoredPeerThreadCombinedState.Index? {
        return self.fixture.transaction { transaction in
            return transaction.getPeerThreadCombinedState(peerId: peerId)?.validIndexBoundary
        } ?? nil
    }

    private func storedThreads(_ peerId: PeerId) -> [Int64] {
        return self.fixture.transaction { transaction in
            return transaction.getMessageHistoryThreadIndex(peerId: peerId, limit: 100).map(\.threadId)
        } ?? []
    }

    private let emptySavedDialogs: Api.messages.SavedDialogs = .savedDialogs(.init(dialogs: [], messages: [], chats: [], users: []))

    /// L-4: four shown lists, at most three pages at once; a fourth goes when one ends.
    func testAtMostThreePagesAtOnce() {
        let forums = [401, 402, 403, 404].map { self.seedForum(Int64($0), pts: 10) }
        self.launchIdle()
        self.server.always(getForumTopics, { _ in .hold })

        self.stateManager.showTopicListHoles(forums.map { ForumTopicListHolesEntry(peerId: $0, index: nil) })
        XCTAssertTrue(self.server.waitForRequest(getForumTopics))
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(self.server.requestNames.filter { $0 == getForumTopics }.count, 3, "not three pages at once: \(self.server.requestNames)")

        XCTAssertTrue(self.server.release(getForumTopics, with: .result(StateSyncApi.forumTopics(pts: 10))))
        self.fixture.eventually(timeout: 5.0) {
            return self.server.requestNames.filter { $0 == getForumTopics }.count == 4
        }
        self.stateManager.showTopicListHoles([])
        self.server.dropHeld()
    }

    /// L-7: a forum page's pts goes to the channel machine, which polls the channel from its own pts; the page does not
    /// move it. The list is complete.
    func testAForumPagesPtsIsTheChannelMachines() {
        let forum = self.seedForum(410, pts: 50)
        self.launchIdle()
        self.server.on(getForumTopics, .result(StateSyncApi.forumTopics(pts: 70)))
        self.server.on(Name.getChannelDifference, .hold)

        self.stateManager.showTopicListHoles([ForumTopicListHolesEntry(peerId: forum, index: nil)])
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference), "the page's pts did not reach the channel machine: \(self.server.requestNames)")

        XCTAssertEqual(self.fixture.channelState(forum)?.pts, 50, "the page moved the channel's pts")
        XCTAssertEqual(self.boundary(forum)?.messageId, 1, "the list is not complete")
        self.stateManager.showTopicListHoles([])
        self.server.dropHeld()
    }

    /// L-6: a stored topic inside a page's span that the page leaves out is confirmed by id; the server no longer has it,
    /// so it is removed.
    func testAStoredTopicTheServerDeletedIsRemoved() {
        let account = StateSyncFixture.accountPeerId
        let gone = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(500))
        self.fixture.seedPeers([self.user(account, firstName: "Me"), self.user(gone, firstName: "U500")])
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryThreadInfo(peerId: account, threadId: gone.toInt64(), info: StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data()), summary: StoredMessageHistoryThreadInfo.Summary(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
            let _ = transaction.addMessages([StoreMessage(id: MessageId(peerId: account, namespace: Namespaces.Message.Cloud, id: 5), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: gone.toInt64(), timestamp: self.baseDate, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account, text: "saved", attributes: [], media: [])], location: .Random)
        }
        // Older saved messages of other dialogs, not loaded yet: a hole the removal must keep.
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: account, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... 4)
        }
        XCTAssertEqual(self.storedThreads(account), [gone.toInt64()], "the setup stored no topic")
        self.launchIdle()
        self.server.always(getSavedDialogs, { _ in .result(self.emptySavedDialogs) })
        self.server.on(getSavedDialogsByID, .result(self.emptySavedDialogs))

        self.stateManager.showTopicListHoles([ForumTopicListHolesEntry(peerId: account, index: nil)])
        self.fixture.eventually(timeout: 5.0) {
            return self.boundary(account)?.messageId == 1
        }

        XCTAssertEqual(self.server.requestNames.filter { $0 == getSavedDialogsByID }.count, 1, "the left-out topic was not confirmed: \(self.server.requestNames)")
        XCTAssertEqual(self.storedThreads(account), [], "a topic the server deleted stayed")
        XCTAssertNil(self.fixture.message(MessageId(peerId: account, namespace: Namespaces.Message.Cloud, id: 5)), "the deleted dialog's message stayed")
        XCTAssertTrue(self.fixture.holes(peerId: account).contains(3), "removing one saved dialog removed the chat's holes")
        self.stateManager.showTopicListHoles([])
    }

    /// L-8: a page whose peer's boundary moved while it was in flight (a channel's topic reset, another writer) writes
    /// nothing.
    func testAPageOverAMovedBoundaryWritesNothing() {
        let account = StateSyncFixture.accountPeerId
        self.fixture.seedPeers([self.user(account, firstName: "Me")])
        self.launchIdle()
        self.server.on(getSavedDialogs, .hold)

        self.stateManager.showTopicListHoles([ForumTopicListHolesEntry(peerId: account, index: nil)])
        XCTAssertTrue(self.server.waitForRequest(getSavedDialogs))
        let moved = StoredPeerThreadCombinedState.Index(timestamp: self.baseDate, threadId: 7, messageId: 9)
        self.fixture.transaction { transaction -> Void in
            if let state = StoredPeerThreadCombinedState(PeerThreadCombinedState(validIndexBoundary: moved)) {
                transaction.setPeerThreadCombinedState(peerId: account, state: state)
            }
        }
        XCTAssertTrue(self.server.release(getSavedDialogs, with: .result(self.emptySavedDialogs)))
        self.drainOperationQueue()
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertEqual(self.boundary(account), moved, "a page over a moved boundary wrote it")
        self.stateManager.showTopicListHoles([])
        self.server.dropHeld()
    }

    /// L-5: a page's record merged over the stored one: read ids never go down, and the stored unread count stays while
    /// the stored record has read further.
    func testThePageMergesOverTheStoredRecord() {
        func data(read: Int32, unread: Int32, title: String) -> MessageHistoryThreadData {
            return MessageHistoryThreadData(creationDate: 0, isOwnedByMe: false, author: StateSyncFixture.accountPeerId, info: EngineMessageHistoryThread.Info(title: title, icon: nil, iconColor: 0), incomingUnreadCount: unread, isMarkedUnread: false, maxIncomingReadId: read, maxKnownMessageId: read, maxOutgoingReadId: read, isClosed: false, isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
        }
        let readAhead = mergedMessageHistoryThreadData(stored: data(read: 10, unread: 0, title: "old"), page: data(read: 5, unread: 5, title: "new"))
        XCTAssertEqual(readAhead.maxIncomingReadId, 10)
        XCTAssertEqual(readAhead.incomingUnreadCount, 0, "a read that arrived by update was undone")
        XCTAssertEqual(readAhead.info.title, "new", "the page's title was not taken")

        let pageAhead = mergedMessageHistoryThreadData(stored: data(read: 5, unread: 5, title: "old"), page: data(read: 10, unread: 1, title: "new"))
        XCTAssertEqual(pageAhead.maxIncomingReadId, 10)
        XCTAssertEqual(pageAhead.incomingUnreadCount, 1)
    }
}
