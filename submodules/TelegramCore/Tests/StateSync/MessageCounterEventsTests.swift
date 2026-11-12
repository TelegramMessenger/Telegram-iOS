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
        self.seedKnownMembers(self.key(forum, .mention), [15, 17])
        self.seedKnownMembers(self.key(forum, 3, .mention), [15, 17])
        self.launchIdle()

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
        self.seedKnownMembers(self.key(channel, .reaction), [15, 16])
        self.seedKnownMembers(self.key(channel, .pollVote), [15, 16])
        self.launchIdle()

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
        self.seedKnownMembers(self.key(channel, .reaction), [])
        self.launchIdle()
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
        self.seedKnownMembers(self.key(channel, .pollVote), [])
        self.launchIdle()

        self.push([self.pollUpdate(channelId: self.channelId, msgId: 25, unreadVotes: true)])
        XCTAssertEqual(self.stats(self.key(channel, .pollVote)), MessageCounterStats(count: 1, knownMembers: 1, lowest: 25, confirmed: true))

        self.push([self.pollUpdate(channelId: self.channelId, msgId: 25, unreadVotes: false, min: true)])
        XCTAssertEqual(self.stats(self.key(channel, .pollVote))?.count, 1, "min results say nothing")

        self.push([self.pollUpdate(channelId: self.channelId, msgId: 25, unreadVotes: false)])
        XCTAssertEqual(self.stats(self.key(channel, .pollVote)), MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: true))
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
        self.seedKnownMembers(self.key(channel, .reaction), [])
        self.fixture.transaction { transaction -> Void in
            transaction.setPendingMessageAction(type: .readReactionOrPollVote, id: self.messageId(channel, 25), action: ReadReactionAction())
        }
        self.launchIdle()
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
        self.seedKnownMembers(self.key(forum, .mention), [])
        self.seedKnownMembers(self.key(forum, 3, .mention), [])
        self.seedKnownMembers(self.key(forum, 4, .mention), [])
        self.fixture.transaction { transaction -> Void in
            transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: self.messageId(forum, 25), action: ConsumePersonalMessageAction())
        }
        self.launchIdle()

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

    /// `updateReadMessagesContents` names ids of the account's common box without a chat: one that is not stored cannot
    /// be attributed and is dropped (the owner).
    func testAnAccountReadOfAnUnstoredIdIsDropped() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let user = self.seedUserChat(200)
        self.seedKnownMembers(self.key(user, .mention), [15, 17])
        self.launchIdle()

        self.push([.updateReadMessagesContents(.init(flags: 0, messages: [15], pts: 101, ptsCount: 1, date: nil))])

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 101, "the update was not applied")
        XCTAssertEqual(self.stats(self.key(user, .mention)), MessageCounterStats(count: 2, knownMembers: 2, lowest: 15, confirmed: true))
    }
}
