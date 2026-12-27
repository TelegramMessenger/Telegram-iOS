#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias CommunityFields = [String: Any]

private struct LinkedCommunityRequestCache: Codable {
    let peerIds: [Int64]
    let requestedByIds: [Int64]
    let dates: [Int32]
    let visibility: [Int32]
    let count: Int32
}

private func linkedCommunityPeer(_ fields: CommunityFields, host: OfflineAccountCase) throws -> Peer {
    let id = PeerId(fields["id"] as! Int64)
    let linked = (fields["linked"] as? Int64).map(PeerId.init)
    switch fields["kind"] as! String {
    case "user":
        return host.fixtureUser(id.toInt64()).withUpdatedLinkedCommunityId(linked)
    case "group":
        return TelegramGroup(id: id, title: fields["title"] as! String, photo: [], participantCount: fields["members"] as! Int, role: .member,
            membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: fields["date"] as! Int32, version: 0)
    case "community":
        return TelegramCommunity(id: id, accessHash: .personal(fields["hash"] as! Int64), title: fields["title"] as! String, photo: [],
            creationDate: fields["date"] as! Int32, participationStatus: .member, flags: (fields["creator"] as! Bool) ? [.isCreator] : [],
            collapsedInDialogs: fields["collapsed"] as? Bool, adminRights: nil, defaultBannedRights: nil)
    case "channel":
        return TelegramChannel(id: id, accessHash: .personal(fields["hash"] as! Int64), title: fields["title"] as! String, username: nil, photo: [],
            creationDate: fields["date"] as! Int32, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: linked)
    default: throw CocoaError(.coderInvalidValue)
    }
}

private func linkedCommunityRow(_ request: CommunityPeerRequest) -> [Any] {
    [request.peerId.toInt64(), request.requestedBy.toInt64(), request.date, request.isVisible]
}

func observeLinkedCommunities(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    func event<T, E>(_ signal: Signal<T, E>, encode: (T) -> Any) throws -> Any {
        switch try host.first(dematerialize(signal: signal)) {
        case let .Next(value): return encode(value)
        case .Completion: return "completed"
        case let .Error(error):
            if case let .serverProvided(text)? = error as? CommunityPeerLinkError { return ["serverProvided", text] }
            if case let .serverProvided(text)? = error as? CommunityPeerRequestApprovalError { return ["serverProvided", text] }
            return String(describing: error)
        }
    }
    func finish<E>(_ signal: Signal<Never, E>) throws -> Any {
        try event(signal) { value in switch value {} }
    }
    try host.withAccount { account, engine in
        let peers = try (input["peers"] as! [CommunityFields]).map { try linkedCommunityPeer($0, host: host) }
        _ = try host.first(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: peers, update: { _, new in new })
        })
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                if let rpc = value as? CommunityFields { return .rpcError(rpc["code"] as! Int32, rpc["error"] as! String) }
                return .value(Data(value as! [UInt8]))
            })
        }
        var sent: [String: ValuePromise<Int>] = [:]
        let routes = input["routes"] as! [String: [UInt8]]
        for (method, bytes) in routes {
            let promise = ValuePromise<Int>(0)
            let counter = Atomic<Int>(value: 0)
            sent[method] = promise
            engine.route(method) { _ in
                promise.set(counter.modify { $0 + 1 })
                return .value(Data(bytes))
            }
        }
        let api = TelegramEngine(account: account).peers
        var context: CommunityPeerLinkRequestsContext?
        var rows: [CommunityPeerRequest] = []
        for a in input["actions"] as! [CommunityFields] {
            func owner() -> PeerId { PeerId(a["community"] as! Int64) }
            func target() -> PeerId { PeerId(a["peer"] as! Int64) }
            func cacheId() -> ItemCacheEntryId {
                let key = ValueBoxKey(length: 8)
                key.setInt64(0, value: owner().toInt64())
                return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedCommunityPeerLinkRequests, key: key)
            }
            switch a["op"] as! String {
            case "wait":
                let count = a["count"] as! Int
                _ = try host.first(sent[a["method"] as! String]!.get() |> filter { $0 >= count })
            case "seedState":
                let ids = (a["ids"] as? [Int64])?.map(PeerId.init)
                _ = try host.first(account.postbox.transaction { tx in
                    updateCommunitiesState(transaction: tx) { _ in CommunitiesState(communityIds: ids) }
                })
            case "state":
                trace.append(try host.first(api.updatedCommunitiesState()).communityIds?.map { $0.toInt64() } as Any)
            case "joined":
                trace.append(try host.first(api.joinedCommunities()).map { $0.id.toInt64() })
            case "sync":
                switch try host.first(synchronizeJoinedCommunitiesOnce(postbox: account.postbox, network: account.network, accountPeerId: account.peerId)) {
                case let .answered(next): trace.append(["answered", next as Any] as [Any])
                case .refused: trace.append("refused")
                case .failed: trace.append("failed")
                }
            case "managed":
                trace.append(try host.terminal(managedCommunitiesState(postbox: account.postbox, network: account.network, accountPeerId: account.peerId)))
            case "create":
                trace.append(try event(api.createCommunity(title: a["title"] as! String, about: a["about"] as? String, peerId: target(), visible: a["visible"] as! Bool)) { $0.toInt64() })
            case "peer":
                let peer = try host.first(account.postbox.transaction { $0.getPeer(target()) })
                trace.append(peer?.id.toInt64() as Any)
            case "community":
                let peer = try host.first(account.postbox.transaction { $0.getPeer(owner()) as? TelegramCommunity })
                trace.append(peer.map { [$0.title, $0.collapsedInDialogs as Any] as [Any] } as Any)
            case "linked":
                let peer = try host.first(account.postbox.transaction { $0.getPeer(target()) })
                let id = (peer as? TelegramChannel)?.linkedCommunityId ?? (peer as? TelegramUser)?.linkedCommunityId
                trace.append(id?.toInt64() as Any)
            case "seedCache":
                let links = (a["links"] as! [CommunityFields]).map {
                    CachedCommunityData.CommunityLinkedPeer(peerId: PeerId($0["id"] as! Int64), visible: $0["visible"] as? Bool, canViewHistory: $0["history"] as! Bool)
                }
                let value = CachedCommunityData().withUpdatedLinkedPeers(links).withUpdatedPendingRequests(a["pending"] as? Int32)
                _ = try host.first(account.postbox.transaction { tx in tx.updatePeerCachedData(peerIds: [owner()]) { _, _ in value } })
            case "cache":
                let pending = a["waitPending"] as? Int32
                let data = try host.first(account.postbox.peerView(id: owner()) |> map { $0.cachedData as? CachedCommunityData }
                    |> filter { pending == nil || $0?.pendingRequests == pending })
                trace.append(data.map { item -> [Any] in
                    let links = item.linkedPeers.map { [$0.peerId.toInt64(), $0.visible as Any, $0.canViewHistory] as [Any] }
                    return [links, item.pendingRequests as Any]
                } as Any)
            case "toggle":
                let action: CommunityPeerLinkAction = (a["visible"] as? Bool).map { .link(visible: $0) } ?? .unlink
                trace.append(try finish(api.toggleCommunityPeerLink(communityId: owner(), peerId: target(), action: action)))
            case "unlink":
                trace.append(try finish(api.unlinkCommunityPeer(communityId: owner(), peerId: target())))
            case "approve":
                trace.append(try finish(api.toggleCommunityPeerLinkRequestApproval(communityId: owner(), peerId: target(), approve: a["approve"] as! Bool)))
            case "approveAll":
                trace.append(try finish(api.toggleAllCommunityPeerLinkRequestApproval(communityId: owner(), approve: a["approve"] as! Bool)))
            case "ban":
                trace.append(try event(api.toggleCommunityParticipantBanned(communityId: owner(), participantId: target(), banned: a["banned"] as! Bool)) { _ in "value" })
            case "include":
                let group = PeerGroupId(rawValue: a["group"] as! Int32)
                _ = try host.first(account.postbox.transaction { tx in
                    tx.updatePeerChatListInclusion(target(), inclusion: .ifHasMessagesOrOneOf(groupId: group, pinningIndex: a["pin"] as? UInt16, minTimestamp: a["timestamp"] as? Int32))
                })
            case "groups":
                let ids = (a["ids"] as! [Int64]).map(PeerId.init)
                trace.append(try host.first(account.postbox.transaction { tx in ids.map { tx.getPeerChatListInclusion($0).groupId?.rawValue as Any } }))
            case "hidden":
                trace.append(try host.first(api.isHiddenByCollapsedCommunity(peerId: target())))
            case "collapse":
                trace.append(try finish(api.toggleCommunityCollapsedInDialogs(communityId: owner(), collapsed: a["collapsed"] as! Bool)))
            case "requests":
                let page = try host.first(api.communityPeerLinkRequests(communityId: owner(), offset: a["offset"] as? String, limit: a["limit"] as! Int32))
                trace.append([page.totalCount, page.requests.map(linkedCommunityRow), page.nextOffset as Any, page.peers.keys.map { $0.toInt64() }.sorted()] as [Any])
            case "chats":
                let page = try host.first(api.communityParticipantJoinedChats(communityId: owner(), participantId: target()))
                trace.append([page.creatorChatIds.map { $0.toInt64() }, page.joinedChatIds.map { $0.toInt64() }, page.peers.keys.map { $0.toInt64() }.sorted()])
            case "seedRequests":
                let value = try JSONDecoder().decode(LinkedCommunityRequestCache.self, from: JSONSerialization.data(withJSONObject: a["entry"]!))
                _ = try host.first(account.postbox.transaction { $0.putItemCacheEntry(id: cacheId(), entry: CodableEntry(value)!) })
            case "stored":
                let id = cacheId()
                let count = a["waitCount"] as? Int32
                let value = try host.first(account.postbox.combinedView(keys: [.cachedItem(id)]) |> map {
                    ($0.views[.cachedItem(id)] as? CachedItemView)?.value?.get(LinkedCommunityRequestCache.self)
                } |> filter { count == nil || $0?.count == count })
                trace.append(try value.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) } as Any)
            case "open":
                context = api.communityPeerLinkRequestsContext(communityId: owner(), initialLimit: a["limit"] as! Int32)
            case "more": context!.loadMore(limit: a["limit"] as! Int32)
            case "reload": context!.reload(limit: a["limit"] as? Int32)
            case "page":
                let state = try host.first(context!.state |> filter { $0.hasLoadedOnce && !$0.isLoadingMore })
                rows = state.requests
                trace.append([rows.map(linkedCommunityRow), state.peers.keys.map { $0.toInt64() }.sorted(),
                    state.isLoadingMore, state.hasLoadedOnce, state.canLoadMore, state.count] as [Any])
            case "moderate":
                let action: CommunityPeerLinkRequestsContext.UpdateAction = (a["approve"] as! Bool) ? .approve : .deny
                if let index = a["index"] as? Int { context!.update(rows[index], action: action) }
                else { context!.updateAll(action: action) }
            default: throw CocoaError(.coderInvalidValue)
            }
        }
        for method in Set(replies.keys).union(routes.keys) { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
