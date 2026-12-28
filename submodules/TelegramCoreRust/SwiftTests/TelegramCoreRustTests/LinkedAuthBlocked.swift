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
        var held: [String: DispatchGroup] = [:]
        defer { held.values.forEach { $0.leave() } }
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                if let fields = value as? [String: [UInt8]] {
                    let group = DispatchGroup()
                    group.enter()
                    held[method] = group
                    return .after(group, delay: .milliseconds(0), Data(fields["held"]!))
                }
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
        func spin(until done: () -> Bool) throws {
            let deadline = Date(timeIntervalSinceNow: 20)
            while !done() {
                guard Date() < deadline else { throw CocoaError(.userCancelled) }
                _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            }
        }
        func released(_ method: String, _ start: (@escaping (String) -> Void) -> Disposable) throws -> String {
            let ended = Atomic<[String]>(value: [])
            let running = start { value in _ = ended.modify { $0 + [value] } }
            defer { running.dispose() }
            try spin { !engine.payloads(method).isEmpty }
            context = nil
            held.removeValue(forKey: method)!.leave()
            try spin { ended.with { !$0.isEmpty } }
            return ended.with { $0.joined(separator: " ") }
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
            case "releasedAdd":
                trace.append(try released("contacts.block") { end in
                    context!.add(peerId: blockedPeerId(a[1])).start(error: { end(String(describing: $0)) }, completed: { end("ok") })
                })
            case "releasedRemove":
                trace.append(try released("contacts.unblock") { end in
                    context!.remove(peerId: blockedPeerId(a[1])).start(error: { end(String(describing: $0)) }, completed: { end("ok") })
                })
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
