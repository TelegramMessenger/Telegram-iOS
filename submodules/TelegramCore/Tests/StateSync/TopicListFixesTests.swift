import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getSavedDialogs = "messages.getSavedDialogs"

/// M5c's decision 0 (both paths): the topic lists' page request ends on every answer, and a failed page is asked again.
final class TopicListFixesTests: StateSyncTestCase {
    private func seedAccountUser() {
        self.fixture.seedPeers([TelegramUser(
            id: StateSyncFixture.accountPeerId, accessHash: nil, firstName: "Me", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil
        )])
    }

    /// The first page of the account's saved dialogs, or nil when the request failed; nil outside when it never ended.
    private func requestSavedDialogs() -> LoadMessageHistoryThreadsResult?? {
        let signal = _internal_requestMessageHistoryThreads(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, peerId: StateSyncFixture.accountPeerId, query: nil, offsetIndex: nil, limit: 100)
        |> map(Optional.init)
        |> `catch` { _ -> Signal<LoadMessageHistoryThreadsResult?, NoError> in
            return .single(nil)
        }
        return self.fixture.wait(signal, timeout: 5.0)
    }

    /// L-1: `SAVED_DIALOGS_UNSUPPORTED` is an empty last page. It answered `.never()`: the fill, and a channel's topic
    /// reset combined with it, waited for ever.
    func testUnsupportedSavedDialogsAreAnEmptyLastPage() {
        self.seedAccountUser()
        self.server.on(getSavedDialogs, .error(code: 400, text: "SAVED_DIALOGS_UNSUPPORTED"))

        let result = self.requestSavedDialogs()

        XCTAssertNotNil(result, "the request never ended")
        XCTAssertEqual((result ?? nil)?.items.count, 0)
        XCTAssertEqual((result ?? nil)?.combinedState.validIndexBoundary?.messageId, 1, "the list is not complete")
    }

    /// L-2: `savedDialogsNotModified` is a page with nothing to write that keeps the boundary. It completed with no value,
    /// so a channel's topic reset combined with it never produced its result.
    func testNotModifiedSavedDialogsArePageThatKeepsTheBoundary() {
        self.seedAccountUser()
        self.server.on(getSavedDialogs, .result(Api.messages.SavedDialogs.savedDialogsNotModified(.init(count: 0))))

        let result = self.requestSavedDialogs()

        XCTAssertNotNil(result ?? nil, "the request ended with no page")
        XCTAssertEqual((result ?? nil)?.items.count, 0)
        XCTAssertNil((result ?? nil)?.combinedState.validIndexBoundary, "the boundary moved")
    }

    /// L-3: a failed page is asked again while its list is open. A failure ended the fill for good while its entry stayed
    /// tracked, so the list stopped there until the view closed.
    func testAFailedPageIsAskedAgain() {
        self.seedAccountUser()
        self.server.on(getSavedDialogs, .error(code: 400, text: "SOME_ERROR"))
        self.server.on(getSavedDialogs, .result(Api.messages.SavedDialogs.savedDialogs(.init(dialogs: [], messages: [], chats: [], users: []))))
        let holes = managedForumTopicListHoles(network: self.network, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId).start()
        let view = self.fixture.postbox.combinedView(keys: [.savedMessagesIndex(peerId: StateSyncFixture.accountPeerId)]).start()
        defer {
            view.dispose()
            holes.dispose()
        }

        self.fixture.eventually(timeout: 5.0) {
            return self.server.requestNames.filter { $0 == getSavedDialogs }.count >= 2
        }
        XCTAssertEqual(self.server.requestNames.filter { $0 == getSavedDialogs }.count, 2, "the failed page was not asked again: \(self.server.requestNames)")
    }

    /// The truth server's stories wait (2026-11-06; the owner: "This is serious and needs to be resolved"): a topic list's
    /// page stores each topic's top message (`applyLoadMessageHistoryThreadsResults`) without resolving the story it
    /// shows, so a story no longer live (nothing else stores it) stayed unresolved until something else asked, a history
    /// fill of the chat. Here the saved chats' page's top message is story 9 of user 205, which the server no longer has:
    /// after the page, something must be stored for it (the item, or the story as missing). Both paths: the old fill
    /// resolves inline, as history fills do; the core registers it as a follow-up, as its other fills do.
    func testATopicListPagesTopMessageStoryIsResolved() {
        let _ = self.seedUserChat(205)
        self.launchIdle()
        let storyId = StoryId(peerId: StateSyncFixture.userPeerId(205), id: 9)
        let accountId = StateSyncFixture.accountPeerId.id._internalGetInt64Value()
        let top: Api.Message = .message(.init(flags: (1 << 1) | (1 << 9), flags2: 0, id: 30, fromId: nil, fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerUser(accountId), savedPeerId: StateSyncApi.peerUser(205), fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: self.baseDate + 10, message: "", transcriptionTimestamps: nil, media: .messageMediaStory(.init(flags: 0, peer: StateSyncApi.peerUser(205), id: 9, story: nil)), replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
        self.server.on(getSavedDialogs, .result(Api.messages.SavedDialogs.savedDialogs(.init(dialogs: [.savedDialog(.init(flags: 0, peer: StateSyncApi.peerUser(205), topMessage: 30))], messages: [top], chats: [], users: [StateSyncApi.user(id: 205, firstName: "U205")]))))
        self.server.always(getSavedDialogs, { _ in .result(Api.messages.SavedDialogs.savedDialogs(.init(dialogs: [], messages: [], chats: [], users: []))) })
        // Story 9 is gone: the answer leaves it out.
        self.server.always("stories.getStoriesByID", { _ in .result(Api.stories.Stories.stories(.init(flags: 0, count: 0, stories: [], pinnedToTop: nil, chats: [], users: []))) })
        let holes = managedForumTopicListHoles(network: self.network, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager).start()
        let view = self.fixture.postbox.combinedView(keys: [.savedMessagesIndex(peerId: StateSyncFixture.accountPeerId)]).start()
        defer {
            view.dispose()
            holes.dispose()
        }

        self.fixture.eventually(timeout: 5.0) {
            return self.fixture.transaction { $0.getMessage(MessageId(peerId: StateSyncFixture.accountPeerId, namespace: Namespaces.Message.Cloud, id: 30)) != nil } ?? false
        }
        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline && (self.fixture.transaction { $0.getStory(id: storyId) } ?? nil) == nil {
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertNotNil(self.fixture.transaction { $0.getStory(id: storyId) } ?? nil, "the top message's story was never resolved: \(self.server.requestNames)")
    }

    /// The same for a channel reset's topics: resetting a forum (a difference names it too long) asks its topics
    /// (`applyPeerDialogsForumTopics`), whose top messages the replay stores (`resetForumTopicLists`) without resolving
    /// the stories they show. Topic 1's top message, post 40, is story 9 of user 205, which the server no longer has; the
    /// dialog's own top message is a later plain post, so only the topics' answer carries the story.
    func testAChannelResetsTopicTopMessageStoryIsResolved() {
        let channel = StateSyncFixture.makeChannel(id: StateSyncFixture.channelPeerId(410), accessHash: 1, title: "F410", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(channel, state: ChannelState(pts: 50, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        let _ = self.seedUserChat(205)
        let storyId = StoryId(peerId: StateSyncFixture.userPeerId(205), id: 9)
        let forum: Api.Chat = .channel(.init(flags: (1 << 8) | (1 << 13) | (1 << 30), flags2: 0, id: 410, accessHash: 1, title: "F410", username: nil, photo: .chatPhotoEmpty, date: 1, restrictionReason: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, participantsCount: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, emojiStatus: nil, level: nil, subscriptionUntilDate: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil, pinnedMsgId: nil))
        func post(_ id: Int32, media: Api.MessageMedia?) -> Api.Message {
            return .message(.init(flags: (1 << 8) | (media != nil ? (1 << 9) : 0), flags2: 0, id: id, fromId: StateSyncApi.peerUser(205), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(410), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: self.baseDate - 100 + id, message: "post \(id)", transcriptionTimestamps: nil, media: media, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
        }
        let storyPost = post(40, media: .messageMediaStory(.init(flags: 0, peer: StateSyncApi.peerUser(205), id: 9, story: nil)))
        let users = [StateSyncApi.user(id: 205, firstName: "U205")]
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 410, pts: 60)],
            chats: [forum],
            state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10)) })
        self.server.always(Name.getPeerDialogs, { _ in .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(410), topMessage: 41, pts: 60)],
            messages: [post(41, media: nil)],
            chats: [forum],
            users: users,
            state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate + 1, seq: 10)
        )) })
        let topics: Api.messages.ForumTopics = .forumTopics(.init(flags: 0, topIcons: nil, count: 1, topics: [StateSyncApi.forumTopic(id: 1, peer: StateSyncApi.peerUser(205), title: "General", topMessage: 40)], messages: [storyPost], chats: [forum], users: users, pts: 60))
        self.server.always("messages.getForumTopics", { _ in .result(topics) })
        self.server.always("messages.getForumTopicsByID", { _ in .result(topics) })
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 60)) })
        // Story 9 is gone: the answer leaves it out.
        self.server.always("stories.getStoriesByID", { _ in .result(Api.stories.Stories.stories(.init(flags: 0, count: 0, stories: [], pinnedToTop: nil, chats: [], users: []))) })

        self.fixture.resetStateManager()
        self.fixture.eventually(timeout: 10.0) {
            return self.server.requestNames.contains("messages.getForumTopics")
        }
        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline && (self.fixture.transaction { $0.getStory(id: storyId) } ?? nil) == nil {
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertNotNil(self.fixture.transaction { $0.getMessage(MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: 40)) } ?? nil, "the topic's top message was not stored: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.transaction { $0.getStory(id: storyId) } ?? nil, "the reset topic's top message story was never resolved: \(self.server.requestNames)")
    }

    /// The same for a monoforum's reset in the app (the old path's remaining truth-server cases, traced to
    /// `ChannelResetCoordinator`: its reset's topics, stored by the replay's `applyForumTopicListResets`): resetting the
    /// monoforum asks its threads (`getSavedDialogs`), and the thread of user 400 has top message 12, story 9 of user
    /// 205, which the server no longer has. The dialog's own top message is a later plain one.
    func testAMonoforumResetsTopicTopMessageStoryIsResolved() {
        let monoforum = StateSyncFixture.makeChannel(id: StateSyncFixture.channelPeerId(306), accessHash: 1, title: "M306", isBroadcast: false).withUpdatedFlags([.isMonoforum])
        self.fixture.seedChannel(monoforum, state: ChannelState(pts: 50, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        let _ = self.seedUserChat(205)
        let storyId = StoryId(peerId: StateSyncFixture.userPeerId(205), id: 9)
        // The thread of user 400 is known already (a stored message and its record), so the reset asks no thread info
        // (`getSavedDialogsByID`), whose answer would store the top message as a message operation: only the reset's
        // topic list carries it, as in the truth server's seeds.
        let threadId = StateSyncFixture.userPeerId(400).toInt64()
        self.fixture.transaction { transaction -> Void in
            let stored = StoreMessage(id: MessageId(peerId: monoforum.id, namespace: Namespaces.Message.Cloud, id: 5), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: self.baseDate - 95, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.userPeerId(400), text: "m5", attributes: [], media: [])
            let _ = transaction.addMessages([stored], location: .UpperHistoryBlock)
            let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: true, author: StateSyncFixture.accountPeerId, info: EngineMessageHistoryThread.Info(title: "", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 5, maxKnownMessageId: 5, maxOutgoingReadId: 5, isClosed: false, isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
            transaction.setMessageHistoryThreadInfo(peerId: monoforum.id, threadId: threadId, info: StoredMessageHistoryThreadInfo(data))
        }
        let chat: Api.Chat = .channel(.init(flags: (1 << 8) | (1 << 13), flags2: 1 << 17, id: 306, accessHash: 1, title: "M306", username: nil, photo: .chatPhotoEmpty, date: 1, restrictionReason: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, participantsCount: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, emojiStatus: nil, level: nil, subscriptionUntilDate: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil, pinnedMsgId: nil))
        let baseDate = self.baseDate
        func message(_ id: Int32, media: Api.MessageMedia?) -> Api.Message {
            return .message(.init(flags: (1 << 8) | (1 << 28) | (media != nil ? (1 << 9) : 0), flags2: 0, id: id, fromId: StateSyncApi.peerUser(400), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(306), savedPeerId: StateSyncApi.peerUser(400), fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: baseDate - 100 + id, message: "", transcriptionTimestamps: nil, media: media, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
        }
        let top = message(12, media: .messageMediaStory(.init(flags: 0, peer: StateSyncApi.peerUser(205), id: 9, story: nil)))
        let users = [StateSyncApi.user(id: 400, firstName: "U400"), StateSyncApi.user(id: 205, firstName: "U205")]
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 306, pts: 60)],
            chats: [chat],
            state: StateSyncApi.state(pts: 101, qts: 5, date: baseDate + 1, seq: 10)
        )))
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: baseDate + 2, seq: 10)) })
        self.server.always(Name.getPeerDialogs, { _ in .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(306), topMessage: 13, pts: 60)],
            messages: [message(13, media: nil)],
            chats: [chat],
            users: users,
            state: StateSyncApi.state(pts: 101, qts: 5, date: baseDate + 1, seq: 10)
        )) })
        let topics: Api.messages.SavedDialogs = .savedDialogs(.init(dialogs: [.monoForumDialog(.init(flags: 0, peer: StateSyncApi.peerUser(400), topMessage: 12, readInboxMaxId: 12, readOutboxMaxId: 12, unreadCount: 0, unreadReactionsCount: 0, draft: nil))], messages: [top], chats: [chat], users: users))
        self.server.always("messages.getSavedDialogs", { _ in .result(topics) })
        self.server.always("messages.getSavedDialogsByID", { _ in .result(topics) })
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 60)) })
        // Story 9 is gone: the answer leaves it out.
        self.server.always("stories.getStoriesByID", { _ in .result(Api.stories.Stories.stories(.init(flags: 0, count: 0, stories: [], pinnedToTop: nil, chats: [], users: []))) })

        self.fixture.resetStateManager()
        self.fixture.eventually(timeout: 10.0) {
            return self.fixture.message(self.messageId(monoforum.id, 12)) != nil
        }
        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline && (self.fixture.transaction { $0.getStory(id: storyId) } ?? nil) == nil {
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertNotNil(self.fixture.transaction { $0.getStory(id: storyId) } ?? nil, "the monoforum reset's top message story was never resolved: \(self.server.requestNames)")
    }
}
