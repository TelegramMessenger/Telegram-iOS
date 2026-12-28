#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func packsData(_ value: Any) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func packsReference(_ value: [String: Any]) -> StickerPackReference {
    switch value["ref"] as! String {
    case "id":
        return .id(id: (value["id"] as! NSNumber).int64Value, accessHash: (value["hash"] as! NSNumber).int64Value)
    case "name":
        return .name(value["name"] as! String)
    case "animatedEmoji":
        return .animatedEmoji
    case "dice":
        return .dice(value["emoji"] as! String)
    case "animatedEmojiAnimations":
        return .animatedEmojiAnimations
    case "premiumGifts":
        return .premiumGifts
    case "emojiGenericAnimations":
        return .emojiGenericAnimations
    case "iconStatusEmoji":
        return .iconStatusEmoji
    case "iconChannelStatusEmoji":
        return .iconChannelStatusEmoji
    case "iconTopicEmoji":
        return .iconTopicEmoji
    default:
        return .tonGifts
    }
}

private func packsParsed(_ value: Any) -> (StickerPackCollectionInfo, [StickerPackItem]) {
    let parsed = Api.parse(TelegramApi.Buffer(data: packsData(value))) as! Api.messages.StickerSet
    return parsedRemoteStickerPack(parsed)!
}

private func packsInfo(_ info: StickerPackCollectionInfo.Accessor) -> [Any] {
    let value = info._parse()
    let thumbnail = value.thumbnail.map { representation -> [Any] in
        [representation.dimensions.width, representation.dimensions.height, representation.progressiveSizes, representation.typeHint.rawValue]
    }
    return [value.id.namespace, value.id.id, value.accessHash, value.title, value.shortName, value.hash, value.flags.rawValue, value.count, thumbnail as Any, value.thumbnailFileId as Any, value.immediateThumbnailData.map { Array($0) } as Any]
}

private func packsItems(_ items: [StickerPackItem]) -> [Any] {
    items.map { [$0.file.fileId.id, $0.getStringRepresentationsOfIndexKeys()] as [Any] }
}

private func packsResult(_ result: CachedStickerPackResult) -> Any {
    switch result {
    case .none:
        return "none"
    case .fetching:
        return "fetching"
    case let .result(info, items, installed):
        return [packsInfo(info), packsItems(items), installed] as [Any]
    }
}

private func packsLoaded(_ result: LoadedStickerPack) -> Any {
    switch result {
    case .none:
        return "none"
    case .fetching:
        return "fetching"
    case let .result(info, items, installed):
        return [packsInfo(info), packsItems(items), installed] as [Any]
    }
}

func observeLinkedPacksCached(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observations: [Any] = []
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { reply -> ScriptedEngine.Reply in
                if let text = reply as? String {
                    return .error(text)
                }
                return .value(packsData(reply))
            })
        }
        let stickers = TelegramEngine(account: account).stickers

        func collect<T>(_ signal: Signal<T, NoError>, _ map: @escaping (T) -> Any) throws -> [Any] {
            let values = Atomic<[Any]>(value: [])
            _ = try host.terminal(signal |> afterNext { value in
                let mapped = map(value)
                _ = values.modify { $0 + [mapped] }
            })
            return values.with { $0 }
        }

        for step in input["steps"] as! [[String: Any]] {
            switch step["op"] as! String {
            case "cached":
                let signal = stickers.cachedStickerPack(reference: packsReference(step), forceRemote: step["force"] as? Bool ?? false)
                observations.append(try collect(signal, packsResult))
            case "uncached":
                let signal = _internal_cachedStickerPack(postbox: account.postbox, network: account.network, reference: packsReference(step), forceRemote: step["force"] as! Bool, ignoreCache: true)
                observations.append(try collect(signal, packsResult))
            case "loaded":
                let signal = stickers.loadedStickerPack(reference: packsReference(step), forceActualized: step["force"] as? Bool ?? false, ignoreCache: step["ignore"] as? Bool ?? false)
                observations.append(try collect(signal, packsLoaded))
            case "seed":
                let (info, items) = packsParsed(step["pack"]!)
                let reference = (step["reference"] as? [String: Any]).map(packsReference)
                _ = try host.first(account.postbox.transaction { transaction in
                    cacheStickerPack(transaction: transaction, info: info, items: items, reference: reference)
                })
            case "seedStale":
                let (info, items) = packsParsed(step["pack"]!)
                let namespace = (step["namespace"] as! NSNumber).int32Value
                let key: ValueBoxKey
                if let name = step["name"] as? String {
                    key = CachedStickerPack.cacheKey(shortName: name)
                } else {
                    let id = step["emoji"].map { Int64(enginePersistentHash32($0 as! String)) } ?? (step["id"] as! NSNumber).int64Value
                    key = CachedStickerPack.cacheKey(ItemCollectionId(namespace: namespace, id: id))
                }
                let entry = CodableEntry(CachedStickerPack(info: info, items: items, hash: (step["hash"] as! NSNumber).int32Value))!
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStickerPacks, key: key), entry: entry)
                })
            case "install":
                let (parsed, items) = packsParsed(step["pack"]!)
                let namespace = (step["namespace"] as? NSNumber)?.int32Value ?? parsed.id.namespace
                let id = step["emoji"].map { Int64(enginePersistentHash32($0 as! String)) } ?? (step["id"] as? NSNumber)?.int64Value ?? parsed.id.id
                let info = StickerPackCollectionInfo(id: ItemCollectionId(namespace: namespace, id: id), flags: parsed.flags, accessHash: parsed.accessHash, title: parsed.title, shortName: parsed.shortName, thumbnail: parsed.thumbnail, thumbnailFileId: parsed.thumbnailFileId, immediateThumbnailData: parsed.immediateThumbnailData, hash: parsed.hash, count: parsed.count)
                _ = try host.first(account.postbox.transaction { transaction in
                    var infos = transaction.getItemCollectionsInfos(namespace: namespace)
                    infos.removeAll(where: { $0.0 == info.id })
                    infos.append((info.id, info))
                    transaction.replaceItemCollectionInfos(namespace: namespace, itemCollectionInfos: infos)
                    transaction.replaceItemCollectionItems(collectionId: info.id, items: (step["empty"] as? Bool ?? false) ? [] : items)
                })
            case "entry":
                let key: ValueBoxKey
                if let name = step["name"] as? String {
                    key = CachedStickerPack.cacheKey(shortName: name)
                } else {
                    let id = step["emoji"].map { Int64(enginePersistentHash32($0 as! String)) } ?? (step["id"] as! NSNumber).int64Value
                    key = CachedStickerPack.cacheKey(ItemCollectionId(namespace: (step["namespace"] as! NSNumber).int32Value, id: id))
                }
                observations.append(try host.first(account.postbox.transaction { transaction -> Any in
                    guard let cached = transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStickerPacks, key: key))?.get(CachedStickerPack.self) else {
                        return NSNull()
                    }
                    return [cached.hash, cached.info?.shortName as Any, cached.items.map { $0.file.fileId.id }] as [Any]
                }))
            case "installedItems":
                let id = ItemCollectionId(namespace: (step["namespace"] as! NSNumber).int32Value, id: (step["id"] as! NSNumber).int64Value)
                observations.append(try host.first(account.postbox.transaction { transaction -> Any in
                    packsItems(transaction.getItemCollectionItems(collectionId: id).compactMap { $0 as? StickerPackItem })
                }))
            case "customEmoji":
                let document = Api.parse(TelegramApi.Buffer(data: packsData(step["document"]!))) as! Api.Document
                let file = telegramMediaFileFromApiDocument(document, altDocuments: [])!
                observations.append(try collect(stickers.customEmojiPack(file: file), { $0.map(packsLoaded) ?? NSNull() }))
            case "requests":
                observations.append(engine.payloads("messages.getStickerSet").map { Array($0) })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return observations
}
#endif
