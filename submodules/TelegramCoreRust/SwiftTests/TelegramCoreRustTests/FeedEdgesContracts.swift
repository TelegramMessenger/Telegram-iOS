import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func feedEdgeText(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
}

private func feedEdgeUserPeer(_ id: Int64) -> Data {
    wireWords(0x59511722) + wireLong(id)
}

private func feedEdgeUser(_ id: Int64, name: String) -> Data {
    wireWords(0xb1b8cc83, 3, 0) + wireLong(id) + wireLong(id + 1000) + feedEdgeText(name)
}

private func feedEdgeMessage(_ id: UInt32, peer: Int64 = 42, date: UInt32 = 7200, text: String? = nil, album: Int64? = nil) -> Data {
    let flags: UInt32 = album == nil ? 0 : (1 << 17)
    let prefix = wireWords(0xf901a47e, flags, 0, id) + feedEdgeUserPeer(peer) + wireWords(date)
    var data = prefix + feedEdgeText(text ?? "Fixture \(id)")
    if let album { data += wireLong(album) }
    return data
}

private func feedEdgePost(_ message: Data) -> Data {
    wireWords(0x7e73b3a5) + message
}

private func feedEdgeGroup(_ messages: [Data]) -> Data {
    wireWords(0x652f4c71) + wireVector(messages)
}

private func feedEdgePage(_ items: [Data], recommendation: Int64? = nil, users: [Data] = []) -> Data {
    var data = wireWords(0xbea16ebd, recommendation == nil ? 0 : 1) + wireVector(items) + wireVector([]) + wireVector(users)
    if let recommendation { data += wireLong(recommendation) }
    return data
}

private func feedEdgeId(_ id: Int32, peer: PeerId = PeerId(42)) -> MessageId {
    MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id)
}

private func feedEdgeEntry(_ ids: [Int32], peer: PeerId = PeerId(42), date: Int32 = 7200, album: Int64? = nil) -> EngineForYouItem {
    let position = EngineFeedPosition(date: date, peerId: peer, id: ids.max() ?? 0)
    return .post(EngineFeedEntry(position: position, messageIds: ids.map { feedEdgeId($0, peer: peer) }, groupingKey: album))
}

private func feedEdgeEntries(_ items: [EngineForYouItem]) -> [EngineFeedEntry] {
    items.compactMap { item in
        if case let .post(entry) = item { return entry }
        return nil
    }
}

private func feedEdgeIds(_ items: [EngineForYouItem]) -> [[Int32]] {
    feedEdgeEntries(items).map { $0.messageIds.map { $0.id } }
}

final class FeedEdgesContracts: OfflineAccountCase {
    private let method = "feed.getForYou"

    private func seedFeed(_ items: [EngineForYouItem], lastShown: Double? = nil, account: Account) throws {
        let cache = try XCTUnwrap(CodableEntry(CachedForYouFeed(items: items)))
        let shown = lastShown.flatMap { CodableEntry(CachedForYouShown(time: $0)) }
        _ = try first(account.postbox.transaction { transaction in
            transaction.putItemCacheEntry(id: forYouFeedCacheEntryId(), entry: cache)
            if let shown {
                transaction.putItemCacheEntry(id: forYouShownCacheEntryId(), entry: shown)
            }
        })
    }

    private func storedFeed(_ account: Account) throws -> [EngineForYouItem] {
        try XCTUnwrap(first(account.postbox.transaction {
            $0.retrieveItemCacheEntry(id: forYouFeedCacheEntryId())?.get(CachedForYouFeed.self)
        })).items
    }

    @MainActor
    func testHeldColdFeedUsesInitialAndContinuationLimitsAndRecoversFromExhaustion() throws {
        try withAccount { account, transport in
            let feed = TelegramEngine(account: account).feed
            let a = feedEdgeMessage(10, date: 7210, album: 51)
            let b = feedEdgeMessage(11, date: 7220, album: 51)
            let c = feedEdgeMessage(12, date: 7230)
            let oldRecommendation: Int64 = 9_007_199_254_740_993
            let marker = wireWords(0x6be7187b)
            transport.enqueue(method, [
                .value(feedEdgePage([feedEdgeGroup([b, a]), marker, feedEdgePost(c)], recommendation: oldRecommendation, users: [feedEdgeUser(42, name: "Feed Peer")])),
                .error("FIXTURE_CONTINUATION_REJECTED"),
                .value(feedEdgePage([marker, feedEdgePost(c)])),
                .value(feedEdgePage([feedEdgePost(feedEdgeMessage(16, date: 7260)), feedEdgeGroup([a, b]), marker], recommendation: 567))
            ])
            let context = feed.forYouFeedContext(requestsHeld: true)
            let cached = try first(context.state |> filter { $0.didLoadSnapshot })
            XCTAssertEqual(cached.items, [])
            XCTAssertTrue(cached.acceptsLoadMoreBesidesRefresh)
            XCTAssertFalse(cached.isLoadingMore)
            context.loadMore()
            let noRequests: [Data] = []
            XCTAssertEqual(transport.payloads(method), noRequests)

            context.releaseRequests()
            let opened = try first(context.state |> filter { !$0.isLoadingMore && feedEdgeIds($0.items) == [[10, 11], [12]] })
            XCTAssertEqual(opened.items.count, 3)
            XCTAssertEqual(opened.items.dropFirst().first, .interests)
            let entries = feedEdgeEntries(opened.items)
            XCTAssertEqual(entries.first?.position, .init(date: 7220, peerId: PeerId(42), id: 11))
            XCTAssertEqual(entries.first?.groupingKey, 51)
            XCTAssertEqual(entries.first?.recommendations, [
                .init(messageId: feedEdgeId(11), id: oldRecommendation, rank: 1),
                .init(messageId: feedEdgeId(10), id: oldRecommendation, rank: 1)
            ])
            XCTAssertEqual(entries.last?.recommendations, [.init(messageId: feedEdgeId(12), id: oldRecommendation, rank: 2)])
            XCTAssertEqual(try storedFeed(account), opened.items)
            XCTAssertEqual(try first(account.postbox.transaction { ($0.getPeer(PeerId(42)) as? TelegramUser)?.firstName }), "Feed Peer")

            context.loadMore()
            let failed = try first(context.state |> filter { $0.hasError })
            XCTAssertFalse(failed.isLoadingMore)
            XCTAssertFalse(failed.isExhausted)
            XCTAssertTrue(failed.acceptsLoadMoreBesidesRefresh)
            XCTAssertEqual(failed.items, opened.items)
            XCTAssertEqual(try storedFeed(account), opened.items)

            context.loadMore()
            let exhausted = try first(context.state |> filter { $0.isExhausted })
            XCTAssertFalse(exhausted.hasError)
            XCTAssertFalse(exhausted.acceptsLoadMoreBesidesRefresh)
            XCTAssertEqual(exhausted.items.last, .interests)
            XCTAssertEqual(feedEdgeIds(exhausted.items), [[10, 11], [12]])
            context.loadMore()
            context.refresh()
            let refreshed = try first(context.state |> filter { !$0.isRefreshing && feedEdgeIds($0.items).first == [16] })
            XCTAssertFalse(refreshed.isExhausted)
            XCTAssertTrue(refreshed.acceptsLoadMoreBesidesRefresh)
            XCTAssertEqual(feedEdgeIds(refreshed.items), [[16], [10, 11], [12]])
            XCTAssertEqual(refreshed.items.last, .interests)
            let recs = feedEdgeEntries(refreshed.items).dropFirst().first?.recommendations
            XCTAssertEqual(recs, [.init(messageId: feedEdgeId(10), id: 567, rank: 2), .init(messageId: feedEdgeId(11), id: 567, rank: 2)])
            XCTAssertEqual(try storedFeed(account), refreshed.items)
            let requestPayloads: [Data] = [wireWords(0x33b8e5eb, 0, 100), wireWords(0x33b8e5eb, 0, 40), wireWords(0x33b8e5eb, 0, 40), wireWords(0x33b8e5eb, 2, 100)]
            XCTAssertEqual(transport.payloads(method), requestPayloads)
        }
    }

    @MainActor
    func testShownTimeAndModerationChangeOnlyTheStoredSnapshotAndRespectItsCap() throws {
        try withAccount { account, transport in
            let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(80))
            let anotherChannel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(81))
            let album = feedEdgeEntry([1, 2], peer: channel, album: 912)
            let branch = feedEdgeEntry([3], peer: anotherChannel)
            let tail = (10...315).map { feedEdgeEntry([Int32($0)]) }
            let original = [album, .interests, branch] + tail
            try seedFeed(original, lastShown: 100.25, account: account)
            let context = TelegramEngine(account: account).feed.forYouFeedContext(requestsHeld: true)
            XCTAssertFalse(context.dropUnseenTail(shownMessageIds: [feedEdgeId(1, peer: channel)], interestsShown: true, restartsLoadMore: false))
            let loaded = try first(context.state |> filter { $0.didLoadSnapshot })
            XCTAssertEqual(loaded.items, original)
            XCTAssertEqual(loaded.lastShownTime, 100.25)
            context.noteShown(at: 7_204.625)
            XCTAssertEqual(context.currentState.lastShownTime, 7_204.625)
            XCTAssertEqual(try first(context.state).lastShownTime, 100.25)
            let shown = try first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: forYouShownCacheEntryId())?.get(CachedForYouShown.self) })
            XCTAssertEqual(shown?.time, 7_204.625)
            XCTAssertEqual(try storedFeed(account), original)

            context.setPostDisliked(messageId: feedEdgeId(99, peer: channel), disliked: false)
            context.setChannelPostsHidden(peerId: channel, hidden: false)
            XCTAssertEqual(try storedFeed(account), original)
            context.setPostDisliked(messageId: feedEdgeId(2, peer: channel), disliked: true)
            let disliked = [.interests, branch] + Array(tail.prefix(298))
            XCTAssertEqual(try storedFeed(account), disliked)
            context.setChannelPostsHidden(peerId: anotherChannel, hidden: true)
            XCTAssertEqual(try storedFeed(account), [.interests] + Array(tail.prefix(299)))

            context.setPostDisliked(messageId: feedEdgeId(2, peer: channel), disliked: false)
            XCTAssertEqual(try storedFeed(account), [album, .interests] + Array(tail.prefix(298)))
            context.setChannelPostsHidden(peerId: anotherChannel, hidden: false)
            XCTAssertEqual(try storedFeed(account), Array(original.prefix(300)))
            XCTAssertEqual(context.currentState.items, original)
            let reopened = TelegramEngine(account: account).feed.forYouFeedContext(requestsHeld: true)
            let restored = try first(reopened.state |> filter { $0.didLoadSnapshot })
            XCTAssertEqual(restored.items, Array(original.prefix(300)))
            XCTAssertEqual(restored.lastShownTime, 7_204.625)
            let requests: [Data] = []
            XCTAssertEqual(transport.payloads(method), requests)
        }
    }

    func testForYouSearchStoresRowsAndRecommendationsWithoutChangingTheOpenFeed() throws {
        try withAccount { account, transport in
            try seedUsers([42], in: account)
            let feed = TelegramEngine(account: account).feed
            let snapshot = [feedEdgeEntry([1]), .interests, feedEdgeEntry([2])]
            try seedFeed(snapshot, account: account)
            let context = feed.forYouFeedContext(requestsHeld: true)
            _ = try first(context.state |> filter { $0.didLoadSnapshot })

            let match = feedEdgeMessage(51, date: 7262, text: "Original", album: 701)
            let next = feedEdgeMessage(52, date: 7232, text: "Second", album: 701)
            let single = feedEdgeMessage(53, date: 7218)
            let missing = wireWords(0x90a6ca84, 1, 99) + feedEdgeUserPeer(42)
            let translation = TranslationMessageAttribute(text: "Traduit", entities: [], toLang: "fr")
            let id = feedEdgeId(51)
            let previous = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: 701, threadId: nil, timestamp: 7200,
                flags: [], tags: [], globalTags: [], localTags: [.OutgoingLiveLocation], forwardInfo: nil, authorId: PeerId(42), text: "Original",
                attributes: [translation], media: [])
            _ = try first(account.postbox.transaction { $0.addMessages([previous], location: .Random) })
            let recommendation: Int64 = 9_007_199_254_740_995
            transport.enqueue(method, [
                .value(feedEdgePage([
                    feedEdgePost(missing), wireWords(0x6be7187b), feedEdgeGroup([match, missing, next]), feedEdgePost(single)
                ], recommendation: recommendation, users: [feedEdgeUser(42, name: "Search Peer")])),
                .value(feedEdgePage([wireWords(0x6be7187b)])),
                .error("FIXTURE_SEARCH_REJECTED")
            ])
            let query = "orchids 🌱"
            let results = try XCTUnwrap(first(feed.searchForYouPosts(query: query, limit: 23)))
            XCTAssertEqual(results.map { $0.messageIds.map { $0.id } }, [[51, 52], [53]])
            let group = try XCTUnwrap(results.first)
            XCTAssertEqual(group.position, .init(date: 7262, peerId: PeerId(42), id: 51))
            XCTAssertEqual(group.groupingKey, 701)
            XCTAssertEqual(group.recommendations, [
                .init(messageId: feedEdgeId(51), id: recommendation, rank: 2),
                .init(messageId: feedEdgeId(52), id: recommendation, rank: 2)
            ])
            XCTAssertEqual(results.last?.recommendations, [.init(messageId: feedEdgeId(53), id: recommendation, rank: 3)])
            let stored = try XCTUnwrap(first(account.postbox.transaction { $0.getMessage(id) }))
            XCTAssertEqual(stored.timestamp, 7262)
            XCTAssertEqual(stored.groupingKey, 701)
            XCTAssertTrue(stored.localTags.contains(.OutgoingLiveLocation))
            XCTAssertFalse(stored.flags.contains(.Incoming))
            XCTAssertEqual(stored.attributes.compactMap { $0 as? TranslationMessageAttribute }, [translation])
            XCTAssertEqual(try first(account.postbox.transaction { $0.getMessage(feedEdgeId(52))?.text }), "Second")
            XCTAssertNil(try first(account.postbox.transaction { $0.getMessage(feedEdgeId(99)) }))
            XCTAssertEqual(try first(account.postbox.transaction { ($0.getPeer(PeerId(42)) as? TelegramUser)?.firstName }), "Search Peer")

            XCTAssertEqual(try first(feed.searchForYouPosts(query: "", limit: 1)), [])
            XCTAssertNil(try first(feed.searchForYouPosts(query: "rejected", limit: 5)))
            XCTAssertEqual(try first(context.state).items, snapshot)
            XCTAssertEqual(try storedFeed(account), snapshot)
            let prefix = wireWords(0x33b8e5eb, 1)
            let expected: [Data] = [prefix + feedEdgeText(query) + wireWords(23), prefix + feedEdgeText("") + wireWords(1), prefix + feedEdgeText("rejected") + wireWords(5)]
            XCTAssertEqual(transport.payloads(method), expected)
        }
    }

    @MainActor
    func testReplacingRefreshAnswersEachCallerOnceAndCancelsOldContinuation() throws {
        try withAccount { account, transport in
            try seedUsers([42], in: account)
            let snapshot = [feedEdgeEntry([10]), .interests, feedEdgeEntry([11])]
            try seedFeed(snapshot, account: account)
            let context = TelegramEngine(account: account).feed.forYouFeedContext(requestsHeld: true)
            _ = try first(context.state |> filter { $0.didLoadSnapshot })
            let outcomes = Atomic<[ForYouFeedContext.ReplacementResult]>(value: [])
            func record(_ result: ForYouFeedContext.ReplacementResult) { _ = outcomes.modify { $0 + [result] } }

            context.refreshReplacing(completion: record)
            context.refreshReplacing(completion: record)
            XCTAssertEqual(outcomes.with { $0 }, [.kept])
            context.cancelReplacingRefresh()
            context.cancelReplacingRefresh()
            context.releaseRequests()
            context.releaseRequests()
            XCTAssertEqual(outcomes.with { $0 }, [.kept, .kept])
            let noRequests: [Data] = []
            XCTAssertEqual(transport.payloads(method), noRequests)
            XCTAssertFalse(context.currentState.isRefreshing)

            context.refresh()
            XCTAssertTrue(context.currentState.isRefreshing)
            context.refreshReplacing(completion: record)
            let takenOver: [Data] = [wireWords(0x33b8e5eb, 2, 100)]
            XCTAssertEqual(transport.payloads(method), takenOver)
            context.cancelReplacingRefresh()
            XCTAssertFalse(context.currentState.isRefreshing)
            XCTAssertEqual(outcomes.with { $0 }, [.kept, .kept, .kept])
            XCTAssertEqual(context.currentState.items, snapshot)

            context.loadMore()
            XCTAssertTrue(context.currentState.isLoadingMore)
            let replacement = feedEdgePage([feedEdgePost(feedEdgeMessage(20)), wireWords(0x6be7187b), feedEdgePost(feedEdgeMessage(21))], recommendation: 411)
            transport.enqueue(method, [.value(replacement), .value(feedEdgePage([wireWords(0x6be7187b)])), .error("REFRESH_REJECTED")])
            let callbackOrder = Atomic<[String]>(value: [])
            let stateChanged = expectation(description: "Replacement feed arrived")
            let stateObserver = (context.state
            |> filter { feedEdgeIds($0.items) == [[20], [21]] }
            |> take(1)).start(next: { _ in
                _ = callbackOrder.modify { $0 + ["state"] }
                stateChanged.fulfill()
            })
            defer { stateObserver.dispose() }
            context.refreshReplacing { result in
                record(result)
                _ = callbackOrder.modify { $0 + ["callback"] }
            }
            wait(for: [stateChanged], timeout: 5)
            XCTAssertEqual(callbackOrder.with { $0 }, ["callback", "state"])
            XCTAssertEqual(outcomes.with { $0 }, [.kept, .kept, .kept, .replaced])
            let replaced = context.currentState
            XCTAssertEqual(feedEdgeIds(replaced.items), [[20], [21]])
            XCTAssertEqual(replaced.items.dropFirst().first, .interests)
            XCTAssertFalse(replaced.isLoadingMore)
            XCTAssertFalse(replaced.isRefreshing)
            XCTAssertFalse(replaced.isExhausted)
            XCTAssertEqual(try storedFeed(account), replaced.items)

            let empty = expectation(description: "Interests-only refresh kept the feed")
            context.refreshReplacing { result in
                record(result)
                empty.fulfill()
            }
            wait(for: [empty], timeout: 5)
            XCTAssertEqual(context.currentState.items, replaced.items)
            let failure = expectation(description: "Offline failure kept the feed")
            context.refreshReplacing { result in
                record(result)
                failure.fulfill()
            }
            wait(for: [failure], timeout: 5)
            XCTAssertEqual(outcomes.with { $0 }, [.kept, .kept, .kept, .replaced, .kept, .kept])
            XCTAssertEqual(context.currentState.items, replaced.items)
            XCTAssertFalse(context.currentState.hasError)
            XCTAssertEqual(try storedFeed(account), replaced.items)
            let payloads: [Data] = [
                wireWords(0x33b8e5eb, 2, 100), wireWords(0x33b8e5eb, 0, 40),
                wireWords(0x33b8e5eb, 2, 100), wireWords(0x33b8e5eb, 2, 100), wireWords(0x33b8e5eb, 2, 100)
            ]
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    @MainActor
    func testDroppingUnseenTailPreservesVisibleAlbumAndRestartsOnlyThePendingRequest() throws {
        try withAccount { account, transport in
            try seedUsers([42], in: account)
            let visible = feedEdgeEntry([11, 12], album: 800)
            let hidden = feedEdgeEntry([19])
            let tail = feedEdgeEntry([27])
            let snapshot = [visible, hidden, .interests, tail]
            try seedFeed(snapshot, account: account)
            let context = TelegramEngine(account: account).feed.forYouFeedContext(requestsHeld: false)
            _ = try first(context.state |> filter { $0.didLoadSnapshot })
            XCTAssertFalse(context.dropUnseenTail(shownMessageIds: [feedEdgeId(27)], interestsShown: true, restartsLoadMore: false))
            context.loadMore()
            XCTAssertTrue(context.currentState.isLoadingMore)
            XCTAssertFalse(context.dropUnseenTail(shownMessageIds: [feedEdgeId(99)], interestsShown: true, restartsLoadMore: true))
            XCTAssertTrue(context.currentState.isLoadingMore)
            XCTAssertEqual(context.currentState.items, snapshot)
            transport.enqueue(method, [.value(feedEdgePage([feedEdgePost(feedEdgeMessage(44, date: 7330))], recommendation: 591))])

            let loadingFlags = Atomic<[Bool]>(value: [])
            let view = context.state.start(next: { state in
                _ = loadingFlags.modify { $0 + [state.isLoadingMore] }
            })
            defer { view.dispose() }
            XCTAssertTrue(context.dropUnseenTail(shownMessageIds: [feedEdgeId(12)], interestsShown: true, restartsLoadMore: true))
            XCTAssertTrue(context.currentState.isLoadingMore)
            XCTAssertEqual(context.currentState.items, [visible, hidden, .interests])
            let received = try first(context.state |> filter { !$0.isLoadingMore && feedEdgeIds($0.items).last == [44] })
            XCTAssertEqual(feedEdgeIds(received.items), [[11, 12], [19], [44]])
            XCTAssertEqual(received.items.dropFirst(2).first, .interests)
            XCTAssertEqual(loadingFlags.with { $0 }, [true, true, false])
            XCTAssertEqual(try storedFeed(account), received.items)

            context.loadMore()
            XCTAssertTrue(context.currentState.isLoadingMore)
            XCTAssertTrue(context.dropUnseenTail(shownMessageIds: [feedEdgeId(44)], interestsShown: false, restartsLoadMore: false))
            XCTAssertFalse(context.currentState.isLoadingMore)
            XCTAssertEqual(context.currentState.items, received.items)
            XCTAssertEqual(try storedFeed(account), received.items)
            XCTAssertTrue(context.dropUnseenTail(shownMessageIds: [feedEdgeId(11)], interestsShown: false, restartsLoadMore: false))
            XCTAssertEqual(context.currentState.items, [visible])
            XCTAssertEqual(try storedFeed(account), [visible])
            XCTAssertTrue(context.currentState.acceptsLoadMoreBesidesRefresh)
            let payloads: [Data] = Array(repeating: wireWords(0x33b8e5eb, 0, 40), count: 3)
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    @MainActor
    func testPullReplacementIsConsumedOnRefusalAndDropsOnlyBelowTheLastShownPost() throws {
        try withAccount { account, transport in
            try seedUsers([42], in: account)
            let oldTop = feedEdgeEntry([20])
            let oldTail = feedEdgeEntry([30])
            try seedFeed([oldTop, .interests, oldTail], account: account)
            let context = TelegramEngine(account: account).feed.forYouFeedContext(requestsHeld: false)
            _ = try first(context.state |> filter { $0.didLoadSnapshot })
            context.replaceWithLastRefresh(shownMessageIds: [feedEdgeId(20)])
            XCTAssertEqual(context.currentState.items, [oldTop, .interests, oldTail])
            let count = forYouReplacingRefreshMinimumPosts
            let firstIds = (0..<count).map { UInt32(100 + $0) }
            let secondIds = (0..<count).map { UInt32(100 + count + $0) }
            let firstPage = firstIds.map { feedEdgePost(feedEdgeMessage($0)) } + [feedEdgePost(feedEdgeMessage(20))]
            let secondPage = secondIds.map { feedEdgePost(feedEdgeMessage($0)) } + [feedEdgePost(feedEdgeMessage(20))]
            transport.enqueue(method, [.value(feedEdgePage(firstPage, recommendation: 440)), .value(feedEdgePage(secondPage, recommendation: 550))])
            context.refresh()
            let firstPull = try first(context.state |> filter { !$0.isRefreshing && feedEdgeIds($0.items).first == [100] })
            XCTAssertEqual(feedEdgeIds(firstPull.items), firstIds.map { [Int32($0)] } + [[20], [30]])
            context.replaceWithLastRefresh(shownMessageIds: [feedEdgeId(30)])
            XCTAssertEqual(context.currentState.items, firstPull.items)
            context.replaceWithLastRefresh(shownMessageIds: [feedEdgeId(100)])
            XCTAssertEqual(context.currentState.items, firstPull.items)

            context.refresh()
            let secondStart = Int32(100 + count)
            let secondPull = try first(context.state |> filter { !$0.isRefreshing && feedEdgeIds($0.items).first == [secondStart] })
            XCTAssertEqual(feedEdgeIds(secondPull.items), secondIds.map { [Int32($0)] } + firstIds.map { [Int32($0)] } + [[20], [30]])
            context.replaceWithLastRefresh(shownMessageIds: [feedEdgeId(secondStart)])
            let replaced = context.currentState
            XCTAssertEqual(feedEdgeIds(replaced.items), secondIds.map { [Int32($0)] } + [[20]])
            XCTAssertEqual(replaced.items.last, .interests)
            XCTAssertFalse(replaced.isExhausted)
            let overlap = try XCTUnwrap(feedEdgeEntries(replaced.items).last)
            XCTAssertEqual(overlap.recommendations, [.init(messageId: feedEdgeId(20), id: 550, rank: Int32(count + 1))])
            XCTAssertEqual(try storedFeed(account), replaced.items)
            let payloads: [Data] = Array(repeating: wireWords(0x33b8e5eb, 2, 100), count: 2)
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }
}
