#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func engineData(_ value: Any) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func enginePackID(_ value: [NSNumber]) -> ItemCollectionId {
    ItemCollectionId(namespace: value[0].int32Value, id: value[1].int64Value)
}

private func enginePackInfo(_ id: ItemCollectionId) -> StickerPackCollectionInfo {
    StickerPackCollectionInfo(id: id, flags: [], accessHash: id.id + 1000, title: "t\(id.id)", shortName: "s\(id.id)", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: Int32(id.id), count: 1)
}

private func engineFile(_ value: Any) -> TelegramMediaFile {
    let document = Api.parse(TelegramApi.Buffer(data: engineData(value))) as! Api.Document
    return telegramMediaFileFromApiDocument(document, altDocuments: [])!
}

private func engineItem(_ id: Int64) -> StickerPackItem {
    let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 2, size: 10, fileReference: Data(), fileName: nil)
    let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 10, attributes: [], alternativeRepresentations: [])
    return StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: id), file: file, indexKeys: [])
}

private func engineReaction(_ value: [String: Any]) -> MessageReaction.Reaction {
    if let custom = value["custom"] as? NSNumber {
        return .custom(custom.int64Value)
    }
    return .builtin(value["emoji"] as! String)
}

private func engineReactionValue(_ reaction: MessageReaction.Reaction) -> Any {
    switch reaction {
    case let .builtin(emoji):
        return emoji
    case let .custom(id):
        return id
    case .stars:
        return "stars"
    }
}

private func engineTags(_ tags: [SavedMessageTags.Tag]) -> [Any] {
    tags.map { [engineReactionValue($0.reaction), $0.title as Any, $0.count] as [Any] }
}

func observeLinkedPacksEngine(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observations: [Any] = []
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { reply -> ScriptedEngine.Reply in
                if let text = reply as? String {
                    return .error(text)
                }
                return .value(engineData(reply))
            })
        }
        let stickers = TelegramEngine(account: account).stickers

        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }

        func wait(_ condition: () throws -> Bool) rethrows {
            let deadline = Date(timeIntervalSinceNow: 8)
            while try !condition() && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }

        for step in input["steps"] as! [[String: Any]] {
            switch step["op"] as! String {
            case "install":
                let ids = (step["ids"] as! [[NSNumber]]).map(enginePackID)
                let namespace = (step["namespace"] as! NSNumber).int32Value
                try transaction { transaction in
                    transaction.replaceItemCollectionInfos(namespace: namespace, itemCollectionInfos: ids.map { ($0, enginePackInfo($0)) })
                    for id in ids {
                        transaction.replaceItemCollectionItems(collectionId: id, items: [engineItem(id.id * 10)])
                    }
                }
            case "packs":
                let namespace = (step["namespace"] as! NSNumber).int32Value
                observations.append(try transaction { transaction in
                    transaction.getItemCollectionsInfos(namespace: namespace).map { entry -> [Any] in
                        [entry.0.id, transaction.getItemCollectionItems(collectionId: entry.0).map { $0.index.id }]
                    }
                })
            case "operation":
                let namespace = SynchronizeInstalledStickerPacksOperationNamespace(rawValue: (step["kind"] as! NSNumber).int32Value)!
                observations.append(try transaction { transaction -> Any in
                    guard let operation = currentSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: namespace) else {
                        return NSNull()
                    }
                    return [operation.previousPacks.map { $0.id }, operation.archivedPacks.map { $0.id }, operation.noDelay] as [Any]
                })
            case "reorder":
                let ids = (step["ids"] as! [[NSNumber]]).map(enginePackID)
                observations.append(try host.terminal(stickers.reorderStickerPacks(namespace: (step["namespace"] as! NSNumber).int32Value, itemIds: ids)))
            case "add":
                let id = enginePackID(step["id"] as! [NSNumber])
                let items = (step["items"] as! [NSNumber]).map { engineItem($0.int64Value) }
                let position = (step["position"] as? NSNumber)?.intValue
                observations.append(try host.terminal(stickers.addStickerPackInteractively(info: enginePackInfo(id), items: items, positionInList: position)))
            case "remove":
                let option: RemoveStickerPackOption = (step["archive"] as! Bool) ? .archive : .delete
                let signal: Signal<(Int, [ItemCollectionItem])?, NoError>
                if let id = step["id"] as? [NSNumber] {
                    signal = stickers.removeStickerPackInteractively(id: enginePackID(id), option: option)
                } else {
                    signal = stickers.removeStickerPacksInteractively(ids: (step["ids"] as! [[NSNumber]]).map(enginePackID), option: option)
                }
                observations.append(try host.first(signal).map { [$0.0, $0.1.map { $0.index.id }] as [Any] } as Any)
            case "featured":
                let entries = step["items"] as! [[Any]]
                try transaction { transaction in
                    let items = entries.map { entry -> OrderedItemListEntry in
                        let id = (entry[0] as! NSNumber).int64Value
                        let info = StickerPackCollectionInfo.Accessor(enginePackInfo(ItemCollectionId(namespace: 0, id: id)))
                        let item = FeaturedStickerPackItem(info: info, topItems: [], unread: entry[1] as! Bool)
                        var raw = Int32(id)
                        return OrderedItemListEntry(id: MemoryBuffer(data: Data(bytes: &raw, count: 4)), contents: CodableEntry(item)!)
                    }
                    transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudFeaturedStickerPacks, items: items)
                }
            case "seen":
                let ids = (step["ids"] as! [[NSNumber]]).map(enginePackID)
                _ = try host.first(stickers.markFeaturedStickerPacksAsSeenInteractively(ids: ids))
                observations.append(try transaction { transaction -> [Any] in
                    let unread = transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudFeaturedStickerPacks).map { entry -> [Any] in
                        let item = entry.contents.get(FeaturedStickerPackItem.self)!
                        return [item.info.id.id, item.unread]
                    }
                    var operations: [[Int64]] = []
                    transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeMarkFeaturedStickerPacksAsSeen, { entry in
                        if let operation = entry.contents as? SynchronizeMarkFeaturedStickerPacksAsSeenOperation {
                            operations.append(operation.ids.map { $0.id }.sorted())
                        }
                        return true
                    })
                    return [unread, operations]
                })
            case "resolve":
                let ids = (step["ids"] as! [NSNumber]).map { $0.int64Value }
                let signal = (step["local"] as! Bool) ? stickers.resolveInlineStickersLocal(fileIds: ids) : stickers.resolveInlineStickers(fileIds: ids)
                observations.append(try host.first(signal).keys.sorted())
            case "storedMedia":
                let ids = (step["ids"] as! [NSNumber]).map { $0.int64Value }
                observations.append(try transaction { transaction in
                    ids.map { transaction.getMedia(MediaId(namespace: Namespaces.Media.CloudFile, id: $0)) != nil }
                })
            case "storeMedia":
                let ids = (step["ids"] as! [NSNumber]).map { $0.int64Value }
                try transaction { transaction in
                    for id in ids {
                        transaction.storeMediaIfNotPresent(media: engineItem(id).file._parse())
                    }
                }
            case "requests":
                let method = step["method"] as! String
                if step["sizes"] as? Bool ?? false {
                    observations.append(engine.payloads(method).map { $0.count }.sorted())
                } else {
                    observations.append(engine.payloads(method).map { Array($0) })
                }
            case "tags":
                let tags = (step["tags"] as! [[Any]]).map { value in
                    SavedMessageTags.Tag(reaction: engineReaction(value[0] as! [String: Any]), title: value[1] as? String, count: (value[2] as! NSNumber).intValue)
                }
                let entry = CodableEntry(SavedMessageTags(hash: 5, tags: tags))!
                try transaction { $0.putItemCacheEntry(id: _internal_savedMessageTagsCacheKey(), entry: entry) }
            case "readTags":
                let data = try host.first(stickers.savedMessageTagData() |> take(1))
                let resolved = try host.first(stickers.savedMessageTags() |> take(1))
                observations.append([
                    data.map { [$0.hash, engineTags($0.tags)] as [Any] } as Any,
                    engineTags(resolved.0),
                    resolved.1.keys.sorted()
                ] as [Any])
            case "refreshTags":
                let subPeer = (step["subPeer"] as? NSNumber).map { EnginePeer.Id($0.int64Value) }
                observations.append(try host.terminal(stickers.refreshSavedMessageTags(subPeerId: subPeer)))
            case "tagTitle":
                observations.append(try host.terminal(stickers.setSavedMessageTagTitle(reaction: engineReaction(step["reaction"] as! [String: Any]), title: step["title"] as? String)))
            case "savedSeed":
                let ids = (step["ids"] as! [NSNumber]).map { $0.int64Value }
                try transaction { transaction in
                    let items = ids.map { id in
                        OrderedItemListEntry(id: RecentMediaItemId(MediaId(namespace: Namespaces.Media.CloudFile, id: id)).rawValue, contents: CodableEntry(SavedStickerItem(file: engineItem(id).file._parse(), stringRepresentations: []))!)
                    }
                    transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudSavedStickers, items: items)
                }
            case "users":
                try host.seedUsers((step["ids"] as! [NSNumber]).map { $0.int64Value }, in: account)
            case "save":
                let id = (step["id"] as! NSNumber).int64Value
                let plain = engineItem(id).file._parse()
                let file = (step["plain"] as? Bool ?? false) ? plain : plain.withUpdatedAttributes([.Sticker(displayText: "🙂", packReference: nil, maskData: nil)])
                let results = Atomic<[Any]>(value: [])
                let describe: (SavedStickerResult) -> Any = { result in
                    switch result {
                    case .generic:
                        return "generic"
                    case let .limitExceeded(limit, premium):
                        return [limit, premium]
                    }
                }
                let succeeded: Bool
                if let saved = step["saved"] as? Bool {
                    succeeded = try host.terminal(stickers.toggleStickerSaved(file: file, saved: saved) |> afterNext { value in
                        let mapped = describe(value)
                        _ = results.modify { $0 + [mapped] }
                    })
                } else {
                    succeeded = try host.terminal(stickers.saveStickerWithResult(file: file) |> afterNext { value in
                        let mapped: [Any] = [describe(value.result), value.locallyApplied]
                        _ = results.modify { $0 + [mapped] }
                    })
                }
                observations.append([results.with { $0 }, succeeded] as [Any])
            case "isSaved":
                let id = MediaId(namespace: Namespaces.Media.CloudFile, id: (step["id"] as! NSNumber).int64Value)
                observations.append([try host.first(stickers.isStickerSaved(id: id)), try host.first(stickers.isGifSaved(id: id))])
            case "gifSeed":
                let id = (step["id"] as! NSNumber).int64Value
                try transaction { transaction in
                    let item = OrderedItemListEntry(id: RecentMediaItemId(MediaId(namespace: Namespaces.Media.CloudFile, id: id)).rawValue, contents: CodableEntry(RecentMediaItem(engineItem(id).file._parse()))!)
                    transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudRecentGifs, items: [item])
                }
            case "recent":
                let file = engineItem((step["id"] as! NSNumber).int64Value).file._parse()
                if step["add"] as! Bool {
                    stickers.addRecentlyUsedSticker(fileReference: .standalone(media: file))
                } else {
                    stickers.removeRecentlyUsedSticker(fileReference: .standalone(media: file))
                }
            case "recentList":
                let expected = (step["count"] as! NSNumber).intValue
                func read() throws -> [Int64] {
                    try transaction { transaction in
                        transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudRecentStickers).compactMap { $0.contents.get(RecentMediaItem.self)?.media.fileId.id }
                    }
                }
                try wait { try read().count == expected }
                observations.append(try read())
            case "seedEmojiRecent":
                try transaction { transaction in
                    var raw: Int32 = 1
                    let item = OrderedItemListEntry(id: MemoryBuffer(data: Data(bytes: &raw, count: 4)), contents: CodableEntry(RecentMediaItem(engineItem(1).file._parse()))!)
                    transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.LocalRecentEmoji, items: [item])
                    transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudRecentReactions, items: [item])
                }
            case "listCounts":
                observations.append(try transaction { transaction in
                    [Namespaces.OrderedItemList.CloudRecentStickers, Namespaces.OrderedItemList.LocalRecentEmoji, Namespaces.OrderedItemList.CloudRecentReactions].map { transaction.getOrderedListItems(collectionId: $0).count }
                })
            case "clear":
                switch step["kind"] as! String {
                case "stickers":
                    observations.append(try host.terminal(stickers.clearRecentlyUsedStickers()))
                case "emoji":
                    observations.append(try host.terminal(stickers.clearRecentlyUsedEmoji()))
                default:
                    observations.append(try host.terminal(stickers.clearRecentlyUsedReactions()))
                }
            case "savedLog":
                observations.append(try transaction { transaction -> [Any] in
                    var saved: [Any] = []
                    transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeSavedStickers, { entry in
                        if let operation = entry.contents as? SynchronizeSavedStickersOperation {
                            switch operation.content {
                            case let .add(id, accessHash, _):
                                saved.append(["add", id, accessHash] as [Any])
                            case let .remove(id, accessHash):
                                saved.append(["remove", id, accessHash] as [Any])
                            case .sync:
                                saved.append("sync")
                            }
                        }
                        return true
                    })
                    var recent: [Any] = []
                    transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeRecentlyUsedStickers, { entry in
                        if let operation = entry.contents as? SynchronizeRecentlyUsedMediaOperation {
                            switch operation.content {
                            case let .add(id, accessHash, _):
                                recent.append(["add", id, accessHash] as [Any])
                            case let .remove(id, accessHash):
                                recent.append(["remove", id, accessHash] as [Any])
                            case .sync:
                                recent.append("sync")
                            case .clear:
                                recent.append("clear")
                            }
                        }
                        return true
                    })
                    return [saved, recent]
                })
            case "quickReaction":
                observations.append(try host.terminal(stickers.updateQuickReaction(reaction: engineReaction(step["reaction"] as! [String: Any]))))
                func stored() throws -> Any {
                    try transaction { transaction -> Any in
                        transaction.getPreferencesEntry(key: PreferencesKeys.reactionSettings)?.get(ReactionSettings.self).map { engineReactionValue($0.quickReaction) } as Any
                    }
                }
                try wait { try !(stored() is NSNull) && "\(stored())" != "nil" }
                observations.append(try stored())
            case "catalogs":
                let categories = try host.first(stickers.emojiSearchCategories(kind: .emoji) |> take(1))
                let reactions = try host.first(stickers.availableReactions() |> take(1))
                let effects = try host.first(stickers.availableMessageEffects() |> take(1))
                observations.append([categories == nil, reactions == nil, effects == nil])
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return observations
}
#endif
