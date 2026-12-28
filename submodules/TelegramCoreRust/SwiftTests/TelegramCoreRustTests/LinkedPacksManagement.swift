#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias ManagementFields = [String: Any]

private func managementData(_ value: Any) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func managementID(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func managementCategory(_ step: ManagementFields) -> FeaturedStickerPacksCategory {
    (step["category"] as! String) == "emoji" ? .emojiPacks : .stickerPacks
}

private func managementItem(_ id: Int64) -> StickerPackItem {
    let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 2, size: 10, fileReference: Data(), fileName: nil)
    let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 10, attributes: [], alternativeRepresentations: [])
    return StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: id), file: file, indexKeys: [])
}

private func managementInfo(_ id: Int64, title: String) -> StickerPackCollectionInfo {
    StickerPackCollectionInfo(id: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: id), flags: [], accessHash: id + 1000, title: title, shortName: "s\(id)", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: Int32(id), count: 8)
}

private func managementRow(_ item: FeaturedStickerPackItem) -> [Any] {
    let items = item.topItems.map { [$0.file.fileId.id, $0.getStringRepresentationsOfIndexKeys()] as [Any] }
    return [item.info.id.id, item.info.hash, item.unread, items]
}

func observeLinkedPacksManagement(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observations: [Any] = []
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { reply -> ScriptedEngine.Reply in
                if let text = reply as? String {
                    return .error(text)
                }
                return .value(managementData(reply))
            })
        }

        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }

        for step in input["steps"] as! [ManagementFields] {
            switch step["op"] as! String {
            case "manage":
                let subscription = manageStickerPacks(network: account.network, postbox: account.postbox).start()
                defer { subscription.dispose() }
                observations.append(try transaction { transaction -> [Any] in
                    let installed = [SynchronizeInstalledStickerPacksOperationNamespace.stickers, .masks, .emoji].map { namespace -> Any in
                        guard let operation = currentSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: namespace) else {
                            return NSNull()
                        }
                        return [operation.previousPacks.map { $0.id }, operation.archivedPacks.map { $0.id }, operation.noDelay] as [Any]
                    }
                    var queued: [Any] = []
                    for tag in [OperationLogTags.SynchronizeSavedGifs, OperationLogTags.SynchronizeSavedStickers, OperationLogTags.SynchronizeRecentlyUsedStickers] {
                        var rows: [String] = []
                        transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: tag) { entry in
                            if let operation = entry.contents as? SynchronizeSavedGifsOperation {
                                rows.append("gifs " + String(describing: operation.content))
                            } else if let operation = entry.contents as? SynchronizeSavedStickersOperation {
                                rows.append("saved " + String(describing: operation.content))
                            } else if let operation = entry.contents as? SynchronizeRecentlyUsedMediaOperation {
                                rows.append("recent " + String(describing: operation.content))
                            }
                            return true
                        }
                        queued.append(rows)
                    }
                    return [installed, queued]
                })
            case "featured":
                observations.append(try host.terminal(updatedFeaturedStickerPacks(network: account.network, postbox: account.postbox, category: managementCategory(step))))
            case "list":
                let category = managementCategory(step)
                observations.append(try transaction { transaction -> [Any] in
                    let rows = transaction.getOrderedListItems(collectionId: category.itemListNamespace).map { entry -> [Any] in
                        let item = entry.contents.get(FeaturedStickerPackItem.self)!
                        precondition(FeaturedStickerPackItemId(entry.id).packId == item.info.id.id && item.info.id.namespace == category.collectionIdNamespace)
                        return managementRow(item)
                    }
                    let configuration = transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.featuredStickersConfiguration, key: ValueBoxKey(length: 0)))?.get(FeaturedStickersConfiguration.self)
                    return [rows, configuration?.isPremium as Any]
                })
            case "old":
                let packs = try host.first(requestOldFeaturedStickerPacks(network: account.network, postbox: account.postbox, offset: step["offset"] as! Int, limit: step["limit"] as! Int))
                observations.append(packs.map(managementRow))
            case "preload":
                let id = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: managementID(step["id"]!))
                observations.append(try host.terminal(preloadedFeaturedStickerSet(network: account.network, postbox: account.postbox, id: id)))
            case "install":
                let id = managementID(step["id"]!)
                let items = (step["items"] as! [Any]).map { managementItem(managementID($0)) }
                try transaction { transaction in
                    let info = managementInfo(id, title: "local")
                    transaction.replaceItemCollectionInfos(namespace: info.id.namespace, itemCollectionInfos: [(info.id, info)])
                    transaction.replaceItemCollectionItems(collectionId: info.id, items: items)
                }
            case "covered":
                let shared = step["shared"] as! Bool
                var cache: [Int64: StickerPackItem] = [:]
                func preview(_ id: Int64) -> StickerPackItem {
                    if shared, let item = cache[id] {
                        return item
                    }
                    let item = managementItem(id)
                    cache[id] = item
                    return item
                }
                let sets = (step["sets"] as! [[Any]]).map { row -> CoveredStickerSet in
                    CoveredStickerSet(info: managementInfo(managementID(row[0]), title: row[1] as! String), items: (row[2] as! [Any]).map { preview(managementID($0)) })
                }
                observations.append(sets.map { $0 == sets[0] })
            case "requests":
                let method = step["method"] as! String
                observations.append(engine.payloads(method).map { Array($0) })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return observations
}
#endif
