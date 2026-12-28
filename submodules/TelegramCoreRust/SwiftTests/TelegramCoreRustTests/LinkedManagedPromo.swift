#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class PromoForeignItem: AdditionalChatListItem {
    let peerId: PeerId
    let includeIfNoHistory = false

    init(peerId: PeerId) {
        self.peerId = peerId
    }

    init(decoder: PostboxDecoder) {
        self.peerId = PeerId(decoder.decodeInt64ForKey("peerId", orElse: 0))
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.peerId.toInt64(), forKey: "peerId")
    }

    func isEqual(to other: AdditionalChatListItem) -> Bool {
        return false
    }
}

private final class PromoEvents {
    private let lock = NSLock()
    private var values: [String] = []

    func append(_ value: String) {
        self.lock.lock()
        self.values.append(value)
        self.lock.unlock()
    }

    var all: [String] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.values
    }
}

private func promoNumber(_ value: Any) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func promoPeer(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    let namespace: PeerId.Namespace = fields[0] as! String == "channel" ? Namespaces.Peer.CloudChannel : Namespaces.Peer.CloudUser
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(promoNumber(fields[1])))
}

private func promoPeerValue(_ id: PeerId) -> Any {
    return [id.namespace == Namespaces.Peer.CloudChannel ? "channel" : "user", id.id._internalGetInt64Value()] as [Any]
}

private func promoItem(_ value: Any) -> PromoChatListItem {
    let fields = value as! [Any]
    let kind: PromoChatListItem.Kind
    if let psa = fields[1] as? [Any] {
        kind = .psa(type: psa[0] as! String, message: psa[1] as? String)
    } else {
        kind = .proxy
    }
    return PromoChatListItem(peerId: promoPeer(fields[0]), kind: kind)
}

private func promoItemValue(_ item: PromoChatListItem) -> Any {
    let kind: Any
    switch item.kind {
    case .proxy:
        kind = "proxy"
    case let .psa(type, message):
        kind = [type, message.map { $0 as Any } ?? NSNull()]
    }
    return [promoPeerValue(item.peerId), kind, item.includeIfNoHistory] as [Any]
}

private func promoText(_ text: ServerSuggestionInfo.Item.Text) -> Any {
    return [text.string, text.entities.map { [$0.range.lowerBound, $0.range.upperBound, String(describing: $0.type)] as [Any] }] as [Any]
}

private func promoSuggestions(_ info: ServerSuggestionInfo) -> Any {
    let items = info.items.map { item -> Any in
        switch item.action {
        case let .link(url):
            return [item.id, promoText(item.title), promoText(item.text), url] as [Any]
        }
    }
    return [info.legacyItems, items, info.dismissedIds] as [Any]
}

private func promoInfo(_ value: Any) -> ServerSuggestionInfo {
    let fields = value as! [Any]
    let items = (fields[1] as! [[Any]]).map { item -> ServerSuggestionInfo.Item in
        let title = item[1] as! [Any]
        let text = item[2] as! [Any]
        func make(_ parts: [Any]) -> ServerSuggestionInfo.Item.Text {
            return ServerSuggestionInfo.Item.Text(string: parts[0] as! String, entities: parts[1] as! Bool ? [MessageTextEntity(range: 0 ..< 1, type: .Bold)] : [])
        }
        return ServerSuggestionInfo.Item(id: item[0] as! String, title: make(title), text: make(text), action: .link(url: item[3] as! String))
    }
    return ServerSuggestionInfo(legacyItems: fields[0] as! [String], items: items, dismissedIds: fields[2] as! [String])
}

private func promoCodec(_ input: [String: Any]) throws -> Any {
    var result: [String: Any] = [:]
    result["items"] = (input["items"] as! [Any]).map { value -> Any in
        let item = promoItem(value)
        let encoder = PostboxEncoder()
        item.encode(encoder)
        let buffer = encoder.makeData()
        let decoded = PromoChatListItem(decoder: PostboxDecoder(buffer: MemoryBuffer(data: buffer)))
        return [buffer.map { Int($0) }, promoItemValue(decoded), item.isEqual(to: decoded)] as [Any]
    }
    result["itemEquality"] = (input["itemPairs"] as! [[Any]]).map { pair -> Bool in
        return promoItem(pair[0]).isEqual(to: promoItem(pair[1]))
    }
    result["foreign"] = (input["items"] as! [Any]).map { value -> Bool in
        let item = promoItem(value)
        return item.isEqual(to: PromoForeignItem(peerId: item.peerId))
    }
    result["suggestionEquality"] = (input["suggestionPairs"] as! [[Any]]).map { pair -> Any in
        let left = promoInfo(pair[0])
        let right = promoInfo(pair[1])
        let parts = zip(left.items, right.items).map { a, b -> Any in
            return [a == b, a.title == b.title, a.text == b.text] as [Any]
        }
        return [left == right, parts] as [Any]
    }
    result["decoded"] = try (input["suggestionPairs"] as! [[Any]]).map { pair -> Any in
        let data = try JSONEncoder().encode(promoInfo(pair[0]))
        return promoSuggestions(try JSONDecoder().decode(ServerSuggestionInfo.self, from: data))
    }
    return result
}

func observeLinkedManagedPromo(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    if input["action"] as! String == "codec" {
        return try promoCodec(input)
    }
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        for (method, values) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, values.map { value -> ScriptedEngine.Reply in
                if let error = value as? String {
                    return .error(error)
                }
                return .value(Data((value as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        let seed = input["seed"] as? [String: Any] ?? [:]
        _ = try host.first(account.postbox.transaction { transaction -> Void in
            if let items = seed["items"] as? [Any] {
                transaction.replaceAdditionalChatListItems(items.map(promoItem))
            }
            if let info = seed["suggestions"] {
                transaction.setPreferencesEntry(key: PreferencesKeys.serverSuggestionInfo(), value: PreferencesEntry(promoInfo(info)))
            }
            if let id = seed["channel"] {
                let peerId = promoPeer(["channel", id])
                let channel = TelegramChannel(id: peerId, accessHash: .personal(promoNumber(id) + 2000), title: "Seeded", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
                updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
            }
        })

        let events = PromoEvents()
        let polled: (PeerId) -> Signal<Void, NoError> = { peerId in
            return Signal { _ in
                events.append("start \(peerId.id._internalGetInt64Value())")
                return ActionDisposable {
                    events.append("stop \(peerId.id._internalGetInt64Value())")
                }
            }
        }
        func stored() throws -> [String: Any] {
            return try host.first(account.postbox.transaction { transaction -> [String: Any] in
                var values: [String: Any] = [:]
                values["items"] = transaction.getAdditionalChatListItems().map { promoItemValue($0 as! PromoChatListItem) }
                values["suggestions"] = transaction.getPreferencesEntry(key: PreferencesKeys.serverSuggestionInfo())?.get(ServerSuggestionInfo.self).map(promoSuggestions) ?? NSNull()
                values["peers"] = (input["peers"] as? [Any] ?? []).map { value -> Any in
                    let peer = transaction.getPeer(promoPeer(value))
                    if let channel = peer as? TelegramChannel {
                        return channel.title
                    }
                    return (peer as? TelegramUser)?.firstName.map { $0 as Any } ?? NSNull()
                }
                return values
            })
        }
        func settle(_ condition: () -> Bool) throws {
            let deadline = Date().addingTimeInterval(10.0)
            while Date() < deadline && !condition() {
                Thread.sleep(forTimeInterval: 0.01)
            }
            Thread.sleep(forTimeInterval: 0.4)
            _ = try stored()
        }

        switch input["action"] as! String {
        case "fetch":
            _ = try host.terminal(_internal_fetchPromoInfo(accountPeerId: account.peerId, postbox: account.postbox, network: account.network))
        case "once":
            switch try host.first(synchronizePromoDataOnce(accountPeerId: account.peerId, postbox: account.postbox, network: account.network)) {
            case .answered: result["outcome"] = "answered"
            case .refused: result["outcome"] = "refused"
            case .failed: result["outcome"] = "failed"
            }
        case "hide":
            _ = try host.terminal(hideAccountPromoInfoChat(account: account, peerId: promoPeer(input["peer"]!)))
        case "polling":
            let task = managedPromoChannelPolling(postbox: account.postbox, polledChannel: polled).start()
            var steps: [Any] = []
            try settle { true }
            steps.append(events.all)
            for items in input["steps"] as! [[Any]] {
                _ = try host.first(account.postbox.transaction { transaction -> Void in
                    transaction.replaceAdditionalChatListItems(items.map(promoItem))
                })
                try settle { true }
                steps.append(events.all)
            }
            task.dispose()
            try settle { true }
            steps.append(events.all)
            result["events"] = steps
        case "loop":
            let task = managedPromoInfoUpdates(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, polledChannel: polled).start()
            var steps: [Any] = []
            func record() throws {
                steps.append([engine.payloads("help.getPromoData").count, try stored()["items"]!, events.all] as [Any])
            }
            func proxy(_ fields: [Any]) {
                account.network.context.updateApiEnvironment { current in
                    let secret = (fields[2] as? String).map { Data($0.utf8) }
                    return current?.withUpdatedSocksProxySettings(MTSocksProxySettings(ip: "127.0.0.1", port: UInt16(promoNumber(fields[0])), username: fields[1] as? String, password: nil, secret: secret))
                }
            }
            try settle { !events.all.isEmpty }
            try record()
            for change in input["proxies"] as! [[Any]] {
                let requests = Int(promoNumber(change[1]))
                let count = Int(promoNumber(change[2]))
                proxy(change[0] as! [Any])
                try settle { engine.payloads("help.getPromoData").count >= requests && events.all.count >= count }
                try record()
            }
            task.dispose()
            try settle { true }
            proxy(input["afterStop"] as! [Any])
            try settle { true }
            try record()
            result["steps"] = steps
        default:
            break
        }
        result["stored"] = try stored()
        var requests: [String: Any] = [:]
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { $0.map { Int($0) } }
        }
        result["requests"] = requests
    }
    return result
}
#endif
