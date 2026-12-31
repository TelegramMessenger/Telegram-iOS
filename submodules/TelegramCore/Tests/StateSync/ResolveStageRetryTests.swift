import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getMessages = "messages.getMessages"
private let getHistory = "messages.getHistory"
private let getCustomEmojiDocuments = "messages.getCustomEmojiDocuments"
private let getStoriesByID = "stories.getStoriesByID"
private let getForumTopicsByID = "messages.getForumTopicsByID"

/// M7b Part 0 (the owner, 2026-11-03: A1 "Fix on both paths (Recommended)"; D6 under the P1 ruling): the resolve stages
/// that dropped a failed request for good (D1-D5, D8) ask again after a transient error until the server answers, as the
/// chat-info stage does since 11c821a8d1; a definite answer ends one, logged. Both paths (an approved old-path change).
final class ResolveStageRetryTests: StateSyncTestCase {
    private func replyingMessage(_ id: Int32, from userId: Int64, to target: Int32) -> Api.Message {
        return StateSyncApi.privateMessage(id: id, peerUserId: userId, fromUserId: userId, date: self.baseDate + 50, replyToMessageId: target)
    }

    private func launchWithDifference(newMessages: [Api.Message], chats: [Api.Chat] = [], users: [Api.User] = []) {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(newMessages: newMessages, chats: chats, users: users, state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate + 50, seq: 10))))
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 60, seq: 10)) })
    }

    /// D1: a difference's message replies to 5, which is not stored; the first getMessages for it fails 500. Before, the
    /// stage dropped the error and 5 was never asked again (the reply drew no header for good).
    func testAReplyTargetIsStoredWhenItsRequestFailsOnce() {
        let peerId = self.seedUserChat(200)
        self.launchWithDifference(newMessages: [self.replyingMessage(20, from: 200, to: 5)])
        self.server.on(getMessages, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.always(getMessages, { _ in .result(StateSyncApi.messages([StateSyncApi.privateMessage(id: 5, peerUserId: 200, fromUserId: 200, date: self.baseDate - 10)])) })
        self.fixture.resetStateManager()

        self.fixture.eventually(timeout: 10.0) {
            return self.fixture.message(self.messageId(peerId, 20)) != nil
        }
        self.drainOperationQueue()
        // On the core path the target is a follow-up after the commit (M7b): waited for.
        self.fixture.eventually(timeout: 10.0) {
            return self.fixture.message(self.messageId(peerId, 5)) != nil
        }
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 5)), "the reply target was dropped after one failure: \(self.server.requestNames)")
        XCTAssertEqual(self.server.requestNames.filter { $0 == getMessages }.count, 2)
    }

    /// D1, the definite end: MSG_ID_INVALID is asked once, the message is stored without its target, the catch-up ends.
    func testAReplyTargetsDefiniteAnswerEndsIt() {
        let peerId = self.seedUserChat(201)
        self.launchWithDifference(newMessages: [self.replyingMessage(20, from: 201, to: 5)])
        self.server.always(getMessages, { _ in .error(code: 400, text: "MSG_ID_INVALID") })
        self.fixture.resetStateManager()

        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 20)))
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 5)))
        XCTAssertEqual(self.server.requestNames.filter { $0 == getMessages }.count, 1, "a definite answer was asked again: \(self.server.requestNames)")
    }

    /// D2: the account reset's page holds a top message replying to 5; its getMessages fails once.
    func testAResetPagesReplyTargetIsStoredWhenItsRequestFailsOnce() {
        let peerId = self.seedUserChat(202)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogsSlice(count: 1,
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(202), topMessage: 10)],
            messages: [self.replyingMessage(10, from: 202, to: 5)], users: [StateSyncApi.user(id: 202, firstName: "U202")])))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))))
        self.server.on(getMessages, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.always(getMessages, { _ in .result(StateSyncApi.messages([StateSyncApi.privateMessage(id: 5, peerUserId: 202, fromUserId: 202, date: self.baseDate - 10)])) })
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 60, seq: 10)) })
        self.fixture.resetStateManager()

        self.fixture.eventually(timeout: 10.0) {
            return self.fixture.message(self.messageId(peerId, 10)) != nil
        }
        self.drainOperationQueue()
        self.fixture.eventually(timeout: 10.0) {
            return self.fixture.message(self.messageId(peerId, 5)) != nil
        }
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 5)), "the reset page's reply target was dropped after one failure: \(self.server.requestNames)")
    }

    /// D8: a history fill's store-first follow-up asks for 5 and fails once; before, the follow-up ended, the skeleton
    /// with it, and 5 was never asked again.
    func testAHistoryFollowUpsReplyTargetIsStoredWhenItsRequestFailsOnce() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(203)
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 10, peerUserId: 203, fromUserId: 203, date: self.baseDate + 10, replyToMessageId: 5)
        ])))
        self.server.on(getMessages, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.always(getMessages, { _ in .result(StateSyncApi.messages([StateSyncApi.privateMessage(id: 5, peerUserId: 203, fromUserId: 203, date: self.baseDate + 5)])) })

        let _ = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        self.fixture.eventually(timeout: 10.0) {
            return self.fixture.message(self.messageId(peerId, 5)) != nil
        }
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 5)), "the follow-up dropped its reply target after one failure: \(self.server.requestNames)")
    }

    /// D3: a difference's message has a custom emoji whose file is unknown; the first getCustomEmojiDocuments fails.
    func testAnUnknownEmojiFileIsStoredWhenItsRequestFailsOnce() {
        let _ = self.seedUserChat(204)
        let fileId: Int64 = 777
        let message = Api.Message.message(.init(flags: 1 << 7, flags2: 0, id: 20, fromId: StateSyncApi.peerUser(204), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerUser(204), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: self.baseDate + 50, message: "x", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: [.messageEntityCustomEmoji(.init(offset: 0, length: 1, documentId: fileId))], views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
        self.launchWithDifference(newMessages: [message])
        self.server.on(getCustomEmojiDocuments, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.always(getCustomEmojiDocuments, { _ in .result([Api.Document.document(Api.Document.Cons_document(flags: 0, id: fileId, accessHash: 1, fileReference: Buffer(data: Data()), date: 0, mimeType: "application/x-tgsticker", size: 100, thumbs: nil, videoThumbs: nil, dcId: 2, attributes: []))]) })
        self.fixture.resetStateManager()

        self.fixture.eventually(timeout: 10.0) {
            return (self.fixture.transaction { $0.getMedia(MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)) } ?? nil) != nil
        }
        XCTAssertNotNil(self.fixture.transaction { $0.getMedia(MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)) } ?? nil, "the emoji file was dropped after one failure: \(self.server.requestNames)")
    }

    /// D4: a difference's message forwards story 9 of user 205, not stored; the first getStoriesByID fails.
    func testAStoryIsAskedAgainWhenItsRequestFailsOnce() {
        let _ = self.seedUserChat(205)
        let message = StateSyncApi.privateMessage(id: 20, peerUserId: 205, fromUserId: 205, date: self.baseDate + 50, media: .messageMediaStory(.init(flags: 0, peer: StateSyncApi.peerUser(205), id: 9, story: nil)))
        self.launchWithDifference(newMessages: [message])
        self.server.on(getStoriesByID, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.always(getStoriesByID, { _ in .result(Api.stories.Stories.stories(.init(flags: 0, count: 0, stories: [], pinnedToTop: nil, chats: [], users: []))) })
        self.fixture.resetStateManager()

        self.fixture.eventually(timeout: 10.0) {
            return self.server.requestNames.filter { $0 == getStoriesByID }.count >= 2
        }
        XCTAssertEqual(self.server.requestNames.filter { $0 == getStoriesByID }.count, 2, "the story was dropped after one failure: \(self.server.requestNames)")
        // The answer leaves 9 out: definitely missing, stored as an empty (expired) story.
        self.fixture.eventually(timeout: 5.0) {
            return (self.fixture.transaction { $0.getStory(id: StoryId(peerId: StateSyncFixture.userPeerId(205), id: 9)) } ?? nil) != nil
        }
    }

    /// The truth server's stories (core 175; owner, 2026-11-05: "Drop from list (Recommended)"): story 9 of user 205 is
    /// on the user's active list (its entry an item). A difference's message is story 9's media, which comes with the
    /// story inline, deleted: the story is found missing. Then a push of story 10 rewrites the list. Story 9 stays
    /// missing. Before, being found missing left it on the list, and `setStoryItems` writes every listed story's entry,
    /// so the list's stale item came back.
    func testAStoryFoundMissingLeavesItsPeersListSoARewriteKeepsItMissing() {
        let peerId = self.seedUserChat(205)
        let storyId = StoryId(peerId: peerId, id: 9)
        func item(_ id: Int32) -> Api.StoryItem {
            return .storyItem(.init(flags: 1 << 7, id: id, date: self.baseDate, fromId: nil, fwdFrom: nil, expireDate: Int32.max - 1, caption: nil, entities: nil, media: .messageMediaUnsupported, mediaAreas: nil, privacy: nil, views: nil, sentReaction: nil, albums: nil, music: nil, sentPaidReactionCount: nil, sentPaidReactionPrivacy: nil))
        }
        self.fixture.transaction { transaction -> Void in
            let _ = _internal_applyStoryUpdate(transaction: transaction, peerId: peerId, story: item(9), storyReactionContext: nil, storyStarsInFlight: nil)
        }
        XCTAssertEqual(self.fixture.transaction { $0.getStoryItems(peerId: peerId).map { $0.id } } ?? [], [9])
        let message = StateSyncApi.privateMessage(id: 20, peerUserId: 205, fromUserId: 205, date: self.baseDate + 50, media: .messageMediaStory(.init(flags: 1 << 0, peer: StateSyncApi.peerUser(205), id: 9, story: .storyItemDeleted(.init(id: 9)))))
        self.launchWithDifference(newMessages: [message])
        self.fixture.resetStateManager()
        self.fixture.eventually(timeout: 10.0) {
            return self.fixture.message(self.messageId(peerId, 20)) != nil
        }
        self.fixture.eventually(timeout: 5.0) {
            return (self.fixture.transaction { $0.getStory(id: storyId) } ?? nil)?.data.isEmpty == true
        }
        XCTAssertEqual((self.fixture.transaction { $0.getStory(id: storyId) } ?? nil)?.data.isEmpty, true, "story 9 was not found missing: \(self.server.requestNames)")
        // A push of story 10 rewrites the list.
        self.fixture.transaction { transaction -> Void in
            let _ = _internal_applyStoryUpdate(transaction: transaction, peerId: peerId, story: item(10), storyReactionContext: nil, storyStarsInFlight: nil)
        }
        let stored = self.fixture.transaction { $0.getStory(id: storyId) } ?? nil
        XCTAssertEqual(stored?.data.isEmpty, true, "story 9, found missing, came back with the list's rewrite: list \(self.fixture.transaction { $0.getStoryItems(peerId: peerId).map { $0.id } } ?? [])")
    }

    /// The drop from the list (a640b24538) keeps the other listed stories' entries as they are stored: stories 1 and 2 of
    /// user 205 are on its active list (1 as "v1"); a difference's message brings story 1 inline, newer ("v2"), which is
    /// written to its entry and not to the list; then a pushed message brings story 2 inline, deleted, which drops 2 from
    /// the list. Story 1's entry stays "v2". Before, the drop rewrote the list with `setStoryItems`, which writes every
    /// listed story's entry from the list's copy, and story 1 went back to "v1" (the main session's review of a640b24538).
    func testDroppingAStoryFromTheListKeepsItsSiblingsNewerEntries() {
        let peerId = self.seedUserChat(205)
        func item(_ id: Int32, _ caption: String) -> Api.StoryItem {
            return .storyItem(.init(flags: (1 << 7) | (1 << 0), id: id, date: self.baseDate, fromId: nil, fwdFrom: nil, expireDate: Int32.max - 1, caption: caption, entities: nil, media: .messageMediaUnsupported, mediaAreas: nil, privacy: nil, views: nil, sentReaction: nil, albums: nil, music: nil, sentPaidReactionCount: nil, sentPaidReactionPrivacy: nil))
        }
        func caption(_ id: Int32) -> String? {
            guard let entry = self.fixture.transaction({ $0.getStory(id: StoryId(peerId: peerId, id: id)) }) ?? nil, case let .item(item)? = entry.get(Stories.StoredItem.self) else {
                return nil
            }
            return item.text
        }
        self.fixture.transaction { transaction -> Void in
            let _ = _internal_applyStoryUpdate(transaction: transaction, peerId: peerId, story: item(1, "v1"), storyReactionContext: nil, storyStarsInFlight: nil)
            let _ = _internal_applyStoryUpdate(transaction: transaction, peerId: peerId, story: item(2, "v1"), storyReactionContext: nil, storyStarsInFlight: nil)
        }
        XCTAssertEqual(self.fixture.transaction { $0.getStoryItems(peerId: peerId).map { $0.id }.sorted() } ?? [], [1, 2])
        let newer = StateSyncApi.privateMessage(id: 20, peerUserId: 205, fromUserId: 205, date: self.baseDate + 50, media: .messageMediaStory(.init(flags: 1 << 0, peer: StateSyncApi.peerUser(205), id: 1, story: item(1, "v2"))))
        self.launchWithDifference(newMessages: [newer])
        self.fixture.resetStateManager()
        self.fixture.eventually(timeout: 10.0) {
            return caption(1) == "v2"
        }
        XCTAssertEqual(caption(1), "v2", "the difference's newer story 1 was not stored")
        let deleted = StateSyncApi.privateMessage(id: 21, peerUserId: 205, fromUserId: 205, date: self.baseDate + 51, media: .messageMediaStory(.init(flags: 1 << 0, peer: StateSyncApi.peerUser(205), id: 2, story: .storyItemDeleted(.init(id: 2)))))
        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewMessage(deleted, pts: 102)], date: self.baseDate + 51, seq: 0))
        self.fixture.eventually(timeout: 10.0) {
            return self.fixture.message(self.messageId(peerId, 21)) != nil
        }
        XCTAssertEqual(caption(1), "v2", "dropping story 2 from the list rewrote story 1's newer entry from the list's copy")
    }

    /// The truth server's stories (owner, 2026-11-05: "Resolve replies too (Recommended)"): a difference's message replies
    /// to story 9 of user 205, which is not stored. Its story is fetched and stored, as a story's media is. Before, the old
    /// path resolved only story media at sync time; the core resolved both.
    func testTheStoryAReplyNamesIsResolved() {
        let _ = self.seedUserChat(205)
        let storyId = StoryId(peerId: StateSyncFixture.userPeerId(205), id: 9)
        let header = Api.MessageReplyHeader.messageReplyStoryHeader(.init(peer: StateSyncApi.peerUser(205), storyId: 9))
        let message = Api.Message.message(.init(flags: 1 << 3, flags2: 0, id: 20, fromId: StateSyncApi.peerUser(205), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerUser(205), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: header, date: self.baseDate + 50, message: "re story", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
        self.launchWithDifference(newMessages: [message])
        self.server.always(getStoriesByID, { _ in .result(Api.stories.Stories.stories(.init(flags: 0, count: 0, stories: [], pinnedToTop: nil, chats: [], users: []))) })
        self.fixture.resetStateManager()

        self.fixture.eventually(timeout: 10.0) {
            return (self.fixture.transaction { $0.getStory(id: storyId) } ?? nil) != nil
        }
        XCTAssertNotNil(self.fixture.transaction { $0.getStory(id: storyId) } ?? nil, "the replied-to story was never resolved: \(self.server.requestNames)")
    }

    /// The truth server's stories (core seed 13, old seed 60; owner, 2026-11-05: "Newest request wins (Recommended)"): the
    /// app's ask for story 9 of user 205 fails once; during its backoff another resolver (`resolveStories`, as the other
    /// path or the extension runs it) asks and is answered live; the story is then deleted, and the app's retry, sent
    /// after, is answered missing. The newest request's answer wins: the story is stored missing. Before, the core's
    /// refs commit kept whatever was stored, and the old path's lease took the request listed (begun) first as the
    /// older, though it was sent last.
    func testTheNewestRequestsAnswerWinsOverAnOlderOneAppliedFirst() {
        let _ = self.seedUserChat(205)
        let storyId = StoryId(peerId: StateSyncFixture.userPeerId(205), id: 9)
        let message = StateSyncApi.privateMessage(id: 20, peerUserId: 205, fromUserId: 205, date: self.baseDate + 50, media: .messageMediaStory(.init(flags: 0, peer: StateSyncApi.peerUser(205), id: 9, story: nil)))
        self.launchWithDifference(newMessages: [message])
        let live = Api.StoryItem.storyItem(.init(flags: 1 << 7, id: 9, date: self.baseDate, fromId: nil, fwdFrom: nil, expireDate: Int32.max - 1, caption: nil, entities: nil, media: .messageMediaUnsupported, mediaAreas: nil, privacy: nil, views: nil, sentReaction: nil, albums: nil, music: nil, sentPaidReactionCount: nil, sentPaidReactionPrivacy: nil))
        // The app's first ask fails; the other resolver's is answered live; the app's retry is held.
        self.server.on(getStoriesByID, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.on(getStoriesByID, .result(Api.stories.Stories.stories(.init(flags: 0, count: 1, stories: [live], pinnedToTop: nil, chats: [], users: []))))
        self.server.on(getStoriesByID, .hold)
        self.server.always(getStoriesByID, { _ in .result(Api.stories.Stories.stories(.init(flags: 0, count: 0, stories: [], pinnedToTop: nil, chats: [], users: []))) })
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(getStoriesByID, count: 1, timeout: 10.0), "the app never asked: \(self.server.requestNames)")
        let other = resolveStories(postbox: self.fixture.postbox, source: .network(self.network), accountPeerId: StateSyncFixture.accountPeerId, storyIds: Set([storyId]), additionalPeers: AccumulatedPeers(peers: []), result: ())
        let _ = self.fixture.wait(other, timeout: 10.0)
        let storedItem: () -> Bool? = {
            guard let entry = self.fixture.transaction({ $0.getStory(id: storyId) }) ?? nil else {
                return nil
            }
            return !entry.data.isEmpty
        }
        XCTAssertEqual(storedItem(), true, "the other resolver's live answer was not stored")
        // The story is deleted; the app's retry, sent after the other resolver's request, is answered missing.
        XCTAssertTrue(self.server.waitForRequest(getStoriesByID, count: 3, timeout: 10.0), "the app's retry never came: \(self.server.requestNames)")
        XCTAssertTrue(self.server.release(getStoriesByID, with: .result(Api.stories.Stories.stories(.init(flags: 0, count: 0, stories: [], pinnedToTop: nil, chats: [], users: [])))))
        self.fixture.eventually(timeout: 5.0) {
            return storedItem() == false
        }
        XCTAssertEqual(storedItem(), false, "the newest request's \"missing\" lost to an older answer: \(self.server.requestNames)")
    }

    /// D5: a forum first seen in the batch (in `state.peers`, not in the store) with a message of topic 7: its topic info
    /// is asked. Before, the stage read the peer from the store only, skipped it, and registered no retry.
    func testATopicOfAForumFirstSeenInTheBatchIsAsked() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let forum = StateSyncFixture.makeChannel(id: StateSyncFixture.channelPeerId(430), accessHash: 1, title: "F430", isBroadcast: false).withUpdatedFlags([.isForum])
        let header = Api.MessageReplyHeader.messageReplyHeader(.init(flags: (1 << 3) | (1 << 4), replyToMsgId: 7, replyToPeerId: nil, replyFrom: nil, replyMedia: nil, replyToTopId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, todoItemId: nil, pollOption: nil, quoteRich: nil))
        let apiMessage = Api.Message.message(.init(flags: 1 << 3, flags2: 0, id: 30, fromId: StateSyncApi.peerUser(206), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(430), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: header, date: self.baseDate + 50, message: "in topic", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
        guard let storeMessage = StoreMessage(apiMessage: apiMessage, accountPeerId: StateSyncFixture.accountPeerId, peerIsForum: true) else {
            XCTFail("no store message")
            return
        }
        XCTAssertEqual(storeMessage.threadId, 7)
        var state = AccountMutableState(initialState: AccountInitialState(state: self.state(pts: 100), peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set()), initialPeers: [forum.id: forum], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        state.addMessages([storeMessage], location: .Random)
        self.server.always(getForumTopicsByID, { _ in .result(Api.messages.ForumTopics.forumTopics(.init(flags: 0, topIcons: nil, count: 0, topics: [.forumTopicDeleted(.init(id: 7))], messages: [], chats: [], users: [], pts: 10))) })

        let _ = self.fixture.wait(resolveForumThreads(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, source: .network(self.network), state: state), timeout: 5.0)

        XCTAssertEqual(self.server.requestNames.filter { $0 == getForumTopicsByID }.count, 1, "the topic of a forum not yet stored was skipped: \(self.server.requestNames)")
    }

    /// D6 (the owner's P1 ruling): a difference's message replies to 5; the app deletes 5 while its getMessages is in
    /// flight, and the answer, produced before, still holds it. It must stay deleted.
    func testAReplyTargetDeletedWhileItsRequestWasInFlightIsNotStored() {
        let peerId = self.seedUserChat(207)
        self.launchWithDifference(newMessages: [self.replyingMessage(20, from: 207, to: 5)])
        self.server.on(getMessages, .hold)
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(getMessages), "the reply target was not asked: \(self.server.requestNames)")
        self.fixture.transaction { transaction -> Void in
            transaction.deleteMessagesWithGlobalIds([5], forEachMedia: nil)
        }
        XCTAssertTrue(self.server.release(getMessages, with: .result(StateSyncApi.messages([StateSyncApi.privateMessage(id: 5, peerUserId: 207, fromUserId: 207, date: self.baseDate - 10)]))))
        self.fixture.eventually(timeout: 10.0) {
            return self.fixture.message(self.messageId(peerId, 20)) != nil
        }
        self.drainOperationQueue()
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 5)), "a reply target deleted while it was fetched was stored again")
    }

    /// The pinned chats' sync (M7b; owner, 2026-11-03: "Fix old path too (Recommended)"): `messages.getPinnedDialogs`
    /// brings a pinned chat's top message, which replies to 5, not stored; the first getMessages for it fails 500. The old
    /// path stored the top messages and never asked for what they reference (the reply drew no header for good); it now
    /// resolves them inline as its other pages do, asking a transient error again. The core path registers them as
    /// follow-ups.
    func testThePinnedChatsSyncsTopMessageReplyTargetIsStored() {
        let peerId = self.seedUserChat(208)
        self.launchIdle()
        self.server.always(Name.getPinnedDialogs, { _ in .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(208), topMessage: 10, pinned: true)],
            messages: [self.replyingMessage(10, from: 208, to: 5)], users: [StateSyncApi.user(id: 208, firstName: "U208")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10))) })
        self.server.always("messages.reorderPinnedDialogs", { _ in .result(Api.Bool.boolTrue) })
        self.server.on(getMessages, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.always(getMessages, { _ in .result(StateSyncApi.messages([StateSyncApi.privateMessage(id: 5, peerUserId: 208, fromUserId: 208, date: self.baseDate - 10)])) })
        self.fixture.transaction { transaction -> Void in
            addSynchronizePinnedChatsOperation(transaction: transaction, groupId: .root)
            transaction.setPinnedItemIds(groupId: .root, itemIds: [.peer(peerId)])
        }
        let loop = managedSynchronizePinnedChatsOperations(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.stateManager, tag: OperationLogTags.SynchronizePinnedChats).start()
        self.addTeardownBlock {
            loop.dispose()
        }

        self.fixture.eventually(timeout: 15.0) {
            return self.fixture.message(self.messageId(peerId, 10)) != nil
        }
        self.fixture.eventually(timeout: 10.0) {
            return self.fixture.message(self.messageId(peerId, 5)) != nil
        }
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 5)), "the pinned chats' sync left its top message's reply target unasked: \(self.server.requestNames)")
    }
}
