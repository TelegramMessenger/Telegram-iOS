#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias Fields = [String: Any]

private func liveNumber(_ value: Any?) -> Int64 {
    (value as? NSNumber)?.int64Value ?? 0
}

private func liveMessageId(_ value: Any?) -> MessageId {
    let fields = value as! [NSNumber]
    return MessageId(peerId: PeerId(fields[0].int64Value), namespace: fields[1].int32Value, id: fields[2].int32Value)
}

private func liveIdValue(_ id: MessageId) -> [Int64] {
    [id.peerId.toInt64(), Int64(id.namespace), Int64(id.id)]
}

private func livePeer(_ value: Int64) -> Peer {
    let id = PeerId(value)
    let raw = id.id._internalGetInt64Value()
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        return TelegramUser(id: id, accessHash: .personal(raw + 100), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case Namespaces.Peer.CloudChannel:
        return TelegramChannel(id: id, accessHash: .personal(raw + 200), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    default:
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(10), accessHash: 1, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    }
}

private final class LiveSubscription {
    private let lock = NSLock()
    private var values: [Any] = []
    var disposable: Disposable?

    func append(_ value: Any) {
        self.lock.lock()
        self.values.append(value)
        self.lock.unlock()
    }

    var last: Any {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.values.last ?? NSNull()
    }

    var count: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.values.count
    }
}

private func liveWait(_ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(10)
    while !condition() && Date() < deadline {
        usleep(5000)
    }
}

private func liveMessageValue(_ message: EngineMessage) -> Any {
    var fields: [Any] = [liveIdValue(message.id)]
    for media in message.media {
        if let map = media as? TelegramMediaMap {
            fields.append([map.latitude, map.longitude, map.liveBroadcastingTimeout.map { Int($0) as Any } ?? NSNull()] as [Any])
        }
    }
    return fields
}

func observeLinkedMessagesLiveLocations(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: Any = NSNull()
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                if let error = value as? Fields { return .rpcError(Int32(liveNumber(error["code"])), error["text"] as! String) }
                return .value(Data(value as! [UInt8]))
            })
        }
        for (method, error) in input["routes"] as? [String: Fields] ?? [:] {
            engine.route(method) { _ in .rpcError(Int32(liveNumber(error["code"])), error["text"] as! String) }
        }
        let now = Int32(Date().timeIntervalSince1970)
        _ = try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: (input["peers"] as? [NSNumber] ?? []).map { livePeer($0.int64Value) }, update: { _, updated in updated })
            var peerIds = Set<PeerId>()
            for message in input["messages"] as? [Fields] ?? [] {
                let id = liveMessageId(message["id"])
                peerIds.insert(id.peerId)
                var flags: StoreMessageFlags = []
                if message["outgoing"] as? Bool != true { flags.insert(.Incoming) }
                var attributes: [MessageAttribute] = []
                if let edited = message["edited"] as? NSNumber {
                    attributes.append(EditedMessageAttribute(date: now - edited.int32Value, isHidden: true))
                }
                var media: [Media] = []
                var tags: MessageTags = []
                if let period = message["period"] as? NSNumber {
                    media.append(TelegramMediaMap(latitude: 1.0, longitude: 2.0, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: period.int32Value, liveProximityNotificationRadius: nil))
                    tags.insert(.liveLocation)
                }
                let timestamp = message["date"].map { Int32(liveNumber($0)) } ?? (now - Int32(liveNumber(message["ago"])))
                let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: timestamp, flags: flags, tags: tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: (message["author"] as? NSNumber).map { PeerId($0.int64Value) }, text: "", attributes: attributes, media: media)], location: .UpperHistoryBlock)
            }
            for peerId in peerIds {
                for space: MessageHistoryHoleOperationSpace in [.everywhere, .tag(.liveLocation)] {
                    transaction.closeHistoryRange(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: space, range: 1 ... Int32.max - 1)
                }
            }
        })
        let messages = TelegramEngine(account: account).messages
        var subscriptions: [String: LiveSubscription] = [:]
        var trace: [Any] = []
        for action in input["actions"] as? [Fields] ?? [] {
            let name = action["name"] as? String ?? ""
            switch action["do"] as! String {
            case "subscribe":
                let subscription = LiveSubscription()
                subscriptions[name] = subscription
                subscription.disposable = messages.topPeerActiveLiveLocationMessages(peerId: PeerId(liveNumber(action["peer"]))).start(next: { peer, values in
                    subscription.append([peer.map { $0.id.toInt64() as Any } ?? NSNull(), values.map(liveMessageValue)] as [Any])
                })
                liveWait { subscription.count > 0 }
            case "current":
                usleep(300000)
                trace.append(subscriptions[name]!.last)
            case "unsubscribe":
                subscriptions[name]!.disposable?.dispose()
                usleep(300000)
            case "requests":
                let method = action["method"] as! String
                let count = Int(liveNumber(action["count"]))
                liveWait { engine.payloads(method).count >= count }
                usleep(300000)
            case "count":
                trace.append(engine.payloads(action["method"] as! String).count)
            case "stopped":
                let method = action["method"] as! String
                let before = engine.payloads(method).count
                usleep(1500000)
                trace.append(engine.payloads(method).count == before)
            case "refresh":
                trace.append(try host.terminal(_internal_refreshLiveLocationMessages(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, messageIds: (action["ids"] as! [Any]).map(liveMessageId))))
            case "newest":
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    let values = (action["ids"] as! [Any]).compactMap { transaction.getMessage(liveMessageId($0)).map(EngineMessage.init) }
                    return newestLiveLocationPerAuthor(values).map { liveIdValue($0.id) }
                }))
            case "updated":
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    let value = liveLocationUpdateTimestamp(EngineMessage(transaction.getMessage(liveMessageId(action["id"]))!))
                    return value >= now - 100000 ? Int(now - value) : Int(value)
                }))
            default:
                trace.append("unknown")
            }
        }
        subscriptions.values.forEach { $0.disposable?.dispose() }
        var requests: Fields = [:]
        for method in input["methods"] as? [String] ?? [] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
        let stored = try host.first(account.postbox.transaction { transaction -> [Any] in
            (input["report"] as? [Any] ?? []).map { value -> Any in
                guard let message = transaction.getMessage(liveMessageId(value)) else {
                    return NSNull()
                }
                let map = message.media.compactMap { $0 as? TelegramMediaMap }.first
                let pts = message.attributes.compactMap { ($0 as? ChannelMessageStateVersionAttribute)?.pts }.first
                return [map.map { [$0.latitude, $0.longitude] as Any } ?? NSNull(), pts.map { Int($0) as Any } ?? NSNull()] as [Any]
            }
        })
        result = ["trace": trace, "requests": requests, "stored": stored]
    }
    return result
}
#endif
