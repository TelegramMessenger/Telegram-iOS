#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func installedNumber(_ value: Any) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func installedNamespace(_ name: String) -> (SynchronizeInstalledStickerPacksOperationNamespace, ItemCollectionId.Namespace, PeerOperationLogTag) {
    switch name {
    case "masks": return (.masks, Namespaces.ItemCollection.CloudMaskPacks, OperationLogTags.SynchronizeInstalledMasks)
    case "emoji": return (.emoji, Namespaces.ItemCollection.CloudEmojiPacks, OperationLogTags.SynchronizeInstalledEmoji)
    default: return (.stickers, Namespaces.ItemCollection.CloudStickerPacks, OperationLogTags.SynchronizeInstalledStickerPacks)
    }
}

private func installedIds(_ value: Any, _ namespace: ItemCollectionId.Namespace) -> [ItemCollectionId] {
    return (value as! [Any]).map { ItemCollectionId(namespace: namespace, id: installedNumber($0)) }
}

private func installedInfo(_ bytes: Any, _ namespace: ItemCollectionId.Namespace) -> StickerPackCollectionInfo {
    let data = Data(bytes as! [UInt8])
    let set = Api.parse(Buffer(data: data)) as! Api.StickerSet
    return StickerPackCollectionInfo(apiSet: set, namespace: namespace)
}

private func installedItem(_ id: Int64, index: Int) -> StickerPackItem {
    let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "seeded", size: nil, attributes: [], alternativeRepresentations: [])
    return StickerPackItem(index: ItemCollectionItemIndex(index: Int32(index), id: id), file: file, indexKeys: [])
}

private func installedRequestId(_ payload: Data) -> Int64 {
    var value: Int64 = 0
    _ = withUnsafeMutableBytes(of: &value) { payload.copyBytes(to: $0, from: 8 ..< 16) }
    return value
}

private func installedState(_ transaction: Transaction, _ name: String) -> Any {
    let (_, namespace, tag) = installedNamespace(name)
    let infos = transaction.getItemCollectionsInfos(namespace: namespace).map { $0.1 as! StickerPackCollectionInfo }
    let packs = infos.map { info -> Any in
        let items = transaction.getItemCollectionItems(collectionId: info.id).map { item -> Any in
            let sticker = item as! StickerPackItem
            return [sticker.file.fileId.id, sticker.file._parse().mimeType, sticker.getStringRepresentationsOfIndexKeys()] as [Any]
        }
        return [info.id.id, info.title, info.hash, items] as [Any]
    }
    var log: [Any] = []
    transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: tag, { entry in
        if let operation = entry.contents as? SynchronizeInstalledStickerPacksOperation {
            log.append([operation.previousPacks.map { $0.id }, operation.archivedPacks.map { $0.id }, operation.noDelay] as [Any])
        }
        return true
    })
    let premium = transaction.getOrderedListItemIds(collectionId: Namespaces.OrderedItemList.PremiumStickers).map { RecentMediaItemId($0).mediaId.id }.sorted()
    return ["packs": packs, "log": log, "premium": premium] as [String: Any]
}

func observeLinkedManagedInstalledStickers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let groups = Atomic<[String: DispatchGroup]>(value: [:])
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                if let held = value as? [String: Any] {
                    let group = DispatchGroup()
                    group.enter()
                    let _ = groups.modify { current in
                        var current = current
                        current[method] = group
                        return current
                    }
                    return .after(group, delay: .milliseconds(1), Data(held["held"] as! [UInt8]))
                }
                return .value(Data(value as! [UInt8]))
            })
        }
        for (method, table) in input["routes"] as! [String: [String: Any]] {
            engine.route(method) { payload in
                let value = table[String(installedRequestId(payload))] ?? table["*"]
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            }
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            return try host.first(account.postbox.transaction(body))
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("managed-installed-\(UUID().uuidString)")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        var syncManager: AccountStateManager?
        defer {
            syncManager = nil
            host.drainManager(accountManager)
            try? FileManager.default.removeItem(at: directory)
        }
        let archived = Atomic<[Int]>(value: [])
        let peerId = account.peerId
        _ = try transaction { $0.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: peerId, state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 1), invalidatedChannels: [])) }
        syncManager = AccountStateManager(accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, syncCoreVariant: (input["core"] as! Bool) ? .core : .old)
        syncManager?.reset()
        let events = syncManager!.installedStickerPacksArchivedEvents.start(next: { count in
            let _ = archived.modify { $0 + [count] }
        })
        defer { events.dispose() }
        func seed(_ name: String, _ packs: [[Any]]) throws {
            let (_, namespace, _) = installedNamespace(name)
            let records = packs.map { fields in (installedInfo(fields[0], namespace), (fields[1] as! [Any]).map(installedNumber)) }
            _ = try transaction { transaction -> Void in
                transaction.replaceItemCollectionInfos(namespace: namespace, itemCollectionInfos: records.map { ($0.0.id, $0.0) })
                for (info, items) in records {
                    transaction.replaceItemCollectionItems(collectionId: info.id, items: items.enumerated().map { installedItem($0.element, index: $0.offset) })
                }
            }
        }
        for action in input["actions"] as! [[Any]] {
            let name = action[1] as! String
            let (operationNamespace, namespace, tag) = installedNamespace(name)
            switch action[0] as! String {
            case "seed":
                try seed(name, action[2] as! [[Any]])
            case "op":
                let ids = installedIds(action[3], namespace)
                let content: AddSynchronizeInstalledStickerPacksOperationContent
                switch action[2] as! String {
                case "add": content = .add(ids)
                case "remove": content = .remove(ids)
                case "archive": content = .archive(ids)
                default: content = .sync
                }
                let noDelay = action[4] as! Bool
                _ = try transaction { transaction -> Void in
                    addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: namespace, content: content, noDelay: noDelay)
                }
            case "opForeign":
                _ = try transaction { transaction -> Void in
                    addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: ItemCollectionId.Namespace(100), content: .sync, noDelay: false)
                }
            case "note":
                let ids = installedIds(action[3], namespace)
                let other = installedIds(action[4], namespace)
                let answer: SynchronizeInstalledStickerPacksAnswer
                switch action[2] as! String {
                case "installed": answer = .installed(ids[0])
                case "removed": answer = .removed(ids)
                case "reordered": answer = .reordered(ids)
                default: answer = .listed(remote: ids, local: other)
                }
                _ = try transaction { noteSynchronizeInstalledStickerPacksAnswer(transaction: $0, namespace: operationNamespace, answer) }
            case "move":
                let ids = installedIds(action[2], namespace)
                _ = try transaction { moveSynchronizeInstalledStickerPacksBase(transaction: $0, namespace: operationNamespace, to: ids) }
            case "current":
                trace.append(try transaction { transaction -> Any in
                    guard let operation = currentSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: operationNamespace) else {
                        return NSNull()
                    }
                    return operation.previousPacks.map { $0.id }
                })
            case "state":
                trace.append(try transaction { installedState($0, name) })
            case "items":
                let ids = installedIds(action[2], namespace)
                trace.append(try transaction { transaction -> [[Int64]] in
                    ids.map { id in transaction.getItemCollectionItems(collectionId: id).map { ($0 as! StickerPackItem).file.fileId.id } }
                })
            case "events":
                trace.append(archived.with { $0 })
            case "run":
                let held = action.count > 2 ? action[2] as? [String: Any] : nil
                let disposable = managedSynchronizeInstalledStickerPacksOperations(postbox: account.postbox, network: account.network, stateManager: syncManager!, namespace: operationNamespace).start()
                let deadline = Date().addingTimeInterval(8)
                if let held {
                    let method = held["method"] as! String
                    while engine.payloads(method).count < 1 && Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
                    try seed(name, held["seed"] as! [[Any]])
                    groups.with { $0[method] }?.leave()
                }
                while try transaction({ transaction -> Bool in
                    var empty = true
                    transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: tag, { _ in
                        empty = false
                        return false
                    })
                    return !empty
                }) {
                    if Date() > deadline { break }
                    Thread.sleep(forTimeInterval: 0.01)
                }
                disposable.dispose()
                trace.append(try transaction { installedState($0, name) })
            case "hang":
                let method = action[2] as! String
                let disposable = managedSynchronizeInstalledStickerPacksOperations(postbox: account.postbox, network: account.network, stateManager: syncManager!, namespace: operationNamespace).start()
                let deadline = Date().addingTimeInterval(5)
                while engine.payloads(method).count < 1 && Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
                disposable.dispose()
                trace.append(try transaction { installedState($0, name) })
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
