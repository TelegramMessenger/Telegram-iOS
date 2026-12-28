#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func peersmoreValue(_ value: Any) -> Any {
    switch value {
    case let value as PeerId: return value.toInt64()
    case let value as MessageId: return [value.peerId.toInt64(), value.namespace, value.id] as [Any]
    case let value as MediaId: return [value.namespace, value.id] as [Any]
    case let value as Data: return [UInt8](value)
    case let value as TelegramMediaImage: return ["image", value.imageId.id] as [Any]
    case let value as TelegramMediaFile: return ["file", value.fileId.id] as [Any]
    case let value as StarsAmount: return [value.value, value.nanos] as [Any]
    case is String, is Bool, is Int32, is Int64, is Int, is Double: return value
    default: break
    }
    let mirror = Mirror(reflecting: value)
    switch mirror.displayStyle {
    case .optional:
        return mirror.children.first.map { peersmoreValue($0.value) } ?? NSNull()
    case .collection:
        return mirror.children.map { peersmoreValue($0.value) }
    case .set:
        return mirror.children.map { peersmoreValue($0.value) }.sorted { "\($0)" < "\($1)" }
    case .dictionary:
        return mirror.children.map { peersmoreValue($0.value) }.sorted { "\($0)" < "\($1)" }
    case .enum:
        guard let child = mirror.children.first else { return "\(value)" }
        return [child.label ?? "": peersmoreValue(child.value)]
    default:
        let children = Array(mirror.children)
        if children.count == 1, children[0].label == "rawValue" {
            return peersmoreValue(children[0].value)
        }
        return Dictionary(children.enumerated().map { ($0.element.label ?? "\($0.offset)", peersmoreValue($0.element.value)) }, uniquingKeysWith: { first, _ in first })
    }
}

private func peersmoreParse<T>(_ value: Any) throws -> T {
    guard let parsed = Api.parse(Buffer(data: Data(value as! [UInt8]))) as? T else { throw CocoaError(.coderReadCorrupt) }
    return parsed
}

func observeLinkedPeersmoreCached(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var results: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        let live = Atomic<CachedPeerData?>(value: nil)
        let watchers = DisposableSet()
        defer { watchers.dispose() }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "seed":
                let users: [Api.User] = try (a[1] as! [Any]).map(peersmoreParse)
                let chats: [Api.Chat] = try (a[2] as! [Any]).map(peersmoreParse)
                try transaction { transaction in
                    updatePeers(transaction: transaction, accountPeerId: account.peerId, peers: AccumulatedPeers(transaction: transaction, chats: chats, users: users))
                }
            case "secret":
                let peer = TelegramSecretChat(id: PeerId(a[1] as! Int64), creationDate: 1, regularPeerId: PeerId(a[2] as! Int64), accessHash: 7, role: .creator, embeddedState: .handshake, messageAutoremoveTimeout: nil)
                try transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
                }
            case "messages":
                let messages: [Api.Message] = try (a[1] as! [Any]).map(peersmoreParse)
                try transaction { transaction in
                    _ = transaction.addMessages(messages.compactMap { StoreMessage(apiMessage: $0, accountPeerId: account.peerId, peerIsForum: false) }, location: .UpperHistoryBlock)
                }
            case "texts":
                let peerId = PeerId(a[1] as! Int64)
                let ids = a[2] as! [Int]
                results.append(try transaction { transaction in
                    ids.map { transaction.getMessage(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32($0)))?.text as Any? ?? NSNull() }
                })
            case "fetch":
                results.append(try host.first(_internal_fetchAndUpdateCachedPeerData(accountPeerId: account.peerId, peerId: PeerId(a[1] as! Int64), network: account.network, postbox: account.postbox)))
            case "supplemental":
                results.append(try host.first(fetchAndUpdateSupplementalCachedPeerData(peerId: PeerId(a[1] as! Int64), accountPeerId: account.peerId, network: account.network, postbox: account.postbox)))
            case "watch":
                let box = live
                watchers.add(account.postbox.peerView(id: PeerId(a[1] as! Int64)).start(next: { view in
                    _ = box.swap(view.cachedData)
                }))
                try transaction { _ in }
            case "live", "cache":
                let peerId = PeerId(a[1] as! Int64)
                let names = a[2] as! [String]
                let watchedData = (a[0] as! String) == "live"
                results.append(try transaction { transaction -> Any in
                    guard let cached = watchedData ? live.with({ $0 }) : transaction.getPeerCachedData(peerId: peerId) else { return NSNull() }
                    let fields = Dictionary(Mirror(reflecting: cached).children.map { ($0.label ?? "", $0.value) }, uniquingKeysWith: { first, _ in first })
                    var values: [String: Any] = ["type": "\(type(of: cached))"]
                    for name in names {
                        values[name] = fields[name].map(peersmoreValue) ?? "missing"
                    }
                    return values
                })
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["results": results, "requests": requests]
}
#endif
