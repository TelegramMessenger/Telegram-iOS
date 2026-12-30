import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getPeerDialogs = "messages.getPeerDialogs"
private let getUnreadMentions = "messages.getUnreadMentions"
private let readMentions = "messages.readMentions"

/// The core path's unread counters (unread counters plan 3, Task 8): the keys on screen go to the counters machine
/// (`AccountStateManager.showMessageCounters`), which asks them once they settled on screen, again while they are
/// unconfirmed (backing off), and through the shared executors (`MessageCounterExecutors.swift`) sent once; a jump's fill
/// goes through it too (`fillMessageCounter`), and so do the stored read-alls (Task 10), each sent after the key's last
/// one ended and acknowledged in its commit. Only on `TelegramCoreTestsLeanSyncCore` (`LEAN_SYNC_CORE=1`).
final class LeanSyncCoreCountersTests: StateSyncTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LEAN_SYNC_CORE"] == "1", "the core path's tests run on TelegramCoreTestsLeanSyncCore")
        try super.setUpWithError()
    }

    // MARK: - Helpers

    private func key(_ peerId: PeerId, _ kind: MessageCounterKind = .mention) -> MessageCounterKey {
        return MessageCounterKey(peerId: peerId, threadId: nil, kind: kind)
    }

    private func stats(_ key: MessageCounterKey) -> MessageCounterStats? {
        return self.fixture.transaction { transaction -> MessageCounterStats? in
            return transaction.getMessageCounterStats(key)
        } ?? nil
    }

    private func requests(_ name: String) -> [ScriptedRequest] {
        return self.server.requests.filter { $0.name == name }
    }

    private func dialogs(_ userId: Int64 = 200, top: Int32, mentions: Int32, topIsMention: Bool = false) -> ScriptedAnswer {
        return .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(userId), topMessage: top, unreadMentionsCount: mentions)],
            messages: [topIsMention ? self.mentionMessage(top, from: userId) : self.incomingMessage(top, from: userId)],
            users: [StateSyncApi.user(id: userId, firstName: "U\(userId)")],
            state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10)
        ))
    }

    private func twoDialogs() -> ScriptedAnswer {
        return .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10, unreadMentionsCount: 1), StateSyncApi.dialog(peer: StateSyncApi.peerUser(201), topMessage: 10, unreadMentionsCount: 2)],
            messages: [self.incomingMessage(10, from: 200), self.incomingMessage(10, from: 201)],
            users: [StateSyncApi.user(id: 200, firstName: "U200"), StateSyncApi.user(id: 201, firstName: "U201")],
            state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10)
        ))
    }

    /// An incoming message `id` from `userId` mentioning the account, unread (`mentioned` flags.4, `media_unread` flags.5).
    private func mentionMessage(_ id: Int32, from userId: Int64) -> Api.Message {
        let flags: Int32 = (1 << 4) | (1 << 5) | (1 << 8)
        return .message(.init(flags: flags, flags2: 0, id: id, fromId: StateSyncApi.peerUser(userId), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerUser(userId), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: self.baseDate + id, message: "mention", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }

    /// An incoming unseen mention `id` of the chat with `peerId`, stored.
    private func storeMention(_ peerId: PeerId, _ id: Int32) {
        let message = StoreMessage(id: self.messageId(peerId, id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate - 100 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "mention", attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
    }

    private func show(_ keys: Set<MessageCounterKey>, context: Int = 1) {
        self.stateManager.showMessageCounters(context: context, keys: keys)
    }

    // MARK: - Confirmations

    /// A key that comes on screen is asked once, after the arrival timers, and set from the answer, confirmed.
    func testAShownKeyIsConfirmedOnce() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        self.server.always(getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 2) })

        self.show([self.key(user)])

        self.fixture.eventually { self.stats(self.key(user))?.confirmed == true }
        XCTAssertEqual(self.stats(self.key(user)), MessageCounterStats(count: 2, knownMembers: 0, lowest: nil, confirmed: true))
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(self.requests(getPeerDialogs).count, 1)
    }

    /// A key that leaves the screen and comes back is asked again (the counters machine forgets it was asked): the
    /// screens gate (`MessageCounterScreens`, plan 5) asks the keys on screen again after a getDifference cycle by
    /// hiding their contexts and showing them again.
    func testAKeyOffScreenAndBackIsAskedAgain() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        self.server.always(getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 2) })

        self.show([self.key(user)])
        self.fixture.eventually { self.stats(self.key(user))?.confirmed == true }
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(self.requests(getPeerDialogs).count, 1)

        self.show([self.key(user)], context: 2)
        self.show([self.key(user)], context: 2)
        self.show([])
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(self.requests(getPeerDialogs).count, 1)
        self.show([], context: 2)
        self.show([self.key(user)])
        self.fixture.eventually { self.requests(getPeerDialogs).count == 2 }
    }

    /// Keys that come on screen one after another while the list moves are asked together, in one request.
    func testKeysShownTogetherAreAskedInOneRequest() {
        self.launchIdle()
        let first = self.seedUserChat(200)
        let second = self.seedUserChat(201)
        self.server.always(getPeerDialogs, { _ in self.twoDialogs() })

        self.show([self.key(first)])
        self.show([self.key(first), self.key(second)])

        self.fixture.eventually { self.stats(self.key(first))?.confirmed == true && self.stats(self.key(second))?.confirmed == true }
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(self.requests(getPeerDialogs).count, 1)
        XCTAssertEqual(self.stats(self.key(second))?.count, 2)
    }

    /// A shown key that becomes unconfirmed is asked again after its re-ask delay.
    func testAnUnconfirmedShownKeyIsAskedAgainAfterItsBackoff() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        self.server.always(getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 2) })
        self.show([self.key(user)])
        self.fixture.eventually { self.stats(self.key(user))?.confirmed == true }

        self.fixture.transaction { transaction -> Void in
            transaction.setMessageCounterConfirmed(self.key(user), confirmed: false)
        }

        self.fixture.eventually(timeout: 5.0) { self.requests(getPeerDialogs).count == 2 }
        self.fixture.eventually { self.stats(self.key(user))?.confirmed == true }
    }

    /// A transient failure is asked again after the account's backoff, the request once each time.
    func testATransientFailureIsRetriedAfterTheBackoff() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        self.server.on(getPeerDialogs, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.always(getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 2) })

        self.show([self.key(user)])

        self.fixture.eventually { self.stats(self.key(user))?.confirmed == true }
        XCTAssertEqual(self.requests(getPeerDialogs).count, 2)
    }

    /// An answer that raced a change of the key takes nothing and the key is asked again.
    func testARacedConfirmationIsAskedAgain() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 10, count: 1, confirmed: false, answerMessageIds: [])
        }
        self.server.on(getPeerDialogs, .hold)
        self.server.always(getPeerDialogs, { _ in self.dialogs(top: 12, mentions: 3) })
        self.show([key])
        XCTAssertTrue(self.server.waitForRequest(getPeerDialogs))

        // A change while the request is in flight: a new mention (outside the hole).
        self.fixture.transaction { transaction -> Void in
            transaction.setUnstoredMessageCounterMembership(key, id: 12, isMember: true)
        }
        XCTAssertTrue(self.server.release(getPeerDialogs, with: self.dialogs(top: 11, mentions: 5)))

        self.fixture.eventually(timeout: 5.0) { self.requests(getPeerDialogs).count == 2 }
        self.fixture.eventually { self.stats(key)?.count == 3 && self.stats(key)?.confirmed == true }
    }

    /// A confirmation under a pending local read leaves the key unconfirmed; acknowledged, the key is asked again and
    /// confirmed.
    func testAPendingReadIsConfirmedOnceAcknowledged() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user)
        self.storeMention(user, 9)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 10, count: 1, confirmed: true, answerMessageIds: [9])
            markMentionsSeenInteractively(transaction: transaction, ids: [self.messageId(user, 9)])
        }
        self.server.always(getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 1) })
        self.show([key])
        self.fixture.eventually { self.requests(getPeerDialogs).count == 1 }
        self.fixture.eventually { self.stats(key)?.confirmed == false }

        // The server has the read now (it counts nothing): acknowledged here.
        self.server.always(getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 0) })
        self.fixture.transaction { transaction -> Void in
            acknowledgeMessageCounterRead(transaction: transaction, id: self.messageId(user, 9))
            transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: self.messageId(user, 9), action: nil)
        }

        self.fixture.eventually(timeout: 5.0) { self.stats(key)?.confirmed == true }
        XCTAssertEqual(self.stats(key)?.count, 0)
    }

    /// A new mention the answer counted (its top), whose push is applied after the commit, is not counted again: the
    /// reset learned it as its top.
    func testAMentionPushAfterItsConfirmationIsNotCountedTwice() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 10, count: 2, confirmed: true, answerMessageIds: [])
        }
        self.server.always(getPeerDialogs, { _ in self.dialogs(top: 11, mentions: 3, topIsMention: true) })
        self.show([key])
        self.fixture.eventually { self.stats(key)?.count == 3 }

        // The push of mention 11, applied now.
        self.storeMention(user, 11)

        XCTAssertEqual(self.stats(key)?.count, 3)
        XCTAssertEqual(self.stats(key)?.confirmed, true)
    }

    /// A kill while a confirmation is in flight takes it with the old core; shown after the launch, the key is asked
    /// again and confirmed.
    func testAKillMidConfirmationAsksAgainAfterLaunch() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user)
        self.server.on(getPeerDialogs, .hold)
        self.show([key])
        XCTAssertTrue(self.server.waitForRequest(getPeerDialogs))

        self.server.dropHeld()
        self.stateManager = nil
        self.fixture.releaseStateManager()
        self.makeStateManager()
        self.server.always(getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 2) })
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 2, seq: 10)))
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.show([key])

        self.fixture.eventually(timeout: 5.0) { self.stats(key)?.confirmed == true }
        XCTAssertEqual(self.requests(getPeerDialogs).count, 2)
    }

    /// The host is not settled (`channelWorkSettled(includingTimers: true)`, what the truth session waits on) while a
    /// shown key's ask waits on its arrival timers or its answer.
    func testTheHostIsNotSettledWhileACounterAskWaits() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        self.server.on(getPeerDialogs, .hold)
        self.show([self.key(user)])
        XCTAssertTrue(self.server.waitForRequest(getPeerDialogs))

        let settled = Atomic<Bool>(value: false)
        let disposable = self.stateManager.channelWorkSettled(includingTimers: true).start(next: { _ in
            let _ = settled.swap(true)
        })
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(settled.with { $0 }, "settled while a counter ask was in flight")

        XCTAssertTrue(self.server.release(getPeerDialogs, with: self.dialogs(top: 10, mentions: 2)))
        self.fixture.eventually { settled.with { $0 } }
        disposable.dispose()
    }

    // MARK: - Fills

    /// A jump's fill goes through the machine: the lowest hole asked from its bottom, its members known, its count
    /// confirmed; the jump goes on when the fill ends.
    func testAJumpFillsTheLowestHoleThroughTheMachine() {
        self.launchIdle()
        let channel = self.seedChannel(330, pts: 50, storedMessageId: nil)
        let key = self.key(channel)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 20, count: 2, confirmed: false, answerMessageIds: [])
        }
        self.server.on(getUnreadMentions, .result(Api.messages.Messages.channelMessages(.init(flags: 0, pts: 50, count: 2, offsetIdOffset: nil, messages: [self.channelMention(15), self.channelMention(12)], topics: [], chats: [], users: [StateSyncApi.user(id: 400, firstName: "Author")]))))

        let ended = self.fixture.wait(self.stateManager.fillMessageCounter(key: key, range: 1 ... 20) |> take(1), timeout: 10.0)

        XCTAssertNotNil(ended)
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 2, knownMembers: 2, lowest: 12, confirmed: true))
        XCTAssertEqual(self.requests(getUnreadMentions).count, 1)
    }

    /// A jump's range from before its key's hole grew (plan 4, Task 8's Stage 0 finding): the fill asks the key's lowest
    /// hole as it is at the send, as the old path does, so the page covers it whole. A fill of the jump's range would
    /// leave [31, 32] a hole and take the server's count, which counts a push still in flight on a known id again.
    func testAJumpFillsTheHoleAsItIsAtTheSend() {
        self.launchIdle()
        let channel = self.seedChannel(330, pts: 50, storedMessageId: nil)
        let key = self.key(channel)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 32, count: 2, confirmed: false, answerMessageIds: [])
        }
        self.server.on(getUnreadMentions, .result(Api.messages.Messages.channelMessages(.init(flags: 0, pts: 50, count: 2, offsetIdOffset: nil, messages: [self.channelMention(15), self.channelMention(12)], topics: [], chats: [], users: [StateSyncApi.user(id: 400, firstName: "Author")]))))

        let ended = self.fixture.wait(self.stateManager.fillMessageCounter(key: key, range: 1 ... 30) |> take(1), timeout: 10.0)

        XCTAssertNotNil(ended)
        let sent = self.requests(getUnreadMentions)
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.payload, Api.functions.messages.getUnreadMentions(flags: 0, peer: .inputPeerChannel(.init(channelId: 330, accessHash: 1)), topMsgId: nil, offsetId: 1, addOffset: -100, limit: 100, maxId: 33, minId: 0).1.makeData(), "the fill asked the jump's range, not the hole")
        let holes = self.fixture.transaction { transaction -> [ClosedRange<MessageId.Id>] in
            return transaction.getMessageCounterHoles(key)
        }
        XCTAssertEqual(holes, [])
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 2, knownMembers: 2, lowest: 12, confirmed: true))
    }

    /// The jump on the core path (`_internal_nextUnseenMessage` with the state manager) fills through the machine and
    /// answers the lowest member.
    func testAJumpOnTheCorePathFillsThroughTheMachine() {
        self.launchIdle()
        let channel = self.seedChannel(330, pts: 50, storedMessageId: nil)
        let key = self.key(channel)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 20, count: 2, confirmed: false, answerMessageIds: [])
        }
        self.server.on(getUnreadMentions, .result(Api.messages.Messages.channelMessages(.init(flags: 0, pts: 50, count: 2, offsetIdOffset: nil, messages: [self.channelMention(15), self.channelMention(12)], topics: [], chats: [], users: [StateSyncApi.user(id: 400, firstName: "Author")]))))

        let next = self.fixture.wait(_internal_nextUnseenMessage(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, key: key, stateManager: self.stateManager)
        |> filter { next in
            if case .loading = next {
                return false
            }
            return true
        }
        |> take(1), timeout: 10.0)

        XCTAssertEqual(next, .message(self.messageId(channel, 12)))
        XCTAssertEqual(self.requests(getUnreadMentions).count, 1)
    }

    /// Batch 6: a raced fill is sent again after the account's backoff (200 ms after the first race in a row), as on the
    /// old path: the host delays its send (the machine wants it again at once; the network may answer a request any time
    /// later, so the machine's guarantees hold).
    func testARacedFillIsSentAgainAfterABackoff() {
        self.launchIdle()
        let channel = self.seedChannel(330, pts: 50, storedMessageId: nil)
        let key = self.key(channel)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 20, count: 2, confirmed: false, answerMessageIds: [])
        }
        let page = ScriptedAnswer.result(Api.messages.Messages.channelMessages(.init(flags: 0, pts: 50, count: 2, offsetIdOffset: nil, messages: [self.channelMention(15), self.channelMention(12)], topics: [], chats: [], users: [StateSyncApi.user(id: 400, firstName: "Author")])))
        self.server.on(getUnreadMentions, .hold)
        self.server.always(getUnreadMentions, { _ in page })
        let done = Atomic<Bool>(value: false)
        let disposable = (self.stateManager.fillMessageCounter(key: key, range: 1 ... 20) |> take(1)).start(next: { _ in
            let _ = done.swap(true)
        })
        defer {
            disposable.dispose()
        }
        XCTAssertTrue(self.server.waitForRequest(getUnreadMentions))
        self.fixture.transaction { transaction -> Void in
            transaction.setUnstoredMessageCounterMembership(key, id: 5, isMember: true)
        }
        let released = CFAbsoluteTimeGetCurrent()
        XCTAssertTrue(self.server.release(getUnreadMentions, with: page))

        XCTAssertTrue(self.server.waitForRequest(getUnreadMentions, count: 2))
        XCTAssertGreaterThanOrEqual(CFAbsoluteTimeGetCurrent() - released, 0.15, "sent again at once")
        self.fixture.eventually { done.with { $0 } }
    }

    /// A forum (800) with one topic (3) whose top message (15) mentions the account, scripted for a confirmation of its
    /// chat key and of its topic key; the topics request held until the test releases it.
    private func seedForumWithHeldTopics() -> (chatKey: MessageCounterKey, topicKey: MessageCounterKey, topics: ScriptedAnswer) {
        let forum = StateSyncFixture.channelPeerId(800)
        let channel = StateSyncFixture.makeChannel(id: forum, accessHash: 1, title: "F800", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(channel, state: ChannelState(pts: 50, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: forum)
        let topicMessage = Api.Message.message(.init(flags: (1 << 3) | (1 << 8), flags2: 0, id: 15, fromId: StateSyncApi.peerUser(400), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(800), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: .messageReplyHeader(.init(flags: (1 << 3) | (1 << 4), replyToMsgId: 3, replyToPeerId: nil, replyFrom: nil, replyMedia: nil, replyToTopId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, todoItemId: nil, pollOption: nil, quoteRich: nil)), date: self.baseDate + 15, message: "text", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
        let users = [StateSyncApi.user(id: 400, firstName: "Author")]
        let topics = ScriptedAnswer.result(Api.messages.ForumTopics.forumTopics(.init(flags: 0, topIcons: nil, count: 1, topics: [
            StateSyncApi.forumTopic(id: 3, peer: StateSyncApi.peerChannel(800), title: "three", topMessage: 15, unreadMentionsCount: 1)
        ], messages: [topicMessage], chats: [], users: users, pts: 50)))
        self.server.on("messages.getForumTopicsByID", .hold)
        self.server.always("messages.getForumTopicsByID", { _ in topics })
        self.server.always(getPeerDialogs, { _ in .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(800), topMessage: 15, pts: 50, unreadMentionsCount: 1)],
            messages: [topicMessage],
            users: users,
            state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10)
        )) })
        self.server.always("channels.getMessages", { _ in .result(Api.messages.Messages.channelMessages(.init(flags: 0, pts: 50, count: 0, offsetIdOffset: nil, messages: [], topics: [], chats: [], users: []))) })
        return (self.key(forum), MessageCounterKey(peerId: forum, threadId: 3, kind: .mention), topics)
    }

    /// Batch 6: a forum's chat confirmation waits while a confirmation of its topics runs, as the old registry asks
    /// topics before chats: a topic's answer stores its top message, which inside the chat key's hole would unconfirm a
    /// chat key confirmed just before it, and the chat would be asked again.
    func testAForumsChatConfirmationWaitsForItsTopics() {
        self.launchIdle()
        let (chatKey, topicKey, topics) = self.seedForumWithHeldTopics()

        self.show([chatKey, topicKey])
        XCTAssertTrue(self.server.waitForRequest("messages.getForumTopicsByID"))
        Thread.sleep(forTimeInterval: 0.5)

        XCTAssertEqual(self.requests(getPeerDialogs).count, 0, "the chat asked beside its topics")
        XCTAssertTrue(self.server.release("messages.getForumTopicsByID", with: topics))
        self.fixture.eventually { self.stats(chatKey)?.confirmed == true && self.stats(topicKey)?.confirmed == true }
    }

    /// Batch 6: the held chat confirmation goes out when its forum's topic confirmation fails transiently (which the
    /// machine backs off with no commit), not only at a commit: with the topics failing every time, the chat is still
    /// asked and confirmed.
    func testAHeldChatConfirmationGoesOutWhenItsTopicsFailTransiently() {
        self.launchIdle()
        let (chatKey, topicKey, _) = self.seedForumWithHeldTopics()
        self.server.always("messages.getForumTopicsByID", { _ in .error(code: 500, text: "INTERNAL") })

        self.show([chatKey, topicKey])
        XCTAssertTrue(self.server.waitForRequest("messages.getForumTopicsByID"))
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(self.requests(getPeerDialogs).count, 0, "the chat asked beside its topics")
        XCTAssertTrue(self.server.release("messages.getForumTopicsByID", with: .error(code: 500, text: "INTERNAL")))

        XCTAssertTrue(self.server.waitForRequest(getPeerDialogs), "the chat held after its topics failed")
        self.fixture.eventually { self.stats(chatKey)?.confirmed == true }
        XCTAssertNotEqual(self.stats(topicKey)?.confirmed, true)
    }

    // MARK: - Read-alls

    private func startLoop<T>(_ signal: Signal<T, NoError>) {
        let disposable = signal.start()
        self.addTeardownBlock {
            disposable.dispose()
        }
    }

    private func startMentionsReadAllLoop() {
        self.startLoop(managedSynchronizeMarkAllUnseenPersonalMessagesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: self.stateManager))
    }

    private func queuedReadAlls(_ peerId: PeerId) -> Int {
        return self.fixture.transaction { transaction -> Int in
            var count = 0
            transaction.operationLogEnumerateEntries(peerId: peerId, tag: OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages, { _ in
                count += 1
                return true
            })
            return count
        } ?? 0
    }

    private func affectedHistory(offset: Int32 = 0) -> ScriptedAnswer {
        return .result(Api.messages.AffectedHistory.affectedHistory(.init(pts: 100, ptsCount: 0, offset: offset)))
    }

    /// A chat whose key counted 3 (mention 9 stored), read all here: zero, unconfirmed, the read-all queued.
    private func chatReadAll() -> PeerId {
        let user = self.seedUserChat(200)
        self.storeMention(user, 9)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(self.key(user), holeUpperBound: 10, count: 3, confirmed: true, answerMessageIds: [9])
            let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: user, threadId: nil)
        }
        return user
    }

    /// A stored read-all goes out once; its acknowledgement removes it from the log and confirms the zeroed key.
    func testAReadAllIsSentOnceAndConfirmsOnAcknowledgement() {
        self.launchIdle()
        let user = self.chatReadAll()
        self.server.always(readMentions, { _ in self.affectedHistory() })

        self.startMentionsReadAllLoop()

        self.fixture.eventually { self.queuedReadAlls(user) == 0 }
        self.fixture.eventually { self.stats(self.key(user))?.confirmed == true }
        XCTAssertEqual(self.stats(self.key(user)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(self.requests(readMentions).count, 1)
    }

    /// An answer saying the server has more to read (`offset` not 0) sends the read-all again; the last one acknowledges.
    func testAReadAllWithMoreIsSentAgain() {
        self.launchIdle()
        let user = self.chatReadAll()
        self.server.on(readMentions, self.affectedHistory(offset: 5))
        self.server.always(readMentions, { _ in self.affectedHistory() })

        self.startMentionsReadAllLoop()

        self.fixture.eventually { self.queuedReadAlls(user) == 0 }
        self.fixture.eventually { self.stats(self.key(user))?.confirmed == true }
        XCTAssertEqual(self.requests(readMentions).count, 2)
    }

    /// A read-all stored while one of the key is in flight is sent after that one ends, not beside it; acknowledged,
    /// it confirms the key (the first one's acknowledgement leaves the key to it).
    func testANewerReadAllDuringOneInFlightIsSentAfterIt() {
        self.launchIdle()
        let user = self.chatReadAll()
        self.server.on(readMentions, .hold)
        self.server.always(readMentions, { _ in self.affectedHistory() })
        self.startMentionsReadAllLoop()
        XCTAssertTrue(self.server.waitForRequest(readMentions))

        // A new mention, then read all again: the newer read-all replaces the queued one.
        self.storeMention(user, 12)
        self.fixture.transaction { transaction -> Void in
            let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: user, threadId: nil)
        }
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(self.requests(readMentions).count, 1, "a newer read-all went out beside the one in flight")

        XCTAssertTrue(self.server.release(readMentions, with: self.affectedHistory()))
        self.fixture.eventually { self.requests(readMentions).count == 2 }
        self.fixture.eventually { self.queuedReadAlls(user) == 0 }
        self.fixture.eventually { self.stats(self.key(user))?.confirmed == true }
        XCTAssertEqual(self.stats(self.key(user))?.count, 0)
    }

    /// A confirmation answered while a read-all is in flight (the server still counting what was read) keeps the key
    /// at zero, unconfirmed; once the read-all is acknowledged the key ends confirmed at zero.
    func testAConfirmationDuringAReadAllKeepsZero() {
        self.launchIdle()
        let user = self.chatReadAll()
        let key = self.key(user)
        self.server.on(readMentions, .hold)
        self.server.always(readMentions, { _ in self.affectedHistory() })
        self.server.always(getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 3) })
        self.startMentionsReadAllLoop()
        XCTAssertTrue(self.server.waitForRequest(readMentions))

        self.show([key])
        XCTAssertTrue(self.server.waitForRequest(getPeerDialogs))
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: false))

        self.server.always(getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 0) })
        XCTAssertTrue(self.server.release(readMentions, with: self.affectedHistory()))

        self.fixture.eventually(timeout: 5.0) { self.stats(key)?.confirmed == true }
        XCTAssertEqual(self.stats(key)?.count, 0)
        XCTAssertEqual(self.queuedReadAlls(user), 0)
    }

    /// A definite answer ends the read-all: it leaves the log (its key no longer guarded), sent once, the key left
    /// unconfirmed for a confirmation to settle.
    func testADefiniteAnswerEndsTheReadAll() {
        self.launchIdle()
        let user = self.chatReadAll()
        self.server.always(readMentions, { _ in .error(code: 400, text: "PEER_ID_INVALID") })

        self.startMentionsReadAllLoop()

        self.fixture.eventually { self.queuedReadAlls(user) == 0 }
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(self.requests(readMentions).count, 1)
        XCTAssertEqual(self.stats(self.key(user))?.confirmed, false)
    }

    private func channelMention(_ id: Int32) -> Api.Message {
        let flags: Int32 = (1 << 4) | (1 << 5) | (1 << 8)
        return .message(.init(flags: flags, flags2: 0, id: id, fromId: StateSyncApi.peerUser(400), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(330), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: self.baseDate + id, message: "mention", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }
}
