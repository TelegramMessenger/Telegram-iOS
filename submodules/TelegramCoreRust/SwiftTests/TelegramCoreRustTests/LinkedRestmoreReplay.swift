#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func replayNumber(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func replayPeer(_ namespace: Any?, _ id: Any?) -> PeerId {
    let namespaces = ["user": Namespaces.Peer.CloudUser, "group": Namespaces.Peer.CloudGroup]
    return PeerId(namespace: namespaces[namespace as! String]!, id: PeerId.Id._internalFromInt64Value(replayNumber(id)))
}

private func replayReactions(_ value: Any) -> ReactionsMessageAttribute? {
    guard let list = value as? [[Any]] else { return nil }
    let reactions = list.map { MessageReaction(value: .builtin($0[0] as! String), count: Int32(replayNumber($0[1])), chosenOrder: ($0[2] as? NSNumber)?.intValue) }
    return ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: reactions, recentPeers: [], topPeers: [])
}

private func replayStore(_ peerId: PeerId, _ id: Int32, _ flags: StoreMessageFlags, _ namespace: MessageId.Namespace, _ attributes: [MessageAttribute]) -> StoreMessage {
    StoreMessage(id: MessageId(peerId: peerId, namespace: namespace, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
        timestamp: 100 + id, flags: flags, tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "m\(id)", attributes: attributes, media: [])
}

func observeLinkedRestmoreReplay(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, engine in
        let run = try SyncReplayRun(account: account, engine: engine, host: host)
        defer { run.close() }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        for step in input["steps"] as! [[String: Any]] {
            switch step["op"] as! String {
            case "users":
                try host.seedUsers((step["ids"] as! [Any]).map { replayNumber($0) }, in: account)
            case "reaction":
                let peerId = replayPeer(step["peer"], step["id"])
                let flags: StoreMessageFlags = step["incoming"] as! Bool ? [.Incoming] : []
                let previous = step["previous"]!, updated = step["updated"]!
                let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 5)
                let before = Int32(Date().timeIntervalSince1970)
                let event: [Any]? = try transaction { t -> [Any]? in
                    _ = t.addMessages([replayStore(peerId, 5, flags, Namespaces.Message.Cloud, [])], location: .Random)
                    let result = reactionGeneratedEvent(replayReactions(previous), replayReactions(updated), message: t.getMessage(messageId)!, transaction: t)
                    return result.map { event in
                        guard case let .builtin(text) = event.reaction else { return [] }
                        return [event.reactionAuthor.id.id._internalGetInt64Value(), text, event.message.id.id, event.timestamp]
                    }
                }
                let after = Int32(Date().timeIntervalSince1970)
                trace.append(event.map { [$0[0], $0[1], $0[2], ($0[3] as! Int32) >= before && ($0[3] as! Int32) <= after] as [Any] as Any } ?? NSNull())
            case "replacement":
                let peerId = replayPeer("user", 10)
                let anchorId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(replayNumber(step["anchor"])))
                let replacementPeer = replayPeer("user", step["messagePeer"] ?? 10)
                let namespace = step["messageNamespace"] as! String == "cloud" ? Namespaces.Message.Cloud : Namespaces.Message.EphemeralAnchored
                let attributes: [MessageAttribute] = step["ephemeral"] as! Bool ? [EphemeralMessageAttribute(receiverId: 10, anchorMessageId: anchorId)] : []
                let message = step["partial"] as? Bool == true
                    ? StoreMessage(peerId: replacementPeer, namespace: namespace, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 120, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "partial", attributes: attributes, media: [])
                    : replayStore(replacementPeer, 20, [], namespace, attributes)
                trace.append(try transaction { t -> [Any] in
                    _ = t.addMessages([replayStore(peerId, 1, [], Namespaces.Message.Cloud, [])], location: .Random)
                    upsertEphemeralReplacement(transaction: t, anchorMessageId: anchorId, message: message)
                    let marked = t.getMessage(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1))?.attributes.contains { $0 is EphemeralReplacementMessageAttribute } ?? false
                    var stored: [[Int64]] = []
                    for peer in [peerId, replayPeer("user", 11)] {
                        t.withAllMessages(peerId: peer, namespace: nil) { current in
                            stored.append([current.id.peerId.id._internalGetInt64Value(), Int64(current.id.namespace), Int64(current.id.id)])
                            return true
                        }
                    }
                    return [marked, stored.sorted { $0.lexicographicallyPrecedes($1) }]
                })
            case "seedCounter":
                let peerId = replayPeer("user", step["id"])
                trace.append(try transaction { t -> Bool in
                    t.resetMessageCounter(MessageCounterKey(peerId: peerId, threadId: nil, kind: .reaction), holeUpperBound: 3, count: 2, confirmed: true, answerMessageIds: [])
                    return true
                })
            case "counters":
                let peerId = replayPeer("user", step["id"])
                trace.append(try transaction { t -> [[Any]] in
                    t.getMessageCounterKeys(peerId: peerId).sorted { $0.kind.rawValue < $1.kind.rawValue }.map { key in
                        let stats = t.getMessageCounterStats(key)!
                        return [key.kind.rawValue, stats.count, stats.confirmed, t.getMessageCounterHoles(key).map { [$0.lowerBound, $0.upperBound] }]
                    }
                })
            default:
                trace.append(try run.perform(step))
            }
        }
    }
    return trace
}
#endif
