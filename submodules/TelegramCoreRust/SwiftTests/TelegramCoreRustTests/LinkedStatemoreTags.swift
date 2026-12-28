#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func reaction(_ value: String) -> MessageReaction.Reaction {
    if value == "stars" {
        return .stars
    }
    let parts = value.split(separator: ":", maxSplits: 1).map(String.init)
    return parts[0] == "c" ? .custom(Int64(parts[1])!) : .builtin(parts[1])
}

private func name(_ value: MessageReaction.Reaction) -> String {
    switch value {
    case let .builtin(text):
        return "e:" + text
    case let .custom(fileId):
        return "c:\(fileId)"
    case .stars:
        return "stars"
    }
}

private func describe(_ value: SavedMessageTags?) -> Any {
    guard let value else {
        return NSNull()
    }
    return [value.hash, value.tags.map { [name($0.reaction), $0.title.map { $0 as Any } ?? NSNull(), $0.count] as [Any] }] as [Any]
}

private func cached(_ host: OfflineAccountCase, _ account: Account) throws -> SavedMessageTags? {
    try host.first(_internal_savedMessageTags(postbox: account.postbox))
}

private func until(_ condition: () throws -> Bool) rethrows -> Bool {
    let deadline = Date(timeIntervalSinceNow: 20)
    while try !condition() {
        if Date() > deadline {
            return false
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    }
    return true
}

func observeLinkedStatemoreTags(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var rpc: Fields = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { reply in
                if let text = reply as? String {
                    return .error(text)
                }
                return .value(Data((reply as! [NSNumber]).map(\.uint8Value)))
            })
        }
        let disposable = MetaDisposable()
        defer { disposable.dispose() }
        for step in input["steps"] as! [Fields] {
            switch step["op"] as! String {
            case "pendingAction":
                let id = MessageId(peerId: PeerId((step["peer"] as! NSNumber).int64Value), namespace: Namespaces.Message.Cloud, id: 1)
                let present = step["present"] as! Bool
                _ = try host.first(account.postbox.transaction { transaction in
                    if transaction.getMessage(id) == nil {
                        let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100,
                            flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "m", attributes: [], media: [])], location: .Random)
                    }
                    transaction.setPendingMessageAction(type: .updateReaction, id: id, action: present ? UpdateMessageReactionsAction() : nil)
                })
            case "start":
                disposable.set(managedSynchronizeSavedMessageTags(postbox: account.postbox, network: account.network, accountPeerId: account.peerId).start())
            case "stop":
                disposable.set(nil)
            case "waitRpc":
                let method = step["method"] as! String
                let count = (step["count"] as! NSNumber).intValue
                trace.append(until { engine.payloads(method).count >= count })
            case "settle":
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
            case "count":
                trace.append(engine.payloads(step["method"] as! String).count)
            case "waitHash":
                let hash = (step["hash"] as! NSNumber).int64Value
                trace.append(try until { try cached(host, account)?.hash == hash })
            case "tags":
                trace.append(describe(try cached(host, account)))
            case "title":
                let title = step["title"] as? String
                trace.append(try host.terminal(TelegramEngine(account: account).stickers.setSavedMessageTagTitle(reaction: reaction(step["reaction"] as! String), title: title)))
            case "key":
                let id = _internal_savedMessageTagsCacheKey()
                trace.append([id.collectionId, id.key.getInt64(0), id.key.length] as [Any])
            case "equality":
                let value = try cached(host, account)!
                let same = SavedMessageTags(hash: value.hash, tags: value.tags.map { SavedMessageTags.Tag(reaction: $0.reaction, title: $0.title, count: $0.count) })
                func changed(_ change: (SavedMessageTags.Tag) -> SavedMessageTags.Tag) -> SavedMessageTags {
                    SavedMessageTags(hash: value.hash, tags: [change(value.tags[0])] + value.tags.dropFirst())
                }
                trace.append([
                    value == same,
                    value == SavedMessageTags(hash: value.hash + 1, tags: value.tags),
                    value == SavedMessageTags(hash: value.hash, tags: Array(value.tags.dropLast())),
                    value == changed { SavedMessageTags.Tag(reaction: .custom(1), title: $0.title, count: $0.count) },
                    value == changed { SavedMessageTags.Tag(reaction: $0.reaction, title: "other", count: $0.count) },
                    value == changed { SavedMessageTags.Tag(reaction: $0.reaction, title: $0.title, count: $0.count + 1) }
                ])
            default:
                preconditionFailure()
            }
        }
        for method in input["methods"] as? [String] ?? [] {
            rpc[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "rpc": rpc]
}
#endif
