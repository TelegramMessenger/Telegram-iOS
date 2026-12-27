#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias BroadcastFields = [String: Any]
private typealias BroadcastChat = GroupCallMessagesContext

private func broadcastPartRow(_ part: GetAudioBroadcastPartResult) -> [Any] {
    switch part.status {
    case let .data(bytes): return ["data", part.responseTimestamp, Array(bytes)]
    case .notReady: return ["notReady", part.responseTimestamp]
    case .resyncNeeded: return ["resyncNeeded", part.responseTimestamp]
    case .rejoinNeeded: return ["rejoinNeeded", part.responseTimestamp]
    }
}

private func broadcastMessageRow(_ message: BroadcastChat.Message) -> [Any] {
    let entities = message.entities.map { entity -> [Any] in
        [entity.range.lowerBound, entity.range.upperBound, String(describing: entity.type)]
    }
    return [String(describing: message.id.space), message.id.id, message.stableId, message.author?.id.toInt64() as Any,
        message.isFromAdmin, message.isIncoming, message.text, entities, message.lifetime, message.paidStars as Any]
}

private func broadcastStateRow(_ context: BroadcastChat, _ action: BroadcastFields, host: OfflineAccountCase) throws -> BroadcastFields {
    let value = action["value"] as! Int64
    let signal: Signal<BroadcastChat.State, NoError>
    switch action["field"] as! String {
    case "total": signal = context.state |> filter { $0.totalStars == value }
    case "pending": signal = context.state |> filter { $0.pendingMyStars == value }
    case "messages": signal = context.state |> filter { $0.messages.count == Int(value) }
    case "pins": signal = context.state |> filter { $0.pinnedMessages.count == Int(value) }
    case "remote":
        let id = BroadcastChat.Message.Id(space: .remote, id: value)
        signal = context.state |> filter { $0.messages.last?.id == id }
    default: throw CocoaError(.featureUnsupported)
    }
    let state = try host.first(signal)
    let donors = state.topStars.map { donor -> [Any] in
        [donor.peerId?.toInt64() as Any, donor.amount, donor.isTop, donor.isMy, donor.isAnonymous]
    }
    return ["messages": state.messages.map(broadcastMessageRow), "pins": state.pinnedMessages.map(broadcastMessageRow),
        "donors": donors, "total": state.totalStars, "pending": state.pendingMyStars]
}

func observeLinkedCallBroadcast(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: BroadcastFields = [:]
    try host.withAccount { account, engine in
        try host.seedUsers(input["users"] as! [Int64], in: account)
        let scripts = input["replies"] as! [String: [Any]]
        for (method, replies) in scripts {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let routes = input["routes"] as! [String: BroadcastFields]
        var issued: [String: ValuePromise<Int>] = [:]
        for (method, route) in routes {
            let counter = Atomic<Int>(value: 0)
            let event = ValuePromise<Int>(0)
            issued[method] = event
            engine.route(method) { request in
                var bytes = Data(route["bytes"] as! [UInt8])
                for copy in route["copies"] as! [[Int]] {
                    bytes.replaceSubrange(copy[1]..<(copy[1] + copy[2]), with: request.dropFirst(copy[0]).prefix(copy[2]))
                }
                event.set(counter.modify { $0 + 1 })
                return .value(bytes)
            }
        }
        let call = input["call"] as! Int64
        let hash = input["hash"] as! Int64
        var source: AudioBroadcastDataSource?
        var chat: BroadcastChat?
        var trace: [Any] = []
        for action in input["actions"] as! [BroadcastFields] {
            switch action["op"] as! String {
            case "source":
                source = try host.first(_internal_getAudioBroadcastDataSource(account: account, callId: call, accessHash: hash))
                trace.append(source != nil)
            case "audio":
                let part = try host.first(_internal_getAudioBroadcastPart(dataSource: source!, callId: call, accessHash: hash,
                    timestampIdMilliseconds: action["time"] as! Int64, durationMilliseconds: action["duration"] as! Int64))
                trace.append(broadcastPartRow(part))
            case "video":
                let part = try host.first(_internal_getVideoBroadcastPart(dataSource: source!, callId: call, accessHash: hash,
                    timestampIdMilliseconds: action["time"] as! Int64, durationMilliseconds: action["duration"] as! Int64,
                    channelId: action["channel"] as! Int32, quality: action["quality"] as! Int32))
                trace.append(broadcastPartRow(part))
            case "fetch":
                let peers = try host.first(_internal_cachedGroupCallDisplayAsAvailablePeers(account: account, peerId: PeerId(action["peer"] as! Int64)))
                trace.append(peers.map { [$0.peer.id.toInt64(), $0.subscribers as Any] as [Any] })
            case "clear":
                trace.append(try host.terminal(_internal_clearCachedGroupCallDisplayAsAvailablePeers(account: account, peerId: PeerId(action["peer"] as! Int64))))
            case "cache":
                let key = ValueBoxKey(length: 8)
                key.setInt64(0, value: action["peer"] as! Int64)
                let ids = try host.first(account.postbox.transaction { tx in
                    let entry = tx.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedGroupCallDisplayAsPeers, key: key))
                    return entry?.get(CachedDisplayAsPeers.self)?.peerIds.map { $0.toInt64() }
                })
                trace.append(ids as Any)
            case "chat":
                chat = BroadcastChat(account: account, appConfig: .defaultValue, callId: call, reference: .id(id: call, accessHash: hash),
                    e2eContext: nil, messageLifetime: action["lifetime"] as! Int32, isLiveStream: action["live"] as! Bool)
            case "price": chat!.updateSettings(minMessagePrice: action["amount"] as! Int64)
            case "send":
                let entities = (action["bold"] as! [[Int]]).map { MessageTextEntity(range: $0[0]..<$0[1], type: .Bold) }
                chat!.send(fromId: PeerId(action["author"] as! Int64), isAdmin: action["admin"] as! Bool,
                    randomId: action["random"] as? Int64, text: action["text"] as! String, entities: entities, paidStars: action["stars"] as? Int64)
            case "stars":
                chat!.sendStars(fromId: PeerId(action["author"] as! Int64), isAdmin: action["admin"] as! Bool,
                    amount: action["amount"] as! Int64, delay: action["delay"] as! Bool)
            case "commit": chat!.commitSendStars()
            case "cancel": chat!.cancelSendStars()
            case "delete":
                chat!.deleteMessage(id: .init(space: .remote, id: action["id"] as! Int64), reportSpam: action["spam"] as! Bool)
            case "removeAuthor":
                chat!.deleteAllMessages(authorId: PeerId(action["author"] as! Int64), reportSpam: action["spam"] as! Bool)
            case "wait":
                let count = action["count"] as! Int
                trace.append(try host.first(issued[action["method"] as! String]!.get() |> filter { $0 >= count }))
            case "state": trace.append(try broadcastStateRow(chat!, action, host: host))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        let methods = Set(scripts.keys).union(routes.keys)
        result["rpc"] = Dictionary(uniqueKeysWithValues: methods.map { ($0, engine.payloads($0).map { Array($0) }) })
    }
    return result
}
#endif
