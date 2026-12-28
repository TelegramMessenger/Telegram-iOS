#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private typealias Fields = [String: Any]

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func int(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    return PeerId(namespace: ._internalFromInt32Value(Int32(int(fields[0]))), id: ._internalFromInt64Value(int(fields[1])))
}

private func makePeer(_ id: PeerId) -> Peer {
    let raw = id.id._internalGetInt64Value()
    if id.namespace == Namespaces.Peer.CloudUser {
        return TelegramUser(id: id, accessHash: .personal(raw + 1000), firstName: "U\(raw)", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
            restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    if id.namespace == Namespaces.Peer.CloudGroup {
        return TelegramGroup(id: id, title: "G", photo: [], participantCount: 1, role: .creator(rank: nil), membership: .Member, flags: [],
            defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    }
    return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "C", username: nil, photo: [], creationDate: 1, version: 0, participationStatus: .member,
        info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [.isCreator], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
        defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
        emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func invitation(_ link: String, count: Int32?) -> ExportedInvitation {
    .link(link: link, title: nil, isPermanent: false, requestApproval: false, isRevoked: false, adminId: PeerId(1000), date: 5, startDate: nil, expireDate: nil, usageLimit: nil, count: count, requestedCount: nil, pricing: nil)
}

private func link(_ value: ExportedInvitation?) -> Any {
    opt(value?.link)
}

private func exportedState(_ value: PeerExportedInvitationsState) -> Any {
    [value.invitations.map { link($0) }, value.count, value.hasLoadedOnce, value.isLoadingMore, value.canLoadMore] as [Any]
}

private func importerState(_ value: PeerInvitationImportersState) -> Any {
    let rows = value.importers.map { [$0.peer.peerId.id._internalGetInt64Value(), $0.date, opt($0.about), opt($0.approvedBy?.id._internalGetInt64Value()), $0.joinedViaFolderLink] as [Any] }
    return [rows, value.count, value.hasLoadedOnce, value.isLoadingMore, value.canLoadMore, value.waitingCount] as [Any]
}

private func await_<T>(_ signal: Signal<T, NoError>, _ condition: @escaping (T) -> Bool) throws -> T {
    let expectation = XCTestExpectation(description: "state")
    let result = Atomic<T?>(value: nil)
    let disposable = (signal |> filter(condition) |> take(1)).start(next: { value in
        _ = result.swap(value)
        expectation.fulfill()
    })
    defer { disposable.dispose() }
    guard XCTWaiter.wait(for: [expectation], timeout: 20) == .completed, let value = result.with({ $0 }) else {
        throw CocoaError(.featureUnsupported)
    }
    return value
}

private func settled<T, E>(_ signal: Signal<T, E>, _ describe: @escaping (T) -> Any) throws -> Any {
    let expectation = XCTestExpectation(description: "terminal")
    let result = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { value in
        _ = result.modify { $0 + [describe(value)] }
    }, error: { error in
        _ = result.modify { $0 + ["error \(error)"] }
        expectation.fulfill()
    }, completed: {
        _ = result.modify { $0 + ["done"] }
        expectation.fulfill()
    })
    defer { disposable.dispose() }
    guard XCTWaiter.wait(for: [expectation], timeout: 20) == .completed else {
        throw CocoaError(.featureUnsupported)
    }
    return result.with { $0 }
}

func observeLinkedEngineInviteEdges(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, scripted in
        let engine = TelegramEngine(account: account)
        let gate = DispatchGroup()
        var gated = false
        for (method, values) in input["replies"] as! [String: [Fields]] {
            scripted.enqueue(method, values.map { value in
                if let error = value["error"] as? String {
                    return .rpcError(400, error)
                }
                let data = Data(value["bytes"] as! [UInt8])
                if value["gated"] as? Bool ?? false {
                    if !gated {
                        gated = true
                        gate.enter()
                    }
                    return .after(gate, delay: .milliseconds(0), data)
                }
                return .value(data)
            })
        }
        defer {
            if gated {
                gate.leave()
            }
        }
        var exported: PeerExportedInvitationsContext?
        var importers: PeerInvitationImportersContext?
        func write(_ body: @escaping (Transaction) -> Void) throws {
            _ = try host.terminal(account.postbox.transaction(body))
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "peers":
                let peers = (a[1] as! [Any]).map { makePeer(peerId($0)) }
                try write { $0.updatePeersInternal(peers, update: { _, updated in updated }) }
            case "emptyState":
                trace.append(exportedState(PeerExportedInvitationsState()))
            case "open":
                gated = false
                gate.leave()
            case "sent":
                let method = a[1] as! String
                let count = Int(int(a[2]))
                let deadline = Date().addingTimeInterval(20)
                while scripted.payloads(method).count < count {
                    if Date() > deadline {
                        throw CocoaError(.featureUnsupported)
                    }
                    Thread.sleep(forTimeInterval: 0.01)
                }
            case "exported":
                exported = engine.peers.peerExportedInvitations(peerId: peerId(a[1]), adminId: a[2] is NSNull ? nil : peerId(a[2]), revoked: a[3] as! Bool, forceUpdate: false)
            case "reloadExported":
                exported!.reload()
            case "add":
                exported!.add(invitation(a[1] as! String, count: nil))
            case "exportedNow":
                trace.append(exportedState(try host.first(exported!.state)))
            case "exportedLoaded":
                trace.append(exportedState(try await_(exported!.state) { $0.hasLoadedOnce && !$0.isLoadingMore }))
            case "seedImporters":
                let id = peerId(a[1])
                let key = a[2] as! String
                let requested = a[3] as! Bool
                let rows = a[4] as! [[Any]]
                let count = Int32(int(a[5]))
                try write { transaction in
                    let values = rows.map { row in
                        PeerInvitationImportersState.Importer(peer: RenderedPeer(peer: makePeer(PeerId(int(row[0])))), date: Int32(int(row[1])), about: row[2] as? String, joinedViaFolderLink: row[3] as! Bool)
                    }
                    transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedPeerInvitationImporters, key: CachedPeerInvitationImporters.key(peerId: id, link: key, requested: requested)),
                        entry: CodableEntry(CachedPeerInvitationImporters(importers: values, count: count))!)
                }
            case "importers":
                let subject: PeerInvitationImportersContext.Subject
                if let name = a[2] as? String {
                    subject = .invite(invite: invitation(name, count: a[3] is NSNull ? nil : Int32(int(a[3]))), requested: a[4] as! Bool)
                } else {
                    subject = .requests(query: a[3] as? String)
                }
                importers = engine.peers.peerInvitationImporters(peerId: peerId(a[1]), subject: subject)
            case "reloadImporters":
                importers!.reload()
            case "moreImporters":
                importers!.loadMore()
            case "importersCached":
                trace.append(importerState(try await_(importers!.state) { $0.hasLoadedOnce }))
            case "importersLoaded":
                trace.append(importerState(try await_(importers!.state) { $0.hasLoadedOnce && !$0.isLoadingMore }))
            case "moderate":
                importers!.update(peerId(a[1]), action: a[2] as! Bool ? .approve : .deny)
                trace.append(importerState(try host.first(importers!.state)))
            case "moderateAll":
                importers!.updateAll(action: a[1] as! Bool ? .approve : .deny)
                trace.append(importerState(try host.first(importers!.state)))
            case "persistent":
                trace.append(try settled(engine.peers.revokePersistentPeerExportedInvitation(peerId: peerId(a[1]))) { link($0) })
            case "cachedLink":
                let id = peerId(a[1])
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    let data = transaction.getPeerCachedData(peerId: id)
                    if let data = data as? CachedChannelData {
                        return ["channel", link(data.exportedInvitation)] as [Any]
                    }
                    return NSNull()
                }))
            case "revoke":
                trace.append(try settled(engine.peers.revokePeerExportedInvitation(peerId: peerId(a[1]), link: a[2] as! String)) { value in
                    switch value {
                    case .none: return NSNull()
                    case let .some(.update(updated)): return ["update", link(updated)] as [Any]
                    case let .some(.replace(previous, new)): return ["replace", link(previous), link(new)] as [Any]
                    }
                })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = scripted.payloads(method).map(Array.init)
        }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
