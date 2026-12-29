import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func storyStatsString(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    let length = bytes.count
    var result = length < 254 ? Data([UInt8(length)]) : Data([254, UInt8(truncatingIfNeeded: length), UInt8(truncatingIfNeeded: length >> 8), UInt8(truncatingIfNeeded: length >> 16)])
    result.append(bytes)
    result.append(Data(count: (4 - result.count % 4) % 4))
    return result
}

private func storyStatsLoadedGraph(_ json: String, token: String? = nil) -> Data {
    wireWords(0x8ea464b6, token == nil ? 0 : 1, 0x7d748d04) + storyStatsString(json) + (token.map(storyStatsString) ?? Data())
}

private func storyStatsPendingGraph(_ token: String) -> Data {
    wireWords(0x4a27eb2d) + storyStatsString(token)
}

private func storyStatsFailedGraph(_ error: String) -> Data {
    wireWords(0xbedc9822) + storyStatsString(error)
}

private func storyStatsChannelId(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
}

private func storyStatsGroupId(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id))
}

private func storyStatsInputChannelPeer(_ id: Int64) -> Data {
    wireWords(0x27bcbbfc) + wireLong(id) + wireLong(id + 2000)
}

private func storyStatsUser(_ id: Int64, name: String) -> Data {
    wireWords(0xb1b8cc83, 3, 0) + wireLong(id) + wireLong(id + 1000) + storyStatsString(name)
}

private func storyStatsGroup(_ id: Int64, title: String) -> Data {
    wireWords(0x41cbf256, 0) + wireLong(id) + storyStatsString(title) + wireWords(0x37c1011c, 7, 7200, 1)
}

private func storyStatsUserPeer(_ id: Int64) -> Data {
    wireWords(0x59511722) + wireLong(id)
}

private func storyStatsForwardMessage(_ id: UInt32, peer: Int64, author: Int64, caption: String) -> Data {
    let header = wireWords(0x01f2bf4a, 0xf901a47e, 1 << 8, 0, id) + storyStatsUserPeer(author)
    let group = wireWords(0x36c6019a) + wireLong(peer)
    return header + group + wireWords(7400) + storyStatsString(caption)
}

private func storyStatsRichStory(_ id: UInt32, caption: String) -> Data {
    let flags: UInt32 = (1 << 0) | (1 << 1) | (1 << 2) | (1 << 3) | (1 << 5) | (1 << 7) | (1 << 10) | (1 << 11) | (1 << 14) | (1 << 15) | (1 << 16) | (1 << 17) | (1 << 18) | (1 << 19) | (1 << 20)
    let from = wireWords(0xb826e150, 14) + storyStatsString("Source") + wireWords(66)
    let header = wireWords(0x53a1f8f1, flags, id, 7200) + storyStatsUserPeer(42) + from + wireWords(2_100_000_000)
    let text = storyStatsString(caption) + wireVector([wireWords(0xbd610bc9, 0, 3)])
    let position = wireWords(0xb2a2f663, 0) + wireLong(Int64(bitPattern: Double(10.25).bitPattern))
        + wireLong(Int64(bitPattern: Double(-20.5).bitPattern)) + wireLong(0)
    let media = wireWords(0x56e0d474) + position
    let coordinates = wireWords(0xcfc9e002, 0) + [5.0, 8, 15, 20, 0].map { wireLong(Int64(bitPattern: $0.bitPattern)) }.reduce(Data(), +)
    let area = wireWords(0x37381085) + coordinates + storyStatsString("https://example.test/story")
    let reaction = wireWords(0x1b2286b8) + storyStatsString("👍")
    let reactionCount = wireWords(0xa3d1cb80, 1, 0) + reaction + wireWords(5)
    let views = wireWords(0x1f68f201, 31, 31, 4) + wireVector([reactionCount]) + wireWords(7) + wireVector([wireLong(42), wireLong(99)])
    let document = wireWords(0x8fd4c4d8, 0) + wireLong(95) + wireLong(-95) + storyStatsString("") + wireWords(7200)
    let music = document + storyStatsString("audio/mpeg") + wireLong(128) + wireWords(2) + wireVector([])
    let privacy = wireVector([wireWords(0x65427b82)])
    return header + text + media + wireVector([area]) + privacy + views + reaction + wireVector([wireWords(3), wireWords(6)]) + music
}

private func storyStatsForwardStory(peer: Int64, story: Data) -> Data {
    wireWords(0xedf3add0) + storyStatsUserPeer(peer) + story
}

private func storyStatsForwards(count: UInt32, records: [Data] = [], next: String? = nil, chats: [Data] = [], users: [Data] = []) -> Data {
    let header = wireWords(0x93037e20, next == nil ? 0 : 1, count)
    return header + wireVector(records) + (next.map(storyStatsString) ?? Data()) + wireVector(chats) + wireVector(users)
}

final class StoryStatsEdgesContracts: OfflineAccountCase {
    private func seedChannel(_ account: Account, id: Int64, statsDatacenter: Int32?, addressable: Bool = true) throws -> PeerId {
        let peerId = storyStatsChannelId(id)
        let peer = TelegramChannel(
            id: peerId, accessHash: addressable ? .genericPublic(id + 2000) : nil, title: "Stats Channel", username: nil, photo: [],
            creationDate: 100, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil, linkedCommunityId: nil
        )
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
            if let statsDatacenter {
                transaction.updatePeerCachedData(peerIds: [peerId]) { _, _ in
                    CachedChannelData().withUpdatedStatsDatacenterId(statsDatacenter)
                }
            }
        })
        return peerId
    }

    private func stat(_ context: StoryStatsContext) throws -> StoryStats {
        let signal = context.state |> mapToSignal { state -> Signal<StoryStats, NoError> in
            state.stats.map { .single($0) } ?? .complete()
        }
        return try first(signal)
    }

    private func forwardIds(_ state: StoryStatsPublicForwardsContext.State) -> [String] {
        state.forwards.map { item in
            switch item {
            case let .message(message): return "message/\(message.id.id)"
            case let .story(_, story): return "story/\(story.id)"
            }
        }
    }

    @MainActor
    func testStoryStatsDeriveGraphDeltasFromFirstTwoNumericXAxisValuesOrUseDailyFallback() throws {
        try withAccount { account, engine in
            let peer = try seedChannel(account, id: 61, statsDatacenter: 2)
            let method = "stats.getStoryStats"
            let cases: [(String, Int64)] = [
                (#"{"columns":[["x",7200000,3600000,0],["views",4,5,6]]}"#, 3600),
                (#"{"columns":[["x","skip",9007199254740993,9007199254740994],["views",4,5,6]]}"#, 0),
                (#"{"columns":[["x",9007199254740993,9007199254739493],["views",4,5]]}"#, 1),
                (#"{"columns":[["x",100],["views",5]]}"#, 86400),
                (#"{"columns":[["x",100,9000]]}"#, 86400),
                (#"{"columns":[["date",0,1000],["views",4,5]]}"#, 86400)
            ]
            engine.enqueue(method, cases.map { json, _ in
                .value(wireWords(0x50cd067c) + storyStatsLoadedGraph(json, token: "zoom") + storyStatsPendingGraph("reactions"))
            })

            for (index, fixture) in cases.enumerated() {
                let context = StoryStatsContext(account: account, peerId: peer, storyId: Int32(index + 71))
                let stats = try stat(context)
                XCTAssertEqual(stats, StoryStats(interactionsGraph: .Loaded(token: "zoom", data: fixture.0), interactionsGraphDelta: fixture.1, reactionsGraph: .OnDemand(token: "reactions")))
            }
            let expected: [Data] = cases.indices.map {
                wireWords(0x374fef40, 0) + storyStatsInputChannelPeer(61) + wireWords(UInt32($0 + 71))
            }
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    @MainActor
    func testStoryStatsRetriesOnWorkerThenLoadsZoomGraphsWithoutChangingContextState() throws {
        try withAccount { account, engine in
            let peer = try seedChannel(account, id: 61, statsDatacenter: 3)
            let statsMethod = "stats.getStoryStats"
            let graphMethod = "stats.loadAsyncGraph"
            engine.enqueue(statsMethod, [
                .error("TEMPORARY_STATS_FAILURE"),
                .value(wireWords(0x50cd067c) + storyStatsPendingGraph("pending") + storyStatsFailedGraph("unavailable"))
            ])
            let detail = #"{"columns":[["x",0,1000],["views",2,3]]}"#
            engine.enqueue(graphMethod, [
                .value(storyStatsLoadedGraph(detail, token: "second-zoom")),
                .value(storyStatsPendingGraph("later")),
                .value(storyStatsFailedGraph("graph expired")),
                .error("GRAPH_INVALID")
            ])

            let context = StoryStatsContext(account: account, peerId: peer, storyId: 71)
            let original = try stat(context)
            XCTAssertEqual(original, StoryStats(interactionsGraph: .OnDemand(token: "pending"), interactionsGraphDelta: 86400, reactionsGraph: .Failed(error: "unavailable")))
            let x: Int64 = 9_007_199_254_740_993
            XCTAssertEqual(try first(context.loadDetailedGraph(original.interactionsGraph, x: x)), .Loaded(token: "second-zoom", data: detail))
            XCTAssertEqual(try first(context.loadDetailedGraph(.Loaded(token: "second-zoom", data: detail), x: -5)), .OnDemand(token: "later"))
            XCTAssertEqual(try first(context.loadDetailedGraph(.OnDemand(token: "later"), x: 0)), .Failed(error: "graph expired"))
            XCTAssertNil(try first(context.loadDetailedGraph(.OnDemand(token: "missing"), x: 72)))
            for noToken: StatsGraph in [.Empty, .Failed(error: "none"), .Loaded(token: nil, data: detail)] {
                XCTAssertNil(try first(context.loadDetailedGraph(noToken, x: 17)))
            }
            XCTAssertEqual(try stat(context), original)
            let statsPayload = wireWords(0x374fef40, 0) + storyStatsInputChannelPeer(61) + wireWords(71)
            let expectedStats: [Data] = [statsPayload, statsPayload]
            let expectedGraphs: [Data] = [("pending", x), ("second-zoom", -5), ("later", 0), ("missing", 72)].map { token, x in
                wireWords(0x621d5fa0, 1) + storyStatsString(token) + wireLong(x)
            }
            XCTAssertEqual(engine.payloads(statsMethod), expectedStats)
            XCTAssertEqual(engine.payloads(graphMethod), expectedGraphs)
        }
    }

    @MainActor
    func testStoryStatsKeepsNilWithoutAddressablePeerOrCachedDatacenter() throws {
        try withAccount { account, engine in
            let noCache = try seedChannel(account, id: 61, statsDatacenter: nil)
            let noAddress = try seedChannel(account, id: 62, statsDatacenter: 2, addressable: false)
            for target in [noCache, noAddress, storyStatsChannelId(99)] {
                let context = StoryStatsContext(account: account, peerId: target, storyId: 71)
                XCTAssertNil(try first(context.state).stats)
                XCTAssertNil(try first(context.loadDetailedGraph(.Empty, x: 10)))
            }
            XCTAssertTrue(engine.payloads("stats.getStoryStats").isEmpty)
            XCTAssertTrue(engine.payloads("stats.loadAsyncGraph").isEmpty)
        }
    }

    @MainActor
    func testStoryStatsDistinguishesEmptyInvalidAndAsynchronousReactionGraphs() throws {
        try withAccount { account, engine in
            let peer = try seedChannel(account, id: 61, statsDatacenter: 2)
            let method = "stats.getStoryStats"
            let cases: [(Data, StatsGraph, Data, StatsGraph)] = [
                (storyStatsLoadedGraph(#"{"columns":[]}"#), .Empty, storyStatsLoadedGraph("[7]"), .Failed(error: "")),
                (storyStatsLoadedGraph("invalid JSON"), .Failed(error: ""), storyStatsPendingGraph("reaction-token"), .OnDemand(token: "reaction-token")),
                (storyStatsFailedGraph("denied"), .Failed(error: "denied"), storyStatsLoadedGraph(#"{"columns":[["reactions",7]]}"#), .Loaded(token: nil, data: #"{"columns":[["reactions",7]]}"#))
            ]
            engine.enqueue(method, cases.map { .value(wireWords(0x50cd067c) + $0.0 + $0.2) })
            for fixture in cases {
                let context = StoryStatsContext(account: account, peerId: peer, storyId: 71)
                XCTAssertEqual(try stat(context), StoryStats(interactionsGraph: fixture.1, interactionsGraphDelta: 86400, reactionsGraph: fixture.3))
            }
            let expected: [Data] = Array(repeating: wireWords(0x374fef40, 0) + storyStatsInputChannelPeer(61) + wireWords(71), count: 3)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testStoryPublicForwardsMapMessageAndStoryDetailsAndAppendNextPageInServerOrder() throws {
        try withAccount { account, engine in
            let target = try seedChannel(account, id: 61, statsDatacenter: 2)
            try seedUsers([98], in: account)
            let method = "stats.getStoryPublicForwards"
            let message = storyStatsForwardMessage(81, peer: 45, author: 41, caption: "Forwarded message")
            let story = storyStatsForwardStory(peer: 41, story: storyStatsRichStory(82, caption: "Story caption"))
            let missing = storyStatsForwardStory(peer: 98, story: storyStatsRichStory(89, caption: "Missing from response"))
            let deleted = storyStatsForwardStory(peer: 41, story: wireWords(0x51e6ee4f, 90))
            let skipped = storyStatsForwardStory(peer: 41, story: wireWords(0xffadc913, 0, 91, 7200, 2_100_000_000))
            let emptyMessage = wireWords(0x01f2bf4a, 0x90a6ca84, 0, 92)
            let peers = [storyStatsUser(41, name: "Forwarder"), storyStatsUser(42, name: "Author")]
            let group = storyStatsGroup(45, title: "Forwarded Group")
            let nextStory = storyStatsForwardStory(peer: 42, story: storyStatsRichStory(83, caption: "Next caption"))
            engine.enqueue(method, [
                .value(storyStatsForwards(count: 1, records: [message, missing, story, emptyMessage, deleted, skipped], next: "cursor-α", chats: [group], users: peers)),
                .value(storyStatsForwards(count: 70, records: [message, nextStory], chats: [group], users: peers))
            ])

            let context = StoryStatsPublicForwardsContext(account: account, subject: .story(peerId: target, id: 71))
            let firstPage = try first(context.state |> filter { $0.hasLoadedOnce && !$0.isLoadingMore })
            XCTAssertEqual(forwardIds(firstPage), ["message/81", "story/82"])
            XCTAssertEqual(firstPage.count, 2)
            XCTAssertTrue(firstPage.canLoadMore)
            guard firstPage.forwards.count == 2,
                  case let .message(rendered) = firstPage.forwards[0],
                  case let .story(owner, mapped) = firstPage.forwards[1] else {
                return XCTFail("Expected a message and a story")
            }
            XCTAssertEqual(rendered.id, MessageId(peerId: storyStatsGroupId(45), namespace: Namespaces.Message.Cloud, id: 81))
            XCTAssertEqual(rendered.text, "Forwarded message")
            XCTAssertEqual(rendered.timestamp, 7400)
            XCTAssertEqual(rendered.author?.id, PeerId(41))
            XCTAssertEqual((rendered.peers[storyStatsGroupId(45)] as? TelegramGroup)?.title, "Forwarded Group")

            XCTAssertEqual(owner.id, PeerId(41))
            XCTAssertEqual(mapped.author?.id, PeerId(42))
            XCTAssertEqual(mapped.id, 82)
            XCTAssertEqual(mapped.timestamp, 7200)
            XCTAssertEqual(mapped.expirationTimestamp, 2_100_000_000)
            XCTAssertEqual(mapped.text, "Story caption")
            XCTAssertEqual(mapped.entities, [MessageTextEntity(range: 0 ..< 3, type: .Bold)])
            XCTAssertEqual(mapped.folderIds, [3, 6])
            XCTAssertEqual(mapped.privacy, EngineStoryPrivacy(base: .everyone, additionallyIncludePeers: []))
            XCTAssertTrue(mapped.isPinned)
            XCTAssertTrue(mapped.isForwardingDisabled)
            XCTAssertTrue(mapped.isEdited)
            XCTAssertTrue(mapped.isPublic)
            XCTAssertTrue(mapped.isMy)
            XCTAssertFalse(mapped.isPending)
            XCTAssertFalse(mapped.isExpired)
            XCTAssertEqual(mapped.myReaction, .builtin("👍"))
            XCTAssertEqual(mapped.forwardInfo, .unknown(name: "Source", isModified: true))
            XCTAssertEqual(mapped.views?.seenCount, 31)
            XCTAssertEqual(mapped.views?.reactedCount, 7)
            XCTAssertEqual(mapped.views?.forwardCount, 4)
            XCTAssertEqual(mapped.views?.seenPeers.map(\.id), [PeerId(42)])
            XCTAssertEqual(mapped.views?.hasList, true)
            XCTAssertEqual(mapped.views?.reactions, [MessageReaction(value: .builtin("👍"), count: 5, chosenOrder: 0)])
            if case let .geo(media) = mapped.media {
                XCTAssertEqual(media.latitude, -20.5)
                XCTAssertEqual(media.longitude, 10.25)
            } else {
                XCTFail("Expected geographic story media")
            }
            if case let .file(music)? = mapped.music {
                XCTAssertEqual(music.fileId.id, 95)
                XCTAssertEqual(music.mimeType, "audio/mpeg")
            } else {
                XCTFail("Expected story music")
            }
            XCTAssertEqual(mapped.mediaAreas, [.link(
                coordinates: .init(x: 5, y: 8, width: 15, height: 20, rotation: 0, cornerRadius: nil),
                url: "https://example.test/story"
            )])

            context.reload()
            let final = try first(context.state |> filter { $0.hasLoadedOnce && !$0.isLoadingMore && !$0.canLoadMore })
            XCTAssertEqual(forwardIds(final), ["message/81", "story/82", "message/81", "story/83"])
            XCTAssertEqual(final.count, 4)
            context.loadMore()
            context.reload()
            XCTAssertEqual(try first(context.state), final)

            let stored = try first(account.postbox.transaction { transaction in
                let user = (transaction.getPeer(PeerId(42)) as? TelegramUser)?.firstName
                let group = (transaction.getPeer(storyStatsGroupId(45)) as? TelegramGroup)?.title
                let forwarded = transaction.getMessage(rendered.id)
                let forwardedStory = transaction.getStory(id: StoryId(peerId: PeerId(41), id: 82))
                return (user, group, forwarded != nil, forwardedStory != nil)
            })
            XCTAssertEqual(stored.0, "Author")
            XCTAssertEqual(stored.1, "Forwarded Group")
            XCTAssertFalse(stored.2)
            XCTAssertFalse(stored.3)

            let header = wireWords(0xa6437ef6) + storyStatsInputChannelPeer(61) + wireWords(71)
            let expected: [Data] = [header + storyStatsString("") + wireWords(50), header + storyStatsString("cursor-α") + wireWords(50)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testMessagePublicForwardsRequestUsesStatsWorkerAndKeepsAlreadyLoadedRowsOnError() throws {
        try withAccount { account, engine in
            let target = try seedChannel(account, id: 61, statsDatacenter: 3)
            let method = "stats.getMessagePublicForwards"
            let message = storyStatsForwardMessage(81, peer: 45, author: 41, caption: "Saved forward")
            let users = [storyStatsUser(41, name: "Forwarder")]
            let chats = [storyStatsGroup(45, title: "Group")]
            engine.enqueue(method, [
                .value(storyStatsForwards(count: 50, records: [message], next: "second", chats: chats, users: users)),
                .error("MESSAGE_ID_INVALID")
            ])
            let subject = MessageId(peerId: target, namespace: Namespaces.Message.Cloud, id: 79)
            let context = StoryStatsPublicForwardsContext(account: account, subject: .message(messageId: subject))
            let firstPage = try first(context.state |> filter { $0.hasLoadedOnce && !$0.isLoadingMore })
            XCTAssertEqual(forwardIds(firstPage), ["message/81"])
            XCTAssertEqual(firstPage.count, 50)
            XCTAssertTrue(firstPage.canLoadMore)

            context.loadMore()
            let final = try first(context.state |> filter { $0.hasLoadedOnce && !$0.isLoadingMore && !$0.canLoadMore })
            XCTAssertEqual(final.forwards, firstPage.forwards)
            XCTAssertEqual(final.count, 1)
            let header = wireWords(0x5f150144, 0xf35aec28) + wireLong(61) + wireLong(2061) + wireWords(79)
            let expected: [Data] = [header + storyStatsString("") + wireWords(50), header + storyStatsString("second") + wireWords(50)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testPublicForwardsStopsWhenNoRowsCanBeRenderedEvenWithServerCursor() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let method = "stats.getStoryPublicForwards"
            let invalid = wireWords(0x01f2bf4a, 0x90a6ca84, 0, 81)
            let deleted = storyStatsForwardStory(peer: 41, story: wireWords(0x51e6ee4f, 82))
            let skipped = storyStatsForwardStory(peer: 41, story: wireWords(0xffadc913, 0, 83, 7200, 2_100_000_000))
            engine.enqueue(method, [.value(storyStatsForwards(count: 100, records: [invalid, deleted, skipped], next: "unused", users: [storyStatsUser(41, name: "Imported")]))])

            let context = StoryStatsPublicForwardsContext(account: account, subject: .story(peerId: PeerId(11), id: 71))
            XCTAssertEqual(try first(context.state |> filter { $0.hasLoadedOnce }), .Empty)
            context.loadMore()
            XCTAssertEqual(try first(context.state), .Empty)
            let expected: [Data] = [wireWords(0xa6437ef6, 0xdde8a54c) + wireLong(11) + wireLong(1011) + wireWords(71) + storyStatsString("") + wireWords(50)]
            XCTAssertEqual(engine.payloads(method), expected)
            let imported = try first(account.postbox.transaction { ($0.getPeer(PeerId(41)) as? TelegramUser)?.firstName })
            XCTAssertEqual(imported, "Imported")
        }
    }

    func testMissingSubjectCompletesEmptyAndUnaddressableSubjectStaysInInitialLoadWithoutRPC() throws {
        try withAccount { account, engine in
            try seedUsers([11], in: account)
            let unaddressable = try seedChannel(account, id: 61, statsDatacenter: 2, addressable: false)
            let missing = StoryStatsPublicForwardsContext(account: account, subject: .story(peerId: PeerId(99), id: 71))
            XCTAssertEqual(try first(missing.state |> filter { $0.hasLoadedOnce }), .Empty)

            let noInput = StoryStatsPublicForwardsContext(account: account, subject: .story(peerId: unaddressable, id: 71))
            let messageId = MessageId(peerId: PeerId(11), namespace: Namespaces.Message.Cloud, id: 72)
            let wrongKind = StoryStatsPublicForwardsContext(account: account, subject: .message(messageId: messageId))
            for context in [noInput, wrongKind] {
                let loading = try first(context.state)
                XCTAssertTrue(loading.isLoadingMore)
                XCTAssertFalse(loading.hasLoadedOnce)
                XCTAssertTrue(loading.canLoadMore)
                XCTAssertTrue(loading.forwards.isEmpty)
                XCTAssertEqual(loading.count, 0)
                context.reload()
                XCTAssertEqual(try first(context.state), loading)
            }
            XCTAssertTrue(engine.payloads("stats.getStoryPublicForwards").isEmpty)
            XCTAssertTrue(engine.payloads("stats.getMessagePublicForwards").isEmpty)
        }
    }
}
