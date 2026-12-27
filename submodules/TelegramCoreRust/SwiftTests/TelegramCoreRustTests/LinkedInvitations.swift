#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias InvitationFields = [String: Any]

private func invitationDecode<T: Decodable>(_ value: Any) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: value))
}

private func invitationJSON<T: Encodable>(_ value: T?) throws -> Any {
    try value.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) } as Any
}

private func invitationPeer(_ f: InvitationFields) throws -> Peer {
    let id = PeerId(f["peer"] as! Int64)
    let creator = f["creator"] as! Bool
    let title = f["title"] as! String
    switch f["kind"] as! String {
    case "group":
        return TelegramGroup(id: id, title: title, photo: [], participantCount: f["members"] as! Int, role: creator ? .creator(rank: nil) : .member,
            membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    case "channel":
        return TelegramChannel(id: id, accessHash: .personal(f["hash"] as! Int64), title: title, username: nil, photo: [],
            creationDate: 0, version: 0, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])),
            flags: creator ? [.isCreator] : [], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
            defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
            subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    default: throw CocoaError(.coderInvalidValue)
    }
}

private func invitationImporterCache(_ entry: CachedPeerInvitationImporters) -> [Any] {
    let rows = entry.peerIds.map { id -> [Any] in
        [id.toInt64(), entry.dates[id] as Any, entry.abouts[id] as Any, entry.joinedViaFolderLink[id] as Any]
    }
    return [rows, entry.count]
}

func observeLinkedInvitations(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    func event<T, E>(_ signal: Signal<T, E>, encode: (T) throws -> Any) throws -> Any {
        switch try host.first(dematerialize(signal: signal)) {
        case let .Next(item): return try encode(item)
        case let .Error(error): return String(describing: error)
        case .Completion: return "completed"
        }
    }
    try host.withAccount { account, engine in
        let users = (input["users"] as! [Int64]).map { host.fixtureUser($0) as Peer }
        let peers = try (input["peers"] as! [InvitationFields]).map(invitationPeer)
        _ = try host.first(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: peers + users, update: { _, new in new })
        })
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        var sent: [String: ValuePromise<Int>] = [:]
        let routes = input["routes"] as! [String: [UInt8]]
        for (method, bytes) in routes {
            let events = ValuePromise<Int>(0)
            let counter = Atomic<Int>(value: 0)
            sent[method] = events
            engine.route(method) { _ in
                events.set(counter.modify { $0 + 1 })
                return .value(Data(bytes))
            }
        }
        var exported: PeerExportedInvitationsContext?
        var importers: PeerInvitationImportersContext?
        var invitations: [ExportedInvitation] = []
        for a in input["actions"] as! [InvitationFields] {
            func peer() -> PeerId { PeerId(a["peer"] as! Int64) }
            func admin() -> PeerId? { (a["admin"] as? Int64).map(PeerId.init) }
            func link() -> String { a["link"] as! String }
            func exportedKey() -> ItemCacheEntryId {
                ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedPeerExportedInvitations,
                    key: CachedPeerExportedInvitations.key(peerId: peer(), revoked: a["revoked"] as! Bool))
            }
            func importerKey() -> ItemCacheEntryId {
                ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedPeerInvitationImporters,
                    key: CachedPeerInvitationImporters.key(peerId: peer(), link: link(), requested: a["requested"] as! Bool))
            }
            let op = a["op"] as! String
            switch op {
            case "wait":
                let count = a["count"] as! Int
                _ = try host.first(sent[a["method"] as! String]!.get() |> filter { $0 >= count })
            case "peer":
                trace.append(try host.first(account.postbox.transaction { $0.getPeer(peer())?.id.toInt64() }) as Any)
            case "seedGroup", "seedChannel":
                _ = try host.first(account.postbox.transaction { tx in
                    tx.updatePeerCachedData(peerIds: [peer()]) { _, _ -> CachedPeerData? in
                        if op == "seedGroup" { return CachedGroupData().withUpdatedAbout(a["about"] as? String) }
                        var data = CachedChannelData().withUpdatedAbout(a["about"] as? String)
                        if let counts = a["summary"] as? [Int32] {
                            data = data.withUpdatedParticipantsSummary(.init(memberCount: counts[0], adminCount: counts[1], bannedCount: counts[2], kickedCount: counts[3]))
                        }
                        return data
                    }
                })
            case "cache":
                let cached = try host.first(account.postbox.transaction { $0.getPeerCachedData(peerId: peer()) })
                if let group = cached as? CachedGroupData {
                    trace.append([group.about as Any, try invitationJSON(group.exportedInvitation)] as [Any])
                } else if let channel = cached as? CachedChannelData {
                    trace.append([channel.about as Any, try invitationJSON(channel.exportedInvitation)] as [Any])
                } else { trace.append(NSNull()) }
            case "create":
                let pricing: StarsSubscriptionPricing? = try a["pricing"].map { try invitationDecode($0) }
                trace.append(try event(_internal_createPeerExportedInvitation(account: account, peerId: peer(), title: a["title"] as? String,
                    expireDate: a["expires"] as? Int32, usageLimit: a["limit"] as? Int32, requestNeeded: a["approval"] as? Bool, subscriptionPricing: pricing), encode: invitationJSON))
            case "edit":
                trace.append(try event(_internal_editPeerExportedInvitation(account: account, peerId: peer(), link: link(), title: a["title"] as? String,
                    expireDate: a["expires"] as? Int32, usageLimit: a["limit"] as? Int32, requestNeeded: a["approval"] as? Bool), encode: invitationJSON))
            case "persistent":
                trace.append(try event(_internal_revokePersistentPeerExportedInvitation(account: account, peerId: peer()), encode: invitationJSON))
            case "revoke":
                trace.append(try event(_internal_revokePeerExportedInvitation(account: account, peerId: peer(), link: link())) { result in
                    switch result {
                    case let .replace(previous, next)?: return ["replace", try invitationJSON(previous), try invitationJSON(next)] as [Any]
                    case let .update(item)?: return ["update", try invitationJSON(item)] as [Any]
                    case nil: return NSNull()
                    }
                })
            case "list":
                let offset: ExportedInvitation? = try a["offset"].map { try invitationDecode($0) }
                let page = try host.first(_internal_peerExportedInvitations(account: account, peerId: peer(), revoked: a["revoked"] as! Bool, adminId: admin(), offsetLink: offset))
                trace.append(try page.map { [try invitationJSON($0.list), $0.totalCount] as [Any] } as Any)
            case "delete":
                trace.append(try event(_internal_deletePeerExportedInvitation(account: account, peerId: peer(), link: link())) { value in switch value {} })
            case "deleteAll":
                trace.append(try host.terminal(_internal_deleteAllRevokedPeerExportedInvitations(account: account, peerId: peer(), adminId: admin()!)))
            case "creators":
                let result = try host.first(_internal_peerExportedInvitationsCreators(account: account, peerId: peer()))
                trace.append(result.map { [$0.peer.peerId.toInt64(), Int64($0.count), Int64($0.revokedCount)] })
            case "seedExported":
                let entry: CachedPeerExportedInvitations = try invitationDecode(a["entry"]!)
                _ = try host.first(account.postbox.transaction { $0.putItemCacheEntry(id: exportedKey(), entry: CodableEntry(entry)!) })
            case "readExported":
                let key = exportedKey()
                let count = a["waitCount"] as? Int32
                let value = try host.first(account.postbox.combinedView(keys: [.cachedItem(key)]) |> map { view in
                    (view.views[.cachedItem(key)] as? CachedItemView)?.value?.get(CachedPeerExportedInvitations.self)
                } |> filter { count == nil || $0?.count == count })
                trace.append(try invitationJSON(value))
            case "openExported":
                exported = PeerExportedInvitationsContext(account: account, peerId: peer(), adminId: admin(), revoked: a["revoked"] as! Bool, forceUpdate: a["force"] as! Bool)
            case "exportedState":
                let state = try host.first(exported!.state |> filter { $0.hasLoadedOnce && !$0.isLoadingMore })
                invitations = state.invitations
                trace.append([try invitationJSON(invitations), state.isLoadingMore, state.hasLoadedOnce, state.canLoadMore, state.count] as [Any])
            case "moreExported": exported!.loadMore()
            case "reload": exported!.reload()
            case "add": exported!.add(invitations[a["index"] as! Int])
            case "update": exported!.update(invitations[a["index"] as! Int].withUpdated(isRevoked: a["revoked"] as! Bool))
            case "remove": exported!.remove(invitations[a["index"] as! Int])
            case "clear": exported!.clear()
            case "openImporters":
                let subject: PeerInvitationImportersContext.Subject
                if let invite = a["invite"] {
                    subject = .invite(invite: try invitationDecode(invite), requested: a["requested"] as! Bool)
                } else {
                    subject = .requests(query: a["query"] as? String)
                }
                importers = PeerInvitationImportersContext(account: account, peerId: peer(), subject: subject)
            case "moreImporters": importers!.loadMore()
            case "importerState":
                let state = try host.first(importers!.state |> filter { $0.hasLoadedOnce && !$0.isLoadingMore })
                let rows = state.importers.map { item -> [Any] in
                    [item.peer.peerId.toInt64(), item.date, item.about as Any, item.approvedBy?.toInt64() as Any, item.joinedViaFolderLink]
                }
                trace.append([rows, state.isLoadingMore, state.hasLoadedOnce, state.canLoadMore, state.waitingCount] as [Any])
            case "moderate":
                let action: PeerInvitationImportersContext.UpdateAction = (a["approve"] as! Bool) ? .approve : .deny
                if let user = a["user"] as? Int64 { importers!.update(PeerId(user), action: action) }
                else { importers!.updateAll(action: action) }
            case "members":
                let id = peer()
                let count = a["waitCount"] as? Int
                let view = try host.first(account.postbox.peerView(id: id) |> filter { view in
                    let members = (view.peers[id] as? TelegramGroup)?.participantCount ?? (view.cachedData as? CachedChannelData)?.participantsSummary.memberCount.map(Int.init)
                    return count == nil || members == count
                })
                if let summary = (view.cachedData as? CachedChannelData)?.participantsSummary {
                    trace.append([summary.memberCount, summary.adminCount, summary.bannedCount, summary.kickedCount])
                } else { trace.append((view.peers[id] as? TelegramGroup)?.participantCount as Any) }
            case "readImporters":
                let key = importerKey()
                let count = a["waitCount"] as? Int32
                let value = try host.first(account.postbox.combinedView(keys: [.cachedItem(key)]) |> map { view in
                    (view.views[.cachedItem(key)] as? CachedItemView)?.value?.get(CachedPeerInvitationImporters.self)
                } |> filter { count == nil || $0?.count == count })
                trace.append(value.map(invitationImporterCache) as Any)
            case "decodeImporters":
                trace.append(invitationImporterCache(try invitationDecode(a["entry"]!)))
            case "exportedKey", "importerKey":
                let key = op == "exportedKey" ? exportedKey().key : importerKey().key
                trace.append([key.length, key.getInt64(0), key.getInt32(8)] as [Any])
            default: throw CocoaError(.coderInvalidValue)
            }
        }
        for method in Set(replies.keys).union(routes.keys) { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
