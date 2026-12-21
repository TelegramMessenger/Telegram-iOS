import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Confirming the counter keys on screen (`MessageCounterConfirmations`, the registry `AccountViewTracker` forwards the
/// UI's keys to; the spec's "Confirmation of what is on screen"): a key that comes on screen is asked once, zero counts
/// too, by `messages.getPeerDialogs` for chats and `messages.getForumTopicsByID` for topics, and the answer is written as
/// a page; a key that stays on screen is not asked again; an answer that raced a change of the key is asked again.
final class MessageCounterConfirmationTests: StateSyncTestCase {
    private let getPeerDialogs = "messages.getPeerDialogs"
    private let getForumTopicsByID = "messages.getForumTopicsByID"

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

    /// Held for the test, as the view tracker holds it: released, it cancels its requests.
    private var confirmations: MessageCounterConfirmations?

    private func makeConfirmations() -> MessageCounterConfirmations {
        let confirmations = MessageCounterConfirmations(queue: Queue(name: "MessageCounterConfirmationTests"), postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId)
        self.confirmations = confirmations
        // Teardown blocks run before the fixture closes the Postbox, which must not be held then.
        self.addTeardownBlock {
            self.confirmations = nil
        }
        return confirmations
    }

    private func requests(_ name: String) -> [ScriptedRequest] {
        return self.server.requests.filter { $0.name == name }
    }

    private func dialogs(top: Int32, mentions: Int32) -> ScriptedAnswer {
        return .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: top, unreadMentionsCount: mentions)],
            messages: [self.incomingMessage(top, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")],
            state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10)
        ))
    }

    /// An incoming unseen mention `id` of the chat with `peerId`.
    private func storeMention(_ peerId: PeerId, _ id: Int32) {
        let message = StoreMessage(id: self.messageId(peerId, id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate - 100 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "mention", attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
    }

    /// A chat key no answer has set comes on screen: one `getPeerDialogs` for its chat, whose count sets it, confirmed,
    /// under one hole up to the dialog's top.
    /// Batch 6: a chat key the request half cannot address (no stored peer) ends, as a definite error's keys do, so
    /// neither path asks it again until it comes on screen again (the core path asked it once and never again, the old
    /// path again on every backoff step).
    func testAChatKeyItCannotAddressEnds() {
        let key = MessageCounterKey(peerId: StateSyncFixture.userPeerId(4040), threadId: nil, kind: .mention)

        let result = self.fixture.wait(requestMessageCounterConfirmation(postbox: self.fixture.postbox, network: self.network, keys: [key], mode: .once)) ?? nil

        guard case let .answered(answers, ended)? = result else {
            XCTFail("no answer")
            return
        }
        XCTAssertTrue(answers.isEmpty)
        XCTAssertEqual(ended, [key])
    }

    /// Batch 6: topic keys of a channel that is no forum (a monoforum's are not asked either) end too.
    func testTopicKeysItCannotAddressEnd() {
        let channel = self.seedChannel(7070, pts: 50, storedMessageId: nil)
        let key = MessageCounterKey(peerId: channel, threadId: 3, kind: .mention)

        let result = self.fixture.wait(requestMessageCounterConfirmation(postbox: self.fixture.postbox, network: self.network, keys: [key], mode: .once)) ?? nil

        guard case let .answered(answers, ended)? = result else {
            XCTFail("no answer")
            return
        }
        XCTAssertTrue(answers.isEmpty)
        XCTAssertEqual(ended, [key])
    }

    func testAKeyComingOnScreenIsConfirmed() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        self.server.always(self.getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 2) })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [self.key(user, .mention)])

        self.fixture.eventually { self.stats(self.key(user, .mention)) != nil }
        XCTAssertEqual(self.stats(self.key(user, .mention)), MessageCounterStats(count: 2, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.requests(self.getPeerDialogs).first?.payload, Api.functions.messages.getPeerDialogs(peers: [.inputDialogPeer(.init(peer: .inputPeerUser(.init(userId: 200, accessHash: 1))))]).1.makeData())
    }

    /// A key on screen in two contexts, updated again, is asked once; off every screen and back, it is asked again.
    func testAKeyStayingOnScreenIsNotAskedAgain() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        self.server.always(self.getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 2) })
        let confirmations = self.makeConfirmations()
        let key = self.key(user, .mention)

        confirmations.update(context: 1, keys: [key])
        confirmations.update(context: 2, keys: [key])
        confirmations.update(context: 1, keys: [key])
        self.fixture.eventually { self.stats(key)?.confirmed == true }
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(self.requests(self.getPeerDialogs).count, 1)

        confirmations.update(context: 1, keys: [])
        confirmations.update(context: 2, keys: [])
        confirmations.update(context: 1, keys: [key])
        self.fixture.eventually { self.requests(self.getPeerDialogs).count == 2 }
    }

    /// Final review (plan 2b), Important 4: a key that leaves the screen before it settles (a fling past its row) is not
    /// asked.
    func testAKeyPassingThroughTheScreenIsNotAsked() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        self.server.always(self.getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 2) })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [self.key(user, .mention)])
        confirmations.update(context: 1, keys: [])
        Thread.sleep(forTimeInterval: 1.0)

        XCTAssertEqual(self.requests(self.getPeerDialogs).count, 0)
        XCTAssertNil(self.stats(self.key(user, .mention)))
    }

    /// Keys that come on screen one after another while the list moves are asked together, in one request.
    func testKeysArrivingTogetherAreAskedInOneRequest() {
        self.launchIdle()
        let first = self.seedUserChat(200)
        let second = self.seedUserChat(201)
        self.server.always(self.getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 2) })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [self.key(first, .mention)])
        confirmations.update(context: 1, keys: [self.key(first, .mention), self.key(second, .mention)])
        self.fixture.eventually { self.stats(self.key(first, .mention)) != nil && self.stats(self.key(second, .mention)) != nil }
        Thread.sleep(forTimeInterval: 0.3)

        XCTAssertEqual(self.requests(self.getPeerDialogs).count, 1)
    }

    /// A zero count is confirmed too.
    func testAZeroCountIsConfirmedToo() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user, .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 10, count: 0, confirmed: false, answerMessageIds: [])
        }
        self.server.always(self.getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 0) })

        let confirmations = self.makeConfirmations()
        confirmations.update(context: 1, keys: [key])

        self.fixture.eventually { self.stats(key)?.confirmed == true }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
    }

    /// A mention that arrives while the confirmation is in flight moved the key: the answer is not written, and the key is
    /// asked again.
    func testARacedConfirmationIsAskedAgain() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user, .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 10, count: 1, confirmed: false, answerMessageIds: [])
        }
        self.server.on(self.getPeerDialogs, .hold)
        self.server.always(self.getPeerDialogs, { _ in self.dialogs(top: 12, mentions: 2) })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [key])
        XCTAssertTrue(self.server.waitForRequest(self.getPeerDialogs))
        self.storeMention(user, 12)
        XCTAssertTrue(self.server.release(self.getPeerDialogs, with: self.dialogs(top: 10, mentions: 1)))

        self.fixture.eventually { self.requests(self.getPeerDialogs).count == 2 }
        self.fixture.eventually { self.stats(key)?.confirmed == true }
        XCTAssertEqual(self.stats(key)?.count, 2)
    }

    /// A delete of an id the store does not hold, inside a hole of a key whose count is its known members, changes no
    /// stats but races an answer taken before it: the answer counted the id, so the key is asked again (taken, the
    /// answer would leave it confirmed one above the server).
    func testAConfirmationRacedByADeleteOfAnUnknownIdIsAskedAgain() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user, .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 10, count: 1, confirmed: false, answerMessageIds: [])
            transaction.setUnstoredMessageCounterMembership(key, id: 9, isMember: true)
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 9, confirmed: false))
        self.server.on(self.getPeerDialogs, .hold)
        self.server.always(self.getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 1) })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [key])
        XCTAssertTrue(self.server.waitForRequest(self.getPeerDialogs))
        let deleted = self.messageId(user, 5)
        self.fixture.transaction { transaction -> Void in
            transaction.deleteMessages([deleted], forEachMedia: nil)
        }
        XCTAssertTrue(self.server.release(self.getPeerDialogs, with: self.dialogs(top: 10, mentions: 2)))

        self.fixture.eventually { self.requests(self.getPeerDialogs).count == 2 }
        self.fixture.eventually { self.stats(key)?.confirmed == true }
        XCTAssertEqual(self.stats(key)?.count, 1)
    }

    /// Batch 7: an equal-count confirmation, then a member learned inside the hole it already counted (the counters
    /// world's `equalThenPush*`): the key counts 2 over its hole; the server answers 2, so the confirmation only
    /// confirms; a mention stored after it inside the hole is learned as a member without counting again (2, not 3) and
    /// unconfirms the key, which is asked again and confirms 2.
    func testAMemberLearnedInsideTheHoleAfterAnEqualCountConfirmationCountsOnce() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user, .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 30, count: 2, confirmed: false, answerMessageIds: [])
        }
        self.server.always(self.getPeerDialogs, { _ in self.dialogs(top: 30, mentions: 2) })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [key])
        self.fixture.eventually { self.stats(key)?.confirmed == true }
        XCTAssertEqual(self.stats(key)?.count, 2)
        XCTAssertEqual(self.stats(key)?.knownMembers, 0)
        let asked = self.requests(self.getPeerDialogs).count

        self.storeMention(user, 25)

        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 2, knownMembers: 1, lowest: 25, confirmed: false))
        self.fixture.eventually { self.requests(self.getPeerDialogs).count > asked && self.stats(key)?.confirmed == true }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 2, knownMembers: 1, lowest: 25, confirmed: true))
    }

    /// A confirming write of a key that counts nothing drops the holes (their ids become known non-members, so a later
    /// delete of one changes nothing): it races an answer taken before it, which takes nothing (taken, the answer's count
    /// would stand over a delete the key has already applied). Plan 5: a count at known members learned at other times
    /// keeps the holes; only a count of nothing drops them.
    func testAnAnswerTakenBeforeAConfirmingWriteThatDropsTheHolesIsRaced() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user, .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 10, count: 1, confirmed: false, answerMessageIds: [])
            transaction.setUnstoredMessageCounterMembership(key, id: 9, isMember: true)
            transaction.setUnstoredMessageCounterMembership(key, id: 9, isMember: false)
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: false))
        self.server.on(self.getPeerDialogs, .hold)
        self.server.always(self.getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 0) })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [key])
        XCTAssertTrue(self.server.waitForRequest(self.getPeerDialogs))
        self.fixture.transaction { transaction -> Void in
            transaction.setMessageCounterConfirmed(key, confirmed: true)
        }
        XCTAssertEqual(self.fixture.transaction { transaction in transaction.getMessageCounterHoles(key) }, [])
        XCTAssertTrue(self.server.release(self.getPeerDialogs, with: self.dialogs(top: 10, mentions: 1)))
        Thread.sleep(forTimeInterval: 0.5)

        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true),
            "the answer predates the confirming write: it takes nothing")
    }

    /// A chat the answer lists no dialog for (every message deleted) has nothing unseen: its key is confirmed at 0, no
    /// hole (the truth server's seed 84 on the old path: it stayed unconfirmed for ever).
    func testAChatWithoutADialogIsConfirmedEmpty() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user, .reaction)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 10, count: 1, confirmed: false, answerMessageIds: [])
        }
        self.server.always(self.getPeerDialogs, { _ in .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10))) })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [key])

        self.fixture.eventually { self.stats(key)?.confirmed == true }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.fixture.transaction { $0.getMessageCounterHoles(key) } ?? [ 0 ... 0 ], [])
    }

    /// A forum's topic keys are confirmed before its chat key: a topic's answer stores its top message, which inside the
    /// chat key's hole unconfirmed the chat key confirmed just before (the truth server's old-path seeds 52, 83, …); the
    /// chat's own top is its topic's top, which the topic's answer has stored by then.
    func testAForumsTopicsAreConfirmedBeforeItsChat() {
        self.launchIdle()
        let forum = StateSyncFixture.channelPeerId(800)
        let channel = StateSyncFixture.makeChannel(id: forum, accessHash: 1, title: "F800", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(channel, state: ChannelState(pts: 50, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: forum)
        let chatKey = self.key(forum, .mention)
        let topic3 = self.key(forum, 3, .mention)
        let topic5 = self.key(forum, 5, .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(chatKey, holeUpperBound: 20, count: 2, confirmed: false, answerMessageIds: [])
            transaction.resetMessageCounter(topic3, holeUpperBound: 20, count: 1, confirmed: false, answerMessageIds: [])
            transaction.resetMessageCounter(topic5, holeUpperBound: 20, count: 1, confirmed: false, answerMessageIds: [])
        }
        let topicMessage: (Int32, Int32) -> Api.Message = { id, topic in
            return .message(.init(flags: (1 << 3) | (1 << 8), flags2: 0, id: id, fromId: StateSyncApi.peerUser(400), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(800), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: .messageReplyHeader(.init(flags: (1 << 3) | (1 << 4), replyToMsgId: topic, replyToPeerId: nil, replyFrom: nil, replyMedia: nil, replyToTopId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, todoItemId: nil, pollOption: nil, quoteRich: nil)), date: self.baseDate + id, message: "text", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
        }
        let users = [StateSyncApi.user(id: 400, firstName: "Author")]
        self.server.always(self.getForumTopicsByID, { _ in .result(Api.messages.ForumTopics.forumTopics(.init(flags: 0, topIcons: nil, count: 2, topics: [
            StateSyncApi.forumTopic(id: 3, peer: StateSyncApi.peerChannel(800), title: "three", topMessage: 15, unreadMentionsCount: 1),
            StateSyncApi.forumTopic(id: 5, peer: StateSyncApi.peerChannel(800), title: "five", topMessage: 20, unreadMentionsCount: 1)
        ], messages: [topicMessage(15, 3), topicMessage(20, 5)], chats: [], users: users, pts: 50))) })
        self.server.always(self.getPeerDialogs, { _ in .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(800), topMessage: 20, pts: 50, unreadMentionsCount: 2)],
            messages: [topicMessage(20, 5)],
            users: users,
            state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10)
        )) })
        // The topic messages' reply target is their topic root, asked as a history fill asks it (not found here).
        self.server.always("channels.getMessages", { _ in .result(Api.messages.Messages.channelMessages(.init(flags: 0, pts: 50, count: 0, offsetIdOffset: nil, messages: [], topics: [], chats: [], users: []))) })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [chatKey, topic3, topic5])

        self.fixture.eventually { self.stats(chatKey)?.confirmed == true && self.stats(topic3)?.confirmed == true && self.stats(topic5)?.confirmed == true }
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(self.stats(chatKey)?.confirmed, true, "a topic's answer unconfirmed the chat")
        XCTAssertEqual(self.stats(topic3)?.confirmed, true)
        XCTAssertEqual(self.stats(topic5)?.confirmed, true)
    }

    // MARK: - A channel's answer ahead of the store (confirmed means exact, D5)

    /// A channel whose stored state is at `pts`, with a key knowing member 15 and counting it.
    private func seedChannelKnowing15(_ id: Int64, pts: Int32) -> MessageCounterKey {
        let peerId = StateSyncFixture.channelPeerId(id)
        let channel = StateSyncFixture.makeChannel(id: peerId, accessHash: 1, title: "C\(id)", isBroadcast: true)
        self.fixture.seedChannel(channel, state: ChannelState(pts: pts, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: peerId)
        let key = self.key(peerId, .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 0, count: 0, confirmed: false, answerMessageIds: [])
            transaction.setUnstoredMessageCounterMembership(key, id: 15, isMember: true)
        }
        return key
    }

    private func channelDialogs(_ id: Int64, top: Int32, pts: Int32, mentions: Int32) -> ScriptedAnswer {
        return .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(id), topMessage: top, pts: pts, unreadMentionsCount: mentions)],
            messages: [StateSyncApi.channelPost(id: top, channelId: id, date: self.baseDate + top)],
            chats: [StateSyncApi.broadcastChannel(id: id)],
            state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10)
        ))
    }

    /// A channel's answer at pts 55 while the store is at 50 counts updates 51...55 the client has not applied yet. It is
    /// written as any other (an equal count confirms and keeps what the key knew), and noted: a change of the key before
    /// the store reaches 55 comes from one of those updates, which the answer already counted (or from an update without
    /// a pts of unknown age), so the key is forgotten then, not confirmed at a count off by it (confirmed means exact,
    /// D5). A store that never catches up (a channel nobody polls) keeps the confirmation.
    func testAChannelConfirmationAheadOfTheStoreForgetsOnAnOlderChange() {
        self.launchIdle()
        let key = self.seedChannelKnowing15(801, pts: 50)
        self.server.always(self.getPeerDialogs, { _ in self.channelDialogs(801, top: 20, pts: 55, mentions: 1) })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [key])

        self.fixture.eventually { self.stats(key)?.confirmed == true }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 15, confirmed: true))

        self.server.push(StateSyncApi.updates([
            .updateDeleteChannelMessages(.init(channelId: 801, messages: [15], pts: 51, ptsCount: 1))
        ], chats: [StateSyncApi.broadcastChannel(id: 801)], date: self.baseDate + 30, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.fixture.channelState(key.peerId)?.pts, 51, "the deletion was not applied")
        XCTAssertEqual(self.stats(key)?.confirmed, false, "a change before the store caught up with the answer left the key confirmed")
        XCTAssertEqual(self.stats(key)?.knownMembers, 0)
    }

    /// A channel's answer at the store's pts confirms an equal key and keeps what it knew.
    func testAChannelConfirmationAtTheStoresPtsKeepsWhatItKnows() {
        self.launchIdle()
        let key = self.seedChannelKnowing15(802, pts: 50)
        self.server.always(self.getPeerDialogs, { _ in self.channelDialogs(802, top: 20, pts: 50, mentions: 1) })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [key])

        self.fixture.eventually { self.stats(key)?.confirmed == true }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 15, confirmed: true))
    }

    // MARK: - Asked again

    /// A confirmed key on screen that becomes unconfirmed (a mention learned inside its hole) is asked again.
    func testAKeyThatBecomesUnconfirmedOnScreenIsAskedAgain() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user, .mention)
        self.server.always(self.getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 2) })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [key])
        self.fixture.eventually { self.stats(key)?.confirmed == true }
        XCTAssertEqual(self.requests(self.getPeerDialogs).count, 1)

        self.storeMention(user, 5)
        XCTAssertEqual(self.stats(key)?.confirmed, false)
        self.fixture.eventually { self.requests(self.getPeerDialogs).count == 2 }
        self.fixture.eventually { self.stats(key)?.confirmed == true }
    }

    /// A key that becomes unconfirmed again each time it is confirmed is asked after 1, 2, 4… s, not each time: within
    /// 3.5 s on screen, three times (on screen, +1 s, +3 s); a fixed 1 s would be four.
    func testReAsksBackOff() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user, .mention)
        self.server.always(self.getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 2) })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [key])
        let start = Date()
        var unconfirmed = 0
        while Date().timeIntervalSince(start) < 3.5 {
            if self.stats(key)?.confirmed == true {
                self.fixture.transaction { transaction -> Void in
                    transaction.setMessageCounterConfirmed(key, confirmed: false)
                }
                unconfirmed += 1
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertGreaterThanOrEqual(unconfirmed, 2, "asked again at all")
        XCTAssertLessThanOrEqual(self.requests(self.getPeerDialogs).count, 3)
    }

    /// An answer that comes while a read of the key is pending leaves it unconfirmed (the writer's guard); once the read
    /// is acknowledged, the key still on screen is asked again and confirmed.
    func testAPendingReadIsConfirmedOnceAcknowledged() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user, .mention)
        self.storeMention(user, 9)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 10, count: 2, confirmed: false, answerMessageIds: [])
            transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: self.messageId(user, 9), action: ConsumePersonalMessageAction())
        }
        self.server.always(self.getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 1) })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [key])
        self.fixture.eventually { self.requests(self.getPeerDialogs).count == 1 }
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(self.stats(key)?.confirmed, false)

        self.fixture.transaction { transaction -> Void in
            transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: self.messageId(user, 9), action: nil)
        }
        self.fixture.eventually { self.stats(key)?.confirmed == true }
        XCTAssertEqual(self.stats(key)?.count, 1)
    }

    /// A batch answered with a definite error is asked again in halves: of two chats, the good one is confirmed alone;
    /// the other's own definite error ends its key (on screen and unconfirmed, it is not asked again).
    func testADefiniteErrorSplitsTheBatch() {
        self.launchIdle()
        let good = self.seedUserChat(200)
        let bad = self.seedUserChat(300)
        let goodKey = self.key(good, .mention)
        let badKey = self.key(bad, .mention)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(badKey, holeUpperBound: 10, count: 1, confirmed: false, answerMessageIds: [])
        }
        let goodAlone = Api.functions.messages.getPeerDialogs(peers: [.inputDialogPeer(.init(peer: .inputPeerUser(.init(userId: 200, accessHash: 1))))]).1.makeData()
        self.server.always(self.getPeerDialogs, { request in
            if request.payload == goodAlone {
                return self.dialogs(top: 10, mentions: 2)
            }
            return .error(code: 400, text: "PEER_ID_INVALID")
        })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [goodKey, badKey])

        self.fixture.eventually { self.stats(goodKey)?.confirmed == true }
        self.fixture.eventually { self.requests(self.getPeerDialogs).count == 3 }
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(self.requests(self.getPeerDialogs).count, 3, "the bad chat's definite error ends its key")
        XCTAssertEqual(self.stats(badKey)?.confirmed, false)
    }

    /// A confirmation's top message of a topic not stored resolves the topic before it is stored, as a history fill's
    /// does: `getForumTopicsByID`, the topic info stored with it.
    func testAConfirmationResolvesItsTopMessagesTopic() {
        self.launchIdle()
        let forum = StateSyncFixture.channelPeerId(800)
        let channel = StateSyncFixture.makeChannel(id: forum, accessHash: 1, title: "F800", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(channel, state: ChannelState(pts: 50, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: forum)
        let chatKey = self.key(forum, .mention)
        let topicMessage: Api.Message = .message(.init(flags: (1 << 3) | (1 << 8), flags2: 0, id: 20, fromId: StateSyncApi.peerUser(400), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(800), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: .messageReplyHeader(.init(flags: (1 << 3) | (1 << 4), replyToMsgId: 5, replyToPeerId: nil, replyFrom: nil, replyMedia: nil, replyToTopId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, todoItemId: nil, pollOption: nil, quoteRich: nil)), date: self.baseDate + 20, message: "text", transcriptionTimestamps: nil, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
        let users = [StateSyncApi.user(id: 400, firstName: "Author")]
        self.server.always(self.getPeerDialogs, { _ in .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(800), topMessage: 20, pts: 50, unreadMentionsCount: 0)],
            messages: [topicMessage],
            users: users,
            state: StateSyncApi.state(pts: 100, date: self.baseDate, seq: 10)
        )) })
        self.server.always(self.getForumTopicsByID, { _ in .result(Api.messages.ForumTopics.forumTopics(.init(flags: 0, topIcons: nil, count: 1, topics: [
            StateSyncApi.forumTopic(id: 5, peer: StateSyncApi.peerChannel(800), title: "five", topMessage: 20)
        ], messages: [topicMessage], chats: [], users: users, pts: 50))) })
        // The topic messages' reply target is their topic root, asked as a history fill asks it (not found here).
        self.server.always("channels.getMessages", { _ in .result(Api.messages.Messages.channelMessages(.init(flags: 0, pts: 50, count: 0, offsetIdOffset: nil, messages: [], topics: [], chats: [], users: []))) })
        let confirmations = self.makeConfirmations()

        confirmations.update(context: 1, keys: [chatKey])

        self.fixture.eventually { self.stats(chatKey)?.confirmed == true }
        XCTAssertEqual(self.requests(self.getForumTopicsByID).count, 1)
        XCTAssertNotNil(self.fixture.message(self.messageId(forum, 20)))
        XCTAssertNotNil(self.fixture.transaction { $0.getMessageHistoryThreadInfo(peerId: forum, threadId: 5) } ?? nil, "the topic info is stored with its message")
    }

    /// Topic keys are asked by topic, one `getForumTopicsByID` per forum.
    func testTopicKeysAreConfirmedByTopic() {
        self.launchIdle()
        let forum = StateSyncFixture.channelPeerId(800)
        let channel = StateSyncFixture.makeChannel(id: forum, accessHash: 1, title: "F800", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(channel, state: ChannelState(pts: 50, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: forum)
        let answer = StateSyncApi.forumTopics(pts: 50, [
            StateSyncApi.forumTopic(id: 3, peer: StateSyncApi.peerChannel(800), title: "three", topMessage: 12, unreadMentionsCount: 2),
            StateSyncApi.forumTopic(id: 5, peer: StateSyncApi.peerChannel(800), title: "five", topMessage: 14)
        ])
        self.server.always(self.getForumTopicsByID, { _ in .result(answer) })

        let confirmations = self.makeConfirmations()
        confirmations.update(context: 1, keys: [self.key(forum, 3, .mention), self.key(forum, 5, .mention)])

        self.fixture.eventually { self.stats(self.key(forum, 5, .mention)) != nil && self.stats(self.key(forum, 3, .mention)) != nil }
        XCTAssertEqual(self.stats(self.key(forum, 3, .mention)), MessageCounterStats(count: 2, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.stats(self.key(forum, 5, .mention)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.requests(self.getForumTopicsByID).count, 1)
        XCTAssertEqual(self.requests(self.getPeerDialogs).count, 0)
    }

    /// Plan 3: the keys on screen go to the counters machine on the core path, to the registry on the old one.
    func testShownKeysGoWhereThePathAsks() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        self.server.always(self.getPeerDialogs, { _ in self.dialogs(top: 10, mentions: 2) })
        var registryCalls = 0
        routeVisibleMessageCounters(stateManager: self.stateManager, context: 1, keys: [self.key(user, .mention)], registry: { _, _ in
            registryCalls += 1
        })
        if self.stateManager.usesLeanSyncCore {
            self.fixture.eventually { self.stats(self.key(user, .mention))?.confirmed == true }
            XCTAssertEqual(registryCalls, 0)
        } else {
            XCTAssertEqual(registryCalls, 1)
        }
    }

    /// Plan 3 (a race the counters world found): an answer the server gave before it had a read made here, written after
    /// the read's acknowledgement (which ends the pending-read guard), takes nothing: the acknowledgement moved the key's
    /// version. Before, the stale count reset the key, confirmed.
    func testAnAnswerTakenBeforeAReadsAcknowledgementIsRaced() {
        self.launchIdle()
        let user = self.seedUserChat(200)
        let key = self.key(user, .mention)
        self.storeMention(user, 9)
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 10, count: 1, confirmed: true, answerMessageIds: [9])
        }
        self.fixture.transaction { transaction -> Void in
            markMentionsSeenInteractively(transaction: transaction, ids: [self.messageId(user, 9)])
        }
        XCTAssertEqual(self.stats(key)?.count, 0)
        let confirmations = self.makeConfirmations()

        // Held: the server answers it after the read below.
        confirmations.update(context: 1, keys: [key])
        self.fixture.eventually { self.requests(self.getPeerDialogs).count == 1 }
        self.fixture.transaction { transaction -> Void in
            acknowledgeMessageCounterRead(transaction: transaction, id: self.messageId(user, 9))
            transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: self.messageId(user, 9), action: nil)
        }
        XCTAssertTrue(self.server.release(self.getPeerDialogs, with: self.dialogs(top: 10, mentions: 1)))
        Thread.sleep(forTimeInterval: 0.5)

        XCTAssertEqual(self.stats(key)?.count, 0, "the answer predates the read: it takes nothing")
    }
}
