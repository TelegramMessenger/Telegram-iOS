#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias Fields = [String: Any]

private func number(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func decoded<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
    try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value))
}

private func encoded<T: Encodable>(_ value: T) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
}

private func graph(_ value: StatsGraph) -> [Any] {
    switch value {
    case let .OnDemand(token): return ["pending", token]
    case let .Failed(error): return ["failed", error]
    case let .Loaded(token, data): return ["loaded", token.map { $0 as Any } ?? NSNull(), data]
    case .Empty: return ["empty"]
    }
}

private func channelStats(_ spec: Fields) -> ChannelStats {
    let period = spec["period"] as! [NSNumber]
    let value = StatsValue(current: 1, previous: 2)
    let empty = StatsGraph.Empty
    let posts = (spec["posts"] as! [NSNumber]).map {
        ChannelStatsPostInteractions(postId: .story(peerId: PeerId(5), id: $0.int32Value), views: 1, forwards: 2, reactions: 3)
    }
    let last: StatsGraph = (spec["last"] as? String).map { .Failed(error: $0) } ?? .Empty
    let changed = { (key: String) -> StatsValue in spec[key] == nil ? value : StatsValue(current: 3, previous: 2) }
    return ChannelStats(period: StatsDateRange(minDate: period[0].int32Value, maxDate: period[1].int32Value), followers: changed("followers"), viewsPerPost: changed("views"),
        sharesPerPost: changed("shares"), reactionsPerPost: value, viewsPerStory: value, sharesPerStory: value, reactionsPerStory: value,
        enabledNotifications: StatsPercentValue(value: spec["notifications"] == nil ? 1 : 2, total: 2), growthGraph: empty, followersGraph: empty, muteGraph: empty,
        topHoursGraph: empty, interactionsGraph: empty, instantPageInteractionsGraph: empty, viewsBySourceGraph: empty,
        newFollowersBySourceGraph: empty, languagesGraph: empty, reactionsByEmotionGraph: empty, storyInteractionsGraph: empty,
        storyReactionsByEmotionGraph: last, postInteractions: posts)
}

private func channel(_ spec: Fields) -> TelegramChannel {
    let id = PeerId(number(spec["peer"]))
    return TelegramChannel(id: id, accessHash: .personal(number(spec["hash"])), title: "Channel", username: nil, photo: [], creationDate: 1,
        version: 1, participationStatus: .member, info: spec["broadcast"] as! Bool ? .broadcast(.init(flags: [])) : .group(.init(flags: [])),
        flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
        nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
        subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
}

private func balances(_ value: StarsRevenueStats.Balances) throws -> Any {
    try encoded(value)
}

func observeLinkedStarsRevenue(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var rpc: Fields = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { reply in
                if let error = reply as? String {
                    return .error(error)
                }
                return .value(Data((reply as! [NSNumber]).map(\.uint8Value)))
            })
        }
        func barrier() throws {
            _ = try host.first(account.postbox.transaction { _ in true })
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        }
        func wait(_ condition: () -> Bool) {
            let deadline = Date(timeIntervalSinceNow: 20)
            while !condition() && Date() < deadline {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            }
        }
        var broadcast: ChannelStatsContext?
        var group: GroupStatsContext?
        var revenue: StarsRevenueStatsContext?
        let updated = Atomic<Int>(value: 0)
        for action in input["actions"] as! [Fields] {
            let peer = { PeerId(number(action["peer"])) }
            switch action["op"] as! String {
            case "balances":
                do {
                    trace.append(try balances(decoded(StarsRevenueStats.Balances.self, action["value"]!)))
                } catch {
                    trace.append("error")
                }
            case "graph":
                trace.append(try encoded(decoded(StatsGraph.self, action["value"]!)))
            case "compareStats":
                let base = try decoded(StarsRevenueStats.self, action["base"]!)
                trace.append(try (action["others"] as! [Any]).map { try base == decoded(StarsRevenueStats.self, $0) })
            case "withBalances":
                let base = try decoded(StarsRevenueStats.self, action["base"]!)
                trace.append(try encoded(base.withUpdated(balances: decoded(StarsRevenueStats.Balances.self, action["value"]!))))
            case "compareChannelStats":
                let base = action["base"] as! Fields
                trace.append((action["others"] as! [Fields]).map { change in
                    channelStats(base) == channelStats(base.merging(change, uniquingKeysWith: { $1 }))
                })
            case "channel":
                let value = channel(action)
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: [value], update: { _, updated in updated })
                    if let datacenter = action["dc"] as? NSNumber {
                        transaction.updatePeerCachedData(peerIds: [value.id], update: { _, _ in
                            CachedChannelData().withUpdatedStatsDatacenterId(datacenter.int32Value)
                        })
                    }
                })
            case "idle":
                let stats = ChannelStatsContext(postbox: account.postbox, network: account.network, peerId: peer())
                let groupStats = GroupStatsContext(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, peerId: peer())
                stats.loadGrowthGraph()
                stats.loadFollowersGraph()
                stats.loadMuteGraph()
                stats.loadTopHoursGraph()
                stats.loadInteractionsGraph()
                stats.loadInstantPageInteractionsGraph()
                stats.loadViewsBySourceGraph()
                stats.loadNewFollowersBySourceGraph()
                stats.loadLanguagesGraph()
                stats.loadReactionsByEmotionGraph()
                stats.loadStoryInteractionsGraph()
                stats.loadStoryReactionsByEmotionGraph()
                groupStats.loadGrowthGraph()
                groupStats.loadMembersGraph()
                groupStats.loadNewMembersBySourceGraph()
                groupStats.loadLanguagesGraph()
                groupStats.loadMessagesGraph()
                groupStats.loadActionsGraph()
                groupStats.loadTopHoursGraph()
                groupStats.loadTopWeekdaysGraph()
                try barrier()
                let first = try host.first(stats.state)
                let second = try host.first(groupStats.state)
                trace.append([first.stats == nil, second.stats == nil])
            case "broadcast":
                broadcast = ChannelStatsContext(postbox: account.postbox, network: account.network, peerId: peer())
                let state = try host.first(broadcast!.state |> filter { $0.stats != nil })
                let stats = state.stats!
                trace.append([stats.period.minDate, stats.period.maxDate, graph(stats.growthGraph), stats.postInteractions.count] as [Any])
            case "group":
                group = GroupStatsContext(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, peerId: peer())
                let state = try host.first(group!.state |> filter { $0.stats != nil })
                let stats = state.stats!
                trace.append([stats.period.minDate, stats.period.maxDate, graph(stats.growthGraph), stats.topPosters.count] as [Any])
            case "revenue":
                revenue = StarsRevenueStatsContext(account: account, peerId: peer(), ton: action["ton"] as! Bool)
            case "watch":
                revenue!.setUpdated {
                    _ = updated.modify { $0 + 1 }
                }
                try barrier()
            case "reload":
                revenue!.reload()
            case "revenueState":
                if action["empty"] != nil {
                    try barrier()
                    let state = try host.first(revenue!.state)
                    trace.append(try state.stats.map { try balances($0.balances) } ?? NSNull())
                } else {
                    let current = number(action["current"])
                    let state = try host.first(revenue!.state |> filter { $0.stats?.balances.currentBalance.amount.value == current })
                    trace.append(try encoded(state.stats!))
                }
            case "cache":
                try barrier()
                let id = peer()
                let ton = action["ton"] as! Bool
                let stored = try host.first(account.postbox.transaction { transaction -> StarsRevenueStats? in
                    transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStarsRevenueStats,
                        key: StarsRevenueStats.key(peerId: id, ton: ton)))?.get(StarsRevenueStats.self)
                })
                trace.append(try stored.map { try encoded($0) } ?? NSNull())
            case "online":
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: PeerId(1000),
                        state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 7200, seq: 0), invalidatedChannels: []))
                })
                account.stateManager.reset()
                wait { !engine.payloads("updates.getDifference").isEmpty }
                try barrier()
            case "update":
                let data = Data((action["bytes"] as! [NSNumber]).map(\.uint8Value))
                account.stateManager.addUpdates(Api.parse(TelegramApi.Buffer(data: data)) as! Api.Updates)
                if let expected = action["updated"] as? Int {
                    wait { updated.with { $0 } >= expected }
                }
                try barrier()
                trace.append(updated.with { $0 })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        _ = broadcast
        _ = group
        for method in input["methods"] as! [String] {
            rpc[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "rpc": rpc]
}
#endif
