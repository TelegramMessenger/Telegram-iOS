#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias StickerRequestFields = [String: Any]

private func stickerRequestFile(_ spec: StickerRequestFields) -> TelegramMediaFile {
    let id = spec["id"] as! Int64
    let size = spec["size"] as! Int64
    let attributes: [TelegramMediaFileAttribute] = (spec["text"] as? String).map {
        [.Sticker(displayText: $0, packReference: nil, maskData: nil)]
    } ?? []
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
        resource: CloudDocumentMediaResource(datacenterId: spec["dc"] as! Int, fileId: id, accessHash: spec["hash"] as! Int64,
            size: size, fileReference: nil, fileName: nil),
        previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
        mimeType: spec["mime"] as! String, size: size, attributes: attributes, alternativeRepresentations: [])
}

private func stickerRequestInfo(_ file: TelegramMediaFile) -> [Any] {
    [file.fileId.id, file.mimeType, file.isPremiumSticker]
}

func observeLinkedStickerRequests(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: StickerRequestFields = [:]
    try host.withAccount { account, engine in
        let scripts = input["replies"] as! [String: [Any]]
        for (method, replies) in scripts {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        var trace: [Any] = []
        var stickers: StickerSearchContext?
        var emoji: EmojiSearchContext?
        for action in input["actions"] as! [StickerRequestFields] {
            switch action["op"] as! String {
            case "premium":
                let user = host.fixtureUser(action["id"] as! Int64).withUpdatedFlags(.isPremium)
                _ = try host.first(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: [user], update: { _, updated in updated })
                })
            case "media":
                let file = stickerRequestFile(action)
                _ = try host.first(account.postbox.transaction { tx in
                    tx.storeMediaIfNotPresent(media: file)
                })
            case "ordered":
                let file = stickerRequestFile(action)
                let entry: CodableEntry
                if let strings = action["strings"] as? [String] {
                    entry = CodableEntry(SavedStickerItem(file: file, stringRepresentations: strings))!
                } else {
                    entry = CodableEntry(RecentMediaItem(file))!
                }
                let item = OrderedItemListEntry(id: ValueBoxKey(action["key"] as! String).toMemoryBuffer(), contents: entry)
                _ = try host.first(account.postbox.transaction { tx in
                    tx.replaceOrderedItemListItems(collectionId: action["collection"] as! Int32, items: [item])
                })
            case "install":
                let id = ItemCollectionId(namespace: action["namespace"] as! Int32, id: action["id"] as! Int64)
                let items = (action["items"] as! [StickerRequestFields]).enumerated().map { index, spec in
                    StickerPackItem(index: .init(index: Int32(index), id: spec["id"] as! Int64), file: stickerRequestFile(spec),
                        indexKeys: (spec["keys"] as! [String]).map { ValueBoxKey($0).toMemoryBuffer() })
                }
                let info = StickerPackCollectionInfo(id: id, flags: [], accessHash: action["access"] as! Int64,
                    title: action["title"] as! String, shortName: action["name"] as! String, thumbnail: nil,
                    thumbnailFileId: nil, immediateThumbnailData: nil, hash: action["hash"] as! Int32, count: Int32(items.count))
                _ = try host.first(account.postbox.transaction { tx in
                    tx.replaceItemCollections(namespace: id.namespace, itemCollections: [(id, info, items)])
                })
            case "greeting":
                trace.append(try host.first(_internal_randomGreetingSticker(account: account))?.file.fileId.id as Any)
            case "start", "legacy":
                let query = action["query"] as? String
                let icons = action["icons"] as! [String]
                let language = action["language"] as! String
                let scope = SearchStickersScope(rawValue: action["scope"] as! Int32)
                let isEmoji = action["emoji"] as! Bool
                if action["op"] as? String == "legacy" {
                    let search = isEmoji
                        ? _internal_searchEmoji(account: account, query: query, emoticon: icons, inputLanguageCode: language, scope: scope)
                        : _internal_searchStickers(account: account, query: query, emoticon: icons, inputLanguageCode: language, scope: scope)
                    let page = try host.first(search |> filter { $0.isFinalResult })
                    trace.append(page.items.map { $0.file.fileId.id })
                } else if isEmoji {
                    emoji = EmojiSearchContext(account: account, query: query, emoticon: icons, inputLanguageCode: language, scope: scope)
                } else {
                    stickers = StickerSearchContext(account: account, query: query, emoticon: icons, inputLanguageCode: language, scope: scope)
                }
            case "more":
                if action["emoji"] as! Bool { emoji!.loadMore() } else { stickers!.loadMore() }
            case "state":
                if action["emoji"] as! Bool {
                    let page = try host.first(emoji!.state |> filter { !$0.isLoadingMore })
                    trace.append([page.items.map(stickerRequestInfo), page.canLoadMore] as [Any])
                } else {
                    let page = try host.first(stickers!.state |> filter { !$0.isLoadingMore })
                    trace.append([page.items.map { stickerRequestInfo($0.file) }, page.canLoadMore, page.items.map(\.stringRepresentations)] as [Any])
                }
            case "cache", "retime":
                let id = ItemCacheEntryId(collectionId: action["collection"] as! Int8, key: CachedStickerQueryResult.cacheKey(action["key"] as! String))
                let cached = try host.first(account.postbox.transaction { tx in
                    tx.retrieveItemCacheEntry(id: id)?.get(CachedStickerQueryResult.self)
                })
                if action["op"] as? String == "retime" {
                    let entry = CodableEntry(CachedStickerQueryResult(items: cached!.items, hash: action["hash"] as! Int64, timestamp: action["timestamp"] as! Int32))!
                    _ = try host.first(account.postbox.transaction { tx in tx.putItemCacheEntry(id: id, entry: entry) })
                } else {
                    trace.append(cached.map { cache -> [Any] in
                        var data: [Any] = [cache.hash, cache.items.map(stickerRequestInfo)]
                        if action["timestamp"] as! Bool { data.append(cache.timestamp) }
                        return data
                    } as Any)
                }
            case "sets":
                let query = action["query"] as! String
                let signal = action["emoji"] as! Bool
                    ? _internal_searchEmojiSetsRemotely(postbox: account.postbox, network: account.network, query: query)
                    : _internal_searchStickerSetsRemotely(network: account.network, query: query)
                if action["terminal"] as! Bool {
                    trace.append(try host.terminal(signal))
                } else {
                    let sets = try host.first(signal)
                    let infos = sets.infos.map { info -> [Any] in
                        [info.0.namespace, info.0.id, (info.1 as? StickerPackCollectionInfo)?.title as Any, info.2?.index.id as Any, info.3]
                    }
                    let entries = sets.entries.map { entry -> [Any] in
                        [entry.index.collectionIndex, entry.index.collectionId.id, entry.index.itemIndex.id,
                         (entry.item as? StickerPackItem)?.getStringRepresentationsOfIndexKeys() as Any]
                    }
                    trace.append([infos, entries])
                }
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["rpc"] = Dictionary(uniqueKeysWithValues: scripts.keys.map { ($0, engine.payloads($0).map { Array($0) }) })
    }
    return result
}
#endif
