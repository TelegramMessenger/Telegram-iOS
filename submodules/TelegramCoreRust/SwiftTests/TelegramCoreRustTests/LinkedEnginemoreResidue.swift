#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func residuePeer(_ value: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(value))
}

private func residueQuote(_ input: [String: Any]) -> Any {
    let texts = input["nodes"] as! [String]
    let nodes = texts.enumerated().map { index, text in
        InstantPageQuotableNode(id: InstantPageTextNodeId(blockPath: [index], part: .text), text: text.isEmpty ? .empty : .plain(text))
    }
    func boundary(_ value: Any?) -> RichQuoteBoundary {
        let fields = value as! [Int]
        return RichQuoteBoundary(node: nodes[fields[0]].id, flatOffset: fields[1])
    }
    let quote = makeRichReplyQuote(nodes: nodes, start: boundary(input["start"]), end: boundary(input["end"]), maxLength: 100)
    return quote.map { $0.text as Any } ?? NSNull()
}

private func residueSpin(_ done: () -> Bool) throws {
    let deadline = Date(timeIntervalSinceNow: 20)
    while !done() {
        guard Date() < deadline else { throw CocoaError(.userCancelled) }
        _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
    }
}

private func residueEvict(_ input: [String: Any], _ host: OfflineAccountCase) throws -> Any {
    var result: Any = NSNull()
    try host.withAccount { account, engine in
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/residue-manager",
            isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true,
            accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let settings = CacheStorageSettings(defaultCacheStorageTimeout: Int32.max, defaultCacheStorageLimitGigabytes: Int32.max,
            categoryStorageTimeout: [.privateChats: (input["privateChats"] as! NSNumber).int32Value, .stories: (input["stories"] as! NSNumber).int32Value])
        _ = try host.first(manager.transaction { transaction in
            transaction.updateSharedData(SharedDataKeys.cacheStorageSettings, { _ in PreferencesEntry(settings) })
        })
        let mediaBox = account.postbox.mediaBox
        let age = (input["age"] as! NSNumber).doubleValue
        let resources = [("message", MediaResourceUserContentType.other), ("story", MediaResourceUserContentType.story)]
        for (name, type) in resources {
            mediaBox.storeResourceData(MediaResourceId(name), data: Data(name.utf8), synchronous: true)
            guard let path = mediaBox.completedResourcePath(id: MediaResourceId(name)) else { throw CocoaError(.fileNoSuchFile) }
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: path)
            mediaBox.storageBox.add(reference: StorageBox.Reference(peerId: residuePeer(55).toInt64(), messageNamespace: 0, messageId: 1),
                to: Data(name.utf8), contentType: type.rawValue)
        }
        _ = try host.first(mediaBox.storageBox.get(ids: resources.map { Data($0.0.utf8) }))
        let context = AutomaticCacheEvictionContext(postbox: account.postbox, accountManager: manager)
        try residueSpin { mediaBox.completedResourcePath(id: MediaResourceId("message")) == nil }
        let settled = Date(timeIntervalSinceNow: 0.5)
        try residueSpin { Date() >= settled }
        let ids = resources.map { Data($0.0.utf8) }
        let indexed = try host.first(mediaBox.storageBox.get(ids: ids)).compactMap { String(data: $0.id, encoding: .utf8) }.sorted()
        let disk = resources.map { $0.0 }.filter { mediaBox.completedResourcePath(id: MediaResourceId($0)) != nil }
        result = withExtendedLifetime(context) { [indexed, disk] as [Any] }
    }
    return result
}

private func residueReleased(_ input: [String: Any], _ host: OfflineAccountCase) throws -> Any {
    let subject = input["subject"] as! String
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        var held: [String: DispatchGroup] = [:]
        defer { held.values.forEach { $0.leave() } }
        for (method, values) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, values.map { value in
                if let fields = value as? [String: [UInt8]] {
                    let group = DispatchGroup()
                    group.enter()
                    held[method] = group
                    return .after(group, delay: .milliseconds(0), Data(fields["held"]!))
                }
                return .value(Data(value as! [UInt8]))
            })
        }
        try host.seedUsers([55], in: account)
        let peerId = residuePeer(55)
        var blocked: BlockedPeersContext?
        var collections: ProfileGiftsCollectionsContext?

        func loaded(_ context: ProfileGiftsCollectionsContext) throws -> [Any] {
            let state = try host.first(context.state |> filter { !$0.isLoading && !$0.collections.isEmpty })
            return state.collections.map { [Int($0.id), $0.title] as [Any] }
        }
        func released(_ method: String, _ start: (@escaping (String) -> Void) -> Disposable) throws -> String {
            let events = Atomic<[String]>(value: [])
            let running = start { value in _ = events.modify { $0 + [value] } }
            defer { running.dispose() }
            try residueSpin { !engine.payloads(method).isEmpty }
            weak var weakBlocked = blocked
            weak var weakCollections = collections
            blocked = nil
            collections = nil
            try residueSpin { weakBlocked == nil && weakCollections == nil }
            held.removeValue(forKey: method)!.leave()
            try residueSpin { events.with { $0.last == "completed" || ($0.last?.hasPrefix("error") ?? false) } }
            return events.with { $0.joined(separator: " ") }
        }
        func observe<T, E>(_ signal: Signal<T, E>, _ value: @escaping (T) -> String, _ method: String) throws -> String {
            try released(method) { emit in
                signal.start(next: { emit(value($0)) }, error: { emit("error \($0)") }, completed: { emit("completed") })
            }
        }
        func cachedBlocked() throws -> Any {
            try host.first(account.postbox.transaction { transaction -> Any in
                (transaction.getPeerCachedData(peerId: peerId) as? CachedUserData).map { $0.isBlocked as Any } ?? NSNull()
            })
        }

        switch subject {
        case "block", "unblock":
            try autoreleasepool {
                blocked = BlockedPeersContext(account: account, subject: .blocked)
            }
            try residueSpin { !engine.payloads("contacts.getBlocked").isEmpty }
            if subject == "block" {
                result["outcome"] = try observe(blocked!.add(peerId: peerId), { _ in "value" }, "contacts.block")
            } else {
                result["outcome"] = try observe(blocked!.remove(peerId: peerId), { _ in "value" }, "contacts.unblock")
            }
            result["cached"] = try cachedBlocked()
        default:
            collections = ProfileGiftsCollectionsContext(account: account, peerId: peerId, allGiftsContext: nil)
            result["before"] = try loaded(collections!)
            switch subject {
            case "create":
                result["outcome"] = try observe(collections!.createCollection(title: "made", starGifts: []), { $0.map { $0.title } ?? "nil" }, "payments.createStarGiftCollection")
            case "rename":
                result["outcome"] = try observe(collections!.renameCollection(id: 1, title: "new"), { $0.map { $0.title } ?? "nil" }, "payments.updateStarGiftCollection")
            case "reorder":
                result["outcome"] = try observe(collections!.reorderCollections(order: [2, 1]), { "\($0)" }, "payments.reorderStarGiftCollections")
            case "delete":
                result["outcome"] = try observe(collections!.deleteCollection(id: 1), { "\($0)" }, "payments.deleteStarGiftCollection")
            default:
                throw CocoaError(.featureUnsupported)
            }
            let reopened = ProfileGiftsCollectionsContext(account: account, peerId: peerId, allGiftsContext: nil)
            result["after"] = try loaded(reopened)
            try residueSpin { engine.payloads("payments.getStarGiftCollections").count == 2 }
        }
        var requests: [String: [[UInt8]]] = [:]
        for method in (input["replies"] as! [String: [Any]]).keys {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
        if subject == "block" || subject == "unblock" {
            requests["contacts.getBlocked"] = engine.payloads("contacts.getBlocked").map { Array($0) }
        } else {
            requests["payments.getStarGiftCollections"] = engine.payloads("payments.getStarGiftCollections").map { Array($0) }
        }
        result["requests"] = requests
        blocked = nil
        collections = nil
    }
    return result
}

func observeLinkedEnginemoreResidue(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    switch input["op"] as? String {
    case "quote": return residueQuote(input)
    case "evict": return try residueEvict(input, host)
    case "released": return try residueReleased(input, host)
    default: throw CocoaError(.featureUnsupported)
    }
}
#endif
