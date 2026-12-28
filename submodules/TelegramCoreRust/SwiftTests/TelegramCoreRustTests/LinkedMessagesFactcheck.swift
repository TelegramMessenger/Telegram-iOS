#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func factcheckNumber(_ value: Any?) -> Int64 {
    (value as? NSNumber)?.int64Value ?? 0
}

private func factcheckMessageId(_ value: Any?) -> MessageId {
    let fields = value as! [NSNumber]
    return MessageId(peerId: PeerId(fields[0].int64Value), namespace: fields[1].int32Value, id: fields[2].int32Value)
}

private func factcheckEntities(_ values: [MessageTextEntity]) -> [[Int]] {
    values.map { [$0.range.lowerBound, $0.range.upperBound] }
}

private func factcheckAttribute(_ message: Message?) -> Any {
    guard let message else {
        return NSNull()
    }
    let values = message.attributes.compactMap { $0 as? FactCheckMessageAttribute }.map { attribute -> Any in
        switch attribute.content {
        case .Pending:
            return ["pending", attribute.hash] as [Any]
        case let .Loaded(text, entities, country):
            return ["loaded", text, factcheckEntities(entities), country, attribute.hash] as [Any]
        }
    }
    return [message.text, message.attributes.count, values] as [Any]
}

func observeLinkedMessagesFactcheck(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: Fields = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            updatePeersCustom(transaction: transaction, peers: (input["peers"] as? [Any] ?? []).map { host.fixtureUser(factcheckNumber($0)) }, update: { _, updated in updated })
            for message in input["messages"] as? [Fields] ?? [] {
                let id = factcheckMessageId(message["id"])
                var attributes: [MessageAttribute] = []
                if let hash = message["checked"] as? NSNumber {
                    attributes.append(FactCheckMessageAttribute(content: .Pending, hash: hash.int64Value))
                }
                if message["silent"] as? Bool == true {
                    attributes.append(NotificationInfoMessageAttribute(flags: .muted))
                }
                let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: message["text"] as! String, attributes: attributes, media: [])], location: .UpperHistoryBlock)
            }
            return true
        })
        let messages = TelegramEngine(account: account).messages
        var pending: [Disposable] = []
        var comparedZones: TimeZoneList?
        defer {
            pending.forEach { $0.dispose() }
        }
        for action in input["actions"] as? [Fields] ?? [] {
            switch action["do"] as! String {
            case "edit":
                let entities = (action["bold"] as? [[NSNumber]] ?? []).map { MessageTextEntity(range: $0[0].intValue ..< $0[1].intValue, type: .Bold) }
                trace.append(try host.terminal(messages.editMessageFactCheck(messageId: factcheckMessageId(action["message"]), text: action["text"] as! String, entities: entities)))
            case "delete":
                trace.append(try host.terminal(messages.deleteMessageFactCheck(messageId: factcheckMessageId(action["message"]))))
            case "get":
                let ids = (action["messages"] as! [Any]).map(factcheckMessageId)
                trace.append(try host.terminal(messages.getMessagesFactCheck(messageIds: ids)))
            case "getAndWait":
                let ids = (action["messages"] as! [Any]).map(factcheckMessageId)
                let finished = Atomic<Bool>(value: false)
                pending.append(messages.getMessagesFactCheck(messageIds: ids).start(completed: {
                    let _ = finished.swap(true)
                }))
                usleep(500000)
                trace.append(finished.with { $0 })
            case "stored":
                let ids = (action["messages"] as! [Any]).map(factcheckMessageId)
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    ids.map { factcheckAttribute(transaction.getMessage($0)) }
                }))
            case "refreshTimeZones":
                trace.append(try host.terminal(_internal_keepCachedTimeZoneListUpdated(account: account)))
            case "timeZones":
                let list = try host.first(_internal_cachedTimeZoneList(account: account))
                trace.append(list.map { [$0.items.map { [$0.id, $0.title, Int($0.utcOffset)] as [Any] }, Int($0.hashValue)] as [Any] } ?? NSNull() as Any)
            case "compareTimeZones":
                let list = try host.first(_internal_cachedTimeZoneList(account: account))!
                if let previous = comparedZones {
                    trace.append([list == list, list == previous, list.items.map { $0 == $0 }, zip(list.items, previous.items).map { $0 == $1 }] as [Any])
                } else {
                    trace.append(NSNull())
                }
                comparedZones = list
            default:
                trace.append("unknown")
            }
        }
        for method in ["messages.editFactCheck", "messages.deleteFactCheck", "messages.getFactCheck", "help.getTimezonesList"] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
