import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Server counts written into the counter index (`writeServerMessageCounters`, MessageCounterWrites.swift; the spec's
/// "Resets" and "Chat-list and topic-list pages"). A reset (the account reset, a too-long answer, a channel's
/// `getPeerDialogs` reset, a topic reset) sets the key to the answer's count, confirmed, under one hole up to the answer's
/// top message, whatever the key held; a page (dialogs, chat-folder dialogs, topics) confirms an equal key and resets a
/// different one. Neither writes a key with a local read the server has not acknowledged. Thread keys exist for forum
/// topics and, reactions only, monoforum threads. Every writer is shared by both paths, so the tests expect the same on
/// both targets.
final class MessageCounterWritesTests: StateSyncTestCase {
    private let rootHole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))
    private let forumChannelId: Int64 = 800
    private let authorId: Int64 = 400

    private func key(_ peerId: PeerId, _ kind: MessageCounterKind) -> MessageCounterKey {
        return MessageCounterKey(peerId: peerId, threadId: nil, kind: kind)
    }

    private func key(_ peerId: PeerId, _ threadId: Int64, _ kind: MessageCounterKind) -> MessageCounterKey {
        return MessageCounterKey(peerId: peerId, threadId: threadId, kind: kind)
    }

    private func stats(_ key: MessageCounterKey) -> MessageCounterStats? {
        return self.fixture.transaction { transaction -> MessageCounterStats? in
            return transaction.getMessageCounterStats(key)
        } ?? nil
    }

    private func holes(_ key: MessageCounterKey) -> [ClosedRange<MessageId.Id>] {
        return self.fixture.transaction { transaction -> [ClosedRange<MessageId.Id>] in
            return transaction.getMessageCounterHoles(key)
        } ?? []
    }

    /// A key some earlier answer set: one hole up to `top`, `count`, nothing known.
    private func seedCounter(_ key: MessageCounterKey, top: Int32, count: Int32, confirmed: Bool) {
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: top, count: count, confirmed: confirmed, answerMessageIds: [])
        }
    }

    /// An incoming message of the chat with `peerId` that is an unseen mention of the account.
    private func storeMention(_ peerId: PeerId, _ id: Int32) {
        let message = StoreMessage(id: self.messageId(peerId, id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate - 100 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "mention", attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
    }

    // MARK: - A chat-list page (`fetchChatListHole`, `writeFetchedChatListPage`)

    /// Answers the page's two requests: `dialogs` in getDialogs, nothing pinned.
    private func scriptPage(dialogs: [Api.Dialog], messages: [Api.Message], chats: [Api.Chat] = [], users: [Api.User] = []) {
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(dialogs: dialogs, messages: messages, chats: chats, users: users)))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))))
    }

    private func fillRootHole(file: StaticString = #filePath, line: UInt = #line) {
        let finished: Signal<Bool, NoError> = fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: .root, hole: self.rootHole)
        |> map { _ -> Bool in }
        |> then(Signal<Bool, NoError>.single(true))
        XCTAssertEqual(self.fixture.wait(finished, file: file, line: line), true, "the fill did not complete", file: file, line: line)
    }

    // MARK: - A forum supergroup

    /// `channel#7ad15240` for a forum supergroup: `megagroup` flags.8, `access_hash` flags.13, `forum` flags.30.
    private func apiForum() -> Api.Chat {
        let flags: Int32 = (1 << 8) | (1 << 13) | (1 << 30)
        return .channel(.init(flags: flags, flags2: 0, id: self.forumChannelId, accessHash: 1, title: "Forum", username: nil, photo: .chatPhotoEmpty, date: 1, restrictionReason: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, participantsCount: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, emojiStatus: nil, level: nil, subscriptionUntilDate: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil, pinnedMsgId: nil))
    }

    /// A message of the forum's General topic (no reply header: `threadId = 1`) from user `authorId`.
    private func generalTopicMessage(id: Int32) -> Api.Message {
        return .message(.init(flags: 1 << 8, flags2: 0, id: id, fromId: StateSyncApi.peerUser(self.authorId), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(self.forumChannelId), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: self.baseDate + 2, message: "text", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }

    /// The forum stored as a member supergroup with the forum flag (or a monoforum with `isMonoforum`).
    @discardableResult
    private func seedForum(_ id: Int64, flags: TelegramChannelFlags) -> PeerId {
        let peerId = StateSyncFixture.channelPeerId(id)
        let channel = StateSyncFixture.makeChannel(id: peerId, accessHash: 1, title: "F\(id)", isBroadcast: false).withUpdatedFlags(flags)
        self.fixture.seedChannel(channel, state: ChannelState(pts: 50, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: peerId)
        return peerId
    }

    private func topicData(top: Int32) -> MessageHistoryThreadData {
        return MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: StateSyncFixture.accountPeerId, info: EngineMessageHistoryThread.Info(title: "topic", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: top, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
    }

    // MARK: - Resets

    /// differenceTooLong resets the account (`_internal_resetAccountState`): every chat and topic the first page
    /// carries is reset to its counts. The chat's top message is an unseen mention stored by the same reset, so it is a
    /// counted member; a zero count keeps no hole.
    func testAnAccountResetWritesTheCounters() {
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        let user = StateSyncFixture.userPeerId(200)
        let forum = StateSyncFixture.channelPeerId(self.forumChannelId)
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 11)) })
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [
                StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10, unreadMentionsCount: 3, unreadReactionsCount: 1),
                StateSyncApi.dialog(peer: StateSyncApi.peerChannel(self.forumChannelId), topMessage: 12, pts: 60, unreadMentionsCount: 2)
            ],
            messages: [StateSyncApi.privateMessage(id: 10, peerUserId: 200, fromUserId: 200, date: self.baseDate, mentioned: true), self.generalTopicMessage(id: 12)],
            chats: [self.apiForum()],
            users: [StateSyncApi.user(id: 200, firstName: "U200"), StateSyncApi.user(id: self.authorId, firstName: "Author")],
            topics: [StateSyncApi.forumTopic(id: 1, peer: StateSyncApi.peerChannel(self.forumChannelId), title: "General", topMessage: 12, unreadMentionsCount: 2)]
        )))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 9, date: self.baseDate + 100, seq: 30))))
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        self.drainOperationQueue()

        XCTAssertEqual(self.stats(self.key(user, .mention)), MessageCounterStats(count: 3, knownMembers: 1, lowest: 10, confirmed: true))
        XCTAssertEqual(self.holes(self.key(user, .mention)), [1 ... 10])
        XCTAssertEqual(self.stats(self.key(user, .reaction)), MessageCounterStats(count: 1, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.stats(self.key(user, .pollVote)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.holes(self.key(user, .pollVote)), [])
        XCTAssertEqual(self.stats(self.key(forum, .mention))?.count, 2)
        XCTAssertEqual(self.stats(self.key(forum, 1, .mention)), MessageCounterStats(count: 2, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.holes(self.key(forum, 1, .mention)), [1 ... 12])
    }

    /// Batch 5: the account reset skipped a gap's updates, so a key it does not write (a chat beyond its page, a topic its
    /// dialogs do not carry) is no longer known right: it is unconfirmed, asked when it comes on screen. The keys it
    /// writes stay confirmed.
    func testAnAccountResetUnconfirmsTheKeysItDoesNotWrite() {
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        let user = StateSyncFixture.userPeerId(200)
        let offPage = StateSyncFixture.userPeerId(300)
        let forum = StateSyncFixture.channelPeerId(self.forumChannelId)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(self.key(offPage, .mention), holeUpperBound: 5, count: 1, confirmed: true, answerMessageIds: [])
            transaction.resetMessageCounter(self.key(forum, 2, .mention), holeUpperBound: 5, count: 1, confirmed: true, answerMessageIds: [])
        }
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 11)) })
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [
                StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10, unreadMentionsCount: 3, unreadReactionsCount: 1),
                StateSyncApi.dialog(peer: StateSyncApi.peerChannel(self.forumChannelId), topMessage: 12, pts: 60, unreadMentionsCount: 2)
            ],
            messages: [StateSyncApi.privateMessage(id: 10, peerUserId: 200, fromUserId: 200, date: self.baseDate, mentioned: true), self.generalTopicMessage(id: 12)],
            chats: [self.apiForum()],
            users: [StateSyncApi.user(id: 200, firstName: "U200"), StateSyncApi.user(id: self.authorId, firstName: "Author")],
            topics: [StateSyncApi.forumTopic(id: 1, peer: StateSyncApi.peerChannel(self.forumChannelId), title: "General", topMessage: 12, unreadMentionsCount: 2)]
        )))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 9, date: self.baseDate + 100, seq: 30))))
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        self.drainOperationQueue()

        XCTAssertEqual(self.stats(self.key(offPage, .mention))?.confirmed, false, "a chat beyond the page")
        XCTAssertEqual(self.stats(self.key(forum, 2, .mention))?.confirmed, false, "a topic the page's dialogs do not carry")
        XCTAssertEqual(self.stats(self.key(user, .mention))?.confirmed, true)
        XCTAssertEqual(self.stats(self.key(forum, 1, .mention))?.confirmed, true)
    }

    /// A channel's too-long answer resets its keys to the dialog's counts, forgetting what they held.
    func testAChannelTooLongResetsTheCounters() {
        let channelId: Int64 = 330
        let channel = self.seedChannel(channelId, pts: 9, storedMessageId: 8)
        self.seedCounter(self.key(channel, .reaction), top: 8, count: 5, confirmed: true)
        self.launchIdle()
        let post: (Int32) -> Api.Message = { id in StateSyncApi.channelPost(id: id, channelId: channelId, date: self.baseDate + id) }
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceTooLong(
            dialog: StateSyncApi.dialog(peer: StateSyncApi.peerChannel(channelId), topMessage: 14, pts: 16, unreadReactionsCount: 2),
            messages: [post(14), post(13)],
            chats: [StateSyncApi.broadcastChannel(id: channelId, title: "C330")]
        )))
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 17)) })

        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(post(15), pts: 17)], date: self.baseDate + 15, seq: 0))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        self.drainOperationQueue()

        XCTAssertEqual(self.stats(self.key(channel, .reaction)), MessageCounterStats(count: 2, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.holes(self.key(channel, .reaction)), [1 ... 14])
        XCTAssertEqual(self.stats(self.key(channel, .mention)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
    }

    /// A too-long answer's counts covered every message it carried: an unseen mention among them is a counted member
    /// (the final review's issue 2: only the top message was, the others forgotten inside the hole).
    func testAChannelTooLongLearnsEveryMessageOfItsAnswer() {
        let channelId: Int64 = 330
        let channel = self.seedChannel(channelId, pts: 9, storedMessageId: 8)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceTooLong(
            dialog: StateSyncApi.dialog(peer: StateSyncApi.peerChannel(channelId), topMessage: 14, pts: 16, unreadMentionsCount: 2),
            messages: [StateSyncApi.channelPost(id: 14, channelId: channelId, date: self.baseDate + 14), StateSyncApi.channelPost(id: 13, channelId: channelId, date: self.baseDate + 13, mentioned: true)],
            chats: [StateSyncApi.broadcastChannel(id: channelId, title: "C330")]
        )))
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 17)) })

        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 15, channelId: channelId, date: self.baseDate + 15), pts: 17)], date: self.baseDate + 15, seq: 0))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference))
        self.drainOperationQueue()

        XCTAssertEqual(self.stats(self.key(channel, .mention)), MessageCounterStats(count: 2, knownMembers: 1, lowest: 13, confirmed: true))
        XCTAssertEqual(self.holes(self.key(channel, .mention)), [1 ... 14])
    }

    /// A dialogs page whose topic's count is written before its top message is stored again (the chat-list page's topic
    /// loop): a stale stored copy of the top, an unseen mention, read since; the page's copy is the read one. The count is
    /// the page's and the hole stays (the final review's issue 1: the count went to 0, the hole dropped).
    func testATopicPageOverAStaleTopKeepsItsCount() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let forum = self.seedForum(self.forumChannelId, flags: [.isForum])
        let topicMention: (Bool) -> StoreMessage = { unseen in
            return StoreMessage(id: self.messageId(forum, 12), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 3, timestamp: self.baseDate, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.userPeerId(self.authorId), text: "mention", attributes: [ConsumablePersonalMentionMessageAttribute(consumed: !unseen, pending: false)], media: [])
        }
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([topicMention(true)], location: .Random)
        }
        let threadInfo = StoreMessageHistoryThreadData(data: self.topicData(top: 12), topMessageId: 12, unreadMentionCount: 1, unreadReactionCount: 0, unreadPollVoteCount: 0)
        let fetchedChats = FetchedChatList(chatPeerIds: [], peers: AccumulatedPeers(), notificationSettings: [:], ttlPeriods: [:], viewForumAsMessages: [:], readStates: [:], mentionTagSummaries: [:], reactionTagSummaries: [:], pollVoteTagSummaries: [:], channelStates: [:], storeMessages: [topicMention(false)], topMessageIds: [:], lowerNonPinnedIndex: nil, pinnedItemIds: nil, folderSummaries: [:], peerGroupIds: [:], threadInfos: [PeerAndBoundThreadId(peerId: forum, threadId: 3): threadInfo], inputStates: [])
        self.fixture.transaction { transaction -> Void in
            writeFetchedChatListPage(transaction: transaction, accountPeerId: StateSyncFixture.accountPeerId, groupId: .root, hole: self.rootHole, fetchedChats: fetchedChats, additionalPeers: AccumulatedPeers(), additionalMessages: [], fetchStartedAt: FetchedAnswerAge.now(), folderChangeMark: transaction.chatListFolderChangeMark(), pinnedWriteMark: nil, writesChannelStates: true)
        }

        XCTAssertEqual(self.stats(self.key(forum, 3, .mention)), MessageCounterStats(count: 1, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.holes(self.key(forum, 3, .mention)), [1 ... 12])
    }

    /// A channel reset (`updateChannelTooLong` in a difference, then `messages.getPeerDialogs`) resets the key even when
    /// its count is the dialog's: what it knew is not trusted after the gap.
    func testAPeerDialogsResetResetsTheCounters() {
        let channel = self.seedChannel(302, pts: 50, storedMessageId: 10)
        self.seedCounter(self.key(channel, .mention), top: 5, count: 2, confirmed: false)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 302, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(302), topMessage: 15, readInboxMaxId: 15, readOutboxMaxId: 15, pts: 60, unreadMentionsCount: 2)],
            messages: [StateSyncApi.channelPost(id: 15, channelId: 302, date: self.baseDate + 3)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        self.fixture.eventually {
            return self.fixture.channelState(channel)?.pts == 60
        }
        self.drainOperationQueue()

        XCTAssertEqual(self.stats(self.key(channel, .mention)), MessageCounterStats(count: 2, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.holes(self.key(channel, .mention)), [1 ... 15], "an equal count is reset too")
    }

    // MARK: - Pages

    /// A key no answer has set takes the page's count; a key with another count is reset to it, forgetting the member
    /// it knew. A zero count keeps no hole.
    func testADialogsPageResetsADifferentKey() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let fresh = self.seedUserChat(200)
        let seeded = self.seedUserChat(201)
        self.seedCounter(self.key(seeded, .mention), top: 5, count: 1, confirmed: true)
        self.storeMention(seeded, 4)
        self.scriptPage(
            dialogs: [
                StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10, unreadMentionsCount: 3),
                StateSyncApi.dialog(peer: StateSyncApi.peerUser(201), topMessage: 12, unreadMentionsCount: 2)
            ],
            messages: [self.incomingMessage(10, from: 200), self.incomingMessage(12, from: 201)],
            users: [StateSyncApi.user(id: 200, firstName: "U200"), StateSyncApi.user(id: 201, firstName: "U201")]
        )

        self.fillRootHole()

        XCTAssertEqual(self.stats(self.key(fresh, .mention)), MessageCounterStats(count: 3, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.holes(self.key(fresh, .mention)), [1 ... 10])
        XCTAssertEqual(self.stats(self.key(fresh, .reaction)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.holes(self.key(fresh, .reaction)), [])
        XCTAssertEqual(self.stats(self.key(seeded, .mention)), MessageCounterStats(count: 2, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.holes(self.key(seeded, .mention)), [1 ... 12])
    }

    /// A dialogs page answered after a mention arrived while it was in flight: its count predates the mention, so the
    /// page takes nothing and the key keeps its +1, unconfirmed (the spec: "a key an update touched while the page was in
    /// flight takes nothing from the page"; plan 2a's open issue).
    func testARacedDialogsPageTakesNothing() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(200)
        let key = self.key(user, .mention)
        self.seedCounter(key, top: 10, count: 1, confirmed: true)
        self.server.on(Name.getDialogs, .hold)
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))))
        let done = Atomic<Bool>(value: false)
        let disposable = fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: .root, hole: self.rootHole).start(completed: {
            let _ = done.swap(true)
        })
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))
        self.storeMention(user, 12)
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 2, knownMembers: 1, lowest: 12, confirmed: true))
        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10, unreadMentionsCount: 1)],
            messages: [self.incomingMessage(10, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")]
        ))))
        self.fixture.eventually { done.with { $0 } }
        disposable.dispose()

        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 2, knownMembers: 1, lowest: 12, confirmed: false))
    }

    /// The same for a topic-list page: a topic key changed after the page's mark takes nothing from it, unconfirmed.
    func testARacedTopicPageTakesNothing() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let forum = self.seedForum(self.forumChannelId, flags: [.isForum])
        let key = self.key(forum, 5, .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 20, count: 1, confirmed: true, answerMessageIds: [])
        }
        let mark = self.fixture.transaction { transaction -> Int64 in transaction.messageCounterChangeMark() } ?? 0
        self.fixture.transaction { transaction -> Void in
            transaction.setUnstoredMessageCounterMembership(key, id: 25, isMember: true)
        }
        let item = LoadMessageHistoryThreadsResult.Item(threadId: 5, data: self.topicData(top: 20), topMessage: 20, unreadMentionsCount: 1, unreadReactionsCount: 0, unreadPollVoteCount: 0, index: StoredPeerThreadCombinedState.Index(timestamp: self.baseDate, threadId: 5, messageId: 20), threadPeer: nil)
        let result = LoadMessageHistoryThreadsResult(peerId: forum, items: [item], messages: [], pinnedThreadIds: nil, combinedState: PeerThreadCombinedState(validIndexBoundary: nil), users: [], chats: [])
        self.fixture.transaction { transaction -> Void in
            applyLoadMessageHistoryThreadsResults(accountPeerId: StateSyncFixture.accountPeerId, transaction: transaction, results: [result], counterWrite: .page, counterMark: mark)
        }

        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 2, knownMembers: 1, lowest: 25, confirmed: false))
    }

    /// A key whose count is the page's is confirmed and keeps what it knew (here the member 9 it learned).
    func testADialogsPageConfirmsAnEqualKey() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(200)
        self.seedCounter(self.key(user, .mention), top: 10, count: 2, confirmed: false)
        self.storeMention(user, 9)
        XCTAssertEqual(self.stats(self.key(user, .mention)), MessageCounterStats(count: 2, knownMembers: 1, lowest: 9, confirmed: false))
        self.scriptPage(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10, unreadMentionsCount: 2)],
            messages: [self.incomingMessage(10, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")]
        )

        self.fillRootHole()

        XCTAssertEqual(self.stats(self.key(user, .mention)), MessageCounterStats(count: 2, knownMembers: 1, lowest: 9, confirmed: true))
    }

    /// A key with a local read the server has not acknowledged keeps its count, unconfirmed (the spec's "Local reads
    /// first"): a pending read of one mention, a queued read-all of reactions. Votes have neither, so the page writes
    /// them.
    func testAPageKeepsAKeyWithAPendingLocalRead() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(200)
        self.storeMention(user, 9)
        self.seedCounter(self.key(user, .mention), top: 10, count: 2, confirmed: true)
        self.seedCounter(self.key(user, .reaction), top: 10, count: 1, confirmed: true)
        self.seedCounter(self.key(user, .pollVote), top: 10, count: 0, confirmed: true)
        self.fixture.transaction { transaction -> Void in
            transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: self.messageId(user, 9), action: ConsumePersonalMessageAction())
            transaction.operationLogAddEntry(peerId: user, tag: OperationLogTags.SynchronizeMarkAllUnseenReactions, tagLocalIndex: .automatic, tagMergedIndex: .none, contents: SynchronizeMarkAllUnseenReactionsOperation(threadId: nil, maxId: 10))
        }
        self.scriptPage(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10, unreadMentionsCount: 5, unreadReactionsCount: 4, unreadPollVotesCount: 3)],
            messages: [self.incomingMessage(10, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")]
        )

        self.fillRootHole()

        XCTAssertEqual(self.stats(self.key(user, .mention))?.count, 2, "a pending read of a mention")
        XCTAssertEqual(self.stats(self.key(user, .mention))?.confirmed, false)
        XCTAssertEqual(self.stats(self.key(user, .reaction))?.count, 1, "a queued read-all of reactions")
        XCTAssertEqual(self.stats(self.key(user, .reaction))?.confirmed, false)
        XCTAssertEqual(self.stats(self.key(user, .pollVote)), MessageCounterStats(count: 3, knownMembers: 0, lowest: nil, confirmed: true))
    }

    // MARK: - Threads

    /// A fetched forum topic (`storeFetchedForumTopic`) and a topic-list page (`applyLoadMessageHistoryThreadsResults`)
    /// write the topic's keys, not the chat's.
    func testATopicPageWritesTopicKeys() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let forum = self.seedForum(self.forumChannelId, flags: [.isForum])
        let topic = StateSyncApi.forumTopic(id: 3, peer: StateSyncApi.peerChannel(self.forumChannelId), title: "three", topMessage: 12, unreadMentionsCount: 2, unreadPollVotesCount: 1)
        self.fixture.transaction { transaction -> Void in
            storeFetchedForumTopic(transaction: transaction, peerId: forum, topic: topic, answerPts: nil)
        }

        XCTAssertEqual(self.stats(self.key(forum, 3, .mention)), MessageCounterStats(count: 2, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.holes(self.key(forum, 3, .mention)), [1 ... 12])
        XCTAssertEqual(self.stats(self.key(forum, 3, .pollVote))?.count, 1)
        XCTAssertNil(self.stats(self.key(forum, .mention)), "a topic's count is not the chat's")

        let item = LoadMessageHistoryThreadsResult.Item(threadId: 5, data: self.topicData(top: 20), topMessage: 20, unreadMentionsCount: 4, unreadReactionsCount: 0, unreadPollVoteCount: 0, index: StoredPeerThreadCombinedState.Index(timestamp: self.baseDate, threadId: 5, messageId: 20), threadPeer: nil)
        let result = LoadMessageHistoryThreadsResult(peerId: forum, items: [item], messages: [], pinnedThreadIds: nil, combinedState: PeerThreadCombinedState(validIndexBoundary: nil), users: [], chats: [])
        self.fixture.transaction { transaction -> Void in
            applyLoadMessageHistoryThreadsResults(accountPeerId: StateSyncFixture.accountPeerId, transaction: transaction, results: [result], counterWrite: .page)
        }

        XCTAssertEqual(self.stats(self.key(forum, 5, .mention)), MessageCounterStats(count: 4, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.holes(self.key(forum, 5, .mention)), [1 ... 20])
    }

    /// A write not ahead of the store (a page at its pts, whose other count resets the key) drops the key's note from an
    /// earlier page ahead: the count is the server's at a pts the store has reached, so its own move forgets nothing.
    func testAWriteNotAheadDropsTheKeysNote() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let forum = self.seedForum(self.forumChannelId, flags: [.isForum])
        let key = self.key(forum, 5, .mention)
        func page(mentions: Int32, pts: Int32) -> LoadMessageHistoryThreadsResult {
            let item = LoadMessageHistoryThreadsResult.Item(threadId: 5, data: self.topicData(top: 20), topMessage: 20, unreadMentionsCount: mentions, unreadReactionsCount: 0, unreadPollVoteCount: 0, index: StoredPeerThreadCombinedState.Index(timestamp: self.baseDate, threadId: 5, messageId: 20), threadPeer: nil)
            return LoadMessageHistoryThreadsResult(peerId: forum, items: [item], messages: [], pinnedThreadIds: nil, combinedState: PeerThreadCombinedState(validIndexBoundary: nil), users: [], chats: [], pts: pts)
        }
        self.fixture.transaction { transaction -> Void in
            applyLoadMessageHistoryThreadsResults(accountPeerId: StateSyncFixture.accountPeerId, transaction: transaction, results: [page(mentions: 1, pts: 60)], counterWrite: .page)
        }
        self.fixture.transaction { transaction -> Void in
            applyLoadMessageHistoryThreadsResults(accountPeerId: StateSyncFixture.accountPeerId, transaction: transaction, results: [page(mentions: 2, pts: 50)], counterWrite: .page)
        }

        let taken = self.fixture.transaction { transaction -> [MessageCounterKey] in
            return transaction.takeMessageCounterKeysMovedBeforeCatchingUp(caughtUp: { _, _ in false })
        } ?? []

        XCTAssertEqual(self.stats(key)?.count, 2)
        XCTAssertEqual(taken, [], "a write not ahead left the earlier note, which its own move then forgets")
    }

    /// A topic fetched by id (`getForumTopicsByID`, `storeFetchedForumThreads`) at pts 60 while the forum's store is at 50
    /// is noted (confirmed means exact, D5).
    func testAFetchedTopicAheadOfTheStoreIsNoted() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let forum = self.seedForum(self.forumChannelId, flags: [.isForum])
        let key = self.key(forum, 5, .mention)
        let topic = StateSyncApi.forumTopic(id: 5, peer: StateSyncApi.peerChannel(self.forumChannelId), title: "T", topMessage: 20, unreadMentionsCount: 1)
        self.fixture.transaction { transaction -> Void in
            let peer = transaction.getPeer(forum)!
            storeFetchedForumThreads(transaction: transaction, accountPeerId: StateSyncFixture.accountPeerId, results: [(peer, FetchedForumThreads(forumTopics: StateSyncApi.forumTopics(pts: 60, [topic])))])
        }
        XCTAssertEqual(self.stats(key)?.count, 1)

        let noted = self.fixture.transaction { transaction -> [MessageCounterKey] in
            transaction.setUnstoredMessageCounterMembership(key, id: 16, isMember: true)
            return transaction.takeMessageCounterKeysMovedBeforeCatchingUp(caughtUp: { _, _ in false })
        } ?? []
        XCTAssertEqual(noted, [key], "the fetched topic ahead of the store was not noted")
    }

    /// A topic-list page at pts 60 while the forum's store is at 50 counts updates still on their way: its topic keys are
    /// written as any page's (an equal count confirms and keeps what they knew) and noted, so a change before the store
    /// catches up forgets them (confirmed means exact, D5); a page at the store's pts is not noted.
    func testATopicPageAheadOfTheStoreIsNoted() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let forum = self.seedForum(self.forumChannelId, flags: [.isForum])
        let key = self.key(forum, 5, .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 0, count: 0, confirmed: false, answerMessageIds: [])
            transaction.setUnstoredMessageCounterMembership(key, id: 15, isMember: true)
        }
        let item = LoadMessageHistoryThreadsResult.Item(threadId: 5, data: self.topicData(top: 20), topMessage: 20, unreadMentionsCount: 1, unreadReactionsCount: 0, unreadPollVoteCount: 0, index: StoredPeerThreadCombinedState.Index(timestamp: self.baseDate, threadId: 5, messageId: 20), threadPeer: nil)
        let ahead = LoadMessageHistoryThreadsResult(peerId: forum, items: [item], messages: [], pinnedThreadIds: nil, combinedState: PeerThreadCombinedState(validIndexBoundary: nil), users: [], chats: [], pts: 60)
        self.fixture.transaction { transaction -> Void in
            applyLoadMessageHistoryThreadsResults(accountPeerId: StateSyncFixture.accountPeerId, transaction: transaction, results: [ahead], counterWrite: .page)
        }

        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 15, confirmed: true))
        let noted = self.fixture.transaction { transaction -> [MessageCounterKey] in
            transaction.setUnstoredMessageCounterMembership(key, id: 16, isMember: true)
            return transaction.takeMessageCounterKeysMovedBeforeCatchingUp(caughtUp: { _, _ in false })
        } ?? []
        XCTAssertEqual(noted, [key], "the page ahead of the store was not noted")

        let caughtUp = LoadMessageHistoryThreadsResult(peerId: forum, items: [item], messages: [], pinnedThreadIds: nil, combinedState: PeerThreadCombinedState(validIndexBoundary: nil), users: [], chats: [], pts: 50)
        self.fixture.transaction { transaction -> Void in
            applyLoadMessageHistoryThreadsResults(accountPeerId: StateSyncFixture.accountPeerId, transaction: transaction, results: [caughtUp], counterWrite: .page)
        }
        let notedAgain = self.fixture.transaction { transaction -> [MessageCounterKey] in
            transaction.setUnstoredMessageCounterMembership(key, id: 17, isMember: true)
            return transaction.takeMessageCounterKeysMovedBeforeCatchingUp(caughtUp: { _, _ in false })
        } ?? []
        XCTAssertEqual(notedAgain, [], "a page at the store's pts was noted")
    }

    /// A monoforum thread keeps a reaction key only: its dialog carries no other count.
    func testAMonoforumThreadWritesReactionsOnly() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let monoforum = self.seedForum(810, flags: [.isMonoforum])
        let threadId = StateSyncFixture.userPeerId(12).toInt64()
        let dialog: Api.SavedDialog = .monoForumDialog(.init(flags: 0, peer: StateSyncApi.peerUser(12), topMessage: 12, readInboxMaxId: 0, readOutboxMaxId: 0, unreadCount: 1, unreadReactionsCount: 2, draft: nil))
        let fetched = FetchedForumThreads(items: [.savedDialog(dialog)], totalCount: 1, orderByDate: false, pts: nil, messages: [], users: [], chats: [])
        self.fixture.transaction { transaction -> Void in
            guard let peer = transaction.getPeer(monoforum) else {
                XCTFail("no monoforum")
                return
            }
            storeFetchedForumThreads(transaction: transaction, accountPeerId: StateSyncFixture.accountPeerId, results: [(peer, fetched)])
        }

        XCTAssertEqual(self.stats(self.key(monoforum, threadId, .reaction)), MessageCounterStats(count: 2, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertNil(self.stats(self.key(monoforum, threadId, .mention)))
        XCTAssertNil(self.stats(self.key(monoforum, threadId, .pollVote)))
    }

    /// Saved Messages' threads are not topics: no keys (the owner: thread keys for forum topics and monoforum threads
    /// only).
    func testSavedMessagesThreadsGetNoKeys() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let accountPeerId = StateSyncFixture.accountPeerId
        let threadId = StateSyncFixture.userPeerId(12).toInt64()
        let item = LoadMessageHistoryThreadsResult.Item(threadId: threadId, data: self.topicData(top: 20), topMessage: 20, unreadMentionsCount: 1, unreadReactionsCount: 1, unreadPollVoteCount: 1, index: StoredPeerThreadCombinedState.Index(timestamp: self.baseDate, threadId: threadId, messageId: 20), threadPeer: nil)
        let result = LoadMessageHistoryThreadsResult(peerId: accountPeerId, items: [item], messages: [], pinnedThreadIds: nil, combinedState: PeerThreadCombinedState(validIndexBoundary: nil), users: [], chats: [])
        self.fixture.transaction { transaction -> Void in
            applyLoadMessageHistoryThreadsResults(accountPeerId: accountPeerId, transaction: transaction, results: [result], counterWrite: .page)
        }

        for kind in MessageCounterKind.all {
            XCTAssertNil(self.stats(self.key(accountPeerId, threadId, kind)))
        }
    }

    /// A delete by global id (`updateDeleteMessages`, a private chat's or basic group's) of a message not stored here names
    /// no chat, so it cannot take that id out of its key (as a read of contents by global id,
    /// `MessageCounterEventsTests.testAnAccountReadOfAnUnstoredIdForgetsItsCandidateKeys`): every key that could count it
    /// (an unstored member, or a count above its known members) is forgotten, to be asked again; a key that could not
    /// stays confirmed.
    func testADeleteByGlobalIdOfAnUnstoredIdForgetsItsCandidateKeys() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(201)
        let quiet = self.seedUserChat(203)
        let key = self.key(user, .reaction)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 0, count: 0, confirmed: true, answerMessageIds: [])
            transaction.setUnstoredMessageCounterMembership(key, id: 14, isMember: true)
            transaction.resetMessageCounter(self.key(quiet, .reaction), holeUpperBound: 0, count: 0, confirmed: true, answerMessageIds: [])
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 14, confirmed: true))
        self.launchIdle()

        self.server.push(StateSyncApi.updates([.updateDeleteMessages(.init(messages: [14], pts: 101, ptsCount: 1))], date: self.baseDate + 10, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 101, "the update was not applied")
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 0, lowest: nil, confirmed: false))
        XCTAssertEqual(self.stats(self.key(quiet, .reaction)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
    }

    // MARK: - Forgetting a key (`forgetMessageCounter`: the client cannot vouch for its members)

    /// A plain incoming message of the chat with `peerId`, counted by no key.
    private func storePlainMessage(_ peerId: PeerId, _ id: Int32) {
        let message = StoreMessage(id: self.messageId(peerId, id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate - 100 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "plain", attributes: [], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
    }

    private func version(_ key: MessageCounterKey) -> Int32? {
        return self.fixture.transaction { transaction -> Int32? in
            return transaction.getMessageCounterVersion(key)
        } ?? nil
    }

    private func forget(_ key: MessageCounterKey) {
        self.fixture.transaction { transaction -> Void in
            forgetMessageCounter(transaction: transaction, key: key, reason: .unattributed)
        }
    }

    /// A key forgotten keeps its count but knows no member: one hole up to its top, unconfirmed, its version moved (an
    /// answer in flight is raced), so its next answer re-learns it (a different count resets it, an equal one confirms a
    /// key that knows nothing it could have wrong).
    func testAForgottenKeyKeepsItsCountUnconfirmedOverOneHole() {
        self.launchIdle()
        let user = self.seedUserChat(210)
        let key = self.key(user, .reaction)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 5, count: 1, confirmed: true, answerMessageIds: [])
            transaction.setUnstoredMessageCounterMembership(key, id: 10, isMember: true)
            transaction.setUnstoredMessageCounterMembership(key, id: 20, isMember: true)
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 3, knownMembers: 2, lowest: 10, confirmed: true), "precondition")
        let before = self.version(key)

        self.forget(key)

        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 3, knownMembers: 0, lowest: nil, confirmed: false))
        XCTAssertEqual(self.holes(key), [1 ... 20])
        XCTAssertNotEqual(self.version(key), before, "an answer taken before the forget is raced")
    }

    /// The forgotten key's hole reaches the chat's newest stored message when that is above every member and hole: an id
    /// counted up there must stay inside the hole, or it would be a known non-member whose later change moves nothing.
    func testAForgottenKeysTopCoversItsNewestStoredMessage() {
        self.launchIdle()
        let user = self.seedUserChat(211)
        let key = self.key(user, .reaction)
        self.storePlainMessage(user, 40)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 10, count: 1, confirmed: true, answerMessageIds: [])
            transaction.setUnstoredMessageCounterMembership(key, id: 20, isMember: true)
        }

        self.forget(key)

        XCTAssertEqual(self.holes(key), [1 ... 40])
        XCTAssertEqual(self.stats(key)?.count, 2)
    }

    /// A key with a local read the server has not acknowledged is forgotten too (a local read leaves it confirmed): its
    /// count already leaves the read out, and a copy of the read message stored meanwhile is still kept out.
    func testForgettingUnderAPendingReadKeepsItOut() {
        self.launchIdle()
        let user = self.seedUserChat(212)
        self.storeMention(user, 9)
        let key = self.key(user, .mention)
        self.seedCounter(key, top: 10, count: 2, confirmed: true)
        self.fixture.transaction { transaction -> Void in
            transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: self.messageId(user, 9), action: ConsumePersonalMessageAction())
        }
        let beforeVersion = self.version(key)

        self.forget(key)

        XCTAssertEqual(self.stats(key)?.confirmed, false, "a pending read kept the key confirmed through a forget")
        XCTAssertEqual(self.stats(key)?.count, 2)
        XCTAssertNotEqual(self.version(key), beforeVersion)
        self.storeMention(user, 9)
        XCTAssertEqual(self.stats(key)?.knownMembers, 0, "the pending read's message counts again")
        XCTAssertEqual(self.stats(key)?.count, 2)
    }

    /// A key whose read-all is still queued is forgotten too: its zero stays, and the version moves, so the read-all's
    /// commit leaves it unconfirmed, to be asked again.
    func testForgettingUnderAQueuedReadAllKeepsItsZero() {
        self.launchIdle()
        let user = self.seedUserChat(213)
        let key = self.key(user, .reaction)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 0, count: 0, confirmed: false, answerMessageIds: [])
            transaction.operationLogAddEntry(peerId: user, tag: OperationLogTags.SynchronizeMarkAllUnseenReactions, tagLocalIndex: .automatic, tagMergedIndex: .none, contents: SynchronizeMarkAllUnseenReactionsOperation(threadId: nil, maxId: 10))
        }
        let beforeVersion = self.version(key)

        self.forget(key)

        XCTAssertEqual(self.stats(key)?.count, 0)
        XCTAssertEqual(self.stats(key)?.confirmed, false)
        XCTAssertNotEqual(self.version(key), beforeVersion, "a queued read-all kept the key from being forgotten")
    }
}
