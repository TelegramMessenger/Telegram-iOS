import Foundation
import XCTest
import Postbox
import TelegramApi
@testable import TelegramCore

final class FeedApiConversionTests: XCTestCase {
    private let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(77))

#if TELEGRAM_NEWS_FEED_API
    func testPositionRoundTripsThroughApi() {
        let position = EngineFeedPosition(date: 1_700_000_000, peerId: self.channel, id: 42)
        XCTAssertEqual(EngineFeedPosition(apiPosition: position.apiPosition), position)
    }

    func testFeedMessagesCarryTheirPositions() {
        let read = EngineFeedPosition(date: 10, peerId: self.channel, id: 1)
        let max = EngineFeedPosition(date: 20, peerId: self.channel, id: 2)
        let result = Api.feed.FeedMessages.feedMessages(.init(flags: (1 << 0) | (1 << 2), maxPosition: max.apiPosition, minPosition: nil, readMaxPosition: read.apiPosition, messages: [], chats: [], users: []))
        guard case let .page(page) = parseFeedMessages(result) else {
            XCTFail("expected a page")
            return
        }
        XCTAssertEqual(page.maxPosition, max)
        XCTAssertNil(page.minPosition)
        XCTAssertEqual(page.readMaxPosition, read)
    }

    func testFeedNotModified() {
        guard case .notModified = parseFeedMessages(.feedMessagesNotModified) else {
            XCTFail("expected notModified")
            return
        }
    }

    func testForYouKeepsItemOrder() {
        let message = Api.Message.messageEmpty(.init(flags: 1 << 0, id: 5, peerId: .peerChannel(.init(channelId: 77))))
        let result = Api.feed.ForYouFeed.forYouFeed(.init(flags: 0, items: [.feedItemInterestCategories, .feedItemMessage(.init(message: message))], chats: [], users: [], recommendationId: nil))
        let parsed = parseForYouFeed(result)
        XCTAssertEqual(parsed.elements.count, 2)
        guard case .interests = parsed.elements[0], case .message = parsed.elements[1] else {
            XCTFail("wrong order")
            return
        }
    }

    func testForYouKeepsAMessageGroupAsOneElement() {
        let album = [5, 6].map { Api.Message.messageEmpty(.init(flags: 1 << 0, id: $0, peerId: .peerChannel(.init(channelId: 77)))) }
        let single = Api.Message.messageEmpty(.init(flags: 1 << 0, id: 7, peerId: .peerChannel(.init(channelId: 77))))
        let result = Api.feed.ForYouFeed.forYouFeed(.init(flags: 0, items: [.feedItemMessageGroup(.init(messages: album)), .feedItemMessage(.init(message: single))], chats: [], users: [], recommendationId: nil))
        let parsed = parseForYouFeed(result)
        XCTAssertEqual(parsed.elements.count, 2)
        guard case let .messageGroup(messages) = parsed.elements[0], case .message = parsed.elements[1] else {
            XCTFail("expected a group, then a message")
            return
        }
        XCTAssertEqual(messages.compactMap { $0.id()?.id }, [5, 6])
    }
#endif

    func testRanksCountUnstoredAlbumMembersAndSkipInterestBlocks() throws {
        let peer = Api.Peer.peerChannel(.init(channelId: 77))
        let makeMessage: (Int32) -> Api.Message = { id in
            .messageEmpty(.init(flags: 1, id: id, peerId: peer))
        }
        let first = [makeMessage(9), makeMessage(5)]
        let last = makeMessage(7)
        let elements: [ParsedForYouElement] = [.messageGroup(first), .interests, .message(last)]
        let ranks = forYouRecommendations(elements, recommendationId: 551)
        let firstId = try XCTUnwrap(first[0].id())
        let secondId = try XCTUnwrap(first[1].id())
        let lastId = try XCTUnwrap(last.id())
        XCTAssertEqual(ranks[firstId]?.rank, 1)
        XCTAssertEqual(ranks[secondId]?.rank, 2)
        XCTAssertEqual(ranks[lastId]?.rank, 3)

        let stored = [secondId, lastId].map { FeedPageMessage(id: $0, timestamp: 100, groupingKey: nil) }
        let items = forYouItems(from: forYouBatchElements(elements, storedById: Dictionary(uniqueKeysWithValues: stored.map { ($0.id, $0) })), recommendations: ranks)
        guard case let .post(album) = items[0], case let .post(post) = items[2] else {
            return XCTFail("Expected an album, interests and a post")
        }
        XCTAssertEqual(album.recommendations?.first?.rank, 2)
        XCTAssertEqual(post.recommendations?.first?.rank, 3)
        XCTAssertEqual(post.recommendations?.first?.id, 551)
        if ProcessInfo.processInfo.environment["NEWS_TELEMETRY_PROOF"] == "1" {
            print("NEWS_PROOF|Feed 551|Post 9 rank 1; album post 5 rank 2; post 7 rank 3")
        }
        let cached = CachedForYouFeed(items: items)
        XCTAssertEqual(CodableEntry(cached)?.get(CachedForYouFeed.self), cached)
    }

    func testAlbumMergedAcrossResponsesRetainsEachResponseIdentity() throws {
        let id1 = MessageId(peerId: self.channel, namespace: Namespaces.Message.Cloud, id: 1)
        let id2 = MessageId(peerId: self.channel, namespace: Namespaces.Message.Cloud, id: 2)
        let first = EngineFeedRecommendation(messageId: id1, id: 100, rank: 3)
        let second = EngineFeedRecommendation(messageId: id2, id: 101, rank: 1)
        let firstPage = forYouItems(from: [.message(.init(id: id1, timestamp: 10, groupingKey: 1))], recommendations: [id1: first])
        let secondPage = forYouItems(from: [.message(.init(id: id2, timestamp: 20, groupingKey: 1))], recommendations: [id2: second])
        let combined = appendingForYouBatch(firstPage, secondPage)
        XCTAssertEqual(combined.count, 1)
        guard case let .post(album) = try XCTUnwrap(combined.first) else { return XCTFail("Expected a post") }
        XCTAssertEqual(album.recommendations, [first, second])
    }

    func testLegacyCacheDecodesWithoutAttribution() throws {
        struct LegacyEntry: Codable {
            let position: EngineFeedPosition
            let messageIds: [MessageId]
            let groupingKey: Int64?
        }
        let messageId = MessageId(peerId: self.channel, namespace: Namespaces.Message.Cloud, id: 7)
        let legacy = LegacyEntry(position: .init(date: 100, peerId: self.channel, id: 7), messageIds: [messageId], groupingKey: nil)
        let decoded = try XCTUnwrap(CodableEntry(legacy)?.get(EngineFeedEntry.self))
        XCTAssertEqual(decoded.messageIds, [messageId])
        XCTAssertNil(decoded.recommendations)
    }

    func testForYouBatchTakesAGroupsStoredMessages() {
        let peer = Api.Peer.peerChannel(.init(channelId: 77))
        let elements: [ParsedForYouElement] = [
            .messageGroup([5, 6, 8].map { Api.Message.messageEmpty(.init(flags: 1 << 0, id: $0, peerId: peer)) }),
            .interests,
            .messageGroup([9].map { Api.Message.messageEmpty(.init(flags: 1 << 0, id: $0, peerId: peer)) }),
            .message(Api.Message.messageEmpty(.init(flags: 1 << 0, id: 7, peerId: peer)))
        ]
        var stored: [MessageId: FeedPageMessage] = [:]
        for id: Int32 in [5, 6, 7] {
            let messageId = MessageId(peerId: self.channel, namespace: Namespaces.Message.Cloud, id: id)
            stored[messageId] = FeedPageMessage(id: messageId, timestamp: 100, groupingKey: 1)
        }
        // 8 and 9 were not stored: the first group keeps what was, the second has nothing left and is dropped.
        XCTAssertEqual(forYouBatchElements(elements, storedById: stored), [
            .group([5, 6].map { stored[MessageId(peerId: self.channel, namespace: Namespaces.Message.Cloud, id: $0)]! }),
            .interests,
            .message(stored[MessageId(peerId: self.channel, namespace: Namespaces.Message.Cloud, id: 7)]!)
        ])
    }

#if TELEGRAM_NEWS_FEED_API
    func testInterestCategories() {
        let result = Api.feed.InterestCategories.interestCategories(.init(categories: [
            .interestCategory(.init(flags: 1 << 0, id: 3, title: "AI", emoji: "🤖", emojiDocumentId: nil)),
            .interestCategory(.init(flags: 1 << 1, id: 4, title: "Crypto", emoji: nil, emojiDocumentId: 99))
        ], selected: [4]))
        XCTAssertEqual(parseInterestCategories(result), EngineInterestCategories(categories: [
            EngineInterestCategory(id: 3, title: "AI", emoji: "🤖", emojiFileId: nil),
            EngineInterestCategory(id: 4, title: "Crypto", emoji: nil, emojiFileId: 99)
        ], selectedIds: [4]))
        XCTAssertNil(parseInterestCategories(.interestCategoriesNotModified))
    }
#endif
}
