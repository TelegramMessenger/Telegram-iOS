#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias Fields = [String: Any]

private func summaryData(_ value: Any?) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func summaryId(_ value: Any?) -> MessageId {
    let fields = value as! [NSNumber]
    return MessageId(peerId: PeerId(fields[0].int64Value), namespace: Namespaces.Message.Cloud, id: fields[1].int32Value)
}

private func summaryText(_ value: SummarizationMessageAttribute.Summary?) -> Any {
    guard let value else {
        return NSNull()
    }
    return [value.text, value.entities.map { [$0.range.lowerBound, $0.range.upperBound, String(describing: $0.type)] as [Any] }] as [Any]
}

private func summaryMessage(_ message: Message?) -> Any {
    guard let message else {
        return NSNull()
    }
    let attributes = message.attributes.map { attribute -> Any in
        if let summary = attribute as? SummarizationMessageAttribute {
            return [summary.fromLang, summaryText(summary.summary), summary.translated.keys.sorted().map { [$0, summaryText(summary.translated[$0])] as [Any] }] as [Any]
        }
        return String(describing: type(of: attribute))
    }
    return [message.text, message.threadId ?? NSNull() as Any, message.timestamp, message.flags.contains(.Incoming), attributes] as [Any]
}

private func summaryZones(_ value: Any?) -> TimeZoneList {
    let fields = value as! [Any]
    let items = (fields[0] as! [[Any]]).map { TimeZoneList.Item(id: $0[0] as! String, title: $0[1] as! String, utcOffset: ($0[2] as! NSNumber).int32Value) }
    return TimeZoneList(items: items, hashValue: (fields[1] as! NSNumber).int32Value)
}

private func summaryOutcome<E>(_ signal: Signal<Never, E>, seconds: Double) -> String {
    let done = DispatchSemaphore(value: 0)
    let result = Atomic<String>(value: "pending")
    let disposable = signal.start(error: { error in
        _ = result.swap(String(describing: error))
        done.signal()
    }, completed: {
        _ = result.swap("completed")
        done.signal()
    })
    defer { disposable.dispose() }
    _ = done.wait(timeout: .now() + seconds)
    return result.with { $0 }
}

func observeLinkedMsglastSummary(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    if let pairs = input["zones"] as? [[Any]] {
        return pairs.map { pair -> [Any] in
            let lhs = summaryZones(pair[0])
            let rhs = summaryZones(pair[1])
            return [lhs == rhs, lhs == lhs, lhs.items.first.map { $0 == $0 } ?? true]
        }
    }
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(summaryData(value))
            })
        }
        for (method, routes) in input["routes"] as? [String: [[Any]]] ?? [:] {
            engine.route(method) { payload in
                for route in routes where payload.range(of: summaryData(route[0])) != nil {
                    if let error = route[1] as? String { return .error(error) }
                    return .value(summaryData(route[1]))
                }
                return .error("UNEXPECTED")
            }
        }
        try host.seedUsers((input["users"] as! [NSNumber]).map { $0.int64Value }, in: account)
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            for message in input["messages"] as? [Fields] ?? [] {
                let id = summaryId(message["id"])
                var attributes: [MessageAttribute] = []
                if let existing = message["summary"] as? [Any] {
                    attributes.append(SummarizationMessageAttribute(fromLang: existing[0] as! String, summary: .init(text: existing[1] as! String, entities: []), translated: [existing[2] as! String: .init(text: existing[3] as! String, entities: [])]))
                }
                if message["silent"] as? Bool == true {
                    attributes.append(NotificationInfoMessageAttribute(flags: .muted))
                }
                let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: message["text"] as! String, attributes: attributes, media: [])], location: .UpperHistoryBlock)
            }
            if input["updating"] as? Bool == true {
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId,
                    state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
            }
            return true
        })
        if input["updating"] as? Bool == true {
            account.stateManager.reset()
        }
        let core = TelegramEngine(account: account)
        let stored: (MessageId) throws -> Any = { id in
            try host.first(account.postbox.transaction { transaction in summaryMessage(transaction.getMessage(id)) })
        }
        for action in input["actions"] as! [Fields] {
            switch action["do"] as! String {
            case "summarize":
                let id = summaryId(action["message"])
                let pending = action["pending"] as? Bool == true
                let outcome = summaryOutcome(core.messages.summarizeMessage(messageId: id, translateToLang: action["lang"] as? String), seconds: pending ? 0.6 : 20)
                trace.append([outcome, try stored(id)])
            case "extended":
                let ids = (action["messages"] as! [Any]).map(summaryId)
                trace.append(summaryOutcome(core.messages.updateExtendedMedia(messageIds: ids), seconds: 20))
            case "awaitUsernames":
                let peerId = PeerId((action["peer"] as! NSNumber).int64Value)
                let usernames: () throws -> [String] = {
                    try host.first(account.postbox.transaction { transaction in (transaction.getPeer(peerId) as? TelegramUser)?.usernames.map { $0.username } ?? [] })
                }
                let deadline = Date().addingTimeInterval(20)
                var found = try usernames()
                while found.isEmpty && Date() < deadline {
                    usleep(20000)
                    found = try usernames()
                }
                trace.append(found)
            default:
                trace.append("unknown")
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
