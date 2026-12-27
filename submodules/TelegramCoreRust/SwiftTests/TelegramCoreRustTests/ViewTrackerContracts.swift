import Foundation
import XCTest
import Postbox
@testable import TelegramCore

final class ViewTrackerContracts: XCTestCase {
    private final class CounterRouteLog {
        var contexts: [Int] = []
        var keys: [Set<MessageCounterKey>] = []
    }

    private func stored(_ value: PostboxCoding) -> PostboxDecoder {
        let encoder = PostboxEncoder()
        value.encode(encoder)
        return PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
    }

    private func channel(_ id: PeerId, flags: TelegramChannelFlags) -> TelegramChannel {
        TelegramChannel(
            id: id, accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 1,
            version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: flags,
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
            subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil, linkedCommunityId: nil
        )
    }

    func testChatListCacheProjectionRetainsFlagsAndChangesEqualityForSpam() {
        let ordinary = ExtractedChatListItemCachedData(isPremiumRequiredToMessage: false, isSpam: false)
        let premium = ExtractedChatListItemCachedData(isPremiumRequiredToMessage: true, isSpam: false)
        let spam = ExtractedChatListItemCachedData(isPremiumRequiredToMessage: true, isSpam: true)
        XCTAssertFalse(ordinary.isPremiumRequiredToMessage)
        XCTAssertTrue(premium.isPremiumRequiredToMessage)
        XCTAssertFalse(premium.isSpam)
        XCTAssertTrue(spam.isSpam)
        XCTAssertEqual(ordinary, premium)
        XCTAssertNotEqual(premium, spam)
        XCTAssertEqual(spam.hashValue, ExtractedChatListItemCachedData(isPremiumRequiredToMessage: true, isSpam: true).hashValue)
    }

    func testCallListKeepsGroupRepresentativeAndPaginationAnchors() {
        let peer = PeerId(30)
        func message(_ id: Int32, at timestamp: Int32) -> Message {
            Message(
                stableId: UInt32(id), stableVersion: 1, id: MessageId(peerId: peer, namespace: 0, id: id),
                globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp,
                flags: [.Incoming], tags: [], globalTags: [.Calls], localTags: [], customTags: [], forwardInfo: nil,
                author: nil, text: "", attributes: [], media: [], peers: .init(), associatedMessages: .init(),
                associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]
            )
        }
        let older = message(11, at: 321)
        let latest = message(12, at: 322)
        let earlier = MessageIndex(id: MessageId(peerId: peer, namespace: 0, id: 10), timestamp: 320)
        let hole = MessageIndex(id: MessageId(peerId: peer, namespace: 0, id: 13), timestamp: 323)
        let view = CallListView(entries: [.message(latest, [older, latest]), .hole(hole)], earlier: earlier, later: nil)
        XCTAssertEqual(view.earlier, earlier)
        XCTAssertNil(view.later)
        XCTAssertEqual(view.entries.count, 2)
        guard view.entries.count == 2, case let .message(representative, group) = view.entries[0], case let .hole(gap) = view.entries[1] else {
            return XCTFail("Expected the call group followed by its hole")
        }
        XCTAssertEqual(representative.id.id, 12)
        XCTAssertEqual(group.map { $0.id.id }, [11, 12])
        XCTAssertEqual(gap, hole)
    }

    func testReplyViewSnapshotAndStoredCountsKeepDifferentIdShapes() {
        let comments = PeerId(8_589_934_604)
        let latest = MessageId(peerId: comments, namespace: 0, id: 40)
        let snapshot = AccountViewTracker.UpdatedMessageReplyInfo(timestamp: 91, commentsPeerId: comments, maxReadIncomingMessageId: nil, maxMessageId: latest)
        XCTAssertEqual(snapshot.timestamp, 91)
        XCTAssertEqual(snapshot.commentsPeerId, comments)
        XCTAssertNil(snapshot.maxReadIncomingMessageId)
        XCTAssertEqual(snapshot.maxMessageId, latest)

        let replies = ReplyThreadMessageAttribute(count: 2, latestUsers: [PeerId(4), PeerId(3)], commentsPeerId: nil, maxMessageId: nil, maxReadMessageId: 0)
        let raw = stored(replies)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("c"), 2)
        XCTAssertEqual(raw.decodeInt64ArrayForKey("u"), [4, 3])
        XCTAssertNil(raw.decodeOptionalInt64ForKey("cp"))
        XCTAssertNil(raw.decodeOptionalInt32ForKey("mm"))
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("mrm"), 0)
        let restored = ReplyThreadMessageAttribute(decoder: stored(replies))
        XCTAssertEqual(restored.associatedPeerIds, [PeerId(4), PeerId(3)])
        XCTAssertNil(restored.maxMessageId)
        XCTAssertEqual(restored.maxReadMessageId, 0)

        let views = ViewCountMessageAttribute(count: 2_147_483_647)
        let forwards = ForwardCountMessageAttribute(count: 0)
        XCTAssertEqual(stored(views).decodeOptionalInt32ForKey("c"), 2_147_483_647)
        XCTAssertEqual(stored(forwards).decodeOptionalInt32ForKey("c"), 0)
        XCTAssertEqual(ViewCountMessageAttribute(decoder: stored(views)).count, 2_147_483_647)
        XCTAssertEqual(ForwardCountMessageAttribute(decoder: stored(ViewCountMessageAttribute(count: 7))).count, 7)
        XCTAssertEqual(ForwardCountMessageAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer())).count, 0)
    }

    func testForumAndMonoforumKeepDifferentCounterKinds() {
        let id = PeerId(8_589_934_604)
        let regular = channel(id, flags: [])
        let forum = channel(id, flags: [.isForum])
        let monoforum = channel(id, flags: [.isMonoforum])
        let both = channel(id, flags: [.isForum, .isMonoforum])
        let secret = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(12))
        XCTAssertEqual(messageCounterKeptKinds(peerId: id, peer: nil, threadId: nil), [.mention, .reaction, .pollVote])
        XCTAssertEqual(messageCounterKeptKinds(peerId: id, peer: nil, threadId: 11), [])
        XCTAssertEqual(messageCounterKeptKinds(peerId: id, peer: regular, threadId: 11), [])
        XCTAssertEqual(messageCounterKeptKinds(peerId: id, peer: forum, threadId: 11), [.mention, .reaction, .pollVote])
        XCTAssertEqual(messageCounterKeptKinds(peerId: id, peer: monoforum, threadId: 11), [.reaction])
        XCTAssertEqual(messageCounterKeptKinds(peerId: id, peer: both, threadId: 11), [.reaction])
        XCTAssertEqual(messageCounterKeptKinds(peerId: secret, peer: nil, threadId: nil), [])
        let counts = ServerMessageCounters(mentions: 0, reactions: 7, pollVotes: 19)
        XCTAssertEqual([counts.count(.mention), counts.count(.reaction), counts.count(.pollVote)], [0, 7, 19])
    }

    func testReadAllLogEntriesKeepTopicAndVersionAndRejectTheWrongPayload() throws {
        let peer = PeerId(8_589_934_604)
        let mentions = SynchronizeMarkAllUnseenPersonalMessagesOperation(threadId: 9_007_199_254_740_993, maxId: 101, counterVersion: 0)
        let storedMentions = SynchronizeMarkAllUnseenPersonalMessagesOperation(decoder: stored(mentions))
        XCTAssertEqual(storedMentions.maxId, 101)
        let mentionEntry = try XCTUnwrap(messageCounterStoredReadAll(peerId: peer, tagLocalIndex: 4, contents: storedMentions, kind: .mention))
        XCTAssertEqual(mentionEntry.key, MessageCounterKey(peerId: peer, threadId: 9_007_199_254_740_993, kind: .mention))
        XCTAssertEqual(mentionEntry.readAll, MessageCounterStoredReadAll(tagLocalIndex: 4, version: 0))

        let reactions = SynchronizeMarkAllUnseenReactionsOperation(threadId: nil, maxId: 104)
        let storedReactions = SynchronizeMarkAllUnseenReactionsOperation(decoder: stored(reactions))
        XCTAssertEqual(storedReactions.maxId, 104)
        for kind in [MessageCounterKind.reaction, .pollVote] {
            let entry = try XCTUnwrap(messageCounterStoredReadAll(peerId: peer, tagLocalIndex: 8, contents: storedReactions, kind: kind))
            XCTAssertEqual(entry.key, MessageCounterKey(peerId: peer, threadId: nil, kind: kind))
            XCTAssertEqual(entry.readAll, MessageCounterStoredReadAll(tagLocalIndex: 8, version: nil))
        }
        XCTAssertNil(messageCounterStoredReadAll(peerId: peer, tagLocalIndex: 8, contents: storedMentions, kind: .pollVote))
        XCTAssertNil(messageCounterStoredReadAll(peerId: peer, tagLocalIndex: 8, contents: storedReactions, kind: .mention))
        XCTAssertEqual(messageCounterReadAllTag(.mention), PeerOperationLogTag(value: 16))
        XCTAssertEqual(messageCounterReadAllTag(.reaction), PeerOperationLogTag(value: 21))
        XCTAssertEqual(messageCounterReadAllTag(.pollVote), PeerOperationLogTag(value: 27))
    }

    func testVisibleCounterScreenRoutesChangesOnceAndForgetsEndedContext() {
        let first = expectation(description: "Visible counter routed")
        let finished = expectation(description: "Counter context ended")
        let peer = PeerId(123)
        let mention = MessageCounterKey(peerId: peer, threadId: nil, kind: .mention)
        let poll = MessageCounterKey(peerId: peer, threadId: 7, kind: .pollVote)
        let routed = CounterRouteLog()
        let screens = MessageCounterScreens(queue: .mainQueue(), hideDelay: 0.1, showDelay: 0.01, recentlyAsked: 1.0) { context, keys in
            routeVisibleMessageCounters(stateManager: nil, context: context, keys: keys) { context, keys in
                routed.contexts.append(context)
                routed.keys.append(keys)
                if routed.keys.count == 1 {
                    first.fulfill()
                }
            }
        }
        DispatchQueue.main.async {
            screens.update(context: 8, keys: [mention])
            XCTAssertTrue(routed.keys.isEmpty)
            screens.setShown(context: 8, isShown: true)
        }
        wait(for: [first], timeout: 3)
        DispatchQueue.main.async {
            screens.update(context: 8, keys: [mention, poll])
            screens.update(context: 8, keys: [mention, poll])
            screens.end(context: 8)
            screens.update(context: 8, keys: [poll])
            XCTAssertEqual(routed.contexts, [8, 8, 8])
            XCTAssertEqual(routed.keys, [[mention], [mention, poll], []])
            screens.end(context: 8)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 3)
    }
}
