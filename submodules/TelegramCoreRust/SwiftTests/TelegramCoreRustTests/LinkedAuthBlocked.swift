#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func blockedPeerId(_ value: Any) -> PeerId {
    let fields = value as! [Int64]
    return PeerId(namespace: ._internalFromInt32Value(Int32(fields[0])), id: ._internalFromInt64Value(fields[1]))
}

func observeLinkedAuthBlocked(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        var context: BlockedPeersContext?
        func outcome<T, E>(_ signal: Signal<T, E>) throws -> String {
            try host.first(signal
            |> mapToSignal { _ -> Signal<String, E> in .complete() }
            |> then(Signal<String, E>.single("ok"))
            |> `catch` { error -> Signal<String, NoError> in .single(String(describing: error)) })
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "peers":
                let ids = (a[1] as! [Any]).map(blockedPeerId)
                let peers: [Peer] = ids.map { id in
                    if id.namespace == Namespaces.Peer.CloudUser {
                        return host.fixtureUser(id.id._internalGetInt64Value())
                    }
                    if id.namespace == Namespaces.Peer.SecretChat {
                        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(1), accessHash: 1, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
                    }
                    return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
                }
                _ = try host.terminal(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: peers, update: { _, updated in updated })
                })
            case "open": context = BlockedPeersContext(account: account, subject: a[1] as! Bool ? .stories : .blocked)
            case "load": context!.loadMore()
            case "state":
                let state = try host.first(context!.state |> filter { !$0.isLoadingMore })
                let peers = state.peers.map { [$0.peerId.namespace._internalGetInt32Value(), $0.peerId.id._internalGetInt64Value()] as [Any] }
                trace.append([state.canLoadMore, state.totalCount as Any, peers] as [Any])
            case "add": trace.append(try outcome(context!.add(peerId: blockedPeerId(a[1]))))
            case "remove": trace.append(try outcome(context!.remove(peerId: blockedPeerId(a[1]))))
            case "replace": trace.append(try outcome(context!.updatePeerIds((a[1] as! [Any]).map(blockedPeerId))))
            case "cached":
                let id = blockedPeerId(a[1])
                trace.append(try host.first(account.postbox.transaction { tx -> Any in
                    guard let data = tx.getPeerCachedData(peerId: id) as? CachedUserData else { return NSNull() }
                    return [data.isBlocked, data.flags.contains(.isBlockedFromStories)] as [Any]
                }))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
        context = nil
    }
    return ["trace": trace, "requests": requests]
}
#endif
