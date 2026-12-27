import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func statisticsString(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: (4 - (bytes.count + 1) % 4) % 4)
}

private func statisticsDouble(_ value: Double) -> Data {
    wireLong(Int64(bitPattern: value.bitPattern))
}

private func statisticsValue(_ current: Double, _ previous: Double) -> Data {
    wireWords(0xcb43acde) + statisticsDouble(current) + statisticsDouble(previous)
}

private func pendingGraph(_ token: String) -> Data {
    wireWords(0x4a27eb2d) + statisticsString(token)
}

private func loadedGraph(_ json: String, zoom: String? = nil) -> Data {
    var data = wireWords(0x8ea464b6, zoom == nil ? 0 : 1, 0x7d748d04) + statisticsString(json)
    if let zoom {
        data += statisticsString(zoom)
    }
    return data
}

private func graphRequest(_ token: String, x: Int64? = nil) -> Data {
    var data = wireWords(0x621d5fa0, x == nil ? 0 : 1) + statisticsString(token)
    if let x {
        data += wireLong(x)
    }
    return data
}

private func revenueAmount(_ value: Int64, nanos: UInt32 = 0, ton: Bool) -> Data {
    if ton {
        return wireWords(0x74aee3e0) + wireLong(value)
    }
    return wireWords(0xbbb6b4a3) + wireLong(value) + wireWords(nanos)
}

private func revenueStats(ton: Bool, offset: Int64 = 0) -> Data {
    var result = wireWords(0x6c207376, ton ? 0 : 1)
    if !ton {
        result += loadedGraph("{\"columns\":[[\"hours\",9]]}")
    }
    result += loadedGraph("{\"columns\":[[\"income\",7]]}", zoom: "income-zoom")
    result += wireWords(0xfebe5491, ton ? 0 : 3)
    result += revenueAmount(81 + offset, nanos: 12, ton: ton)
    result += revenueAmount(61 + offset, nanos: 14, ton: ton)
    result += revenueAmount(501 + offset, nanos: 16, ton: ton)
    if !ton {
        result += wireWords(8100)
    }
    return result + statisticsDouble(ton ? 7.5 : 0.125)
}

final class StatisticsNetworkContracts: OfflineAccountCase {
    private func seedChannel(_ id: Int64, broadcast: Bool, statsDatacenter: Int32 = 2, account: Account) throws -> PeerId {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
        let channel = TelegramChannel(id: peerId, accessHash: .personal(id + 2000), title: "Fixture", username: nil, photo: [], creationDate: 1, version: 1,
            participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: [], restrictionInfo: nil,
            adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil)
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: [peerId]) { _, _ in CachedChannelData().withUpdatedStatsDatacenterId(statsDatacenter) }
        })
        return peerId
    }

    func testBroadcastLoadsEveryGraphInOrderAndKeepsPostCounters() throws {
        try withAccount { account, engine in
            let id = try seedChannel(63, broadcast: true, account: account)
            let contextGraphs: [(String, KeyPath<ChannelStats, StatsGraph>, (ChannelStatsContext) -> () -> Void)] = [
                ("growth", \.growthGraph, ChannelStatsContext.loadGrowthGraph),
                ("followers", \.followersGraph, ChannelStatsContext.loadFollowersGraph),
                ("mute", \.muteGraph, ChannelStatsContext.loadMuteGraph),
                ("top-hours", \.topHoursGraph, ChannelStatsContext.loadTopHoursGraph),
                ("interactions", \.interactionsGraph, ChannelStatsContext.loadInteractionsGraph),
                ("instant-pages", \.instantPageInteractionsGraph, ChannelStatsContext.loadInstantPageInteractionsGraph),
                ("views-by-source", \.viewsBySourceGraph, ChannelStatsContext.loadViewsBySourceGraph),
                ("followers-by-source", \.newFollowersBySourceGraph, ChannelStatsContext.loadNewFollowersBySourceGraph),
                ("languages", \.languagesGraph, ChannelStatsContext.loadLanguagesGraph),
                ("reactions-by-emotion", \.reactionsByEmotionGraph, ChannelStatsContext.loadReactionsByEmotionGraph),
                ("stories", \.storyInteractionsGraph, ChannelStatsContext.loadStoryInteractionsGraph),
                ("story-reactions", \.storyReactionsByEmotionGraph, ChannelStatsContext.loadStoryReactionsByEmotionGraph)
            ]
            var response = wireWords(0x396ca5fc, 0xb637edaf, 100, 350)
            for index in 1...7 {
                response += statisticsValue(Double(index) + 0.5, Double(index) + 0.25)
            }
            response += wireWords(0xcbce2fe0) + statisticsDouble(17.5) + statisticsDouble(25)
            for (token, _, _) in contextGraphs {
                response += pendingGraph(token)
            }
            response += wireVector([wireWords(0xe7058e7f, 41, 501, 17, 23), wireWords(0x8a480e27, 42, 502, 19, 29)])
            let statsMethod = "stats.getBroadcastStats"
            let graphMethod = "stats.loadAsyncGraph"
            engine.enqueue(statsMethod, [.value(response)])
            let graphJSON = "{\"columns\":[[\"x\",7200],[\"y\",18]]}"
            engine.enqueue(graphMethod, contextGraphs.map { token, _, _ in .value(loadedGraph(graphJSON, zoom: "zoom-\(token)")) })

            let context = ChannelStatsContext(postbox: account.postbox, network: account.network, peerId: id)
            let states = context.state |> mapToSignal { state -> Signal<ChannelStats, NoError> in
                state.stats.map { .single($0) } ?? .complete()
            }
            let initial = try first(states)
            XCTAssertEqual(initial.period, StatsDateRange(minDate: 100, maxDate: 350))
            XCTAssertEqual([initial.followers, initial.viewsPerPost, initial.sharesPerPost, initial.reactionsPerPost, initial.viewsPerStory, initial.sharesPerStory, initial.reactionsPerStory], [
                .init(current: 1.5, previous: 1.25), .init(current: 2.5, previous: 2.25), .init(current: 3.5, previous: 3.25),
                .init(current: 4.5, previous: 4.25), .init(current: 5.5, previous: 5.25), .init(current: 6.5, previous: 6.25), .init(current: 7.5, previous: 7.25)
            ])
            XCTAssertEqual(initial.enabledNotifications, StatsPercentValue(value: 17.5, total: 25))
            let counters: [ChannelStatsPostInteractions] = [
                .init(postId: .message(id: MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: 41)), views: 501, forwards: 17, reactions: 23),
                .init(postId: .story(peerId: id, id: 42), views: 502, forwards: 19, reactions: 29)
            ]
            XCTAssertEqual(initial.postInteractions, counters)
            var observed = contextGraphs.map { StatsGraph.OnDemand(token: $0.0) }
            XCTAssertEqual(contextGraphs.map { initial[keyPath: $0.1] }, observed)
            for (index, (token, key, load)) in contextGraphs.enumerated() {
                let expected = StatsGraph.Loaded(token: "zoom-\(token)", data: graphJSON)
                load(context)()
                let result = try first(states |> filter { $0[keyPath: key] == expected })
                observed[index] = expected
                XCTAssertEqual(contextGraphs.map { result[keyPath: $0.1] }, observed, token)
                XCTAssertEqual(result.postInteractions, counters, token)
                XCTAssertEqual(result.reactionsPerStory, initial.reactionsPerStory, token)
                load(context)()
            }

            let zoom: Int64 = 9_007_199_254_740_993
            engine.enqueue(graphMethod, [.value(wireWords(0xbedc9822) + statisticsString("Graph spent")), .error("GRAPH_INVALID")])
            XCTAssertEqual(try first(context.loadDetailedGraph(.Loaded(token: "zoom-growth", data: graphJSON), x: zoom)), .Failed(error: "Graph spent"))
            XCTAssertNil(try first(context.loadDetailedGraph(.OnDemand(token: "rejected"), x: 0)))
            XCTAssertNil(try first(context.loadDetailedGraph(.Loaded(token: nil, data: graphJSON), x: 10)))
            let graphPayloads: [Data] = contextGraphs.map { graphRequest($0.0) } + [graphRequest("zoom-growth", x: zoom), graphRequest("rejected", x: 0)]
            let statsPayloads: [Data] = [wireWords(0xab42441a, 0, 0xf35aec28) + wireLong(63) + wireLong(2063)]
            XCTAssertEqual(engine.payloads(graphMethod), graphPayloads)
            XCTAssertEqual(engine.payloads(statsMethod), statsPayloads)
        }
    }

    func testBroadcastWithInvalidGrowthSuppressesDependentGraphs() throws {
        try withAccount { account, engine in
            let id = try seedChannel(64, broadcast: true, account: account)
            var response = wireWords(0x396ca5fc, 0xb637edaf, 101, 450)
            for _ in 1...7 { response += statisticsValue(2, 1) }
            response += wireWords(0xcbce2fe0) + statisticsDouble(2) + statisticsDouble(5)
            response += loadedGraph("not JSON")
            response += loadedGraph("{\"columns\":[]}")
            response += loadedGraph("{}")
            response += pendingGraph("")
            for _ in 1...8 { response += pendingGraph("suppressed") }
            response += wireVector([])
            engine.enqueue("stats.getBroadcastStats", [.value(response)])

            let context = ChannelStatsContext(postbox: account.postbox, network: account.network, peerId: id)
            let state = try first(context.state |> filter { $0.stats != nil })
            let result = try XCTUnwrap(state.stats)
            XCTAssertEqual(result.growthGraph, .Failed(error: ""))
            XCTAssertEqual(result.followersGraph, .Empty)
            XCTAssertEqual(result.muteGraph, .Empty)
            XCTAssertEqual(result.topHoursGraph, .Failed(error: "An error occured. Please try again later."))
            XCTAssertEqual([result.interactionsGraph, result.instantPageInteractionsGraph, result.viewsBySourceGraph, result.newFollowersBySourceGraph, result.languagesGraph, result.reactionsByEmotionGraph, result.storyInteractionsGraph, result.storyReactionsByEmotionGraph], Array(repeating: .Empty, count: 8))
            XCTAssertEqual(result.postInteractions, [])
            context.loadGrowthGraph()
            context.loadInteractionsGraph()
            XCTAssertNil(try first(context.loadDetailedGraph(result.growthGraph, x: 7000)))
            let graphPayloads: [Data] = []
            let statsPayloads: [Data] = [wireWords(0xab42441a, 0, 0xf35aec28) + wireLong(64) + wireLong(2064)]
            XCTAssertEqual(engine.payloads("stats.loadAsyncGraph"), graphPayloads)
            XCTAssertEqual(engine.payloads("stats.getBroadcastStats"), statsPayloads)
        }
    }

    func testMegagroupLoadsGraphSlotsAndStoresRankingUsers() throws {
        try withAccount { account, engine in
            let id = try seedChannel(71, broadcast: false, statsDatacenter: 4, account: account)
            let contextGraphs: [(String, KeyPath<GroupStats, StatsGraph>, (GroupStatsContext) -> () -> Void)] = [
                ("group-growth", \.growthGraph, GroupStatsContext.loadGrowthGraph),
                ("group-members", \.membersGraph, GroupStatsContext.loadMembersGraph),
                ("group-source", \.newMembersBySourceGraph, GroupStatsContext.loadNewMembersBySourceGraph),
                ("group-languages", \.languagesGraph, GroupStatsContext.loadLanguagesGraph),
                ("group-messages", \.messagesGraph, GroupStatsContext.loadMessagesGraph),
                ("group-actions", \.actionsGraph, GroupStatsContext.loadActionsGraph),
                ("group-hours", \.topHoursGraph, GroupStatsContext.loadTopHoursGraph),
                ("group-weekdays", \.topWeekdaysGraph, GroupStatsContext.loadTopWeekdaysGraph)
            ]
            var response = wireWords(0xef7ff916, 0xb637edaf, 369, 919)
            for index in 1...4 { response += statisticsValue(Double(index * 10), Double(index * 3)) }
            for (token, _, _) in contextGraphs { response += pendingGraph(token) }
            response += wireVector([wireWords(0x9d04af9b) + wireLong(12) + wireWords(90, 42)])
            response += wireVector([wireWords(0xd7584c87) + wireLong(13) + wireWords(8, 9, 10)])
            response += wireVector([wireWords(0x535f779d) + wireLong(14) + wireWords(58)])
            response += wireVector([wireWords(0xb1b8cc83, 3, 0) + wireLong(12) + wireLong(9912) + statisticsString("Top Poster")])
            let statsMethod = "stats.getMegagroupStats"
            let graphMethod = "stats.loadAsyncGraph"
            engine.enqueue(statsMethod, [.value(response)])
            let graphJSON = "{\"columns\":[[\"x\",5]]}"
            engine.enqueue(graphMethod, contextGraphs.map { token, _, _ in .value(loadedGraph(graphJSON, zoom: "zoom-\(token)")) })

            let context = GroupStatsContext(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, peerId: id)
            let states = context.state |> mapToSignal { state -> Signal<GroupStats, NoError> in
                state.stats.map { .single($0) } ?? .complete()
            }
            let initial = try first(states)
            XCTAssertEqual(initial.period, StatsDateRange(minDate: 369, maxDate: 919))
            XCTAssertEqual([initial.members, initial.messages, initial.viewers, initial.posters], [
                .init(current: 10, previous: 3), .init(current: 20, previous: 6), .init(current: 30, previous: 9), .init(current: 40, previous: 12)
            ])
            XCTAssertEqual(initial.topPosters, [GroupStatsTopPoster(peerId: PeerId(12), messageCount: 90, averageChars: 42)])
            XCTAssertEqual(initial.topAdmins, [GroupStatsTopAdmin(peerId: PeerId(13), deletedCount: 8, kickedCount: 9, bannedCount: 10)])
            XCTAssertEqual(initial.topInviters, [GroupStatsTopInviter(peerId: PeerId(14), inviteCount: 58)])
            XCTAssertEqual(try first(account.postbox.transaction { ($0.getPeer(PeerId(12)) as? TelegramUser)?.firstName }), "Top Poster")
            var observed = contextGraphs.map { StatsGraph.OnDemand(token: $0.0) }
            XCTAssertEqual(contextGraphs.map { initial[keyPath: $0.1] }, observed)

            for (index, (token, key, load)) in contextGraphs.enumerated() {
                let expected = StatsGraph.Loaded(token: "zoom-\(token)", data: graphJSON)
                load(context)()
                let result = try first(states |> filter { $0[keyPath: key] == expected })
                observed[index] = expected
                XCTAssertEqual(contextGraphs.map { result[keyPath: $0.1] }, observed, token)
                XCTAssertEqual(result.topPosters, initial.topPosters, token)
                XCTAssertEqual(result.topAdmins, initial.topAdmins, token)
                XCTAssertEqual(result.topInviters, initial.topInviters, token)
                load(context)()
            }

            engine.enqueue(graphMethod, [.value(loadedGraph("[1]")), .value(loadedGraph("{\"columns\":[[\"x\",7]]}"))])
            XCTAssertEqual(try first(context.loadDetailedGraph(.OnDemand(token: "bad-zoom"), x: -22)), .Failed(error: ""))
            XCTAssertEqual(try first(context.loadDetailedGraph(.OnDemand(token: "good-zoom"), x: 12)), .Loaded(token: nil, data: "{\"columns\":[[\"x\",7]]}"))
            XCTAssertNil(try first(context.loadDetailedGraph(.Empty, x: 12)))
            let graphPayloads: [Data] = contextGraphs.map { graphRequest($0.0) } + [graphRequest("bad-zoom", x: -22), graphRequest("good-zoom", x: 12)]
            let statsPayloads: [Data] = [wireWords(0xdcdf8607, 0, 0xf35aec28) + wireLong(71) + wireLong(2071)]
            XCTAssertEqual(engine.payloads(graphMethod), graphPayloads)
            XCTAssertEqual(engine.payloads(statsMethod), statsPayloads)
        }
    }

    func testStarsAndTonRevenueMapAmountsAndMaintainIndependentCaches() throws {
        try withAccount { account, transport in
            let id = try seedChannel(75, broadcast: true, account: account)
            let engine = TelegramEngine(account: account)
            let method = "payments.getStarsRevenueStats"
            let inputPeer = wireWords(0x27bcbbfc) + wireLong(75) + wireLong(2075)
            let starsRequest = wireWords(0xd91ffad6, 0) + inputPeer
            let tonRequest = wireWords(0xd91ffad6, 2) + inputPeer
            let collection = Namespaces.CachedItemCollection.cachedStarsRevenueStats
            let starsKey = ItemCacheEntryId(collectionId: collection, key: StarsRevenueStats.key(peerId: id, ton: false))
            let tonKey = ItemCacheEntryId(collectionId: collection, key: StarsRevenueStats.key(peerId: id, ton: true))
            let hours = StatsGraph.Loaded(token: nil, data: "{\"columns\":[[\"hours\",9]]}")
            let revenue = StatsGraph.Loaded(token: "income-zoom", data: "{\"columns\":[[\"income\",7]]}")

            transport.enqueue(method, [.value(revenueStats(ton: false)), .value(revenueStats(ton: true))])
            let starsContext = engine.payments.peerStarsRevenueContext(peerId: id, ton: false)
            let starsState = try first(starsContext.state |> filter { $0.stats != nil })
            let stars = try XCTUnwrap(starsState.stats)
            XCTAssertEqual(stars.topHoursGraph, hours)
            XCTAssertEqual(stars.revenueGraph, revenue)
            XCTAssertEqual(stars.usdRate, 0.125)
            XCTAssertEqual(stars.balances.currentBalance, .init(amount: .init(value: 81, nanos: 12), currency: .stars))
            XCTAssertEqual(stars.balances.availableBalance, .init(amount: .init(value: 61, nanos: 14), currency: .stars))
            XCTAssertEqual(stars.balances.overallRevenue, .init(amount: .init(value: 501, nanos: 16), currency: .stars))
            XCTAssertTrue(stars.balances.withdrawEnabled)
            XCTAssertEqual(stars.balances.nextWithdrawalTimestamp, 8100)
            XCTAssertEqual(try first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: starsKey)?.get(StarsRevenueStats.self) }), stars)
            XCTAssertNil(try first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: tonKey)?.get(StarsRevenueStats.self) }))

            let tonContext = engine.payments.peerStarsRevenueContext(peerId: id, ton: true)
            let tonState = try first(tonContext.state |> filter { $0.stats != nil })
            let ton = try XCTUnwrap(tonState.stats)
            XCTAssertNil(ton.topHoursGraph)
            XCTAssertEqual(ton.revenueGraph, revenue)
            XCTAssertEqual(ton.usdRate, 7.5)
            XCTAssertEqual(ton.balances.currentBalance, .init(amount: .init(value: 81, nanos: 0), currency: .ton))
            XCTAssertEqual(ton.balances.availableBalance, .init(amount: .init(value: 61, nanos: 0), currency: .ton))
            XCTAssertEqual(ton.balances.overallRevenue, .init(amount: .init(value: 501, nanos: 0), currency: .ton))
            XCTAssertFalse(ton.balances.withdrawEnabled)
            XCTAssertNil(ton.balances.nextWithdrawalTimestamp)
            XCTAssertEqual(try first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: tonKey)?.get(StarsRevenueStats.self) }), ton)

            let warmContext = engine.payments.peerStarsRevenueContext(peerId: id, ton: false)
            let warmState = try first(warmContext.state |> filter { $0.stats != nil })
            XCTAssertEqual(warmState.stats, stars)
            transport.enqueue(method, [.value(revenueStats(ton: false, offset: 5000))])
            warmContext.reload()
            let refreshedState = try first(warmContext.state |> filter { $0.stats?.balances.currentBalance.amount.value == 5081 })
            let refreshed = try XCTUnwrap(refreshedState.stats)
            XCTAssertEqual(refreshed.balances.availableBalance, .init(amount: .init(value: 5061, nanos: 14), currency: .stars))
            XCTAssertEqual(refreshed.balances.overallRevenue, .init(amount: .init(value: 5501, nanos: 16), currency: .stars))
            XCTAssertEqual(refreshed.balances.nextWithdrawalTimestamp, 8100)
            XCTAssertEqual(refreshed.topHoursGraph, hours)
            XCTAssertEqual(refreshed.revenueGraph, revenue)
            XCTAssertEqual(try first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: starsKey)?.get(StarsRevenueStats.self) }), refreshed)
            XCTAssertEqual(try first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: tonKey)?.get(StarsRevenueStats.self) }), ton)

            transport.enqueue(method, [.error("FROZEN_METHOD_INVALID")])
            warmContext.reload()
            let frozenState = try first(warmContext.state |> filter { $0.stats == nil })
            XCTAssertNil(frozenState.stats)
            XCTAssertEqual(try first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: starsKey)?.get(StarsRevenueStats.self) }), refreshed)

            let graph = "stats.loadAsyncGraph"
            transport.enqueue(graph, [.value(loadedGraph("{\"columns\":[[\"income\",45]]}"))])
            XCTAssertEqual(try first(warmContext.loadDetailedGraph(revenue, x: 7199)), .Loaded(token: nil, data: "{\"columns\":[[\"income\",45]]}"))
            XCTAssertNil(try first(warmContext.loadDetailedGraph(hours, x: 7199)))
            let statisticsPayloads: [Data] = [starsRequest, tonRequest, starsRequest, starsRequest, starsRequest]
            let graphPayloads: [Data] = [graphRequest("income-zoom", x: 7199)]
            XCTAssertEqual(transport.payloads(method), statisticsPayloads)
            XCTAssertEqual(transport.payloads(graph), graphPayloads)
        }
    }

    func testRevenueWithdrawalAvailabilityMapsChallengesAndCompletesOnSuccess() throws {
        try withAccount { account, transport in
            let peers = TelegramEngine(account: account).peers
            let method = "payments.getStarsRevenueWithdrawalUrl"
            let observations: [(String, RequestStarsRevenueWithdrawalError)] = [
                ("PASSWORD_HASH_INVALID", .requestPassword),
                ("PASSWORD_MISSING", .twoStepAuthMissing),
                ("PASSWORD_TOO_FRESH_720", .twoStepAuthTooFresh(720)),
                ("SESSION_TOO_FRESH_42", .authSessionTooFresh(42)),
                ("PASSWORD_TOO_FRESH_bad", .generic),
                ("SESSION_TOO_FRESH_2147483648", .generic),
                ("REJECTED", .generic)
            ]
            transport.enqueue(method, observations.map { .error($0.0) } + [.value(wireWords(0x1dab80b7) + statisticsString("https://fixture.invalid/withdraw"))])
            for (description, expected) in observations {
                XCTAssertEqual(try statisticsFailure(peers.checkStarsRevenueWithdrawalAvailability()), expected, description)
            }
            XCTAssertTrue(try terminal(peers.checkStarsRevenueWithdrawalAvailability()))
            let payloads: [Data] = Array(repeating: wireWords(0x2433dc92, 0, 0x7f3b18ea, 0x9880f658), count: 8)
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    func testRevenueWithdrawalStopsWhenPeerOrPasswordIsUnavailable() throws {
        try withAccount { account, transport in
            try seedUsers([41], in: account)
            let engine = TelegramEngine(account: account)
            let peers = engine.peers
            let passwordRPC = "account.getPassword"
            let noPassword = wireWords(0x957b50fb, 0, 0xd45ab096, 0x4a8537) + wireWords(0)
            transport.enqueue(passwordRPC, [.error("FIXTURE_REJECTED"), .error("FLOOD_WAIT_25"), .value(noPassword)])
            XCTAssertEqual(try statisticsFailure(peers.requestStarsRevenueWithdrawalUrl(peerId: PeerId(41), ton: false, amount: 200, password: "")), .invalidPassword)
            XCTAssertEqual(try statisticsFailure(peers.requestStarsRevenueWithdrawalUrl(peerId: PeerId(99), ton: false, amount: 200, password: "fixture")), .generic)
            XCTAssertEqual(try statisticsFailure(peers.requestStarsRevenueWithdrawalUrl(peerId: PeerId(41), ton: false, amount: 200, password: "fixture")), .generic)
            XCTAssertEqual(try statisticsFailure(peers.requestStarsRevenueWithdrawalUrl(peerId: PeerId(41), ton: true, amount: nil, password: "fixture")), .limitExceeded)
            XCTAssertEqual(try statisticsFailure(peers.requestStarsRevenueWithdrawalUrl(peerId: PeerId(41), ton: false, amount: 200, password: "fixture")), .twoStepAuthMissing)

            XCTAssertEqual(try statisticsFailure(engine.payments.withdrawTonRevenueToWallet(password: "", amount: 6)), .invalidPassword)
            XCTAssertEqual(try statisticsFailure(engine.payments.withdrawTonRevenueToWallet(password: "fixture", amount: 0)), .amountTooSmall)
            XCTAssertEqual(try statisticsFailure(engine.payments.withdrawTonRevenueToWallet(password: "fixture", amount: -1)), .amountTooSmall)
            let passwordPayloads: [Data] = Array(repeating: wireWords(0x548a30f5), count: 3)
            let withdrawalPayloads: [Data] = []
            XCTAssertEqual(transport.payloads(passwordRPC), passwordPayloads)
            XCTAssertEqual(transport.payloads("payments.getStarsRevenueWithdrawalUrl"), withdrawalPayloads)
            XCTAssertEqual(transport.payloads("payments.withdrawStarsRevenueToWallet"), withdrawalPayloads)
        }
    }

    func testRevenueAdsAccountMapsURLAndOmitsRPCForUnknownPeer() throws {
        try withAccount { account, transport in
            try seedUsers([48], in: account)
            let peers = TelegramEngine(account: account).peers
            let method = "payments.getStarsRevenueAdsAccountUrl"
            let url = "https://fixture.invalid/ads?period=7"
            transport.enqueue(method, [.value(wireWords(0x394e7f21) + statisticsString(url)), .error("ADS_UNAVAILABLE")])
            XCTAssertNil(try first(peers.requestStarsRevenueAdsAccountlUrl(peerId: PeerId(49))))
            XCTAssertEqual(try first(peers.requestStarsRevenueAdsAccountlUrl(peerId: PeerId(48))), url)
            XCTAssertNil(try first(peers.requestStarsRevenueAdsAccountlUrl(peerId: PeerId(48))))
            let payloads: [Data] = Array(repeating: wireWords(0xd1d7efc5, 0xdde8a54c) + wireLong(48) + wireLong(1048), count: 2)
            XCTAssertEqual(transport.payloads(method), payloads)
        }
    }

    private func statisticsFailure<Value, Failure>(_ signal: Signal<Value, Failure>) throws -> Failure {
        let arrived = expectation(description: "RPC returned an error")
        let result = Atomic<Failure?>(value: nil)
        let subscription = signal.start(next: { _ in
            XCTFail("Unexpected value from failing RPC")
        }, error: { error in
            _ = result.swap(error)
            arrived.fulfill()
        }, completed: {
            XCTFail("Expected RPC failure")
            arrived.fulfill()
        })
        defer { subscription.dispose() }
        wait(for: [arrived], timeout: 5)
        return try XCTUnwrap(result.with { $0 })
    }
}
