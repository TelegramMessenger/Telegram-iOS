#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias BoostFields = [String: Any]

private struct LinkedBoostCache: Codable {
    struct Row: Codable {
        let flags: Int32
        let id: String
        let peerId: Int64?
        let date: Int32
        let expires: Int32
        let multiplier: Int32
        let stars: Int64?
        let slug: String?
        let channelPeerId: Int64
        let giveawayMessageId: Int32?
    }

    let boosts: [Row]
    let count: Int32
}

private func boostChannelId(_ number: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(number))
}

private func boostChannel(_ fields: BoostFields) -> TelegramChannel {
    TelegramChannel(
        id: boostChannelId(fields["id"] as! Int64), accessHash: .personal(fields["hash"] as! Int64),
        title: fields["title"] as! String, username: nil, photo: [], creationDate: fields["date"] as! Int32,
        version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [],
        restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
        storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
        emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
        sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil
    )
}

private func boostCacheKey(_ number: Int64) -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 8)
    key.setInt64(0, value: boostChannelId(number).toInt64())
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedChannelBoosts, key: key)
}

private func boostStatusFields(_ status: ChannelBoostStatus) -> [Any] {
    let prizes = status.prepaidGiveaways.map { item -> [Any] in
        let prize: [Any]
        switch item.prize {
        case let .premium(months): prize = ["premium", months]
        case let .stars(stars, boosts): prize = ["stars", stars, boosts]
        }
        return [item.id, prize, item.quantity, item.date]
    }
    return [status.level, status.currentLevelBoosts, status.boosts, status.giftBoosts as Any,
            status.nextLevelBoosts as Any, status.premiumAudience.map { [$0.value, $0.total] } as Any,
            status.url, prizes, status.boostedByMe]
}

private func boostSlots(_ status: MyBoostStatus) -> [[Any]] {
    status.boosts.map { [$0.slot, $0.peer?.id.toInt64() as Any, $0.date, $0.expires, $0.cooldownUntil as Any] }
}

private func boostListFields(_ state: ChannelBoostersContext.State) -> [Any] {
    let rows = state.boosts.map { item -> [Any] in
        let message = item.giveawayMessageId.map { [$0.peerId.toInt64(), Int64($0.namespace), Int64($0.id)] }
        return [item.flags.rawValue, item.id, item.peer?.id.toInt64() as Any, item.date, item.expires,
                item.multiplier, item.stars as Any, item.slug as Any, message as Any]
    }
    return [rows, state.isLoadingMore, state.hasLoadedOnce, state.canLoadMore, state.count]
}

func observeLinkedBoosts(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let channels = input["channels"] as! [BoostFields]
        let users = input["users"] as! [Int64]
        let seeded: [Peer] = channels.map { boostChannel($0) as Peer } + users.map { host.fixtureUser($0) as Peer }
        _ = try host.first(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: seeded, update: { _, new in new })
            for fields in channels {
                if let cache = fields["cache"] as? BoostFields {
                    tx.updatePeerCachedData(peerIds: [boostChannelId(fields["id"] as! Int64)]) { _, _ in
                        CachedChannelData().withUpdatedAppliedBoosts(cache["applied"] as? Int32)
                            .withUpdatedBoostsToUnrestrict(cache["threshold"] as? Int32).withUpdatedAbout(cache["about"] as? String)
                    }
                }
            }
        })
        let replies = input["replies"] as! [String: [Any]]
        let holds = input["holds"] as? [String: [String: Int]]
        var gates: [Int: DispatchGroup] = [:]
        for (method, values) in replies {
            engine.enqueue(method, values.enumerated().map { index, value in
                if let error = value as? String { return .error(error) }
                let data = Data(value as! [UInt8])
                if let id = holds?[method]?[String(index)] {
                    let gate = DispatchGroup()
                    gate.enter()
                    gates[id] = gate
                    return .after(gate, delay: .nanoseconds(0), data)
                }
                return .value(data)
            })
        }
        let api = TelegramEngine(account: account).peers
        var context: ChannelBoostersContext?
        var status: ChannelBoostStatus?
        var saved: ChannelBoostStatus?
        for action in input["actions"] as! [BoostFields] {
            switch action["op"] as! String {
            case "status":
                status = try host.first(api.getChannelBoostStatus(peerId: boostChannelId(action["id"] as! Int64)))
                trace.append(status.map(boostStatusFields) as Any)
            case "save": saved = status
            case "compare": trace.append(status == saved)
            case "replace":
                status = status?.withUpdated(boosts: action["count"] as! Int)
                trace.append(status.map(boostStatusFields) as Any)
            case "mine":
                let mine = try host.first(api.getMyBoostStatus())
                trace.append(mine.map(boostSlots) as Any)
            case "apply":
                let values = Atomic<[MyBoostStatus?]>(value: [])
                let signal = api.applyChannelBoost(peerId: boostChannelId(action["id"] as! Int64), slots: action["slots"] as! [Int32])
                let completed = try host.terminal(signal |> beforeNext { value in
                    _ = values.modify { $0 + [value] }
                })
                trace.append([completed, values.with { $0.map { $0.map(boostSlots) as Any } }] as [Any])
            case "peers":
                let ids = action["ids"] as! [Int64]
                trace.append(try host.first(account.postbox.transaction { tx -> [Any] in
                    ids.map { number -> Any in
                        let id = PeerId(number)
                        let peer = tx.getPeer(id)
                        let cache = tx.getPeerCachedData(peerId: id) as? CachedChannelData
                        return [(peer as? TelegramChannel)?.title as Any, (peer as? TelegramUser)?.firstName as Any,
                                cache.map { [$0.appliedBoosts as Any, $0.boostsToUnrestrict as Any, $0.about as Any] } as Any] as [Any]
                    }
                }))
            case "seedCache":
                let key = boostCacheKey(action["id"] as! Int64)
                let data = try JSONSerialization.data(withJSONObject: action["cache"]!)
                let entry = try JSONDecoder().decode(LinkedBoostCache.self, from: data)
                _ = try host.first(account.postbox.transaction { $0.putItemCacheEntry(id: key, entry: CodableEntry(entry)!) })
            case "cache":
                let key = boostCacheKey(action["id"] as! Int64)
                let cache = try host.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: key)?.get(LinkedBoostCache.self) })
                trace.append(try cache.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) } as Any)
            case "open":
                context = ChannelBoostersContext(account: account, peerId: boostChannelId(action["id"] as! Int64), gift: action["gift"] as! Bool)
            case "more": context!.loadMore()
            case "reload": context!.reload()
            case "release": gates.removeValue(forKey: action["gate"] as! Int)!.leave()
            case "state":
                let loading = action["loading"] as! Bool
                let state = try host.first(context!.state |> filter { $0.isLoadingMore == loading })
                trace.append(boostListFields(state))
            case "empty": trace.append(boostListFields(.Empty))
            case "loading": trace.append(boostListFields(.Loading))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests] as BoostFields
}
#endif
