import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func trackerId(_ id: Int32, _ namespace: Int32 = Namespaces.Message.Cloud, peer: PeerId = PeerId(41)) -> MessageId {
    MessageId(peerId: peer, namespace: namespace, id: id)
}

private func trackerInput(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func trackerText(_ text: String) -> Data {
    let bytes = Data(text.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: 3 - bytes.count % 4)
}

private func trackerViews(_ views: UInt32, forwards: UInt32, replies: UInt32) -> Data {
    var record = wireWords(0x455b853d, 7, views, forwards, 0x83d60fc2, 15, replies, 1)
    record.append(wireVector([wireWords(0x59511722) + wireLong(42)]))
    record.append(wireLong(73) + wireWords(88, 49))
    return wireWords(0xb6c4f543) + wireVector([record]) + wireVector([]) + wireVector([])
}

private func trackerReaction(_ count: UInt32) -> Data {
    let reaction = wireWords(0xa3d1cb80, 1, 0, 0x1b2286b8) + trackerText("👍") + wireWords(count)
    let target = wireWords(0x1e297bfa, 0, 0x59511722) + wireLong(41)
    return target + wireWords(7, 0x0a339f0b, 4) + wireVector([reaction])
}

final class ViewTrackerNetworkContracts: OfflineAccountCase {
    private func row(_ id: MessageId, thread: Int64? = nil, attributes: [MessageAttribute] = [], media: [Media] = [], global: GlobalMessageTags = []) -> StoreMessage {
        StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread, timestamp: 100000 + id.id,
            flags: [.Incoming], tags: [], globalTags: global, localTags: [], forwardInfo: nil, authorId: id.peerId, text: "original", attributes: attributes, media: media)
    }

    private func seed(_ account: Account, _ records: [StoreMessage]) throws {
        try seedUsers([41, 42, 43, 1000], in: account)
        _ = try first(account.postbox.transaction { transaction in
            _ = transaction.addMessages(records, location: .UpperHistoryBlock)
        })
    }

    private func eventually<T>(_ read: () throws -> T?, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        let end = Date().addingTimeInterval(4)
        repeat {
            if let value = try read() { return value }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        } while Date() < end
        return try XCTUnwrap(try read(), file: file, line: line)
    }

    private func changed(_ account: Account, _ id: MessageId, when predicate: @escaping (Message) -> Bool) throws -> Message {
        let view = try first(account.postbox.messageView(id) |> filter { $0.message.map(predicate) == true })
        return try XCTUnwrap(view.message)
    }

    @MainActor
    func testViewsKeepHighestCountAndReadMarkerWhileReplacingForwardsAndRecentRepliers() throws {
        try withAccount { account, engine in
            let id = trackerId(7)
            let comments = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(73))
            let tracker = try XCTUnwrap(account.viewTracker)
            let previous = ReplyThreadMessageAttribute(count: 2, latestUsers: [], commentsPeerId: nil, maxMessageId: 13, maxReadMessageId: 57)
            try seed(account, [row(id, attributes: [ViewCountMessageAttribute(count: 90), ForwardCountMessageAttribute(count: 8), previous]), row(trackerId(8))])
            let method = "messages.getMessagesViews"
            engine.enqueue(method, [.value(trackerViews(60, forwards: 3, replies: 11)), .value(trackerViews(130, forwards: 4, replies: 12)), .value(trackerViews(5, forwards: 0, replies: 7))])
            XCTAssertNil(try first(tracker.replyInfoForMessageId(id)))
            tracker.updateViewCountForMessageIds(messageIds: [id], clientId: 4)
            let stored = try changed(account, id) { $0.attributes.compactMap { $0 as? ReplyThreadMessageAttribute }.first?.count == 11 }
            XCTAssertEqual(stored.attributes.compactMap { ($0 as? ViewCountMessageAttribute)?.count }, [90])
            XCTAssertEqual(stored.attributes.compactMap { ($0 as? ForwardCountMessageAttribute)?.count }, [3])
            let replies = try XCTUnwrap(stored.attributes.compactMap { $0 as? ReplyThreadMessageAttribute }.first)
            XCTAssertEqual(replies.latestUsers, [PeerId(42)])
            XCTAssertEqual(replies.commentsPeerId, comments)
            XCTAssertEqual(replies.maxReadMessageId, 57)
            XCTAssertEqual(replies.maxMessageId, 88)
            let cached = try eventually { try first(tracker.replyInfoForMessageId(id)) }
            XCTAssertEqual(cached.commentsPeerId, comments)
            XCTAssertEqual(cached.maxReadIncomingMessageId, trackerId(57, peer: comments))
            XCTAssertEqual(cached.maxMessageId, trackerId(88, peer: comments))
            tracker.applyMaxReadIncomingMessageIdForReplyInfo(id: id, maxReadIncomingMessageId: trackerId(64, peer: comments))
            XCTAssertEqual(try first(tracker.replyInfoForMessageId(id))?.maxReadIncomingMessageId, trackerId(64, peer: comments))
            tracker.updateReplyInfoForMessageId(id, info: .init(timestamp: 0, commentsPeerId: comments, maxReadIncomingMessageId: nil, maxMessageId: trackerId(96, peer: comments)))
            XCTAssertEqual(try first(tracker.replyInfoForMessageId(id))?.maxMessageId, trackerId(96, peer: comments))
            for client: Int32 in [4, 3, 5] {
                tracker.updateViewCountForMessageIds(messageIds: [id], clientId: client)
            }
            let updated = try changed(account, id) { $0.attributes.compactMap { $0 as? ViewCountMessageAttribute }.first?.count == 130 }
            XCTAssertEqual(updated.attributes.compactMap { ($0 as? ForwardCountMessageAttribute)?.count }, [4])
            tracker.updateViewCountForMessageIds(messageIds: [trackerId(8)], clientId: 5)
            let fresh = try changed(account, trackerId(8)) { $0.attributes.contains { $0 is ReplyThreadMessageAttribute } }
            XCTAssertEqual(fresh.attributes.compactMap { ($0 as? ReplyThreadMessageAttribute)?.maxReadMessageId }, [49])
            XCTAssertFalse(fresh.attributes.contains { $0 is ViewCountMessageAttribute })
            let head = wireWords(0x5784d3e1) + trackerInput(41)
            let expected: [Data] = [UInt32(7), 7, 8].map { head + wireVector([wireWords($0)]) + wireWords(0x997275b5) }
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    @MainActor
    func testReactionsApplyShortCombinedAndRegularUpdatesAndSkipIdenticalResults() throws {
        try withAccount { account, engine in
            let id = trackerId(7)
            try seed(account, [row(id, attributes: [ViewCountMessageAttribute(count: 30)])])
            let method = "messages.getMessagesReactions"
            let short = wireWords(0x78d4dec1) + trackerReaction(2) + wireWords(19)
            let emptyPeers = wireVector([]) + wireVector([])
            let combined = wireWords(0x725b04c3) + wireVector([trackerReaction(4)]) + emptyPeers + wireWords(20, 3, 4)
            let regular = wireWords(0x74ae4240) + wireVector([trackerReaction(4)]) + emptyPeers + wireWords(21, 5)
            engine.enqueue(method, [.value(short), .value(combined), .value(regular), .value(wireWords(0xe317af7e)), .error("OTHER")])
            var versions: [UInt32] = []
            for expected: Int32 in [2, 4, 4, 4, 4] {
                XCTAssertTrue(try terminal(_internal_refreshMessageReactions(account: account, peerId: id.peerId, messageIds: [id])))
                let message = try XCTUnwrap(try first(account.postbox.transaction { $0.getMessage(id) }))
                versions.append(message.stableVersion)
                let attributes = message.attributes.compactMap { $0 as? ReactionsMessageAttribute }
                XCTAssertEqual(attributes.count, 1)
                let result = try XCTUnwrap(attributes.first)
                XCTAssertTrue(result.canViewList)
                XCTAssertEqual(result.reactions, [MessageReaction(value: .builtin("👍"), count: expected, chosenOrder: 0)])
                XCTAssertEqual(message.attributes.compactMap { ($0 as? ViewCountMessageAttribute)?.count }, [30])
            }
            XCTAssertNotEqual(versions[0], versions[1])
            XCTAssertEqual(Set(versions.dropFirst()).count, 1)
            XCTAssertTrue(try terminal(_internal_refreshMessageReactions(account: account, peerId: PeerId(999), messageIds: [id])))
            let request = wireWords(0x8bba90e6) + trackerInput(41) + wireVector([wireWords(7)])
            let expected: [Data] = Array(repeating: request, count: 5)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    @MainActor
    func testForcedReactionsBypassRateLimitButAlwaysExcludeLocalMessages() throws {
        try withAccount { account, engine in
            try seed(account, [row(trackerId(7))])
            let method = "messages.getMessagesReactions"
            let responses: [ScriptedEngine.Reply] = [UInt32(2), 3].map { .value(wireWords(0x78d4dec1) + trackerReaction($0) + wireWords(23)) }
            engine.enqueue(method, responses)
            let ids: Set<MessageId> = [trackerId(7), trackerId(8, Namespaces.Message.Local)]
            let tracker = try XCTUnwrap(account.viewTracker)
            tracker.updateReactionsForMessageIds(messageIds: ids)
            _ = try changed(account, trackerId(7)) { $0.attributes.contains { $0 is ReactionsMessageAttribute } }
            tracker.updateReactionsForMessageIds(messageIds: ids)
            tracker.updateReactionsForMessageIds(messageIds: ids, force: true)
            _ = try changed(account, trackerId(7)) { $0.attributes.compactMap { $0 as? ReactionsMessageAttribute }.first?.reactions.first?.count == 3 }
            let request = wireWords(0x8bba90e6) + trackerInput(41) + wireVector([wireWords(7)])
            let expected: [Data] = [request, request]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    @MainActor
    func testContactRequirementsAndStoryStatsDeduplicatePeersAndIgnoreSurplusResults() throws {
        try withAccount { account, engine in
            try seedUsers([41, 42, 43], in: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [PeerId(41), PeerId(43)]) { _, _ in
                    CachedUserData().withUpdatedFlags([.premiumRequired, .isBlockedFromStories])
                }
                transaction.setStoryItemsInexactMaxId(peerId: PeerId(42), id: 12, hasLiveItems: true)
            })
            let contacts = "users.getRequirementsToContact"
            let stories = "stories.getPeerMaxIDs"
            let requirements = [wireWords(0x050a9839), wireWords(0xe581e4e9), wireWords(0xb4f67e93) + wireLong(17), wireWords(0xe581e4e9)]
            engine.enqueue(contacts, [.value(wireVector(requirements))])
            engine.enqueue(stories, [.value(wireVector([wireWords(0x711d692d, 3, 31), wireWords(0x711d692d, 0), wireWords(0x711d692d, 2, 45), wireWords(0x711d692d, 0)]))])
            let ids = [PeerId(41), PeerId(42), PeerId(43)]
            let request = [ids[0], ids[0], PeerId(999), ids[1], ids[2]]
            account.viewTracker.refreshCanSendMessagesForPeerIds(peerIds: request)
            account.viewTracker.refreshStoryStatsForPeerIds(peerIds: request)
            let users: [CachedUserData] = try eventually {
                let values = try first(account.postbox.transaction { tx in ids.compactMap { tx.getPeerCachedData(peerId: $0) as? CachedUserData } })
                return values.count == 3 ? values : nil
            }
            XCTAssertEqual(users[0].flags, [.isBlockedFromStories])
            XCTAssertNil(users[0].sendPaidMessageStars)
            XCTAssertEqual(users[1].flags, [.premiumRequired])
            XCTAssertNil(users[1].sendPaidMessageStars)
            XCTAssertEqual(users[2].flags, [.isBlockedFromStories])
            XCTAssertEqual(users[2].sendPaidMessageStars, StarsAmount(value: 17, nanos: 0))
            let stats: [PeerStoryStats?] = try eventually {
                let values = try first(account.postbox.transaction { tx in ids.map { tx.getPeerStoryStats(peerId: $0) } })
                return values[2] != nil ? values : nil
            }
            XCTAssertEqual(stats, [PeerStoryStats(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: true), nil, PeerStoryStats(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: false)])
            let raw: [Int64] = [41, 42, 43]
            let inputUsers = raw.map { wireWords(0xf21158c6) + wireLong($0) + wireLong($0 + 1000) }
            let expectedContacts: [Data] = [wireWords(0xd89a83a3) + wireVector(inputUsers)]
            let expectedStories: [Data] = [wireWords(0x78499170) + wireVector(raw.map(trackerInput))]
            XCTAssertEqual(engine.payloads(contacts), expectedContacts)
            XCTAssertEqual(engine.payloads(stories), expectedStories)
        }
    }

    @MainActor
    func testReadReactionAndPollVoteClearsUnseenStateAndQueuesOneActionForStoredMessages() throws {
        try withAccount { account, _ in
            let id = trackerId(7)
            let reaction = MessageReaction(value: .builtin("👍"), count: 1, chosenOrder: nil)
            let recent = ReactionsMessageAttribute.RecentPeer(value: reaction.value, isLarge: true, isUnseen: true, isMy: false, peerId: PeerId(42), timestamp: 20)
            let reactions = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [reaction], recentPeers: [recent], topPeers: [])
            let results = TelegramMediaPollResults(voters: [], totalVoters: 3, recentVoters: [], solution: nil, hasUnseenVotes: true, canViewStats: false)
            let poll = TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 50), publicity: .public, kind: .poll(multipleAnswers: false), text: "Vote", textEntities: [], options: [], correctAnswers: nil, results: results, isClosed: true, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
            try seed(account, [row(id, attributes: [reactions], media: [poll]), row(trackerId(8))])
            let ids: Set<MessageId> = [id, trackerId(8), trackerId(9)]
            account.viewTracker.updateMarkReactionsAndVotesSeenForMessageIds(messageIds: ids)
            account.viewTracker.updateMarkReactionsAndVotesSeenForMessageIds(messageIds: ids)
            let changed = try self.changed(account, id) { $0.attributes.compactMap { $0 as? ReactionsMessageAttribute }.first?.hasUnseen == false }
            let updated = try XCTUnwrap(changed.attributes.compactMap { $0 as? ReactionsMessageAttribute }.first)
            XCTAssertEqual(updated.reactions, [reaction])
            XCTAssertEqual(updated.recentPeers.first?.peerId, PeerId(42))
            XCTAssertEqual(updated.recentPeers.first?.isUnseen, false)
            let updatedPoll = try XCTUnwrap(changed.media.first as? TelegramMediaPoll)
            XCTAssertFalse(updatedPoll.results.hasUnseenVotes == true)
            XCTAssertEqual(updatedPoll.results.totalVoters, 3)
            let actions = try first(account.postbox.transaction { transaction in
                [id, trackerId(8), trackerId(9)].map { transaction.getPendingMessageAction(type: .readReactionOrPollVote, id: $0) is ReadReactionAction }
            })
            XCTAssertEqual(actions, [true, true, false])
        }
    }

    @MainActor
    func testUnsupportedMediaUsesNamespaceSpecificRequestsAndStoresReturnedMessage() throws {
        try withAccount { account, engine in
            try seed(account, [row(trackerId(7), media: [TelegramMediaUnsupported()])])
            let record = wireWords(0xf901a47e, 0, 0, 7, 0x59511722) + wireLong(41) + wireWords(100007) + trackerText("replacement")
            let vectors = wireVector([]) + wireVector([]) + wireVector([])
            let standard = "messages.getMessages"
            let scheduled = "messages.getScheduledMessages"
            let quick = "messages.getQuickReplyMessages"
            engine.enqueue(standard, [.value(wireWords(0x1d73e7ea) + wireVector([record]) + vectors)])
            engine.enqueue(scheduled, [.value(wireWords(0x5f206716, 0, 0) + wireVector([]) + vectors)])
            engine.enqueue(quick, [.value(wireWords(0x74535f21, 0))])
            let targets: [MessageAndThreadId] = [
                .init(messageId: trackerId(8, Namespaces.Message.ScheduledCloud), threadId: nil),
                .init(messageId: trackerId(9, Namespaces.Message.QuickReplyCloud), threadId: 19),
                .init(messageId: trackerId(7), threadId: nil)
            ]
            for target in targets {
                account.viewTracker.updateUnsupportedMediaForMessageIds(messageIds: [target])
                account.viewTracker.updateUnsupportedMediaForMessageIds(messageIds: [target])
            }
            let updated = try changed(account, trackerId(7)) { $0.text == "replacement" }
            XCTAssertTrue(updated.media.isEmpty)
            let standardRequests: [Data] = [wireWords(0x63c66506) + wireVector([wireWords(0xa676a322, 7)])]
            let scheduledRequests: [Data] = [wireWords(0xbdbb0464) + trackerInput(41) + wireVector([wireWords(8)])]
            let quickRequests: [Data] = [wireWords(0x94a495c3, 1, 19) + wireVector([wireWords(9)]) + wireLong(0)]
            XCTAssertEqual(engine.payloads(standard), standardRequests)
            XCTAssertEqual(engine.payloads(scheduled), scheduledRequests)
            XCTAssertEqual(engine.payloads(quick), quickRequests)
        }
    }

    @MainActor
    func testLiveLocationAndExtendedMediaDeduplicateIndependentRefreshes() throws {
        try withAccount { account, engine in
            try seedUsers([41], in: account)
            let live = "messages.readMessageContents"
            let extended = "messages.getExtendedMedia"
            engine.enqueue(live, [.value(wireWords(0x84d19185, 8, 1))])
            engine.enqueue(extended, [.error("MESSAGE_ID_INVALID")])
            for _ in 0..<2 {
                account.viewTracker.updateSeenLiveLocationForMessageIds(messageIds: [trackerId(7)])
                account.viewTracker.updatedExtendedMediaForMessageIds(messageIds: [trackerId(7)])
            }
            _ = try first(account.viewTracker.replyInfoForMessageId(trackerId(7)))
            let _: Bool = try eventually { engine.payloads(live).isEmpty || engine.payloads(extended).isEmpty ? nil : true }
            let expectedLive: [Data] = [wireWords(0x36a73f77) + wireVector([wireWords(7)])]
            let expectedExtended: [Data] = [wireWords(0x84f80814) + trackerInput(41) + wireVector([wireWords(7)])]
            XCTAssertEqual(engine.payloads(live), expectedLive)
            XCTAssertEqual(engine.payloads(extended), expectedExtended)
        }
    }

    @MainActor
    func testNamespaceViewsSeparateScheduledWelcomeAndShortcutMessages() throws {
        try withAccount { account, _ in
            let peer = account.peerId
            let plain = trackerId(1, peer: peer)
            let scheduled = trackerId(2, Namespaces.Message.ScheduledCloud, peer: peer)
            let welcome = trackerId(3, Namespaces.Message.WelcomeMessageCloud, peer: peer)
            let quick = trackerId(4, Namespaces.Message.QuickReplyCloud, peer: peer)
            let pending = trackerId(5, Namespaces.Message.QuickReplyLocal, peer: peer)
            let other = trackerId(6, Namespaces.Message.QuickReplyLocal, peer: peer)
            try seed(account, [
                row(plain), row(scheduled), row(welcome), row(quick, thread: 17),
                row(pending, attributes: [OutgoingQuickReplyMessageAttribute(shortcut: "first")]),
                row(other, attributes: [OutgoingQuickReplyMessageAttribute(shortcut: "other")])
            ])
            let tracker = try XCTUnwrap(account.viewTracker)
            let location = ChatLocationInput.peer(peerId: peer, threadId: nil)
            XCTAssertEqual(try first(tracker.scheduledMessagesViewForLocation(location)).0.entries.map { $0.message.id }, [scheduled])
            XCTAssertEqual(try first(tracker.welcomeMessagesViewForLocation(peerId: peer)).0.entries.map { $0.message.id }, [welcome])
            XCTAssertEqual(try first(tracker.quickReplyMessagesViewForLocation(quickReplyId: 17)).0.entries.map { $0.message.id }, [quick])
            let view = try first(tracker.pendingQuickReplyMessagesViewForLocation(shortcut: "first")).0
            XCTAssertEqual(view.entries.map { $0.message.id }, [pending])
            XCTAssertFalse(view.holeEarlier)
            XCTAssertFalse(view.holeLater)
            XCTAssertFalse(view.isLoading)
            XCTAssertTrue(try first(tracker.pendingQuickReplyMessagesViewForLocation(shortcut: "missing")).0.entries.isEmpty)
        }
    }

    @MainActor
    func testHistoryAnchorsRespectIgnoredMessagesAndPeerViewResolvesStoredPeer() throws {
        try withAccount { account, _ in
            let peer = PeerId(41)
            let ids = [trackerId(7), trackerId(8), trackerId(9)]
            try seed(account, ids.map { row($0) })
            _ = try first(account.postbox.transaction { transaction in
                transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1...(Int32.max - 1))
            })
            let tracker = try XCTUnwrap(account.viewTracker)
            let location = ChatLocationInput.peer(peerId: peer, threadId: nil)
            let peerView = try first(tracker.peerView(peer))
            XCTAssertEqual(peerView.peerId, peer)
            XCTAssertEqual((peerView.peers[peer] as? TelegramUser)?.firstName, "Fixture 41")
            let interest = try first(tracker.aroundMessageOfInterestHistoryViewForLocation(location, count: 20, trackHoles: false)).0
            XCTAssertEqual(interest.entries.map { $0.message.id }, ids)
            let byId = try first(tracker.aroundIdMessageHistoryViewForLocation(location, ignoreMessageIds: [ids[0]], count: 20, trackHoles: false, ignoreRelatedChats: true, messageId: ids[1])).0
            XCTAssertEqual(byId.entries.map { $0.message.id }, [ids[1], ids[2]])
            let anchors: [MessageHistoryAnchorIndex] = [.lowerBound, .upperBound, .message(MessageIndex(id: ids[1], timestamp: 100008))]
            for anchor in anchors {
                let view = try first(tracker.aroundMessageHistoryViewForLocation(location, index: anchor, anchorIndex: anchor, count: 20, trackHoles: false, clipHoles: false, fixedCombinedReadStates: nil)).0
                XCTAssertEqual(view.entries.map { $0.message.id }, ids)
                XCTAssertFalse(view.isLoading)
            }
            let counts = try first(tracker.unseenPersonalMessagesAndReactionCount(peerId: peer, threadId: nil))
            XCTAssertEqual(counts.mentionCount, 0)
            XCTAssertEqual(counts.reactionCount, 0)
            XCTAssertEqual(counts.pollVoteCount, 0)
        }
    }

    @MainActor
    func testCallGroupsSplitAtVideoAndMissedBoundaries() throws {
        try withAccount { account, _ in
            func call(_ id: Int32, missed: Bool, video: Bool) -> StoreMessage {
                let action = TelegramMediaAction(action: .phoneCall(callId: Int64(id), discardReason: missed ? .missed : nil, duration: missed ? nil : 30, isVideo: video))
                return row(trackerId(id), media: [action], global: missed ? [.Calls, .MissedCalls] : [.Calls])
            }
            try seedUsers([41], in: account)
            let calls = [
                call(1, missed: true, video: false), call(2, missed: true, video: false),
                call(3, missed: false, video: false), call(4, missed: false, video: true)
            ]
            _ = try first(account.postbox.transaction { transaction in
                transaction.replaceGlobalMessageTagsHole(globalTags: [.Calls, .MissedCalls], index: .absoluteUpperBound(), with: nil, messages: calls)
            })
            func groups(_ type: CallListViewType) throws -> [[Int32]] {
                let view = try first(account.viewTracker.callListView(type: type, index: .absoluteUpperBound(), count: 20))
                return view.entries.compactMap { entry -> [Int32]? in
                    guard case let .message(last, messages) = entry else { return nil }
                    XCTAssertEqual(last.id, messages.last?.id)
                    return messages.map { $0.id.id }.sorted()
                }.sorted { $0[0] < $1[0] }
            }
            XCTAssertEqual(try groups(.all), [[1, 2], [3], [4]])
            XCTAssertEqual(try groups(.missed), [[1, 2]])
        }
    }

    @MainActor
    func testHiddenFiltersAreRetainedByEveryOwnerUntilDisposal() throws {
        try withAccount { account, _ in
            let tracker = try XCTUnwrap(account.viewTracker)
            XCTAssertEqual(try first(tracker.hiddenChatListFilterIds), [])
            let left = tracker.addHiddenChatListFilterIds([3, 5])
            let right = tracker.addHiddenChatListFilterIds([5, 7])
            XCTAssertEqual(try first(tracker.hiddenChatListFilterIds), [3, 5, 7])
            left.dispose()
            XCTAssertEqual(try first(tracker.hiddenChatListFilterIds |> filter { !$0.contains(3) }), [5, 7])
            right.dispose()
            XCTAssertEqual(try first(tracker.hiddenChatListFilterIds |> filter { $0.isEmpty }), [])
        }
    }
}
