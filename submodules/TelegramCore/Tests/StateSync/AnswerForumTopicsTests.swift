import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getForumTopicsByID = "messages.getForumTopicsByID"

/// The `topics` an answer carries (`updates.difference`, `updates.channelDifference`, `messages.dialogs`,
/// `messages.peerDialogs`) stand in for `messages.getForumTopicsByID`: a missing topic the answer carries in full is
/// not requested, and its info is stored with its messages (`answerForumTopics`, `threadDataOfFullForumTopics`). A
/// `short` or `title_missing` topic is requested as before, and so is a topic the answer does not carry.
final class AnswerForumTopicsTests: StateSyncTestCase {
    private let forumChannelId: Int64 = 800
    private let authorId: Int64 = 400

    /// A member forum supergroup with a channel state at `pts`, stored with chat-list inclusion and notification
    /// settings (`seedChat`), so nothing about the chat itself is requested.
    private func seedForum(pts: Int32) -> PeerId {
        let peerId = StateSyncFixture.channelPeerId(self.forumChannelId)
        let channel = StateSyncFixture.makeChannel(id: peerId, accessHash: 1, title: "Forum", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(channel, state: ChannelState(pts: pts, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: peerId)
        return peerId
    }

    /// `message#7600b9d3` in the forum from user `authorId`, `from_id` flags.8. With no reply header it is in the
    /// forum's General topic (`threadId = 1`, StoreMessage_Telegram.swift), so it references no other message.
    private func generalTopicMessage(id: Int32) -> Api.Message {
        return .message(.init(flags: 1 << 8, flags2: 0, id: id, fromId: StateSyncApi.peerUser(self.authorId), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(self.forumChannelId), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: self.baseDate + 2, message: "text", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }

    private func generalTopic(title: String = "General", short: Bool = false, titleMissing: Bool = false) -> Api.ForumTopic {
        return StateSyncApi.forumTopic(id: 1, peer: StateSyncApi.peerChannel(self.forumChannelId), title: title, topMessage: 12, short: short, titleMissing: titleMissing)
    }

    /// Answers every `getForumTopicsByID` with the General topic titled `title` (the resolve stages may ask twice, C10).
    private func answerTopicRequests(title: String) {
        let answer = StateSyncApi.forumTopics(pts: 60, [self.generalTopic(title: title)])
        self.server.always(getForumTopicsByID, { _ in .result(answer) })
    }

    private func storedGeneralTopicTitle(_ peerId: PeerId) -> String? {
        let title: String?? = self.fixture.transaction { transaction -> String? in
            return transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: 1)?.data.get(MessageHistoryThreadData.self)?.info.title
        }
        return title ?? nil
    }

    // MARK: - The answer filter

    /// Only full topics are kept, keyed by the topic's own chat: not a deleted one, a `short` one or one whose title
    /// is missing.
    func testOnlyFullTopicsAreKeptKeyedByTheirChat() {
        let otherChat = StateSyncApi.peerChannel(801)
        let result = threadDataOfFullForumTopics([
            self.generalTopic(),
            StateSyncApi.forumTopic(id: 5, peer: otherChat, title: "Five", topMessage: 3),
            StateSyncApi.forumTopic(id: 6, peer: otherChat, title: "Six", topMessage: 4, short: true),
            StateSyncApi.forumTopic(id: 7, peer: otherChat, title: "", topMessage: 5, titleMissing: true),
            .forumTopicDeleted(.init(id: 8))
        ])
        XCTAssertEqual(Set(result.keys), [
            PeerAndBoundThreadId(peerId: StateSyncFixture.channelPeerId(self.forumChannelId), threadId: 1),
            PeerAndBoundThreadId(peerId: StateSyncFixture.channelPeerId(801), threadId: 5)
        ])
        XCTAssertEqual(result[PeerAndBoundThreadId(peerId: StateSyncFixture.channelPeerId(801), threadId: 5)]?.data.info.title, "Five")
        XCTAssertEqual(result[PeerAndBoundThreadId(peerId: StateSyncFixture.channelPeerId(801), threadId: 5)]?.topMessageId, 3)
        XCTAssertTrue(threadDataOfFullForumTopics(nil).isEmpty)
    }

    /// A branch starts with its parent's topics, and what a branch's answers carried is merged back.
    func testBranchKeepsTheParentsTopicsAndMergeTakesTheBranchs() {
        let initialState = AccountInitialState(state: AuthorizedAccountState.State(pts: 100, qts: 5, date: 1_700_000_000, seq: 10), peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        var parent = AccountMutableState(initialState: initialState, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        parent.addAnswerForumTopics([self.generalTopic()])

        var branch = parent.branch()
        XCTAssertEqual(branch.answerForumTopics.count, 1)
        branch.addAnswerForumTopics([StateSyncApi.forumTopic(id: 5, peer: StateSyncApi.peerChannel(801), title: "Five", topMessage: 3)])
        parent.merge(branch)

        XCTAssertEqual(Set(parent.answerForumTopics.keys), [
            PeerAndBoundThreadId(peerId: StateSyncFixture.channelPeerId(self.forumChannelId), threadId: 1),
            PeerAndBoundThreadId(peerId: StateSyncFixture.channelPeerId(801), threadId: 5)
        ])
    }

    // MARK: - updates.difference

    /// A difference whose forum message's topic is not stored, carrying that topic in full: no
    /// `getForumTopicsByID`, and the topic's info is stored with the message.
    func testDifferenceCarryingTheTopicRequestsNoTopic() {
        let forum = self.seedForum(pts: 50)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateNewChannelMessage(self.generalTopicMessage(id: 12), pts: 51)],
            users: [StateSyncApi.user(id: self.authorId, firstName: "Author")],
            topics: [self.generalTopic()],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 30, seq: 10)
        )))
        self.fixture.resetStateManager()

        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertNotNil(self.fixture.message(self.messageId(forum, 12)))
        XCTAssertEqual(self.storedGeneralTopicTitle(forum), "General")
    }

    /// Control: the same difference without `topics` requests the topic, and stores the answer's info.
    func testDifferenceWithoutTopicsRequestsTheTopic() {
        let forum = self.seedForum(pts: 50)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateNewChannelMessage(self.generalTopicMessage(id: 12), pts: 51)],
            users: [StateSyncApi.user(id: self.authorId, firstName: "Author")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 30, seq: 10)
        )))
        self.answerTopicRequests(title: "Requested")
        self.fixture.resetStateManager()

        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames.first, Name.getDifference)
        XCTAssertTrue(self.server.requestNames.contains(getForumTopicsByID))
        XCTAssertEqual(Set(self.server.requestNames), [Name.getDifference, getForumTopicsByID])
        XCTAssertNotNil(self.fixture.message(self.messageId(forum, 12)))
        XCTAssertEqual(self.storedGeneralTopicTitle(forum), "Requested")
    }

    /// A `short` topic carries no read marks or counters, so the topic is still requested, and the answer's info is
    /// stored rather than the short one's.
    func testDifferenceCarryingAShortTopicStillRequestsIt() {
        let forum = self.seedForum(pts: 50)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateNewChannelMessage(self.generalTopicMessage(id: 12), pts: 51)],
            users: [StateSyncApi.user(id: self.authorId, firstName: "Author")],
            topics: [self.generalTopic(title: "Short", short: true)],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 30, seq: 10)
        )))
        self.answerTopicRequests(title: "Requested")
        self.fixture.resetStateManager()

        self.isUpdating.wait { $0 == [true, false] }
        self.drainOperationQueue()

        XCTAssertTrue(self.server.requestNames.contains(getForumTopicsByID))
        XCTAssertEqual(self.storedGeneralTopicTitle(forum), "Requested")
    }

    // MARK: - updates.channelDifference

    /// A channel gap polls the forum's difference; carrying the topic in full, the answer needs no
    /// `getForumTopicsByID`.
    func testChannelDifferenceCarryingTheTopicRequestsNoTopic() {
        let forum = self.seedForum(pts: 50)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 52, newMessages: [
            self.generalTopicMessage(id: 11),
            self.generalTopicMessage(id: 12)
        ], users: [StateSyncApi.user(id: self.authorId, firstName: "Author")], topics: [self.generalTopic()])))

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewChannelMessage(self.generalTopicMessage(id: 12), pts: 52)
        ], users: [StateSyncApi.user(id: self.authorId, firstName: "Author")], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference])
        XCTAssertNotNil(self.fixture.message(self.messageId(forum, 11)))
        XCTAssertNotNil(self.fixture.message(self.messageId(forum, 12)))
        XCTAssertEqual(self.storedGeneralTopicTitle(forum), "General")
    }

    /// Control: the same channel difference without `topics` requests the topic.
    func testChannelDifferenceWithoutTopicsRequestsTheTopic() {
        let forum = self.seedForum(pts: 50)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 52, newMessages: [
            self.generalTopicMessage(id: 11),
            self.generalTopicMessage(id: 12)
        ], users: [StateSyncApi.user(id: self.authorId, firstName: "Author")])))
        self.answerTopicRequests(title: "Requested")

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewChannelMessage(self.generalTopicMessage(id: 12), pts: 52)
        ], users: [StateSyncApi.user(id: self.authorId, firstName: "Author")], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(Array(self.server.requestNames.prefix(2)), [Name.getDifference, Name.getChannelDifference])
        XCTAssertTrue(self.server.requestNames.contains(getForumTopicsByID))
        XCTAssertEqual(self.storedGeneralTopicTitle(forum), "Requested")
    }

    // MARK: - messages.dialogs (the chat list)

    private func chatList(peers: AccumulatedPeers, messages: [StoreMessage], answerThreadInfos: [PeerAndBoundThreadId: StoreMessageHistoryThreadData]) -> FetchedChatList {
        return FetchedChatList(
            chatPeerIds: [StateSyncFixture.channelPeerId(self.forumChannelId)],
            peers: peers,
            notificationSettings: [:],
            ttlPeriods: [:],
            viewForumAsMessages: [:],
            readStates: [:],
            mentionTagSummaries: [:],
            reactionTagSummaries: [:],
            pollVoteTagSummaries: [:],
            channelStates: [:],
            storeMessages: messages,
            topMessageIds: [:],
            lowerNonPinnedIndex: nil,
            pinnedItemIds: nil,
            folderSummaries: [:],
            peerGroupIds: [:],
            threadInfos: [:],
            inputStates: [],
            answerThreadInfos: answerThreadInfos
        )
    }

    /// `channel#7ad15240` for a forum supergroup: `megagroup` flags.8, `access_hash` flags.13, `forum` flags.30.
    private func apiForum() -> Api.Chat {
        let flags: Int32 = (1 << 8) | (1 << 13) | (1 << 30)
        return .channel(.init(flags: flags, flags2: 0, id: self.forumChannelId, accessHash: 1, title: "Forum", username: nil, photo: .chatPhotoEmpty, date: 1, restrictionReason: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, participantsCount: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, emojiStatus: nil, level: nil, subscriptionUntilDate: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil, pinnedMsgId: nil))
    }

    /// A chat-list page whose forum top message's topic the answer carried in full: the topic goes into
    /// `threadInfos` with no request. A topic the answer did not carry is still requested.
    func testChatListTakesTheCarriedTopicAndRequestsTheRest() {
        let forum = StateSyncFixture.channelPeerId(self.forumChannelId)
        let peers = AccumulatedPeers(chats: [self.apiForum()], users: [])
        guard let message = StoreMessage(apiMessage: self.generalTopicMessage(id: 12), accountPeerId: StateSyncFixture.accountPeerId, peerIsForum: true) else {
            XCTFail("the message does not parse")
            return
        }
        XCTAssertEqual(message.threadId, 1)

        let carried = self.fixture.wait(resolveForumThreads(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, source: .network(self.network), fetchedChatList: self.chatList(peers: peers, messages: [message], answerThreadInfos: threadDataOfFullForumTopics([self.generalTopic()]))))
        XCTAssertEqual(self.server.requestNames, [])
        XCTAssertEqual(carried?.threadInfos[PeerAndBoundThreadId(peerId: forum, threadId: 1)]?.data.info.title, "General")

        self.answerTopicRequests(title: "Requested")
        let requested = self.fixture.wait(resolveForumThreads(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, source: .network(self.network), fetchedChatList: self.chatList(peers: peers, messages: [message], answerThreadInfos: [:])))
        XCTAssertEqual(self.server.requestNames, [getForumTopicsByID])
        XCTAssertEqual(requested?.threadInfos[PeerAndBoundThreadId(peerId: forum, threadId: 1)]?.data.info.title, "Requested")
    }
}
