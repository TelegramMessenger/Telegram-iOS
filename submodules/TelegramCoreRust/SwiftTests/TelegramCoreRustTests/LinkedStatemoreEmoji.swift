#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func kind(_ value: Any?) -> EmojiSearchCategories.Kind {
    EmojiSearchCategories.Kind(rawValue: (value as! NSNumber).int64Value)!
}

private func describe(_ value: EmojiSearchCategories?) -> Any {
    guard let value else {
        return NSNull()
    }
    return [value.hash, value.groups.map { [$0.id, $0.title, $0.identifiers, $0.kind.rawValue] as [Any] }] as [Any]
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

private func equality(_ value: EmojiSearchCategories) -> [Bool] {
    func changed(_ change: (inout EmojiSearchCategories.Group) -> Void) -> EmojiSearchCategories {
        var groups = value.groups
        change(&groups[0])
        return EmojiSearchCategories(hash: value.hash, groups: groups)
    }
    return [
        value == value,
        value == EmojiSearchCategories(hash: value.hash, groups: value.groups),
        value == EmojiSearchCategories(hash: value.hash + 1, groups: value.groups),
        value == EmojiSearchCategories(hash: value.hash, groups: Array(value.groups.dropLast())),
        value == changed { $0.id += 1 },
        value == changed { $0.title += "!" },
        value == changed { $0.identifiers.append("x") },
        value == changed { $0.kind = .premium }
    ]
}

func observeLinkedStatemoreEmoji(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var rpc: Fields = [:]
    try host.withAccount { account, engine in
        setupAccount(account)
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
            case "sync":
                let values = Atomic<[String]>(value: [])
                let done = Atomic<Bool>(value: false)
                disposable.set(synchronizeEmojiSearchCategoriesOnce(postbox: account.postbox, network: account.network, kind: kind(step["kind"]), sendsHash: step["sendsHash"] as! Bool).start(next: { value in
                    _ = values.modify { $0 + [String(describing: value)] }
                }, completed: {
                    _ = done.swap(true)
                }))
                let finished = until { done.with { $0 } }
                trace.append([values.with { $0 }, finished] as [Any])
            case "cached":
                trace.append(describe(try host.first(_internal_cachedEmojiSearchCategories(postbox: account.postbox, kind: kind(step["kind"])))))
            case "equality":
                trace.append(equality(try host.first(_internal_cachedEmojiSearchCategories(postbox: account.postbox, kind: kind(step["kind"])))!))
            case "file":
                let id = MediaId(namespace: Namespaces.Media.CloudFile, id: (step["id"] as! NSNumber).int64Value)
                let file = try host.first(account.postbox.transaction { $0.getMedia(id) as? TelegramMediaFile })
                if let file, let path = account.postbox.mediaBox.completedResourcePath(file.resource) {
                    trace.append([file.size ?? -1, try Data(contentsOf: URL(fileURLWithPath: path)).count] as [Any])
                } else {
                    trace.append([file != nil] as [Any])
                }
            case "managed":
                disposable.set(managedSynchronizeEmojiSearchCategories(postbox: account.postbox, network: account.network, kind: kind(step["kind"])).start())
            case "waitRpc":
                let method = step["method"] as! String
                let count = (step["count"] as! NSNumber).intValue
                trace.append(until { engine.payloads(method).count >= count })
            case "settle":
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
            case "count":
                trace.append(engine.payloads(step["method"] as! String).count)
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
