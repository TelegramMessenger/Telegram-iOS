#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias StatisticsFields = [String: Any]

private func statisticsChannel(_ row: StatisticsFields) -> TelegramChannel {
    TelegramChannel(id: PeerId(row["peer"] as! Int64), accessHash: .personal(row["hash"] as! Int64),
        title: row["title"] as! String, username: nil, photo: [], creationDate: row["date"] as! Int32,
        version: row["version"] as! Int32, participationStatus: .member,
        info: row["broadcast"] as! Bool ? .broadcast(.init(flags: [])) : .group(.init(flags: [])),
        flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
        usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
}

private func statisticsGraph(_ value: StatsGraph) -> [Any] {
    switch value {
    case let .OnDemand(token): return ["pending", token]
    case let .Failed(error): return ["failed", error]
    case let .Loaded(token, data): return ["loaded", token as Any, data]
    case .Empty: return ["empty"]
    }
}

private func broadcastGraphs(_ s: ChannelStats) -> [StatsGraph] {
    [s.growthGraph, s.followersGraph, s.muteGraph, s.topHoursGraph, s.interactionsGraph, s.instantPageInteractionsGraph,
     s.viewsBySourceGraph, s.newFollowersBySourceGraph, s.languagesGraph, s.reactionsByEmotionGraph,
     s.storyInteractionsGraph, s.storyReactionsByEmotionGraph]
}

private func groupGraphs(_ s: GroupStats) -> [StatsGraph] {
    [s.growthGraph, s.membersGraph, s.newMembersBySourceGraph, s.languagesGraph,
     s.messagesGraph, s.actionsGraph, s.topHoursGraph, s.topWeekdaysGraph]
}

private func broadcastRow(_ s: ChannelStats) -> StatisticsFields {
    let values = [s.followers, s.viewsPerPost, s.sharesPerPost, s.reactionsPerPost, s.viewsPerStory, s.sharesPerStory, s.reactionsPerStory]
    let posts = s.postInteractions.map { post -> [Any] in
        let key: [Any]
        switch post.postId {
        case let .message(id): key = ["message", id.peerId.toInt64(), id.namespace, id.id]
        case let .story(peer, id): key = ["story", peer.toInt64(), id]
        }
        return [key, post.views, post.forwards, post.reactions]
    }
    return ["period": [s.period.minDate, s.period.maxDate], "values": values.map { [$0.current, $0.previous] },
        "notifications": [s.enabledNotifications.value, s.enabledNotifications.total], "posts": posts,
        "graphs": broadcastGraphs(s).map(statisticsGraph)]
}

private func groupStatsRow(_ s: GroupStats) -> StatisticsFields {
    let values = [s.members, s.messages, s.viewers, s.posters]
    return ["period": [s.period.minDate, s.period.maxDate], "values": values.map { [$0.current, $0.previous] },
        "posters": s.topPosters.map { [$0.peerId.toInt64(), $0.messageCount, $0.averageChars] as [Any] },
        "admins": s.topAdmins.map { [$0.peerId.toInt64(), $0.deletedCount, $0.kickedCount, $0.bannedCount] as [Any] },
        "inviters": s.topInviters.map { [$0.peerId.toInt64(), $0.inviteCount] as [Any] },
        "graphs": groupGraphs(s).map(statisticsGraph)]
}

private func statisticsRevenue(_ s: StarsRevenueStats) -> StatisticsFields {
    let balances = s.balances
    let amounts = [balances.currentBalance, balances.availableBalance, balances.overallRevenue]
    return ["hours": s.topHoursGraph.map(statisticsGraph) as Any, "revenue": statisticsGraph(s.revenueGraph),
        "rate": s.usdRate, "amounts": amounts.map { [$0.currency.rawValue, $0.amount.value, $0.amount.nanos] as [Any] },
        "enabled": balances.withdrawEnabled, "next": balances.nextWithdrawalTimestamp as Any]
}

private func statisticsTerminal<T, E>(_ signal: Signal<T, E>, host: OfflineAccountCase) throws -> [Any] {
    let failure = Atomic<String?>(value: nil)
    let values = Atomic<[String]>(value: [])
    let completed = try host.terminal(signal |> beforeNext { value in
        _ = values.modify { $0 + [String(describing: value)] }
    } |> mapError { error -> E in
        _ = failure.swap(String(describing: error))
        return error
    })
    return [completed, values.with { $0 }, failure.with { $0 } as Any]
}

func observeLinkedStatisticsRequests(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: StatisticsFields = [:]
    try host.withAccount { account, engine in
        let scripts = input["replies"] as! [String: [Any]]
        func enqueue(_ method: String, _ replies: [Any]) {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        for (method, replies) in scripts { enqueue(method, replies) }
        let api = TelegramEngine(account: account)
        var broadcast: ChannelStatsContext?
        var group: GroupStatsContext?
        var revenue: StarsRevenueStatsContext?
        var graphs: [StatsGraph]?
        var previousRevenue: StarsRevenueStats?
        var trace: [Any] = []
        for action in input["actions"] as! [StatisticsFields] {
            func peer() -> PeerId { PeerId(action["peer"] as! Int64) }
            switch action["op"] as! String {
            case "users":
                try host.seedUsers(action["ids"] as! [Int64], in: account)
            case "channel":
                let channel = statisticsChannel(action)
                _ = try host.first(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: [channel], update: { _, updated in updated })
                    tx.updatePeerCachedData(peerIds: [channel.id]) { _, _ in
                        CachedChannelData().withUpdatedStatsDatacenterId(action["dc"] as! Int32)
                    }
                })
            case "user":
                trace.append(try host.first(account.postbox.transaction { ($0.getPeer(peer()) as? TelegramUser)?.firstName }) as Any)
            case "enqueue":
                enqueue(action["method"] as! String, action["replies"] as! [Any])
            case "broadcast":
                broadcast = ChannelStatsContext(postbox: account.postbox, network: account.network, peerId: peer())
                graphs = nil
            case "group":
                group = GroupStatsContext(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, peerId: peer())
                graphs = nil
            case "nextBroadcast":
                let previous = graphs
                let state = try host.first(broadcast!.state |> filter { $0.stats.map(broadcastGraphs) != previous })
                graphs = state.stats.map(broadcastGraphs)
                trace.append(state.stats.map(broadcastRow) as Any)
            case "nextGroup":
                let previous = graphs
                let state = try host.first(group!.state |> filter { $0.stats.map(groupGraphs) != previous })
                graphs = state.stats.map(groupGraphs)
                trace.append(state.stats.map(groupStatsRow) as Any)
            case "loadBroadcast":
                let ctx = broadcast!
                let loads: [() -> Void] = [ctx.loadGrowthGraph, ctx.loadFollowersGraph, ctx.loadMuteGraph,
                    ctx.loadTopHoursGraph, ctx.loadInteractionsGraph, ctx.loadInstantPageInteractionsGraph,
                    ctx.loadViewsBySourceGraph, ctx.loadNewFollowersBySourceGraph, ctx.loadLanguagesGraph,
                    ctx.loadReactionsByEmotionGraph, ctx.loadStoryInteractionsGraph, ctx.loadStoryReactionsByEmotionGraph]
                loads[action["slot"] as! Int]()
            case "loadGroup":
                let ctx = group!
                let loads: [() -> Void] = [ctx.loadGrowthGraph, ctx.loadMembersGraph, ctx.loadNewMembersBySourceGraph,
                    ctx.loadLanguagesGraph, ctx.loadMessagesGraph, ctx.loadActionsGraph, ctx.loadTopHoursGraph, ctx.loadTopWeekdaysGraph]
                loads[action["slot"] as! Int]()
            case "detail":
                let graph: StatsGraph
                if let index = action["slot"] as? Int {
                    graph = graphs![index]
                } else {
                    graph = try JSONDecoder().decode(StatsGraph.self, from: JSONSerialization.data(withJSONObject: action["graph"]!))
                }
                let x = action["x"] as! Int64
                let signal: Signal<StatsGraph?, NoError>
                switch action["context"] as! String {
                case "broadcast": signal = broadcast!.loadDetailedGraph(graph, x: x)
                case "group": signal = group!.loadDetailedGraph(graph, x: x)
                case "revenue": signal = revenue!.loadDetailedGraph(graph, x: x)
                default: throw CocoaError(.featureUnsupported)
                }
                trace.append(try host.first(signal).map(statisticsGraph) as Any)
            case "revenue":
                revenue = api.payments.peerStarsRevenueContext(peerId: peer(), ton: action["ton"] as! Bool)
                previousRevenue = nil
            case "nextRevenue":
                let previous = previousRevenue
                let state = try host.first(revenue!.state |> filter { $0.stats != previous })
                previousRevenue = state.stats
                trace.append(state.stats.map(statisticsRevenue) as Any)
            case "reload":
                revenue!.reload()
            case "cache":
                let key = StarsRevenueStats.key(peerId: peer(), ton: action["ton"] as! Bool)
                let id = ItemCacheEntryId(collectionId: action["collection"] as! Int8, key: key)
                let cached = try host.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: id)?.get(StarsRevenueStats.self) })
                trace.append(cached.map(statisticsRevenue) as Any)
            case "availability":
                trace.append(try statisticsTerminal(api.peers.checkStarsRevenueWithdrawalAvailability(), host: host))
            case "withdraw":
                trace.append(try statisticsTerminal(api.peers.requestStarsRevenueWithdrawalUrl(peerId: peer(),
                    ton: action["ton"] as! Bool, amount: action["amount"] as? Int64, password: action["password"] as! String), host: host))
            case "wallet":
                trace.append(try statisticsTerminal(api.payments.withdrawTonRevenueToWallet(password: action["password"] as! String,
                    amount: action["amount"] as? Int64), host: host))
            case "ads":
                trace.append(try host.first(api.peers.requestStarsRevenueAdsAccountlUrl(peerId: peer())) as Any)
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["rpc"] = Dictionary(uniqueKeysWithValues: scripts.keys.map { ($0, engine.payloads($0).map { Array($0) }) })
    }
    return result
}
#endif
