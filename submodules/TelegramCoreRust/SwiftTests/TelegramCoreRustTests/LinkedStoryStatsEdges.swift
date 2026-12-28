#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Int64]
    return PeerId(namespace: ._internalFromInt32Value(Int32(fields[0])), id: ._internalFromInt64Value(fields[1]))
}

private func optional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func wait(_ condition: () -> Bool, seconds: Double = 20.0) {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition() && Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
}

private func drain(_ host: OfflineAccountCase, _ account: Account) throws {
    _ = try host.first(account.postbox.transaction { _ in true } |> deliverOnMainQueue)
}

private func broadcast(_ bytes: [UInt8]) throws -> ChannelStats {
    guard let value = Api.parse(Buffer(data: Data(bytes))) as? Api.stats.BroadcastStats else { throw CocoaError(.coderReadCorrupt) }
    return ChannelStats(apiBroadcastStats: value, peerId: PeerId(1))
}

private func amount(_ value: CurrencyAmount) -> Any {
    [value.amount.value, value.amount.nanos, value.currency.rawValue] as [Any]
}

private func makeAmount(_ value: Any) -> CurrencyAmount {
    let fields = value as! [Int64]
    return CurrencyAmount(amount: StarsAmount(value: fields[0], nanos: Int32(fields[1])), currency: CurrencyAmount.Currency(rawValue: Int32(fields[2]))!)
}

private func makeBalances(_ value: Any) -> StarsRevenueStats.Balances {
    let fields = value as! [Any]
    return StarsRevenueStats.Balances(currentBalance: makeAmount(fields[0]), availableBalance: makeAmount(fields[1]), overallRevenue: makeAmount(fields[2]),
        withdrawEnabled: fields[3] as! Bool, nextWithdrawalTimestamp: fields[4] as? Int32)
}

private func graph(_ value: Any) -> Any {
    guard let value = value as? StatsGraph else { return NSNull() }
    switch value {
    case .Empty: return "empty"
    case let .Failed(error): return ["failed", error]
    case let .OnDemand(token): return ["onDemand", token]
    case let .Loaded(token, data): return ["loaded", optional(token), data] as [Any]
    }
}

private func revenue(_ stats: StarsRevenueStats) -> Any {
    let balances = stats.balances
    return [optional(stats.topHoursGraph.map { graph($0) }), graph(stats.revenueGraph), amount(balances.currentBalance), amount(balances.availableBalance),
        amount(balances.overallRevenue), balances.withdrawEnabled, optional(balances.nextWithdrawalTimestamp), stats.usdRate] as [Any]
}

private func makeRevenue(_ value: Any) -> StarsRevenueStats {
    let fields = value as! [Any]
    func makeGraph(_ value: Any) -> StatsGraph? {
        (value as? String).map { .OnDemand(token: $0) }
    }
    return StarsRevenueStats(topHoursGraph: makeGraph(fields[0]), revenueGraph: makeGraph(fields[1])!, balances: makeBalances(fields[2]), usdRate: fields[3] as! Double)
}

private struct LegacyBalances: Encodable {
    let currentBalanceStars: StarsAmount
    let availableBalanceStars: StarsAmount
    let overallRevenueStars: StarsAmount
    let withdrawEnabled: Bool
    let nextWithdrawalTimestamp: Int32?
}

private struct LegacyRevenue: Encodable {
    let revenueGraph: StatsGraph
    let balances: LegacyBalances
    let usdRate: Double
}

private func channel(_ fields: [String: Any]) -> TelegramChannel {
    let info: TelegramChannelInfo = fields["group"] as? Bool == true ? .group(.init(flags: [])) : .broadcast(.init(flags: []))
    return TelegramChannel(id: peerId(fields["peer"]!), accessHash: .personal(fields["hash"] as! Int64), title: "Channel", username: nil, photo: [],
        creationDate: 1, version: 1, participationStatus: .member, info: info, flags: [], restrictionInfo: nil, adminRights: nil,
        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
        sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func scripted(_ value: Any) -> ScriptedEngine.Reply {
    if let error = value as? String { return .error(error) }
    if let fields = value as? [Any], fields.count == 2, let code = fields[0] as? Int32, let text = fields[1] as? String {
        return .rpcError(code, text)
    }
    return .value(Data(value as! [UInt8]))
}

private func outcome<T, E>(_ host: OfflineAccountCase, _ signal: Signal<T, E>) throws -> Any {
    try host.first(Signal<Any, NoError> { subscriber in
        signal.start(next: { _ in
            subscriber.putNext("next")
            subscriber.putCompletion()
        }, error: { error in
            subscriber.putNext("\(error)")
            subscriber.putCompletion()
        }, completed: {
            subscriber.putNext("done")
            subscriber.putCompletion()
        })
    })
}

func observeLinkedStoryStatsEdges(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        var channelStats: ChannelStatsContext?
        var groupStats: GroupStatsContext?
        var revenueStats: StarsRevenueStatsContext?
        var broadcastGraphs: [Any] = []
        var groupGraphs: [Any] = []
        var revenueValue: Any = NSNull()
        let held = DispatchGroup()
        let observers = DisposableSet()
        defer { observers.dispose() }
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "channel":
                let fields = action[1] as! [String: Any]
                let value = channel(fields)
                _ = try host.terminal(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: [value], update: { _, updated in updated })
                    if let datacenter = fields["dc"] as? Int32 {
                        tx.updatePeerCachedData(peerIds: [value.id], update: { _, _ in CachedChannelData().withUpdatedStatsDatacenterId(datacenter) })
                    }
                })
            case "users": try host.seedUsers(action[1] as! [Int64], in: account)
            case "uncache":
                let id = peerId(action[1])
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.updatePeerCachedData(peerIds: [id], update: { _, _ in CachedUserData() })
                })
            case "enqueue": engine.enqueue(action[1] as! String, (action[2] as! [Any]).map(scripted))
            case "hold":
                held.enter()
                engine.enqueue(action[1] as! String, [.after(held, delay: .milliseconds(0), Data(action[2] as! [UInt8]))])
            case "release": held.leave()
            case "compare":
                let base = try broadcast(action[1] as! [UInt8])
                trace.append(try (action[2] as! [[UInt8]]).map { base == (try broadcast($0)) })
            case "channelStats":
                broadcastGraphs = []
                channelStats = ChannelStatsContext(postbox: account.postbox, network: account.network, peerId: peerId(action[1]))
                observers.add(channelStats!.state.start(next: { state in
                    if let stats = state.stats {
                        broadcastGraphs = [graph(stats.growthGraph), stats.period.minDate]
                    }
                }))
            case "groupStats":
                groupGraphs = []
                groupStats = GroupStatsContext(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, peerId: peerId(action[1]))
                observers.add(groupStats!.state.start(next: { state in
                    if let stats = state.stats {
                        groupGraphs = [graph(stats.growthGraph), stats.period.minDate]
                    }
                }))
            case "growth": channelStats!.loadGrowthGraph()
            case "channelLoaded":
                wait({ !broadcastGraphs.isEmpty })
                trace.append(broadcastGraphs)
            case "groupLoaded":
                wait({ !groupGraphs.isEmpty })
                trace.append(groupGraphs)
            case "channelCurrent": trace.append(broadcastGraphs)
            case "groupCurrent": trace.append(groupGraphs)
            case "channelDetail":
                trace.append(try host.first(channelStats!.loadDetailedGraph(.OnDemand(token: action[1] as! String), x: action[2] as! Int64) |> map { optional($0.map { graph($0) }) }))
            case "detailOutcome":
                let signal = channelStats!.loadDetailedGraph(.OnDemand(token: action[1] as! String), x: action[2] as! Int64)
                var events: [String] = []
                observers.add(signal.start(next: { _ in events.append("next") }, completed: { events.append("done") }))
                try drain(host, account)
                trace.append(events)
            case "legacy":
                let id = peerId(action[1])
                let ton = action[2] as! Bool
                let fields = action[3] as! [Any]
                let legacy = LegacyRevenue(revenueGraph: .Empty, balances: LegacyBalances(currentBalanceStars: StarsAmount(value: fields[0] as! Int64, nanos: 1),
                    availableBalanceStars: StarsAmount(value: fields[1] as! Int64, nanos: 2), overallRevenueStars: StarsAmount(value: fields[2] as! Int64, nanos: 3),
                    withdrawEnabled: fields[3] as! Bool, nextWithdrawalTimestamp: fields[4] as? Int32), usdRate: fields[5] as! Double)
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStarsRevenueStats,
                        key: StarsRevenueStats.key(peerId: id, ton: ton)), entry: CodableEntry(legacy)!)
                })
            case "revenue":
                revenueValue = NSNull()
                revenueStats = StarsRevenueStatsContext(account: account, peerId: peerId(action[1]), ton: action[2] as! Bool)
                revenueStats!.setUpdated {}
                observers.add(revenueStats!.state.start(next: { state in
                    revenueValue = optional(state.stats.map(revenue))
                }))
            case "revenueLoaded":
                wait({ !(revenueValue is NSNull) })
                trace.append(revenueValue)
            case "revenueCurrent": trace.append(revenueValue)
            case "revenueDetail":
                trace.append(try host.first(revenueStats!.loadDetailedGraph(makeRevenue(action[1]).revenueGraph, x: action[2] as! Int64) |> map { optional($0.map { graph($0) }) }))
            case "revenueEmptyDetail":
                trace.append(try host.first(revenueStats!.loadDetailedGraph(.Empty, x: 1) |> map { optional($0.map { graph($0) }) }))
            case "balanceEquality":
                let base = makeBalances(action[1])
                trace.append((action[2] as! [Any]).map { base == makeBalances($0) })
            case "revenueEquality":
                let base = makeRevenue(action[1])
                trace.append((action[2] as! [Any]).map { base == makeRevenue($0) })
            case "tonErrors":
                trace.append((action[1] as! [[Any]]).map { fields -> Any in
                    let error = MTRpcError(errorCode: fields[0] as! Int32, errorDescription: fields[1] as! String)!
                    return String(describing: WithdrawTonRevenueToWalletError(rpcError: error, afterWithdrawalRequest: fields[2] as! Bool))
                })
            case "walletWithdraw":
                trace.append(try outcome(host, _internal_withdrawTonRevenueToWallet(account: account, password: action[1] as! String, amount: action[2] as? Int64)))
            case "withdrawUrl":
                trace.append(try outcome(host, _internal_requestStarsRevenueWithdrawalUrl(account: account, ton: action[1] as! Bool, peerId: peerId(action[2]),
                    amount: action[3] as? Int64, password: action[4] as! String)))
            case "availability":
                trace.append(try outcome(host, _internal_checkStarsRevenueWithdrawalAvailability(account: account)))
            case "drain": try drain(host, account)
            case "revenueLeft":
                let graphValue = action[1] as! NSObject
                wait({
                    guard let fields = revenueValue as? [Any] else { return false }
                    return !(fields[1] as! NSObject).isEqual(graphValue)
                })
                trace.append(revenueValue)
            case "waitRequests":
                let method = action[1] as! String
                let count = action[2] as! Int
                wait({ engine.payloads(method).count >= count })
            case "requests":
                let method = action[1] as! String
                requests[method] = engine.payloads(method).map { Array($0) }
            default: throw CocoaError(.featureUnsupported)
            }
        }
        observers.dispose()
        channelStats = nil
        groupStats = nil
        revenueStats = nil
        try drain(host, account)
    }
    return ["trace": trace, "requests": requests]
}
#endif
