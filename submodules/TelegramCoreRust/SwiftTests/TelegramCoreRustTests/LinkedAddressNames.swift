#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

func observeLinkedAddressNames(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    func channel(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
    }
    func names(_ raw: Any) -> [TelegramPeerUsername] {
        (raw as! [[Any]]).map { TelegramPeerUsername(flags: .init(rawValue: $0[1] as! Int32), username: $0[0] as! String) }
    }
    func domain(_ raw: Any) throws -> AddressNameDomain {
        let d = raw as! [Any]
        switch d[0] as! String {
        case "account": return .account
        case "bot": return .bot(PeerId(d[1] as! Int64))
        case "channel": return .peer(channel(d[1] as! Int64))
        case "group": return .peer(PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(d[1] as! Int64)))
        case "theme": return .theme(TelegramTheme(id: d[1] as! Int64, accessHash: d[2] as! Int64, slug: d[3] as! String, emoticon: nil, title: d[4] as! String, file: nil, settings: nil, isCreator: d[5] as! Bool, isDefault: d[6] as! Bool, installCount: nil))
        default: throw CocoaError(.featureUnsupported)
        }
    }
    func end<T, E>(_ signal: Signal<T, E>) throws -> Any {
        let failure = Atomic<String?>(value: nil)
        let completed = try host.terminal(signal |> mapError { error -> E in
            _ = failure.swap(String(describing: error))
            return error
        })
        return [completed, failure.with { $0 } as Any] as [Any]
    }
    func emissions(_ signal: Signal<[Peer], NoError>) throws -> Any {
        let values = Atomic<[[Int64]]>(value: [])
        let completed = try host.terminal(signal |> beforeNext { peers in
            _ = values.modify { $0 + [peers.map { $0.id.id._internalGetInt64Value() }] }
        })
        return [completed, values.with { $0 }] as [Any]
    }
    let replies = input["replies"] as! [String: [Any]]
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        let peers = (input["peers"] as! [[String: Any]]).map { p -> Peer in
            let id = p["id"] as! Int64
            let list = names(p["names"]!)
            if p["kind"] as! String == "user" { return host.fixtureUser(id).withUpdatedUsernames(list) }
            let rights = (p["rights"] as? [Int32]).map { TelegramChatBannedRights(flags: .init(rawValue: $0[0]), untilDate: $0[1]) }
            return TelegramChannel(id: channel(id), accessHash: .personal(p["hash"] as! Int64), title: p["title"] as! String, username: p["username"] as? String, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: rights, usernames: list, storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        }
        _ = try host.first(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: peers, update: { _, new in new })
        })
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        var trace: [Any] = []
        let ended = Atomic<Bool>(value: false)
        let pending = MetaDisposable()
        defer { pending.dispose() }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "decodeCache":
                let entry = try JSONDecoder().decode(CachedStorySendAsPeers.self, from: Data((a[1] as! String).utf8))
                let stored = try JSONSerialization.jsonObject(with: JSONEncoder().encode(entry))
                trace.append([entry.peerIds.map { $0.toInt64() }, entry.timestamp, stored] as [Any])
            case "startDeactivate":
                _ = ended.swap(false)
                pending.set(_internal_deactivateAllAddressNames(account: account, peerId: channel(a[1] as! Int64)).start(error: { _ in
                    _ = ended.swap(true)
                }, completed: {
                    _ = ended.swap(true)
                }))
            case "endedAfterTransaction":
                _ = try host.first(account.postbox.transaction { _ in () })
                trace.append(ended.with { $0 })
            case "format":
                trace.append(_internal_checkAddressNameFormat(a[1] as! String, canEmpty: a[2] as! Bool).map { String(describing: $0) } as Any)
            case "check":
                trace.append(String(describing: try host.first(_internal_addressNameAvailability(account: account, domain: domain(a[1]), name: a[2] as! String))))
            case "assign":
                trace.append(String(describing: try host.first(_internal_channelAddressNameAssignmentAvailability(account: account, peerId: (a[1] as? Int64).map(channel)))))
            case "update":
                trace.append(try end(_internal_updateAddressName(account: account, domain: domain(a[1]), name: a[2] as? String)))
            case "toggle":
                trace.append(try end(_internal_toggleAddressNameActive(account: account, domain: domain(a[1]), name: a[2] as! String, active: a[3] as! Bool)))
            case "order":
                trace.append(try end(_internal_reorderAddressNames(account: account, domain: domain(a[1]), names: names(a[2]))))
            case "deactivate":
                trace.append(try end(_internal_deactivateAllAddressNames(account: account, peerId: channel(a[1] as! Int64))))
            case "names", "profile":
                let id = a[1] as! String == "user" ? PeerId(a[2] as! Int64) : channel(a[2] as! Int64)
                trace.append(try host.first(account.postbox.transaction { tx -> Any in
                    let peer = tx.getPeer(id)
                    let user = peer as? TelegramUser
                    let chat = peer as? TelegramChannel
                    if a[0] as! String == "names" {
                        return (user?.usernames ?? chat?.usernames)?.map { [$0.username, $0.flags.rawValue] as [Any] } as Any
                    }
                    let rights = chat?.defaultBannedRights
                    return [(user?.username ?? chat?.username) as Any, rights?.flags.rawValue as Any, rights?.untilDate as Any] as [Any]
                }))
            case "public":
                let scope: AdminedPublicChannelsScope
                switch a[1] as! String {
                case "all": scope = .all
                case "location": scope = .forLocation
                case "voice": scope = .forVoiceChat
                case "profile": scope = .forPersonalProfile
                case "community": scope = .forCommunity
                default: throw CocoaError(.featureUnsupported)
                }
                trace.append(try host.first(_internal_adminedPublicChannels(account: account, scope: scope)).map { [$0.peer.id.id._internalGetInt64Value(), $0.subscriberCount as Any] as [Any] })
            case "creation":
                trace.append(try host.first(_internal_checkPublicChannelCreationAvailability(account: account, location: a[1] as! Bool)))
            case "stories":
                trace.append(try emissions(_internal_channelsForStories(account: account)))
            case "reactions":
                trace.append(try emissions(_internal_channelsForPublicReaction(account: account, useLocalCache: a[1] as! Bool)))
            case "seedReactions":
                let entry = CodableEntry(CachedStorySendAsPeers(peerIds: (a[1] as! [Int64]).map(channel), timestamp: a[2] as! Double))!
                _ = try host.first(account.postbox.transaction { tx in
                    tx.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.channelsForPublicReaction, key: ValueBoxKey(length: 0)), entry: entry)
                })
            case "storyCache":
                trace.append(try host.first(account.postbox.transaction { tx -> Any in
                    tx.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.storySendAsPeerIds, key: ValueBoxKey(length: 0)))?.get(CachedStorySendAsPeers.self)?.peerIds.map { $0.id._internalGetInt64Value() } as Any
                }))
            case "stored":
                let id = channel(a[1] as! Int64)
                trace.append(try host.first(account.postbox.transaction { tx -> [Any] in
                    [(tx.getPeer(id) as? TelegramChannel)?.title as Any, (tx.getPeerCachedData(peerId: id) as? CachedChannelData)?.participantsSummary.memberCount as Any]
                }))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["wire"] = Dictionary(uniqueKeysWithValues: replies.keys.map { ($0, engine.payloads($0).map { Array($0) }) })
    }
    return result
}
#endif
