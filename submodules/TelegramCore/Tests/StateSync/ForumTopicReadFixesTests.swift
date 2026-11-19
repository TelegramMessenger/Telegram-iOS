import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// M6's forum-topic read fixes (owner: "Fix both (Recommended)", both paths), found by the read-state truth sessions.
///
/// 1. Every writer of a topic's whole record from a server answer keeps a local read that is ahead of the server's
///    (`messageHistoryThreadDataKeepingLocalRead`): the channel's topic reset replaced topic 12's record, read locally up
///    to 12 with the chat's push still queued, by the server's read 0, so the topic stayed unread after the push landed.
/// 2. A local read of a forum chat reads each topic only as far as the chat's read goes: a read up to 17 marked a topic
///    read up to its top 18, which the server never had.
final class ForumTopicReadFixesTests: StateSyncTestCase {
    private let forumId: Int64 = 305

    private var forum: PeerId {
        return StateSyncFixture.channelPeerId(self.forumId)
    }

    private func seedForum() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = StateSyncFixture.makeChannel(id: self.forum, accessHash: 1, title: "F\(self.forumId)", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(channel, state: ChannelState(pts: 50, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: self.forum)
    }

    private func data(read: Int32, unread: Int32, top: Int32, title: String) -> MessageHistoryThreadData {
        return MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: StateSyncFixture.accountPeerId, info: EngineMessageHistoryThread.Info(title: title, icon: nil, iconColor: 0), incomingUnreadCount: unread, isMarkedUnread: false, maxIncomingReadId: read, maxKnownMessageId: top, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
    }

    /// An incoming cloud message of topic `threadId` (a topic's record is kept only while it has a stored message).
    private func storeTopicMessage(_ id: Int32, threadId: Int64) {
        let message = StoreMessage(id: MessageId(peerId: self.forum, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: self.baseDate + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.userPeerId(600), text: "m\(id)", attributes: [], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .UpperHistoryBlock)
        }
    }

    /// Topic `threadId` with its top message `top` stored, read locally up to `read`, nothing unread.
    private func seedTopic(_ threadId: Int64, read: Int32, top: Int32) {
        self.storeTopicMessage(top, threadId: threadId)
        let data = self.data(read: read, unread: 0, top: top, title: "local")
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryThreadInfo(peerId: self.forum, threadId: threadId, info: StoredMessageHistoryThreadInfo(data))
        }
    }

    private func storedTopic(_ threadId: Int64) -> MessageHistoryThreadData? {
        return self.fixture.transaction { transaction -> MessageHistoryThreadData? in
            return transaction.getMessageHistoryThreadInfo(peerId: self.forum, threadId: threadId)?.data.get(MessageHistoryThreadData.self)
        } ?? nil
    }

    private func assertTopic(_ threadId: Int64, read: Int32, unread: Int32, title: String, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let stored = self.storedTopic(threadId) else {
            XCTFail("no record for topic \(threadId)", file: file, line: line)
            return
        }
        XCTAssertEqual(stored.maxIncomingReadId, read, message, file: file, line: line)
        XCTAssertEqual(stored.incomingUnreadCount, unread, message, file: file, line: line)
        XCTAssertEqual(stored.info.title, title, "the server's other fields were not written", file: file, line: line)
    }

    /// A topic-list page holding topic 12 as the server has it.
    private func page(read: Int32, unread: Int32, top: Int32) -> LoadMessageHistoryThreadsResult {
        let item = LoadMessageHistoryThreadsResult.Item(threadId: 12, data: self.data(read: read, unread: unread, top: top, title: "server"), topMessage: top, unreadMentionsCount: 0, unreadReactionsCount: 0, unreadPollVoteCount: 0, index: StoredPeerThreadCombinedState.Index(timestamp: 1, threadId: 12, messageId: top), threadPeer: nil)
        return LoadMessageHistoryThreadsResult(peerId: self.forum, items: [item], messages: [], pinnedThreadIds: nil, combinedState: PeerThreadCombinedState(validIndexBoundary: nil), users: [], chats: [])
    }

    /// Replays a final state holding `operations` (and the channel's topic reset, when given), verified.
    private func replay(_ operations: [AccountStateMutationOperation], topicReset: LoadMessageHistoryThreadsResult? = nil) -> Bool {
        let initialState = AccountInitialState(state: self.state(pts: 100), peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        var state = AccountMutableState(initialState: initialState, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        state.operations.append(contentsOf: operations)
        if let topicReset {
            state.resetForumTopicLists[self.forum] = .result(topicReset)
        }
        let finalState = AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false)
        let replayer = FinalStateReplayer(accountManager: self.fixture.accountManager, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, encryptionProvider: UnusedEncryptionProvider(), auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), messagesRemovedContext: MessagesRemovedContext())
        return self.fixture.transaction { transaction -> Bool in
            return replayer.applyReplay(finalState, policy: .verified, removePossiblyDeliveredMessagesUniqueIds: [:], transaction: transaction) != nil
        } ?? false
    }

    // MARK: - 1. A topic's local read is never lowered by a whole-record write

    /// The truth sessions' trace (core small seed 115): the channel's topic reset (`applyForumTopicListResets`, both
    /// paths) behind the local read keeps it.
    func testTheChannelsTopicResetKeepsALocalReadAhead() {
        self.seedForum()
        self.seedTopic(12, read: 12, top: 12)

        XCTAssertTrue(self.replay([], topicReset: self.page(read: 0, unread: 1, top: 12)))

        self.assertTopic(12, read: 12, unread: 0, title: "server", "the topic reset lowered the local read")
    }

    /// A topic-list page (`applyLoadMessageHistoryThreadsResults`, the old path's pages) behind the local read keeps
    /// it; a page ahead of it is written as it is.
    func testATopicListPageKeepsALocalReadAheadAndTakesAServerReadAhead() {
        self.seedForum()
        self.seedTopic(12, read: 12, top: 12)

        self.fixture.transaction { transaction -> Void in
            applyLoadMessageHistoryThreadsResults(accountPeerId: StateSyncFixture.accountPeerId, transaction: transaction, results: [self.page(read: 0, unread: 1, top: 12)], counterWrite: .page)
        }
        self.assertTopic(12, read: 12, unread: 0, title: "server", "the page lowered the local read")

        self.fixture.transaction { transaction -> Void in
            applyLoadMessageHistoryThreadsResults(accountPeerId: StateSyncFixture.accountPeerId, transaction: transaction, results: [self.page(read: 14, unread: 2, top: 16)], counterWrite: .page)
        }
        self.assertTopic(12, read: 14, unread: 2, title: "server", "a page ahead of the local read was not written")
    }

    /// `.ResetForumTopic` (`applyResetForumTopic`) behind the local read keeps it.
    func testAReplayedTopicResetKeepsALocalReadAhead() {
        self.seedForum()
        self.seedTopic(12, read: 12, top: 12)

        let data = StoreMessageHistoryThreadData(data: self.data(read: 0, unread: 1, top: 12, title: "server"), topMessageId: 12, unreadMentionCount: 0, unreadReactionCount: 0, unreadPollVoteCount: 0)
        XCTAssertTrue(self.replay([.ResetForumTopic(topicId: PeerAndBoundThreadId(peerId: self.forum, threadId: 12), data: data, pts: nil)]))

        self.assertTopic(12, read: 12, unread: 0, title: "server", "the replayed topic reset lowered the local read")
    }

    /// A fetched topic (`storeFetchedForumTopic`: history fills, the thread-info retry, `resolveForumThreads`) behind the
    /// local read keeps it.
    func testAFetchedTopicKeepsALocalReadAhead() {
        self.seedForum()
        self.seedTopic(12, read: 12, top: 12)

        let topic: Api.ForumTopic = .forumTopic(.init(flags: 0, id: 12, date: 1, peer: StateSyncApi.peerChannel(self.forumId), title: "server", iconColor: 0, iconEmojiId: nil, topMessage: 12, readInboxMaxId: 0, readOutboxMaxId: 0, unreadCount: 1, unreadMentionsCount: 0, unreadReactionsCount: 0, unreadPollVotesCount: 0, fromId: StateSyncApi.peerChannel(self.forumId), notifySettings: StateSyncApi.emptyNotifySettings(), draft: nil))
        self.fixture.transaction { transaction -> Void in
            storeFetchedForumTopic(transaction: transaction, peerId: self.forum, topic: topic, answerPts: nil)
        }

        self.assertTopic(12, read: 12, unread: 0, title: "server", "the fetched topic lowered the local read")
    }

    /// A fetched monoforum dialog (`storeFetchedForumThreads`' saved-dialog branch) behind the local read keeps it.
    func testAFetchedMonoforumDialogKeepsALocalReadAhead() {
        self.seedForum()
        let subPeer = StateSyncFixture.userPeerId(12)
        let threadId = subPeer.toInt64()
        self.seedTopic(threadId, read: 12, top: 12)

        let dialog: Api.SavedDialog = .monoForumDialog(.init(flags: 0, peer: StateSyncApi.peerUser(12), topMessage: 12, readInboxMaxId: 0, readOutboxMaxId: 0, unreadCount: 1, unreadReactionsCount: 0, draft: nil))
        let fetched = FetchedForumThreads(items: [.savedDialog(dialog)], totalCount: 1, orderByDate: false, pts: nil, messages: [], users: [], chats: [])
        let peer = self.fixture.transaction { transaction -> Peer? in
            return transaction.getPeer(self.forum)
        } ?? nil
        guard let peer else {
            XCTFail("no forum")
            return
        }
        self.fixture.transaction { transaction -> Void in
            storeFetchedForumThreads(transaction: transaction, accountPeerId: StateSyncFixture.accountPeerId, results: [(peer, fetched)])
        }

        XCTAssertEqual(self.storedTopic(threadId)?.maxIncomingReadId, 12, "the fetched dialog lowered the local read")
        XCTAssertEqual(self.storedTopic(threadId)?.incomingUnreadCount, 0, "the fetched dialog lowered the local read")
    }

    /// A chat-list page's thread infos (`writeFetchedChatListPage`, both paths) behind the local read keep it.
    func testAChatListPageKeepsATopicsLocalReadAhead() {
        self.seedForum()
        self.seedTopic(12, read: 12, top: 12)

        let threadInfo = StoreMessageHistoryThreadData(data: self.data(read: 0, unread: 1, top: 12, title: "server"), topMessageId: 12, unreadMentionCount: 0, unreadReactionCount: 0, unreadPollVoteCount: 0)
        let fetchedChats = FetchedChatList(chatPeerIds: [], peers: AccumulatedPeers(), notificationSettings: [:], ttlPeriods: [:], viewForumAsMessages: [:], readStates: [:], mentionTagSummaries: [:], reactionTagSummaries: [:], pollVoteTagSummaries: [:], channelStates: [:], storeMessages: [], topMessageIds: [:], lowerNonPinnedIndex: nil, pinnedItemIds: nil, folderSummaries: [:], peerGroupIds: [:], threadInfos: [PeerAndBoundThreadId(peerId: self.forum, threadId: 12): threadInfo], inputStates: [])
        let hole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))
        self.fixture.transaction { transaction -> Void in
            writeFetchedChatListPage(transaction: transaction, accountPeerId: StateSyncFixture.accountPeerId, groupId: .root, hole: hole, fetchedChats: fetchedChats, additionalPeers: AccumulatedPeers(), additionalMessages: [], fetchStartedAt: FetchedAnswerAge.now(), folderChangeMark: transaction.chatListFolderChangeMark(), pinnedWriteMark: nil, writesChannelStates: true)
        }

        self.assertTopic(12, read: 12, unread: 0, title: "server", "the chat-list page lowered the local read")
    }

    // MARK: - 2. A local forum read reads each topic only as far as the read goes

    /// The truth sessions' trace (old small seed 206): reading forum 305 up to 17, with the chat's count 0 after it,
    /// marked topic 3 read up to its top 18. A topic whose top is above the read is read up to its last message at or
    /// below it; one whose top is at or below the read is read up to its top, as before.
    func testALocalForumReadReadsATopicOnlyUpToTheRead() {
        self.seedForum()
        self.launchIdle()
        for (id, threadId) in [(14, 5), (16, 3), (17, 5), (18, 3)] as [(Int32, Int64)] {
            self.storeTopicMessage(id, threadId: threadId)
        }
        self.fixture.seedReadState(peerId: self.forum, maxIncomingReadId: 13, maxOutgoingReadId: 0, maxKnownId: 17, count: 3)
        let topic3 = self.data(read: 13, unread: 2, top: 18, title: "three")
        let topic5 = self.data(read: 13, unread: 2, top: 17, title: "five")
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageHistoryThreadInfo(peerId: self.forum, threadId: 3, info: StoredMessageHistoryThreadInfo(topic3))
            transaction.setMessageHistoryThreadInfo(peerId: self.forum, threadId: 5, info: StoredMessageHistoryThreadInfo(topic5))
        }

        let chatCount = self.fixture.transaction { transaction -> Int32? in
            guard let index = transaction.getMessage(self.messageId(self.forum, 17))?.index else {
                return nil
            }
            _internal_applyMaxReadIndexInteractively(transaction: transaction, stateManager: self.stateManager, index: index)
            return transaction.getCombinedPeerReadState(self.forum)?.count
        } ?? nil
        XCTAssertEqual(chatCount, 0, "precondition: the chat's count is 0 after the read")

        // Topic 3 is read up to its last message at or below the read (16), as the server reads it.
        self.assertTopic(3, read: 16, unread: 1, title: "three", "a topic was marked read past the read (its top 18 is unread on the server)")
        self.assertTopic(5, read: 17, unread: 0, title: "five", "a topic under the read was not read up to its top")
    }
}
