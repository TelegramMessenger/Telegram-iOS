#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func until(_ condition: () throws -> Bool) rethrows -> Bool {
    let deadline = Date(timeIntervalSinceNow: 25)
    while try !condition() {
        if Date() > deadline {
            return false
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    }
    return true
}

private func messageId(_ value: Any?) -> MessageId {
    MessageId(peerId: PeerId(41), namespace: Namespaces.Message.Cloud, id: (value as! NSNumber).int32Value)
}

private func widget(_ host: OfflineAccountCase, _ account: Account, _ id: MessageId) throws -> [Any] {
    try host.first(account.postbox.transaction { transaction -> [Any] in
        guard let widget = transaction.getMessage(id)?.media.first as? TelegramMediaWidget else {
            return []
        }
        return [widget.publicData.map { String(decoding: $0, as: UTF8.self) as Any } ?? NSNull(), widget.publicDataHash.map { $0 as Any } ?? NSNull()]
    })
}

func observeLinkedStatemoreWidget(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var rpc: [Data] = []
    try host.withAccount { account, engine in
        var groups: [DispatchGroup] = []
        engine.enqueue("messages.getWidgetPublicData", (input["replies"] as! [Fields]).map { reply in
            let data = Data((reply["data"] as! [NSNumber]).map(\.uint8Value))
            if reply["hold"] as! Bool {
                let group = DispatchGroup()
                group.enter()
                groups.append(group)
                return .after(group, delay: .milliseconds(0), data)
            }
            return .value(data)
        })
        defer { groups.forEach { $0.leave() } }
        if input["storePeer"] as! Bool {
            try host.seedUsers([41], in: account)
        }
        let messages = input["messages"] as! [Fields]
        _ = try host.first(account.postbox.transaction { transaction in
            let _ = transaction.addMessages(messages.map { value in
                let media: [Media] = (value["widget"] as? NSNumber).map { widgetId in
                    [TelegramMediaWidget(width: 0, height: 0, payload: Data([1]),
                        publicData: (value["data"] as? String).map { Data($0.utf8) },
                        publicDataHash: (value["hash"] as? NSNumber)?.int64Value, widgetId: widgetId.int64Value)]
                } ?? []
                return StoreMessage(id: messageId(value["id"]), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100,
                    flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "w", attributes: [], media: media)
            }, location: .Random)
        })
        let queue = Queue()
        var polling: WidgetPublicDataPolling? = WidgetPublicDataPolling(queue: queue, postbox: account.postbox, network: account.network)
        var subscriptions: [String: Disposable] = [:]
        defer { subscriptions.values.forEach { $0.dispose() } }
        func barrier() throws {
            _ = try host.first(account.postbox.transaction { _ in true })
            queue.sync {}
            _ = try host.first(account.postbox.transaction { _ in true })
            queue.sync {}
        }
        for step in input["steps"] as! [Fields] {
            switch step["op"] as! String {
            case "subscribe":
                subscriptions[step["name"] as! String] = polling!.poll(messageId: messageId(step["message"]), widgetId: (step["widget"] as! NSNumber).int64Value).start()
                try barrier()
            case "dispose":
                subscriptions.removeValue(forKey: step["name"] as! String)!.dispose()
                try barrier()
            case "release":
                groups.removeFirst().leave()
            case "waitRpc":
                let count = (step["count"] as! NSNumber).intValue
                trace.append(until { engine.payloads("messages.getWidgetPublicData").count >= count })
            case "count":
                trace.append(engine.payloads("messages.getWidgetPublicData").count)
            case "waitWidget":
                let id = messageId(step["message"])
                let hash = (step["hash"] as! NSNumber).int64Value
                trace.append(try until {
                    let value = try widget(host, account, id)
                    return value.count == 2 && (value[1] as? Int64) == hash
                })
            case "widget":
                try barrier()
                trace.append(try widget(host, account, messageId(step["message"])))
            case "quiet":
                RunLoop.main.run(until: Date(timeIntervalSinceNow: (step["seconds"] as! NSNumber).doubleValue))
            case "destroy":
                subscriptions.values.forEach { $0.dispose() }
                subscriptions = [:]
                try barrier()
                polling = nil
            default:
                preconditionFailure()
            }
        }
        rpc = engine.payloads("messages.getWidgetPublicData")
    }
    return ["trace": trace, "rpc": rpc.map { Array($0) }]
}
#endif
