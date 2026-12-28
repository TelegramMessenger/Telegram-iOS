#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias Fields = [String: Any]

private struct AdCacheSeed: Codable {
    let timestamp: Int32
    let interPostInterval: Int32?
    let messages: [Int32]
}

private func adsNumber(_ value: Any?) -> Int64 {
    (value as? NSNumber)?.int64Value ?? 0
}

private func adsOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func adsMessageId(_ value: Any) -> MessageId {
    let fields = value as! [NSNumber]
    return MessageId(peerId: PeerId(fields[0].int64Value), namespace: fields[1].int32Value, id: fields[2].int32Value)
}

private func adsPeer(_ value: Int64) -> Peer {
    let id = PeerId(value)
    let raw = id.id._internalGetInt64Value()
    if id.namespace == Namespaces.Peer.CloudChannel {
        return TelegramChannel(id: id, accessHash: .personal(raw + 200), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    } else {
        return TelegramUser(id: id, accessHash: .personal(raw + 100), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}

private func adsMessageValue(_ message: Message) -> Any {
    var fields: Fields = [
        "id": [message.id.peerId.toInt64(), Int64(message.id.namespace), Int64(message.id.id)],
        "author": [message.author?.id.toInt64() ?? 0, (message.author as? TelegramChannel)?.title ?? ""] as [Any],
        "text": message.text,
        "timestamp": Int(message.timestamp)
    ]
    for attribute in message.attributes {
        if let attribute = attribute as? AdMessageAttribute {
            fields["ad"] = [Array(attribute.opaqueId).map(Int.init), attribute.messageType == .recommended, attribute.url, attribute.buttonText, adsOptional(attribute.sponsorInfo), adsOptional(attribute.additionalInfo), attribute.canReport, adsOptional(attribute.minDisplayDuration), adsOptional(attribute.maxDisplayDuration)] as [Any]
        } else if let attribute = attribute as? TextEntitiesMessageAttribute {
            fields["entities"] = attribute.entities.map { [$0.range.lowerBound, $0.range.upperBound] }
        }
    }
    return fields
}

private final class AdsContext {
    let context: AdMessagesHistoryContext
    private let lock = NSCondition()
    private var values: [Any] = []
    private var disposable: Disposable?

    init(_ context: AdMessagesHistoryContext, onEmission: ((Int) -> Void)? = nil) {
        self.context = context
        self.disposable = context.state.start(next: { [weak self] interPostInterval, messages, startDelay, betweenDelay in
            guard let self else { return }
            let value: [Any] = [adsOptional(interPostInterval), messages.map(adsMessageValue), adsOptional(startDelay), adsOptional(betweenDelay)]
            self.lock.lock()
            self.values.append(value)
            if let onEmission {
                onEmission(self.values.count)
                self.lock.broadcast()
            }
            self.lock.unlock()
        })
    }

    deinit {
        self.disposable?.dispose()
    }

    var emitted: [Any] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.values
    }

    func awaitEmissions(_ count: Int) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        self.lock.lock()
        defer { self.lock.unlock() }
        while self.values.count < count && self.lock.wait(until: deadline) {}
        return self.values.count >= count
    }
}

private func adsDrain(_ context: AdMessagesHistoryContext, networkQueue: DispatchQueue) -> Bool {
    guard let contextQueue = Mirror(reflecting: context).descendant("queue") as? Queue else { return false }
    let done = DispatchSemaphore(value: 0)
    contextQueue.justDispatch {
        Postbox.sharedQueue.justDispatch {
            networkQueue.async {
                Postbox.sharedQueue.justDispatch {
                    contextQueue.justDispatch { done.signal() }
                }
            }
        }
    }
    return done.wait(timeout: .now() + .seconds(10)) == .success
}

private func adsWait(_ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(10)
    while !condition() && Date() < deadline {
        usleep(5000)
    }
}

func observeLinkedMessagesAds(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: Any = NSNull()
    try host.withAccount { account, engine in
        let trace = input["trace"] as? Bool ?? false
        let timeline = Atomic(value: [[Any]]())
        func record(_ event: [Any]) {
            _ = timeline.modify { $0 + [event] }
        }
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            let scripted: [ScriptedEngine.Reply] = replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            }
            if trace {
                let remaining = Atomic(value: scripted[...])
                engine.route(method) { _ in
                    record(["request", method])
                    let reply = remaining.with { $0.first }
                    _ = remaining.modify { $0.dropFirst() }
                    return reply ?? .error("UNSCRIPTED_ADS_REQUEST")
                }
            } else {
                engine.enqueue(method, scripted)
            }
        }
        _ = try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: (input["peers"] as? [NSNumber] ?? []).map { adsPeer($0.int64Value) }, update: { _, updated in updated })
            for fields in input["seeds"] as? [Fields] ?? [] {
                let key = ValueBoxKey(length: 8)
                key.setInt64(0, value: adsNumber(fields["peer"]))
                let seed = AdCacheSeed(timestamp: Int32(adsNumber(fields["timestamp"])), interPostInterval: (fields["interval"] as? NSNumber)?.int32Value, messages: [])
                transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedAdMessageStates, key: key), entry: CodableEntry(seed)!)
            }
        })
        let messages = TelegramEngine(account: account).messages
        var contexts: [String: AdsContext] = [:]
        var names: [String] = []
        func observe(_ name: String, _ context: AdMessagesHistoryContext) -> AdsContext {
            if trace { record(["subscribe", name]) }
            return AdsContext(context, onEmission: trace ? { record(["emit", name, $0]) } : nil)
        }
        actions: for action in input["actions"] as? [Fields] ?? [] {
            let name = action["context"] as? String ?? ""
            let opaqueId = Data((action["ad"] as? [NSNumber] ?? []).map { $0.uint8Value })
            switch action["do"] as! String {
            case "open":
                names.append(name)
                contexts[name] = observe(name, messages.adMessages(peerId: PeerId(adsNumber(action["peer"])), messageId: action["message"].map(adsMessageId), activateManually: action["manual"] as? Bool ?? false))
            case "subscribe":
                names.append(name)
                contexts[name] = observe(name, contexts[action["source"] as! String]!.context)
            case "emissions":
                let count = Int(adsNumber(action["count"]))
                if trace {
                    guard contexts[name]!.awaitEmissions(count) else {
                        record(["emissionTimeout", name, count])
                        break actions
                    }
                } else {
                    adsWait { contexts[name]!.emitted.count >= count }
                }
            case "requests":
                let method = action["method"] as! String
                let count = Int(adsNumber(action["count"]))
                adsWait { engine.payloads(method).count >= count }
            case "settle":
                usleep(300000)
                _ = try host.first(account.postbox.transaction { _ in true })
            case "activate":
                if trace { record(["activate", name]) }
                contexts[name]!.context.activate()
            case "drain":
                guard let queue = Mirror(reflecting: engine).descendant("queue") as? DispatchQueue,
                      adsDrain(contexts[name]!.context, networkQueue: queue) else {
                    record(["drainFailed", name])
                    break actions
                }
                record(["drained", name])
            case "seen":
                contexts[name]!.context.markAsSeen(opaqueId: opaqueId)
            case "click":
                contexts[name]!.context.markAction(opaqueId: opaqueId, media: action["media"] as! Bool, fullscreen: action["fullscreen"] as! Bool)
            case "remove":
                contexts[name]!.context.remove(opaqueId: opaqueId)
            case "engineSeen":
                messages.markAdAsSeen(opaqueId: opaqueId)
            case "engineClick":
                messages.markAdAction(opaqueId: opaqueId, media: action["media"] as! Bool, fullscreen: action["fullscreen"] as! Bool)
            default:
                break
            }
        }
        var states: Fields = [:]
        for name in names {
            states[name] = contexts[name]!.emitted
        }
        var requests: Fields = [:]
        for method in input["methods"] as? [String] ?? [] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
        contexts = [:]
        var output: Fields = ["states": states, "requests": requests]
        if trace { output["timeline"] = timeline.with { $0 } }
        result = output
    }
    return result
}
#endif
