import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func forumText(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
}

private func forumInputPeer(_ id: Int64) -> Data {
    wireWords(0x27bcbbfc) + wireLong(id) + wireLong(id + 2000)
}

private func forumUpdates(_ updates: [Data] = []) -> Data {
    wireWords(0x74ae4240) + wireVector(updates) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
}

private func forumTopicWire(_ id: UInt32, date: UInt32, title: String, flags: UInt32 = 0, icon: Int64? = nil) -> Data {
    let header = wireWords(0xfcdad815, flags | (icon == nil ? 0 : 1), id, date)
    let peer = wireWords(0xa2a5371e) + wireLong(42)
    let info = forumText(title) + wireWords(0x6fb9f0) + (icon.map(wireLong) ?? Data())
    let counters = wireWords(91, 61, 62, 7, 3, 4, 5)
    let author = wireWords(0x59511722) + wireLong(11)
    return header + peer + info + counters + author + wireWords(0x99622c0c, 0)
}

private func forumPageWire(_ topics: [Data], pts: UInt32 = 77, messages: [Data] = []) -> Data {
    wireWords(0xa9ce6e95, 0, UInt32(topics.count)) + wireVector(topics) + wireVector(messages) + wireVector([]) + wireVector([]) + wireWords(pts)
}

private func forumTopicCreatedMessage(_ id: UInt32, date: UInt32, title: String) -> Data {
    let peer = wireWords(0xa2a5371e) + wireLong(42)
    let action = wireWords(0x0d999256, 0) + forumText(title) + wireWords(0x6fb9f0)
    return wireWords(0x7a800e0a, 0, id) + peer + wireWords(date) + action
}

private func savedForumPageWire(_ entries: [Data], slice: Bool, users: [Data] = []) -> Data {
    let header = slice ? wireWords(0x44ba9dd9, 9) : wireWords(0xf83ae221)
    return header + wireVector(entries) + wireVector([]) + wireVector([]) + wireVector(users)
}

final class ForumNetworkContracts: OfflineAccountCase {
    func testTopicEditAndCloseUseDistinctFieldsAndPreserveLocalReads() throws {
        try withAccount { account, engine in
            let forum = try seedForum(42, in: account)
            try seedTopics(forum, ids: [1, 9], closed: true, hidden: true, in: account)
            let method = "messages.editForumTopic"
            engine.enqueue(method, [.value(forumUpdates()), .value(forumUpdates()), .value(forumUpdates()), .value(forumUpdates()), .error("FORUM_TOPIC_INVALID")])

            XCTAssertTrue(try terminal(_internal_editForumChannelTopic(account: account, peerId: forum, threadId: 1, title: "General", iconFileId: nil)))
            XCTAssertTrue(try terminal(_internal_editForumChannelTopic(account: account, peerId: forum, threadId: 9, title: "Snow 雪", iconFileId: 9007199254740993)))
            XCTAssertTrue(try terminal(_internal_setForumChannelTopicClosed(account: account, id: forum, threadId: 1, isClosed: false)))
            XCTAssertTrue(try terminal(_internal_setForumChannelTopicClosed(account: account, id: forum, threadId: 9, isClosed: false)))
            XCTAssertFalse(try terminal(_internal_editForumChannelTopic(account: account, peerId: forum, threadId: 9, title: "Rejected", iconFileId: nil)))
            XCTAssertFalse(try terminal(_internal_setForumChannelTopicClosed(account: account, id: PeerId(404), threadId: 9, isClosed: true)))

            let general = try XCTUnwrap(topic(forum, 1, in: account))
            let other = try XCTUnwrap(topic(forum, 9, in: account))
            XCTAssertEqual(general.info.title, "General")
            XCTAssertFalse(general.isClosed)
            XCTAssertFalse(general.isHidden)
            XCTAssertEqual(other.info, EngineMessageHistoryThread.Info(title: "Snow 雪", icon: 9007199254740993, iconColor: 31))
            XCTAssertFalse(other.isClosed)
            XCTAssertTrue(other.isHidden)
            XCTAssertEqual(other.maxIncomingReadId, 80)
            XCTAssertEqual(other.incomingUnreadCount, 2)

            let peer = forumInputPeer(42)
            let expected: [Data] = [
                wireWords(0xcecc1134, 1) + peer + wireWords(1) + forumText("General"),
                wireWords(0xcecc1134, 3) + peer + wireWords(9) + forumText("Snow 雪") + wireLong(9007199254740993),
                wireWords(0xcecc1134, 4) + peer + wireWords(1, 0xbc799737),
                wireWords(0xcecc1134, 4) + peer + wireWords(9, 0xbc799737),
                wireWords(0xcecc1134, 3) + peer + wireWords(9) + forumText("Rejected") + wireLong(0)
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testGeneralTopicVisibilityWritesOptimisticallyAndRejectsOtherTopics() throws {
        try withAccount { account, engine in
            let forum = try seedForum(42, in: account)
            try seedTopics(forum, ids: [1, 2], closed: true, hidden: false, in: account)
            let method = "messages.editForumTopic"
            engine.enqueue(method, [.error("FORUM_TOPIC_INVALID"), .value(forumUpdates())])

            XCTAssertFalse(try terminal(_internal_setForumChannelTopicHidden(account: account, id: forum, threadId: 2, isHidden: true)))
            XCTAssertTrue(try terminal(_internal_setForumChannelTopicHidden(account: account, id: forum, threadId: 1, isHidden: true)))
            XCTAssertEqual(try topic(forum, 1, in: account)?.isHidden, true)
            XCTAssertEqual(try topic(forum, 2, in: account)?.isHidden, false)
            XCTAssertTrue(try terminal(_internal_setForumChannelTopicHidden(account: account, id: forum, threadId: 1, isHidden: false)))
            XCTAssertEqual(try topic(forum, 1, in: account)?.isHidden, false)
            XCTAssertEqual(try topic(forum, 1, in: account)?.isClosed, true)

            let peer = forumInputPeer(42)
            let prefix = wireWords(0xcecc1134, 8) + peer
            let expected: [Data] = [prefix + wireWords(1, 0x997275b5), prefix + wireWords(1, 0xbc799737)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testForumPinsStoreFullIDsWhileSavedPinsQueueWithoutForumRPC() throws {
        try withAccount { account, engine in
            let forum = try seedForum(42, in: account)
            let method = "messages.reorderPinnedForumTopics"
            engine.enqueue(method, [.value(forumUpdates()), .error("PINNED_TOO_MUCH")])

            XCTAssertTrue(try terminal(_internal_setForumChannelPinnedTopics(account: account, id: forum, threadIds: [7, 5])))
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPeerPinnedThreads(peerId: forum) }), [7, 5])
            XCTAssertFalse(try terminal(_internal_setForumChannelPinnedTopics(account: account, id: forum, threadIds: [9007199254740993, 4])))
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPeerPinnedThreads(peerId: forum) }), [9007199254740993, 4])
            XCTAssertFalse(try terminal(_internal_setForumChannelPinnedTopics(account: account, id: PeerId(404), threadIds: [1])))

            _ = try first(account.postbox.transaction { $0.setPeerPinnedThreads(peerId: account.peerId, threadIds: [17, 19]) })
            XCTAssertTrue(try terminal(_internal_setForumChannelPinnedTopics(account: account, id: account.peerId, threadIds: [19, 23])))
            let saved = try first(account.postbox.transaction { transaction -> ([Int64], [[PinnedItemId]]) in
                var bases: [[PinnedItemId]] = []
                transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizePinnedSavedChats) { entry in
                    if let operation = entry.contents as? SynchronizePinnedChatsOperation {
                        bases.append(operation.previousItemIds)
                    }
                    return true
                }
                return (transaction.getPeerPinnedThreads(peerId: account.peerId), bases)
            })
            XCTAssertEqual(saved.0, [19, 23])
            XCTAssertEqual(saved.1, [[.peer(PeerId(17)), .peer(PeerId(19))]])

            let prefix = wireWords(0x0e7841f0, 1) + forumInputPeer(42)
            let expected: [Data] = [
                prefix + wireVector([wireWords(7), wireWords(5)]),
                prefix + wireVector([wireWords(2147483647), wireWords(4)])
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testForumModeEncodesThreeIndependentFlagsAndCompletesOnFailure() throws {
        try withAccount { account, engine in
            let forum = try seedForum(42, in: account)
            let method = "channels.toggleForum"
            engine.enqueue(method, [.value(forumUpdates()), .error("CHANNEL_INVALID")])

            XCTAssertTrue(try terminal(_internal_setChannelForumMode(postbox: account.postbox, network: account.network, stateManager: account.stateManager, peerId: forum, isForum: true, displayForumAsTabs: false, displayForumAsSidebar: true)))
            XCTAssertTrue(try terminal(_internal_setChannelForumMode(postbox: account.postbox, network: account.network, stateManager: account.stateManager, peerId: forum, isForum: false, displayForumAsTabs: true, displayForumAsSidebar: false)))
            XCTAssertTrue(try terminal(_internal_setChannelForumMode(postbox: account.postbox, network: account.network, stateManager: account.stateManager, peerId: PeerId(404), isForum: true, displayForumAsTabs: true, displayForumAsSidebar: true)))

            let prefix = wireWords(0xa2952b54, 0xf35aec28) + wireLong(42) + wireLong(2042)
            let expected: [Data] = [
                prefix + wireWords(0x997275b5, 0xbc799737, 0x997275b5),
                prefix + wireWords(0xbc799737, 0x997275b5, 0xbc799737)
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testForumPageMapsFieldsMergesLocalReadsAndEndsAtRepeatedBoundary() throws {
        try withAccount { account, engine in
            let forum = try seedForum(42, in: account)
            let regular = try seedForum(43, flags: [], in: account)
            try seedTopics(forum, ids: [11, 50], closed: false, hidden: false, in: account)
            let method = "messages.getForumTopics"
            let data = forumPageWire([
                forumTopicWire(11, date: 120, title: "Pinned", flags: 0x4e, icon: 9007199254740993),
                wireWords(0x023f109b, 50),
                forumTopicWire(9, date: 110, title: "Older", icon: 0)
            ], messages: [forumTopicCreatedMessage(9, date: 110, title: "Older")])
            engine.enqueue(method, [.value(data), .value(data), .value(data), .error("CHANNEL_INVALID")])

            let firstPage = try XCTUnwrap(requestPage(account, peer: forum, query: "ski", icon: 9007199254740993, limit: 25))
            let boundary = StoredPeerThreadCombinedState.Index(timestamp: 110, threadId: 9, messageId: 91)
            XCTAssertEqual(firstPage.items.map(\.threadId), [11, 9])
            XCTAssertEqual(firstPage.items.map(\.unreadMentionsCount), [3, 3])
            XCTAssertEqual(firstPage.items.map(\.unreadReactionsCount), [4, 4])
            XCTAssertEqual(firstPage.items.map(\.unreadPollVoteCount), [5, 5])
            XCTAssertEqual(firstPage.items.first?.data?.author, PeerId(11))
            XCTAssertEqual(firstPage.items.first?.data?.isOwnedByMe, true)
            XCTAssertEqual(firstPage.items.last?.data?.info.icon, nil)
            XCTAssertEqual(firstPage.pinnedThreadIds, [11])
            XCTAssertEqual(firstPage.combinedState.validIndexBoundary, boundary)
            XCTAssertEqual(firstPage.pts, 77)

            try first(account.postbox.transaction { transaction in
                applyLoadMessageHistoryThreadsResultMerging(accountPeerId: account.peerId, transaction: transaction, result: firstPage, removed: [50], fetchStartedAt: 7000)
            })
            let stored = try XCTUnwrap(topic(forum, 11, in: account))
            XCTAssertEqual(stored.info, EngineMessageHistoryThread.Info(title: "Pinned", icon: 9007199254740993, iconColor: 0x6fb9f0))
            XCTAssertEqual(stored.maxIncomingReadId, 80)
            XCTAssertEqual(stored.incomingUnreadCount, 2)
            XCTAssertTrue(stored.isMarkedUnread)
            XCTAssertEqual(stored.maxOutgoingReadId, 83)
            XCTAssertEqual(stored.maxKnownMessageId, 100)
            XCTAssertTrue(stored.isClosed)
            XCTAssertTrue(stored.isHidden)
            XCTAssertNil(try topic(forum, 50, in: account))
            XCTAssertEqual(try topic(forum, 9, in: account)?.maxIncomingReadId, 61)
            let state = try first(account.postbox.transaction { transaction in
                (transaction.getPeerPinnedThreads(peerId: forum), transaction.getPeerThreadCombinedState(peerId: forum)?.validIndexBoundary)
            })
            XCTAssertEqual(state.0, [11])
            XCTAssertEqual(state.1, boundary)

            let next = try XCTUnwrap(requestPage(account, peer: forum, offset: boundary, limit: 25))
            XCTAssertNil(next.pinnedThreadIds)
            XCTAssertEqual(next.combinedState.validIndexBoundary, .init(timestamp: 0, threadId: 0, messageId: 1))
            XCTAssertNil(try requestPage(account, peer: regular, limit: 25))
            let search = try first(_internal_searchForumTopics(account: account, peerId: forum, query: "snow"))
            XCTAssertEqual(search.map { $0.forumTopicData?.title }, ["Pinned", "Older"])
            XCTAssertEqual(search.map { $0.forumTopicData?.id }, [11, 9])
            XCTAssertTrue(try first(_internal_searchForumTopics(account: account, peerId: forum, query: nil)).isEmpty)

            let peer = forumInputPeer(42)
            let expected: [Data] = [
                wireWords(0xc68c219a, 3) + peer + forumText("ski") + wireLong(9007199254740993) + wireWords(0, 0, 0, 25),
                wireWords(0xc68c219a, 0) + peer + wireWords(110, 91, 9, 25),
                wireWords(0xc68c219a, 1) + peer + forumText("snow") + wireWords(0, 0, 0, 100),
                wireWords(0xc68c219a, 0) + peer + wireWords(0, 0, 0, 100)
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testSavedAndMonoforumPagesKeepDistinctCountersAndFallbacks() throws {
        try withAccount { account, engine in
            try seedUsers([1000], in: account)
            let mono = try seedForum(44, flags: [.isMonoforum], in: account)
            let method = "messages.getSavedDialogs"
            let saved = wireWords(0xbd87cb6c, 4, 0x59511722) + wireLong(17) + wireWords(91)
            let dialog = wireWords(0x64407ea7, 0x18, 0x59511722) + wireLong(18) + wireWords(92, 65, 66, 7, 3)
            let users: [Data] = [wireWords(0xd3bc4b7a) + wireLong(17), wireWords(0xd3bc4b7a) + wireLong(18)]
            engine.enqueue(method, [
                .value(savedForumPageWire([saved, dialog], slice: false, users: users)),
                .value(savedForumPageWire([saved, dialog], slice: true, users: users)),
                .value(wireWords(0xc01f6fe8, 9)),
                .error("SAVED_DIALOGS_UNSUPPORTED"),
                .error("CHANNEL_INVALID")
            ])

            let full = try XCTUnwrap(requestPage(account, peer: account.peerId, limit: 30))
            let boundary = StoredPeerThreadCombinedState.Index(timestamp: 1, threadId: 17, messageId: 91)
            XCTAssertEqual(full.pinnedThreadIds, [17])
            XCTAssertEqual(full.combinedState.validIndexBoundary, boundary)
            XCTAssertEqual(full.items.map(\.threadId), [17, 18])
            XCTAssertEqual(full.items.map(\.unreadReactionsCount), [0, 3])
            XCTAssertEqual(full.items.first?.data?.author, PeerId(17))
            XCTAssertEqual(full.items.last?.data?.author, account.peerId)
            XCTAssertEqual(full.items.last?.data?.isMarkedUnread, true)
            XCTAssertEqual(full.items.last?.data?.isMessageFeeRemoved, true)
            XCTAssertEqual(full.items.last?.data?.maxIncomingReadId, 65)
            XCTAssertEqual(full.items.last?.data?.maxOutgoingReadId, 66)

            let slice = try XCTUnwrap(requestPage(account, peer: mono, offset: boundary, limit: 20))
            XCTAssertEqual(slice.peerId, mono)
            XCTAssertEqual(slice.items.map(\.threadId), [17, 18])
            XCTAssertEqual(slice.items.last?.data?.incomingUnreadCount, 7)
            XCTAssertEqual(slice.items.last?.data?.isMessageFeeRemoved, true)
            XCTAssertNil(slice.pinnedThreadIds)
            XCTAssertEqual(slice.combinedState.validIndexBoundary, .init(timestamp: 0, threadId: 0, messageId: 1))

            let unchanged = try XCTUnwrap(requestPage(account, peer: mono, offset: boundary, limit: 20))
            XCTAssertTrue(unchanged.items.isEmpty)
            XCTAssertNil(unchanged.pinnedThreadIds)
            XCTAssertEqual(unchanged.combinedState.validIndexBoundary, boundary)
            let unsupported = try XCTUnwrap(requestPage(account, peer: mono, limit: 20))
            XCTAssertTrue(unsupported.items.isEmpty)
            XCTAssertEqual(unsupported.pinnedThreadIds, [])
            XCTAssertEqual(unsupported.combinedState.validIndexBoundary, .init(timestamp: 0, threadId: 0, messageId: 1))
            XCTAssertNil(try requestPage(account, peer: mono, limit: 20))

            let monoPrefix = wireWords(0x1e91fc99, 2) + forumInputPeer(44)
            let resumed = monoPrefix + wireWords(1, 91, 0x7f3b18ea, 20) + wireLong(0)
            let initial = monoPrefix + wireWords(0, 0, 0x7f3b18ea, 20) + wireLong(0)
            let expected: [Data] = [
                wireWords(0x1e91fc99, 0, 0, 0, 0x7f3b18ea, 30) + wireLong(0),
                resumed, resumed, initial, initial
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testNotificationExceptionsResolveOnlyExistingForumTopics() throws {
        try withAccount { account, engine in
            let forum = try seedForum(42, in: account)
            let channel = wireWords(0xa2a5371e) + wireLong(42)
            let topicNotification = wireWords(0xbec268ef, 0x226e6308) + channel
            let ignored = wireWords(0xbec268ef, 0x9fd40bd8) + channel + wireWords(0x99622c0c, 0)
            let updates = forumUpdates([
                topicNotification + wireWords(11, 0x99622c0c, 4, 2147483647),
                ignored,
                wireWords(0x3354678f),
                topicNotification + wireWords(9, 0x99622c0c, 0)
            ])
            engine.enqueue("account.getNotifyExceptions", [.value(updates), .error("CHANNEL_INVALID")])
            engine.enqueue("messages.getForumTopicsByID", [
                .value(forumPageWire([wireWords(0x023f109b, 9), forumTopicWire(11, date: 100, title: "Muted", icon: 87)])),
                .error("TOPICS_INVALID")
            ])

            let items = try first(_internal_forumChannelTopicNotificationExceptions(account: account, id: forum))
            let item = try XCTUnwrap(items.first)
            XCTAssertEqual(items.count, 1)
            XCTAssertEqual(item.threadId, 11)
            XCTAssertEqual(item.info, EngineMessageHistoryThread.Info(title: "Muted", icon: 87, iconColor: 0x6fb9f0))
            XCTAssertEqual(item.notificationSettings.muteState, .muted(until: Int32.max))
            XCTAssertTrue(try first(_internal_forumChannelTopicNotificationExceptions(account: account, id: forum)).isEmpty)
            XCTAssertTrue(try first(_internal_forumChannelTopicNotificationExceptions(account: account, id: PeerId(404))).isEmpty)

            let peer = forumInputPeer(42)
            let notify = wireWords(0x53577479, 1, 0xb8bc5b0c) + peer
            let byId = wireWords(0xaf0a4a08) + peer
            let expectedNotify: [Data] = [notify, notify]
            let expectedById: [Data] = [byId + wireVector([wireWords(11), wireWords(9)]), byId + wireVector([])]
            XCTAssertEqual(engine.payloads("account.getNotifyExceptions"), expectedNotify)
            XCTAssertEqual(engine.payloads("messages.getForumTopicsByID"), expectedById)
        }
    }

    private func seedForum(_ id: Int64, flags: TelegramChannelFlags = [.isForum], in account: Account) throws -> PeerId {
        let idValue = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
        let peer = TelegramChannel(
            id: idValue, accessHash: .personal(id + 2000), title: "Forum", username: nil, photo: [], creationDate: 1, version: 1,
            participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil,
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil
        )
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
        })
        return idValue
    }

    private func seedTopics(_ peer: PeerId, ids: [Int64], closed: Bool, hidden: Bool, in account: Account) throws {
        let data = MessageHistoryThreadData(
            creationDate: 100, isOwnedByMe: false, author: PeerId(11),
            info: .init(title: "Original", icon: 3, iconColor: 31),
            incomingUnreadCount: 2, isMarkedUnread: true, maxIncomingReadId: 80, maxKnownMessageId: 100,
            maxOutgoingReadId: 83, isClosed: closed, isHidden: hidden,
            notificationSettings: .defaultSettings, isMessageFeeRemoved: false
        )
        let entry = try XCTUnwrap(StoredMessageHistoryThreadInfo(data))
        _ = try first(account.postbox.transaction { transaction in
            let messages = ids.enumerated().map { offset, threadId in
                StoreMessage(
                    id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 100 + Int32(offset)),
                    customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId,
                    timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [],
                    forwardInfo: nil, authorId: nil, text: "Fixture topic", attributes: [], media: []
                )
            }
            _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
            for id in ids {
                transaction.setMessageHistoryThreadInfo(peerId: peer, threadId: id, info: entry)
            }
        })
    }

    private func topic(_ peer: PeerId, _ id: Int64, in account: Account) throws -> MessageHistoryThreadData? {
        try first(account.postbox.transaction { storedMessageHistoryThreadData(transaction: $0, peerId: peer, threadId: id) })
    }

    private func requestPage(
        _ account: Account, peer: PeerId, query: String? = nil, icon: Int64? = nil,
        offset: StoredPeerThreadCombinedState.Index? = nil, limit: Int
    ) throws -> LoadMessageHistoryThreadsResult? {
        try first(_internal_requestMessageHistoryThreads(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peerId: peer, query: query, iconEmojiId: icon, offsetIndex: offset, limit: limit)
        |> map(Optional.some)
        |> `catch` { _ -> Signal<LoadMessageHistoryThreadsResult?, NoError> in .single(nil) })
    }
}
