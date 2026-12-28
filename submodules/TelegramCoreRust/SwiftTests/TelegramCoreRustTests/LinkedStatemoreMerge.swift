#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias Fields = [String: Any]

private func optional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func message(_ fields: Fields, id: MessageId) -> StoreMessage {
    var attributes: [MessageAttribute] = []
    if let entities = fields["entities"] as? NSNumber {
        attributes.append(TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< entities.intValue, type: .Bold)]))
    }
    if let text = fields["translation"] as? String {
        attributes.append(TranslationMessageAttribute(text: text, entities: [], toLang: "de"))
    }
    if let hash = fields["pendingFact"] as? NSNumber {
        attributes.append(FactCheckMessageAttribute(content: .Pending, hash: hash.int64Value))
    }
    if let hash = fields["loadedFact"] as? NSNumber {
        attributes.append(FactCheckMessageAttribute(content: .Loaded(text: "checked", entities: [], country: "AE"), hash: hash.int64Value))
    }
    if fields["pending"] as? Bool == true {
        attributes.append(PendingReactionsMessageAttribute(accountPeerId: PeerId(1000), reactions: [], isLarge: false, storeAsRecentlyUsed: false, isTags: false))
    }
    if fields["pendingStars"] as? Bool == true {
        attributes.append(PendingStarsReactionsMessageAttribute(accountPeerId: PeerId(1000), count: 3, privacy: .default))
    }
    if let reactions = fields["reactions"] as? [[Any]] {
        attributes.append(ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: reactions.map { row in
            MessageReaction(value: .builtin(row[0] as! String), count: (row[1] as! NSNumber).int32Value, chosenOrder: (row[2] as? NSNumber)?.intValue)
        }, recentPeers: [], topPeers: []))
    }
    let incoming = fields["incoming"] as? Bool == true
    let live = fields["live"] as? Bool == true
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: incoming ? [.Incoming] : [],
        tags: [], globalTags: [], localTags: live ? [.OutgoingLiveLocation] : [], forwardInfo: nil, authorId: nil, text: fields["text"] as! String, attributes: attributes, media: [])
}

private func describe(_ value: StoreMessage) -> [Any] {
    let attributes = value.attributes.map { attribute -> Any in
        if let attribute = attribute as? TextEntitiesMessageAttribute {
            return ["entities", attribute.entities.count] as [Any]
        } else if let attribute = attribute as? TranslationMessageAttribute {
            return ["translation", attribute.text] as [Any]
        } else if let attribute = attribute as? FactCheckMessageAttribute {
            if case .Pending = attribute.content {
                return ["fact", "pending", attribute.hash] as [Any]
            }
            return ["fact", "loaded", attribute.hash] as [Any]
        } else if attribute is PendingReactionsMessageAttribute {
            return ["pendingReactions"]
        } else if attribute is PendingStarsReactionsMessageAttribute {
            return ["pendingStars"]
        } else if let attribute = attribute as? ReactionsMessageAttribute {
            return ["reactions", attribute.reactions.map { reaction -> [Any] in
                guard case let .builtin(name) = reaction.value else {
                    return []
                }
                return [name, reaction.count, optional(reaction.chosenOrder)]
            }] as [Any]
        }
        return "other"
    }
    return [value.flags.contains(.Incoming), value.localTags.contains(.OutgoingLiveLocation), value.text, attributes]
}

private func parse<T>(_ value: Any, as: T.Type) throws -> T {
    guard let result = Api.parse(TelegramApi.Buffer(data: Data((value as! [NSNumber]).map(\.uint8Value)))) as? T else {
        throw CocoaError(.coderReadCorrupt)
    }
    return result
}

private func accumulated(_ fields: Fields) throws -> AccumulatedPeers {
    AccumulatedPeers(chats: try (fields["chats"] as! [Any]).map { try parse($0, as: Api.Chat.self) },
        users: try (fields["users"] as! [Any]).map { try parse($0, as: Api.User.self) })
}

private func describe(_ value: AccumulatedPeers) -> Fields {
    let users = value.users.sorted { $0.key < $1.key }.map { entry -> [Any] in
        if case let .user(data) = entry.value {
            return [entry.key.id._internalGetInt64Value(), optional(data.firstName)]
        }
        return [entry.key.id._internalGetInt64Value(), "empty"]
    }
    let chats = value.chats.sorted { $0.key < $1.key }.map { entry -> [Any] in
        let title: String
        switch entry.value {
        case let .channel(data):
            title = data.title
        case let .community(data):
            title = data.title
        case let .chat(data):
            title = data.title
        case let .chatForbidden(data):
            title = data.title
        default:
            title = "other"
        }
        return [entry.key.id._internalGetInt64Value(), title]
    }
    let peers = value.peers.sorted { $0.key < $1.key }.map { entry -> [Any] in
        let title = (entry.value as? TelegramChannel)?.title ?? (entry.value as? TelegramCommunity)?.title ?? (entry.value as? TelegramGroup)?.title ?? "other"
        return [entry.key.id._internalGetInt64Value(), title]
    }
    return ["users": users, "chats": chats, "peers": peers]
}

private func describe(_ value: AppUpdateInfo?) -> Any {
    guard let value else {
        return NSNull()
    }
    return [value.blocking, value.version, value.text, value.entities.map { [$0.range.lowerBound, $0.range.upperBound] }] as [Any]
}

private func until(_ condition: () -> Bool) -> Bool {
    let deadline = Date(timeIntervalSinceNow: 20)
    while !condition() {
        if Date() > deadline {
            return false
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    }
    return true
}

func observeLinkedStatemoreMerge(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var rpc: [[UInt8]] = []
    try host.withAccount { account, engine in
        engine.enqueue("help.getAppUpdate", (input["replies"] as? [Any] ?? []).map { reply in
            if let text = reply as? String {
                return .error(text)
            }
            return .value(Data((reply as! [NSNumber]).map(\.uint8Value)))
        })
        let disposable = MetaDisposable()
        defer { disposable.dispose() }
        for (index, step) in (input["steps"] as! [Fields]).enumerated() {
            switch step["op"] as! String {
            case "merge":
                let id = MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: Int32(index + 1))
                let previous = message(step["previous"] as! Fields, id: id)
                let stored = try host.first(account.postbox.transaction { transaction -> Message? in
                    let _ = transaction.addMessages([previous], location: .Random)
                    return transaction.getMessage(id)
                })
                trace.append(describe(mergedServerMessageUpdate(previous: stored!, updated: message(step["updated"] as! Fields, id: id))))
            case "union":
                let older = try accumulated(step["older"] as! Fields)
                let newer = try accumulated(step["newer"] as! Fields)
                trace.append(describe(older.unionKeepingFullCopies(with: newer)))
            case "once":
                let applied = Atomic<[Any]>(value: [])
                let outcome = try host.first(synchronizeAppUpdateInfoOnce(network: account.network, apply: { info in
                    _ = applied.modify { $0 + [describe(info)] }
                }))
                trace.append([String(describing: outcome), applied.with { $0 }] as [Any])
            case "managed":
                disposable.set(managedAppUpdateInfo(network: account.network, stateManager: account.stateManager).start())
                let current = Atomic<AppUpdateInfo?>(value: nil)
                let subscription = account.stateManager.appUpdateInfo.start(next: { value in
                    _ = current.swap(value)
                })
                let arrived = until { current.with { $0 != nil } }
                subscription.dispose()
                trace.append([arrived, describe(current.with { $0 })] as [Any])
            default:
                preconditionFailure()
            }
        }
        rpc = engine.payloads("help.getAppUpdate").map { Array($0) }
    }
    return ["trace": trace, "rpc": rpc]
}
#endif
