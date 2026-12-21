import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Updates that name messages move the counter index (the spec's "Updates"). A stored message moves through its own
/// update (Postbox's hooks); one that is not stored moves by id, in its chat's key and its topic's: a channel's read of
/// contents clears all three kinds (the owner: a read of contents clears reactions and votes too), a reaction update
/// sets the reaction kind, a poll update the vote kind (min results say nothing). An account read of contents names
/// no chat, so its unstored ids are dropped (the owner). Both targets share the interpretation and the replay.
final class MessageCounterEventsTests: StateSyncTestCase {
    private let channelId: Int64 = 330
    private let reactorId: Int64 = 400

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

    /// A key an answer set to `count` under one hole up to 20, whose fill then listed `members`: no hole, every member
    /// known, confirmed.
    private func seedKnownMembers(_ key: MessageCounterKey, _ members: [Int32]) {
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 20, count: Int32(members.count), confirmed: true, answerMessageIds: [])
            transaction.fillMessageCounterHole(key, range: 1 ... 20, memberIds: members, count: Int32(members.count))
        }
    }

    /// Answers the channel requests a test held, after its assertions, so that nothing keeps the Postbox.
    private func answerHeldChannelRequests() {
        while self.server.release(Name.getChannelDifference, with: .result(StateSyncApi.channelDifferenceEmpty(pts: 50))) {
        }
        while self.server.release(Name.getPeerDialogs, with: .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)))) {
        }
        self.server.flush()
    }

    private func push(_ updates: [Api.Update], users: [Api.User] = []) {
        self.server.push(StateSyncApi.updates(updates, users: users, date: self.baseDate + 10, seq: 0))
        self.drainOperationQueue()
    }

    private func seedForum(_ id: Int64) -> PeerId {
        let peerId = StateSyncFixture.channelPeerId(id)
        let channel = StateSyncFixture.makeChannel(id: peerId, accessHash: 1, title: "F\(id)", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(channel, state: ChannelState(pts: 50, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: peerId)
        return peerId
    }

    // MARK: - Wire shapes

    /// `updateChannelReadMessagesContents#25f324f7`: `top_msg_id` flags.0.
    private func channelReadContents(channelId: Int64, topMsgId: Int32? = nil, _ messages: [Int32]) -> Api.Update {
        return .updateChannelReadMessagesContents(.init(flags: topMsgId != nil ? (1 << 0) : 0, channelId: channelId, topMsgId: topMsgId, savedPeerId: nil, messages: messages))
    }

    /// `updateMessageReactions#1e297bfa` with one 👍 by `reactorId`, `unread` (flags.1) when asked; `min` flags.0.
    private func reactions(channelId: Int64, msgId: Int32, unread: Bool, min: Bool = false) -> Api.Update {
        let reaction: Api.Reaction = .reactionEmoji(.init(emoticon: "👍"))
        let recent: Api.MessagePeerReaction = .messagePeerReaction(.init(flags: unread ? (1 << 1) : 0, peerId: StateSyncApi.peerUser(self.reactorId), date: self.baseDate + 5, reaction: reaction))
        var flags: Int32 = 1 << 1
        if min {
            flags |= 1 << 0
        }
        let messageReactions: Api.MessageReactions = .messageReactions(.init(flags: flags, results: [.reactionCount(.init(flags: 0, chosenOrder: nil, reaction: reaction, count: 1))], recentReactions: [recent], topReactors: nil))
        return .updateMessageReactions(.init(flags: 0, peer: StateSyncApi.peerChannel(channelId), msgId: msgId, topMsgId: nil, savedPeerId: nil, reactions: messageReactions))
    }

    /// `updateMessagePoll#d64c522b` naming its message (`peer`, `msg_id` flags.1); `pollResults` `min` flags.0,
    /// `has_unread_votes` flags.6.
    private func pollUpdate(channelId: Int64, msgId: Int32, unreadVotes: Bool, min: Bool = false) -> Api.Update {
        var resultsFlags: Int32 = 0
        if min {
            resultsFlags |= 1 << 0
        }
        if unreadVotes {
            resultsFlags |= 1 << 6
        }
        let results: Api.PollResults = .pollResults(.init(flags: resultsFlags, results: nil, totalVoters: nil, recentVoters: nil, solution: nil, solutionEntities: nil, solutionMedia: nil))
        return .updateMessagePoll(.init(flags: 1 << 1, peer: StateSyncApi.peerChannel(channelId), msgId: msgId, topMsgId: nil, pollId: 77, poll: nil, results: results))
    }

    // MARK: - Tests

    /// A forum topic's read of a mention that is not stored: −1 in the chat's key and in the topic's.
    func testAChannelReadOfAnUnstoredMentionCountsMinusOne() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let forum = self.seedForum(800)
        self.launchIdle()
        // The keys are confirmed during the session, after the launch, as a confirmation on screen would set them.
        self.seedKnownMembers(self.key(forum, .mention), [15, 17])
        self.seedKnownMembers(self.key(forum, 3, .mention), [15, 17])

        self.push([self.channelReadContents(channelId: 800, topMsgId: 3, [15])])

        XCTAssertEqual(self.stats(self.key(forum, .mention)), MessageCounterStats(count: 1, knownMembers: 1, lowest: 17, confirmed: true))
        XCTAssertEqual(self.stats(self.key(forum, 3, .mention)), MessageCounterStats(count: 1, knownMembers: 1, lowest: 17, confirmed: true))
    }

    /// A channel's read of contents clears unseen reactions and votes too: a stored message's (its attributes, its
    /// poll, its tags) and an unstored one's.
    func testAChannelReadClearsReactionsAndVotes() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(self.channelId, pts: 50, storedMessageId: nil)
        let poll = TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 77), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "q", textEntities: [], options: [], correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: true, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        let reactions = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [], recentPeers: [ReactionsMessageAttribute.RecentPeer(value: .builtin("👍"), isLarge: false, isUnseen: true, isMy: false, peerId: StateSyncFixture.userPeerId(self.reactorId), timestamp: nil)], topPeers: [])
        let message = StoreMessage(id: self.messageId(channel, 15), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 1, timestamp: self.baseDate, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "poll", attributes: [reactions], media: [poll])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
        self.launchIdle()
        // The keys are confirmed during the session, after the launch, as a confirmation on screen would set them.
        self.seedKnownMembers(self.key(channel, .reaction), [15, 16])
        self.seedKnownMembers(self.key(channel, .pollVote), [15, 16])

        self.push([self.channelReadContents(channelId: self.channelId, [15, 16])])

        XCTAssertEqual(self.stats(self.key(channel, .reaction)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertEqual(self.stats(self.key(channel, .pollVote)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
        let stored = self.fixture.transaction { transaction -> Message? in
            return transaction.getMessage(self.messageId(channel, 15))
        } ?? nil
        XCTAssertEqual(stored?.attributes.compactMap({ $0 as? ReactionsMessageAttribute }).first?.hasUnseen, false)
        XCTAssertEqual(stored?.media.compactMap({ $0 as? TelegramMediaPoll }).first?.results.hasUnseenVotes, false)
    }

    /// An unread reaction to a message that is not stored, above every hole: +1; seen again: −1. Min reactions say
    /// nothing.
    func testAReactionOnAnUnstoredOwnMessageCountsOne() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(self.channelId, pts: 50, storedMessageId: nil)
        self.launchIdle()
        // The keys are confirmed during the session, after the launch, as a confirmation on screen would set them.
        self.seedKnownMembers(self.key(channel, .reaction), [])
        let users = [StateSyncApi.user(id: self.reactorId, firstName: "Reactor")]

        self.push([self.reactions(channelId: self.channelId, msgId: 25, unread: true)], users: users)
        XCTAssertEqual(self.stats(self.key(channel, .reaction)), MessageCounterStats(count: 1, knownMembers: 1, lowest: 25, confirmed: true))

        self.push([self.reactions(channelId: self.channelId, msgId: 25, unread: false, min: true)], users: users)
        XCTAssertEqual(self.stats(self.key(channel, .reaction))?.count, 1, "min reactions say nothing")

        self.push([self.reactions(channelId: self.channelId, msgId: 25, unread: false)], users: users)
        XCTAssertEqual(self.stats(self.key(channel, .reaction)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
    }

    /// A poll update naming a message that is not stored: unread votes +1, min results nothing, read votes −1.
    func testAPollUpdateOfAnUnstoredMessageMovesVotes() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(self.channelId, pts: 50, storedMessageId: nil)
        self.launchIdle()
        // The keys are confirmed during the session, after the launch, as a confirmation on screen would set them.
        self.seedKnownMembers(self.key(channel, .pollVote), [])

        self.push([self.pollUpdate(channelId: self.channelId, msgId: 25, unreadVotes: true)])
        XCTAssertEqual(self.stats(self.key(channel, .pollVote)), MessageCounterStats(count: 1, knownMembers: 1, lowest: 25, confirmed: true))

        self.push([self.pollUpdate(channelId: self.channelId, msgId: 25, unreadVotes: false, min: true)])
        XCTAssertEqual(self.stats(self.key(channel, .pollVote))?.count, 1, "min results say nothing")

        self.push([self.pollUpdate(channelId: self.channelId, msgId: 25, unreadVotes: false)])
        XCTAssertEqual(self.stats(self.key(channel, .pollVote)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
    }

    /// A message deleted here whose delete the server has not taken yet (its `CloudChatRemoveMessages` entry still queued,
    /// as while offline or after a failed request) is no member: an unread reaction or unread votes the server sends for it
    /// in the meantime count nothing, since the server's delete answers the app's own request and no update takes the
    /// count back (truth seed 115 of 1-250, old path: a reaction counted on a message the app had deleted).
    func testAnUpdateOfAMessageWhoseDeleteIsQueuedCountsNothing() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(self.channelId, pts: 50, storedMessageId: nil)
        self.launchIdle()
        self.seedKnownMembers(self.key(channel, .reaction), [])
        self.seedKnownMembers(self.key(channel, .pollVote), [])
        self.storeOwnReacted(channel, 25)
        self.fixture.transaction { transaction -> Void in
            deleteMessagesInteractively(transaction: transaction, stateManager: nil, postbox: self.fixture.postbox, messageIds: [self.messageId(channel, 25)], type: .forEveryone, removeIfPossiblyDelivered: false)
        }
        let queued = self.fixture.transaction { transaction -> Bool in
            var found = false
            transaction.operationLogEnumerateEntries(peerId: channel, tag: OperationLogTags.CloudChatRemoveMessages, { _ in
                found = true
                return false
            })
            return found
        } ?? false
        XCTAssertTrue(queued, "the delete waits for its request")
        let users = [StateSyncApi.user(id: self.reactorId, firstName: "Reactor")]

        self.push([self.reactions(channelId: self.channelId, msgId: 25, unread: true)], users: users)
        XCTAssertEqual(self.stats(self.key(channel, .reaction)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))

        self.push([self.pollUpdate(channelId: self.channelId, msgId: 25, unreadVotes: true)])
        XCTAssertEqual(self.stats(self.key(channel, .pollVote)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))

        // Another message, not deleted here, counts as before.
        self.push([self.reactions(channelId: self.channelId, msgId: 26, unread: true)], users: users)
        XCTAssertEqual(self.stats(self.key(channel, .reaction)), MessageCounterStats(count: 1, knownMembers: 1, lowest: 26, confirmed: true))
    }

    /// An own post of the channel, nobody's reaction on it, or with poll `pollId` whose votes are all seen.
    private func ownPost(_ id: Int32, pollId: Int64? = nil) -> Api.Message {
        let media: Api.MessageMedia? = pollId.map { pollId in
            let poll: Api.Poll = .poll(.init(id: pollId, flags: 0, question: .textWithEntities(.init(text: "poll", entities: [])), answers: [], closePeriod: nil, closeDate: nil, countriesIso2: nil, hash: 0))
            return .messageMediaPoll(.init(flags: 0, poll: poll, results: .pollResults(.init(flags: 0, results: nil, totalVoters: nil, recentVoters: nil, solution: nil, solutionEntities: nil, solutionMedia: nil)), attachedMedia: nil))
        }
        return .message(.init(flags: (1 << 1) | (1 << 14) | (media != nil ? (1 << 9) : 0), flags2: 0, id: id, fromId: nil, fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(self.channelId), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: self.baseDate + id, message: "own", transcriptionTimestamps: nil, media: media, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }

    /// A history fill answered before a reaction and a poll vote landed on messages it brings, and stored after them,
    /// keeps them (truth seeds 340 and 849 of 251-1000): the answer's copies predate the updates, as an edit's
    /// (`fetchedMessagesWithRecentEdits`), so storing them would take the reaction and the votes out of the messages and
    /// out of their confirmed keys, where nothing would put them back. A message not stored when its update landed
    /// (counted by id) too.
    func testAFillAnsweredBeforeAReactionOrVoteKeepsThem() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(self.channelId, pts: 50, storedMessageId: nil)
        self.launchIdle()
        let answer = StateSyncApi.channelMessages(pts: 50, [self.ownPost(26, pollId: 77), self.ownPost(25)])

        // The posts are stored by a first fill.
        self.addHistoryFillHole(channel)
        self.server.on("messages.getHistory", .hold)
        let first = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: channel, threadId: nil), direction: self.downwardFillDirection(channel)))
        XCTAssertTrue(self.server.waitForRequest("messages.getHistory"), "no fill was sent: \(self.server.requestNames)")
        XCTAssertTrue(self.server.release("messages.getHistory", with: .result(answer)))
        first.wait { !$0.isEmpty }
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 25)), "precondition: the first fill stored 25")
        self.seedKnownMembers(self.key(channel, .reaction), [])
        self.seedKnownMembers(self.key(channel, .pollVote), [])

        // A second fill is sent; the reactions and the vote land while it is in flight, 27's before it is stored.
        self.addHistoryFillHole(channel)
        let second = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: channel, threadId: nil), direction: self.downwardFillDirection(channel)))
        XCTAssertTrue(self.server.waitForRequest("messages.getHistory", count: 2), "no second fill was sent: \(self.server.requestNames)")
        self.push([self.reactions(channelId: self.channelId, msgId: 25, unread: true)], users: [StateSyncApi.user(id: self.reactorId, firstName: "Reactor")])
        self.push([self.reactions(channelId: self.channelId, msgId: 27, unread: true)], users: [StateSyncApi.user(id: self.reactorId, firstName: "Reactor")])
        self.push([self.pollUpdate(channelId: self.channelId, msgId: 26, unreadVotes: true)])
        XCTAssertNil(self.fixture.message(self.messageId(channel, 27)), "precondition: 27 is not stored")
        XCTAssertEqual(self.stats(self.key(channel, .reaction)), MessageCounterStats(count: 2, knownMembers: 2, lowest: 25, confirmed: true), "precondition: the reactions count")
        XCTAssertEqual(self.stats(self.key(channel, .pollVote)), MessageCounterStats(count: 1, knownMembers: 1, lowest: 26, confirmed: true), "precondition: the vote counts")

        // Its answer, produced before them, is stored after them.
        XCTAssertTrue(self.server.release("messages.getHistory", with: .result(StateSyncApi.channelMessages(pts: 50, [self.ownPost(27), self.ownPost(26, pollId: 77), self.ownPost(25)]))))
        second.wait { !$0.isEmpty }

        XCTAssertEqual(self.storedReactionsUnseen(channel, 25), true, "the older answer took the reaction out of the message")
        XCTAssertEqual(self.storedReactionsUnseen(channel, 27), true, "the older answer stored 27 without its reaction")
        XCTAssertEqual(self.stats(self.key(channel, .reaction)), MessageCounterStats(count: 2, knownMembers: 2, lowest: 25, confirmed: true), "the older answer took the reactions out of their key")
        XCTAssertEqual(self.stats(self.key(channel, .pollVote)), MessageCounterStats(count: 1, knownMembers: 1, lowest: 26, confirmed: true), "the older answer took the vote out of its key")
        self.answerHeldChannelRequests()
    }

    /// An own message of the channel with `id`, its reactions seen (as a read here leaves them).
    private func storeOwnReacted(_ channel: PeerId, _ id: Int32) {
        let seen = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [], recentPeers: [ReactionsMessageAttribute.RecentPeer(value: .builtin("👍"), isLarge: false, isUnseen: false, isMy: false, peerId: StateSyncFixture.userPeerId(self.reactorId), timestamp: nil)], topPeers: [])
        let message = StoreMessage(id: self.messageId(channel, id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 1, timestamp: self.baseDate, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "own", attributes: [seen], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
    }

    private func storedReactionsUnseen(_ channel: PeerId, _ id: Int32) -> Bool? {
        let stored = self.fixture.transaction { transaction -> Message? in
            return transaction.getMessage(self.messageId(channel, id))
        } ?? nil
        return stored?.attributes.compactMap({ $0 as? ReactionsMessageAttribute }).first?.hasUnseen
    }

    /// Plan 5, a pending read kept seen: a reaction update for a stored message whose read here the server has not
    /// acknowledged (sent before the server had the read) keeps it seen, counts nothing and unconfirms the key (asked
    /// again once acknowledged: a reaction new since would show there). Without a pending read it counts as before.
    func testAReactionUpdateWhileItsReadIsPendingKeepsItSeen() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(self.channelId, pts: 50, storedMessageId: nil)
        self.storeOwnReacted(channel, 25)
        self.storeOwnReacted(channel, 26)
        self.launchIdle()
        // The keys are confirmed during the session, after the launch, as a confirmation on screen would set them.
        self.seedKnownMembers(self.key(channel, .reaction), [])
        self.fixture.transaction { transaction -> Void in
            transaction.setPendingMessageAction(type: .readReactionOrPollVote, id: self.messageId(channel, 25), action: ReadReactionAction())
        }
        let users = [StateSyncApi.user(id: self.reactorId, firstName: "Reactor")]

        self.push([self.reactions(channelId: self.channelId, msgId: 26, unread: true)], users: users)
        XCTAssertEqual(self.stats(self.key(channel, .reaction)), MessageCounterStats(count: 1, knownMembers: 1, lowest: 26, confirmed: true))
        XCTAssertEqual(self.storedReactionsUnseen(channel, 26), true)

        self.push([self.reactions(channelId: self.channelId, msgId: 25, unread: true)], users: users)
        XCTAssertEqual(self.stats(self.key(channel, .reaction)), MessageCounterStats(count: 1, knownMembers: 1, lowest: 26, confirmed: false))
        XCTAssertEqual(self.storedReactionsUnseen(channel, 25), false)
    }

    /// The same for a poll update naming its message: its votes stay seen and the key is unconfirmed.
    func testAPollUpdateWhileItsReadIsPendingKeepsItSeen() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(self.channelId, pts: 50, storedMessageId: nil)
        let poll = TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 77), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "q", textEntities: [], options: [], correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: false, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        let message = StoreMessage(id: self.messageId(channel, 25), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 1, timestamp: self.baseDate, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "poll", attributes: [], media: [poll])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
        self.seedKnownMembers(self.key(channel, .pollVote), [])
        self.fixture.transaction { transaction -> Void in
            transaction.setPendingMessageAction(type: .readReactionOrPollVote, id: self.messageId(channel, 25), action: ReadReactionAction())
        }
        self.launchIdle()

        self.push([self.pollUpdate(channelId: self.channelId, msgId: 25, unreadVotes: true)])

        XCTAssertEqual(self.stats(self.key(channel, .pollVote)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: false))
        let stored = self.fixture.transaction { transaction -> Message? in
            return transaction.getMessage(self.messageId(channel, 25))
        } ?? nil
        XCTAssertEqual(stored?.media.compactMap({ $0 as? TelegramMediaPoll }).first?.results.hasUnseenVotes, false)
    }

    /// A mention `id` of the channel from `authorId`, unconsumed; `pending` as a read here leaves it.
    private func channelMention(_ channel: PeerId, _ id: Int32, pending: Bool) -> StoreMessage {
        return StoreMessage(id: self.messageId(channel, id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 1, timestamp: self.baseDate, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.userPeerId(self.reactorId), text: "mention", attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: pending)], media: [])
    }

    /// Plan 5, whatever stores it: a server copy of a mention read here and not acknowledged (a history fill's, an
    /// edit's, sent before the server had the read) stored again does not count it again; the key is unconfirmed, asked
    /// again once the read is acknowledged.
    func testAStoredCopyOfAMentionWhoseReadIsPendingIsKeptOut() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(self.channelId, pts: 50, storedMessageId: nil)
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([self.channelMention(channel, 25, pending: true)], location: .Random)
        }
        self.seedKnownMembers(self.key(channel, .mention), [])
        self.fixture.transaction { transaction -> Void in
            transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: self.messageId(channel, 25), action: ConsumePersonalMessageAction())
        }
        self.launchIdle()

        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([self.channelMention(channel, 25, pending: false)], location: .Random)
        }

        XCTAssertEqual(self.stats(self.key(channel, .mention)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: false))
    }

    /// Batch 5: that copy is stored as the read here left the message (`messageCounterKeptOutVersion`): its reactions
    /// seen, so the UI shows them read and a later rewrite of the message counts nothing again.
    func testAStoredCopyWithUnseenReactionsWhoseReadIsPendingIsStoredSeen() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(self.channelId, pts: 50, storedMessageId: nil)
        self.storeOwnReacted(channel, 25)
        self.seedKnownMembers(self.key(channel, .reaction), [])
        self.fixture.transaction { transaction in
            transaction.setPendingMessageAction(type: .readReactionOrPollVote, id: self.messageId(channel, 25), action: ReadReactionAction())
        }
        self.launchIdle()

        let unseen = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [], recentPeers: [ReactionsMessageAttribute.RecentPeer(value: .builtin("👍"), isLarge: false, isUnseen: true, isMy: false, peerId: StateSyncFixture.userPeerId(self.reactorId), timestamp: nil)], topPeers: [])
        let copy = StoreMessage(id: self.messageId(channel, 25), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 1, timestamp: self.baseDate, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "own", attributes: [unseen], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([copy], location: .Random)
        }

        let stored = self.fixture.transaction { transaction -> Message? in
            return transaction.getMessage(self.messageId(channel, 25))
        } ?? nil
        XCTAssertEqual(stored?.attributes.compactMap({ $0 as? ReactionsMessageAttribute }).first?.hasUnseen, false)
    }

    /// Final review (plan 5), Important 2: Postbox's rule for reactions, without the replay's rewrite: a stored copy (a
    /// history fill's, an edit's) of an own message whose reactions were read here and not acknowledged, carrying them
    /// unseen, is kept out and the key unconfirmed.
    func testAStoredCopyWithUnseenReactionsWhoseReadIsPendingIsKeptOut() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(self.channelId, pts: 50, storedMessageId: nil)
        self.storeOwnReacted(channel, 25)
        self.seedKnownMembers(self.key(channel, .reaction), [])
        self.fixture.transaction { transaction -> Void in
            transaction.setPendingMessageAction(type: .readReactionOrPollVote, id: self.messageId(channel, 25), action: ReadReactionAction())
        }
        self.launchIdle()

        let unseen = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [], recentPeers: [ReactionsMessageAttribute.RecentPeer(value: .builtin("👍"), isLarge: false, isUnseen: true, isMy: false, peerId: StateSyncFixture.userPeerId(self.reactorId), timestamp: nil)], topPeers: [])
        let copy = StoreMessage(id: self.messageId(channel, 25), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 1, timestamp: self.baseDate, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "own", attributes: [unseen], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([copy], location: .Random)
        }

        XCTAssertEqual(self.stats(self.key(channel, .reaction)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: false))
    }

    /// Final review (plan 5), Important 2: the rule unconfirms the chat's key and the message's own topic's, not another
    /// topic's.
    func testAKeptOutCopyUnconfirmsItsChatAndItsTopicOnly() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let forum = self.seedForum(800)
        let read = StoreMessage(id: self.messageId(forum, 25), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 3, timestamp: self.baseDate, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.userPeerId(self.reactorId), text: "mention", attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: true)], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([read], location: .Random)
        }
        self.launchIdle()
        // The keys are confirmed during the session, after the launch, as a confirmation on screen would set them.
        self.seedKnownMembers(self.key(forum, .mention), [])
        self.seedKnownMembers(self.key(forum, 3, .mention), [])
        self.seedKnownMembers(self.key(forum, 4, .mention), [])
        self.fixture.transaction { transaction -> Void in
            transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: self.messageId(forum, 25), action: ConsumePersonalMessageAction())
        }

        let copy = StoreMessage(id: self.messageId(forum, 25), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 3, timestamp: self.baseDate, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.userPeerId(self.reactorId), text: "mention", attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([copy], location: .Random)
        }

        XCTAssertEqual(self.stats(self.key(forum, .mention)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: false))
        XCTAssertEqual(self.stats(self.key(forum, 3, .mention)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: false))
        XCTAssertEqual(self.stats(self.key(forum, 4, .mention))?.confirmed, true)
    }

    /// Final review (plan 5), Important 2: a poll update naming no message reaches its stored message through the media
    /// update (Postbox's `updateEmbeddedMedia`): with a read of its votes here pending, the votes it marks unseen are kept
    /// out and the key unconfirmed.
    func testAPollUpdateNamingNoMessageWhileItsReadIsPendingIsKeptOut() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(self.channelId, pts: 50, storedMessageId: nil)
        let poll = TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 77), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "q", textEntities: [], options: [], correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: false, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        let message = StoreMessage(id: self.messageId(channel, 25), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 1, timestamp: self.baseDate, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "poll", attributes: [], media: [poll])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
        self.seedKnownMembers(self.key(channel, .pollVote), [])
        self.fixture.transaction { transaction -> Void in
            transaction.setPendingMessageAction(type: .readReactionOrPollVote, id: self.messageId(channel, 25), action: ReadReactionAction())
        }
        self.launchIdle()

        let results: Api.PollResults = .pollResults(.init(flags: 1 << 6, results: nil, totalVoters: nil, recentVoters: nil, solution: nil, solutionEntities: nil, solutionMedia: nil))
        self.push([.updateMessagePoll(.init(flags: 0, peer: nil, msgId: nil, topMsgId: nil, pollId: 77, poll: nil, results: results))])

        XCTAssertEqual(self.stats(self.key(channel, .pollVote)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: false))
    }

    // MARK: - After a clear (confirmed means exact: D5 and D6 at a read-all's commit or a read's acknowledgement)

    /// An unread 👍 on `msgId` of the private chat with `userId`, as `updateMessageReactions` carries it (no pts).
    private func userReaction(userId: Int64, msgId: Int32) -> Api.Update {
        let reaction: Api.Reaction = .reactionEmoji(.init(emoticon: "👍"))
        let recent: Api.MessagePeerReaction = .messagePeerReaction(.init(flags: 1 << 1, peerId: StateSyncApi.peerUser(userId), date: self.baseDate + 5, reaction: reaction))
        let messageReactions: Api.MessageReactions = .messageReactions(.init(flags: 1 << 1, results: [.reactionCount(.init(flags: 0, chosenOrder: nil, reaction: reaction, count: 1))], recentReactions: [recent], topReactors: nil))
        return .updateMessageReactions(.init(flags: 0, peer: StateSyncApi.peerUser(userId), msgId: msgId, topMsgId: nil, savedPeerId: nil, reactions: messageReactions))
    }

    /// The key zeroed by a read-all here and confirmed by its commit (`confirmMessageCounterReadAll`), as the server
    /// acknowledged it.
    private func readAllCommitted(_ key: MessageCounterKey) {
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 0, count: 0, confirmed: false, answerMessageIds: [])
            confirmMessageCounterReadAll(transaction: transaction, key: key, version: transaction.getMessageCounterVersion(key))
        }
    }

    /// A reaction made before a read-all, its update delivered after the read-all's commit: the server's clear already
    /// took it out, so it would count again on a confirmed key. Within the window after the clear the key is forgotten
    /// (asked again) instead of moved.
    func testAReactionLandingAfterAReadAllCommitForgetsTheKey() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(300)
        let key = self.key(user, .reaction)
        self.seedKnownMembers(key, [5])
        self.launchIdle()
        self.readAllCommitted(key)
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true), "precondition")

        self.push([self.userReaction(userId: 300, msgId: 7)])

        XCTAssertEqual(self.stats(key)?.confirmed, false, "a reaction after the read-all's commit counted on a confirmed key")
        XCTAssertEqual(self.stats(key)?.knownMembers, 0)
    }

    /// A reaction on 7 made before a read of 7 here, its update delivered after the read's acknowledgement (which erased 7
    /// on the server): it would count 7 again. Within the window after the acknowledgement the key is forgotten.
    func testAReactionLandingAfterAnAcknowledgedReadForgetsTheKey() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(301)
        let key = self.key(user, .reaction)
        self.seedKnownMembers(key, [5, 7])
        self.launchIdle()
        self.fixture.transaction { transaction -> Void in
            transaction.setUnstoredMessageCounterMembership(key, id: 7, isMember: false)
            acknowledgeMessageCounterRead(transaction: transaction, id: self.messageId(user, 7))
        }
        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 5, confirmed: true), "precondition")

        self.push([self.userReaction(userId: 301, msgId: 7)])

        XCTAssertEqual(self.stats(key)?.confirmed, false, "a reaction after the read's acknowledgement counted 7 again on a confirmed key")
        XCTAssertEqual(self.stats(key)?.knownMembers, 0)
    }

    /// A private chat's mention (pts-carrying) made before a read-all, delivered after its commit: the read-all's answer
    /// already cleared it, so it would count again. Within the window the key is forgotten.
    func testAMentionLandingAfterItsChatsReadAllForgetsTheKey() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(302)
        let key = self.key(user, .mention)
        self.seedKnownMembers(key, [5])
        self.launchIdle()
        self.readAllCommitted(key)

        self.push([.updateNewMessage(.init(message: StateSyncApi.privateMessage(id: 9, peerUserId: 302, fromUserId: 302, date: self.baseDate + 9, mentioned: true), pts: 101, ptsCount: 1))])

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 101, "the update was not applied")
        XCTAssertEqual(self.stats(key)?.confirmed, false, "a mention after the read-all's commit counted on a confirmed key")
    }

    /// One batch gives message 7 its counter state both without a pts (a reaction update) and with one (an edit, which
    /// carries the message's reactions): the interpreter applies the pts update first and the pts-less one last, so an
    /// older reaction update would overwrite the edit's newer state, and the batch's arrival order is lost by then. The
    /// client cannot tell which is newer, so the message's keys are forgotten (confirmed means exact, D7).
    func testOneBatchGivingAMessageCounterStateBothWaysForgetsItsKeys() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(304)
        let key = self.key(user, .reaction)
        self.seedKnownMembers(key, [5])
        self.launchIdle()

        self.push([
            self.userReaction(userId: 304, msgId: 7),
            .updateEditMessage(.init(message: StateSyncApi.privateMessage(id: 7, peerUserId: 304, fromUserId: 304, date: self.baseDate + 7, text: "edited"), pts: 101, ptsCount: 1))
        ])

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 101, "the batch was not applied")
        XCTAssertEqual(self.stats(key)?.confirmed, false, "a message given counter state both ways in one batch left its key confirmed")
        XCTAssertEqual(self.stats(key)?.knownMembers, 0)
    }

    /// A difference slice carries a pts-less update (a reaction on 7) as it stands when the server answers, newer than
    /// the pts updates of the chain's later answers: the next slice's read of 7's contents, made before that reaction,
    /// would take 7 out of the key the server still counts it in (truth seed 26). The client cannot order the two, so a
    /// slice forgets the keys of the messages its pts-less updates give counter state (confirmed means exact, D7).
    func testASliceGivingAMessageCounterStateWithoutAPtsForgetsItsKeys() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(309)
        let key = self.key(user, .reaction)
        let message = StoreMessage(id: self.messageId(user, 7), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: self.baseDate + 7, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: StateSyncFixture.accountPeerId, text: "own", attributes: [], media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
        self.seedKnownMembers(key, [5])
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceSlice(
            otherUpdates: [self.userReaction(userId: 309, msgId: 7)],
            intermediateState: StateSyncApi.state(pts: 105, qts: 5, date: self.baseDate + 20, seq: 10)
        )))
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [.updateReadMessagesContents(.init(flags: 0, messages: [7], pts: 106, ptsCount: 1, date: nil))],
            state: StateSyncApi.state(pts: 106, qts: 5, date: self.baseDate + 20, seq: 10)
        )))
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getDifference }.count, 2, "the chain did not run")
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 106, "the chain was not applied")
        XCTAssertEqual(self.stats(key)?.confirmed, false, "a later slice's older read took 7 out of a confirmed key")
        XCTAssertEqual(self.stats(key)?.knownMembers, 0)
    }

    /// A new MTProto session (`networkSessionDidReset`, a `.reset` group) forgets no key (the owner, 2026-11-24: a
    /// channel's keys are unconfirmed on its `updateChannelTooLong` instead, the server's word that its updates were not
    /// all delivered): a channel's and a private chat's keys stay confirmed.
    func testASessionResetKeepsTheChannelsKeys() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(305)
        let channel = self.seedChannel(306, pts: 50, storedMessageId: nil)
        let channelKey = self.key(channel, .reaction)
        let userKey = self.key(user, .reaction)
        self.seedKnownMembers(channelKey, [5])
        self.seedKnownMembers(userKey, [5])
        self.server.always(Name.getDifference, { _ in .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)) })
        self.launchIdle()

        self.server.pushSessionReset()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2), "the reset polls")
        self.drainOperationQueue()

        XCTAssertEqual(self.stats(channelKey), MessageCounterStats(count: 1, knownMembers: 1, lowest: 5, confirmed: true))
        XCTAssertEqual(self.stats(userKey), MessageCounterStats(count: 1, knownMembers: 1, lowest: 5, confirmed: true))
    }

    /// An `updateChannelTooLong` is the server's word that the channel's updates were not all delivered, those without a
    /// pts too (reactions, votes, reads of contents), so every key of that channel is forgotten (the owner, 2026-11-24),
    /// in the difference's own write; another channel's and a private chat's stay confirmed (confirmed means exact).
    func testAChannelTooLongInADifferenceUnconfirmsThatChannelsKeys() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(305)
        let channel = self.seedChannel(306, pts: 50, storedMessageId: nil)
        let other = self.seedChannel(307, pts: 50, storedMessageId: nil)
        let channelKey = self.key(channel, .reaction)
        let channelMentions = self.key(channel, .mention)
        let otherKey = self.key(other, .reaction)
        let userKey = self.key(user, .reaction)
        for key in [channelKey, channelMentions, otherKey, userKey] {
            self.seedKnownMembers(key, [5])
        }
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 306, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 306, title: "C306")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        // The channel's reset would write its counters again: held.
        self.server.on(Name.getPeerDialogs, .hold)
        self.server.on(Name.getChannelDifference, .hold)
        self.fixture.resetStateManager()
        self.drainOperationQueue()

        self.fixture.eventually { self.stats(channelKey)?.confirmed == false }
        XCTAssertEqual(self.stats(channelKey), MessageCounterStats(count: 1, knownMembers: 0, lowest: nil, confirmed: false))
        XCTAssertEqual(self.stats(channelMentions)?.confirmed, false)
        XCTAssertEqual(self.stats(otherKey), MessageCounterStats(count: 1, knownMembers: 1, lowest: 5, confirmed: true))
        XCTAssertEqual(self.stats(userKey), MessageCounterStats(count: 1, knownMembers: 1, lowest: 5, confirmed: true))
        self.answerHeldChannelRequests()
    }

    /// A pushed `updateChannelTooLong` forgets that channel's keys, its threads' too; another channel's stay confirmed.
    func testAPushedChannelTooLongUnconfirmsThatChannelsKeys() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(306, pts: 50, storedMessageId: nil)
        let other = self.seedChannel(307, pts: 50, storedMessageId: nil)
        let channelKey = self.key(channel, .reaction)
        let threadKey = self.key(channel, 7, .mention)
        let otherKey = self.key(other, .reaction)
        for key in [channelKey, threadKey, otherKey] {
            self.seedKnownMembers(key, [5])
        }
        self.launchIdle()
        // The channel's poll answers with nothing (the old path writes the push's batch with it); a reset would write its
        // counters again: held.
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceEmpty(pts: 50)))
        self.server.on(Name.getPeerDialogs, .hold)

        self.server.push(StateSyncApi.updates([StateSyncApi.updateChannelTooLong(channelId: 306, pts: nil)], date: self.baseDate + 10, seq: 0))
        self.server.flush()

        self.fixture.eventually { self.stats(channelKey)?.confirmed == false && self.stats(threadKey)?.confirmed == false }
        XCTAssertEqual(self.stats(channelKey), MessageCounterStats(count: 1, knownMembers: 0, lowest: nil, confirmed: false))
        XCTAssertEqual(self.stats(otherKey), MessageCounterStats(count: 1, knownMembers: 1, lowest: 5, confirmed: true))
        self.answerHeldChannelRequests()
    }

    /// After the window a change of the key is trusted again: a reaction delivered later than `messageCounterClearWindow`
    /// after the read-all's commit counts, and the key stays confirmed.
    func testAnUpdateAfterTheClearWindowCounts() {
        var now = 1000.0
        let saved = messageCounterClearClock
        messageCounterClearClock = { now }
        self.addTeardownBlock {
            messageCounterClearClock = saved
        }
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(303)
        let key = self.key(user, .reaction)
        self.seedKnownMembers(key, [5])
        self.launchIdle()
        self.readAllCommitted(key)
        now += messageCounterClearWindow + 1

        self.push([self.userReaction(userId: 303, msgId: 7)])

        XCTAssertEqual(self.stats(key), MessageCounterStats(count: 1, knownMembers: 1, lowest: 7, confirmed: true))
    }

    /// `updateReadMessagesContents` names ids of the account's common box without a chat: one that is not stored cannot
    /// be attributed (the owner: dropped), so the client cannot vouch for any key that could count it: every key of a
    /// private chat or basic group whose count is above its known members, or that knows a member whose message is not
    /// stored, is forgotten (asked again); a key that could not count it stays confirmed.
    func testAnAccountReadOfAnUnstoredIdForgetsItsCandidateKeys() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(200)
        let quiet = self.seedUserChat(201)
        let holed = self.seedUserChat(202)
        self.seedKnownMembers(self.key(user, .mention), [15, 17])
        self.fixture.transaction { transaction -> Void in
            transaction.resetMessageCounter(self.key(quiet, .mention), holeUpperBound: 0, count: 0, confirmed: true, answerMessageIds: [])
            transaction.resetMessageCounter(self.key(holed, .reaction), holeUpperBound: 10, count: 2, confirmed: true, answerMessageIds: [])
        }
        self.launchIdle()

        self.push([.updateReadMessagesContents(.init(flags: 0, messages: [15], pts: 101, ptsCount: 1, date: nil))])

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 101, "the update was not applied")
        XCTAssertEqual(self.stats(self.key(user, .mention)), MessageCounterStats(count: 2, knownMembers: 0, lowest: nil, confirmed: false), "unstored members: forgotten")
        XCTAssertEqual(self.stats(self.key(holed, .reaction)), MessageCounterStats(count: 2, knownMembers: 0, lowest: nil, confirmed: false), "a hole that counts: forgotten")
        XCTAssertEqual(self.stats(self.key(quiet, .mention)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true), "nothing it could count: kept")
    }
}
