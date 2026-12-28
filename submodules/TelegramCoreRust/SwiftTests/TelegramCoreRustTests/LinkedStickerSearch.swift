#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func searchFixtureFile(_ raw: Any) -> TelegramMediaFile {
    let row = raw as! [Any]
    let id = row[0] as! Int64
    let text = row[4] as! String
    let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: 71, size: 100, fileReference: nil, fileName: "fixture")
    let effect = CloudDocumentSizeMediaResource(datacenterId: 2, documentId: id, accessHash: 71, sizeSpec: "f", fileReference: nil)
    let thumbnails: [TelegramMediaFile.VideoThumbnail] = row[2] as! Bool ? [.init(dimensions: .init(width: 32, height: 32), resource: effect)] : []
    let sticker: TelegramMediaFileAttribute = row[3] as! Bool
        ? .CustomEmoji(isPremium: false, isSingleColor: false, alt: text, packReference: nil)
        : .Sticker(displayText: text, packReference: nil, maskData: nil)
    return TelegramMediaFile(fileId: MediaId(namespace: row[5] as! Int32, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: thumbnails, immediateThumbnailData: nil, mimeType: row[1] as! String, size: 100, attributes: [.FileName(fileName: "fixture"), sticker], alternativeRepresentations: [])
}

private func searchFixtureItems(_ raw: Any) -> [StickerPackItem] {
    (raw as! [[Any]]).map { row in
        let file = searchFixtureFile(row[1])
        return StickerPackItem(index: .init(index: row[0] as! Int32, id: file.fileId.id), file: file, indexKeys: (row[2] as! [String]).map { ValueBoxKey($0).toMemoryBuffer() })
    }
}

func observeLinkedStickerSearch(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    func cacheId(_ a: [Any]) -> ItemCacheEntryId {
        let collection = a[1] as! Bool ? Namespaces.CachedItemCollection.cachedEmojiQueryResults : Namespaces.CachedItemCollection.cachedStickerQueryResults
        return ItemCacheEntryId(collectionId: collection, key: CachedStickerQueryResult.cacheKey(a[2] as! String))
    }
    func collect(_ signal: Signal<(items: [FoundStickerItem], isFinalResult: Bool), NoError>) throws -> Any {
        let values = Atomic<[Any]>(value: [])
        let completed = try host.terminal(signal |> beforeNext { emission in
            let rows = emission.items.map { [$0.file.fileId.id, $0.stringRepresentations] as [Any] }
            _ = values.modify { $0 + [[emission.isFinalResult, rows] as [Any]] }
        })
        return [completed, values.with { $0 }] as [Any]
    }
    func entries(_ rows: [[Any]]) throws -> [OrderedItemListEntry] {
        try rows.map { row in
            let value: CodableEntry
            switch row[1] as! String {
            case "saved": value = CodableEntry(SavedStickerItem(file: searchFixtureFile(row[2]), stringRepresentations: row[3] as! [String]))!
            case "media": value = CodableEntry(RecentMediaItem(searchFixtureFile(row[2])))!
            case "group": value = CodableEntry(try JSONDecoder().decode(EmojiSearchCategories.Group.self, from: JSONSerialization.data(withJSONObject: row[2])))!
            default: throw CocoaError(.featureUnsupported)
            }
            return OrderedItemListEntry(id: ValueBoxKey(row[0] as! String).toMemoryBuffer(), contents: value)
        }
    }
    func item(_ file: Any, _ strings: Any) -> FoundStickerItem {
        FoundStickerItem(file: searchFixtureFile(file), stringRepresentations: strings as! [String])
    }
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        var stickerContext: StickerSearchContext?
        var emojiContext: EmojiSearchContext?
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        var trace: [Any] = []
        for a in input["actions"] as! [[Any]] {
            let op = a[0] as! String
            switch op {
            case "configure":
                let user = host.fixtureUser(a[1] as! Int64).withUpdatedFlags(a[2] as! Bool ? .isPremium : [])
                let config = AppConfiguration(data: .dictionary((a[3] as! [String: Double]).mapValues { .number($0) }), hash: a[4] as! Int32)
                _ = try host.first(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: [user], update: { _, current in current })
                    tx.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(config))
                })
            case "install":
                let ns = a[1] as! Int32
                let packs = (a[2] as! [[Any]]).map { pack -> (ItemCollectionId, ItemCollectionInfo, [ItemCollectionItem]) in
                    let id = ItemCollectionId(namespace: ns, id: pack[0] as! Int64)
                    let items = searchFixtureItems(pack[3])
                    let info = StickerPackCollectionInfo(id: id, flags: [], accessHash: 10, title: pack[1] as! String, shortName: pack[2] as! String, thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 9, count: Int32(items.count))
                    return (id, info, items)
                }
                _ = try host.first(account.postbox.transaction { $0.replaceItemCollections(namespace: ns, itemCollections: packs) })
            case "replace":
                let id = ItemCollectionId(namespace: a[1] as! Int32, id: a[2] as! Int64)
                _ = try host.first(account.postbox.transaction { $0.replaceItemCollectionItems(collectionId: id, items: searchFixtureItems(a[3])) })
            case "sets", "emojiSets":
                let query = a[1] as! String
                let sets = try host.first(op == "sets" ? _internal_searchStickerSets(postbox: account.postbox, query: query) : _internal_searchEmojiSets(postbox: account.postbox, query: query))
                let infos = sets.infos.map { [$0.0.namespace, $0.0.id, ($0.1 as? StickerPackCollectionInfo)?.title as Any, $0.2?.index.id as Any, $0.3] as [Any] }
                let entries = sets.entries.map { [$0.index.collectionIndex, $0.index.collectionId.id, $0.index.itemIndex.index, $0.index.itemIndex.id, ($0.item as? StickerPackItem)?.file.fileId.id as Any] as [Any] }
                trace.append([infos, entries])
            case "list":
                let collection: Int32
                switch a[1] as! String {
                case "recent": collection = Namespaces.OrderedItemList.CloudRecentStickers
                case "saved": collection = Namespaces.OrderedItemList.CloudSavedStickers
                case "premium": collection = Namespaces.OrderedItemList.CloudAllPremiumStickers
                case "greeting": collection = Namespaces.OrderedItemList.CloudGreetingStickers
                default: throw CocoaError(.featureUnsupported)
                }
                let values = try entries(a[2] as! [[Any]])
                _ = try host.first(account.postbox.transaction { $0.replaceOrderedItemListItems(collectionId: collection, items: values) })
            case "greeting":
                let item = try host.first(_internal_randomGreetingSticker(account: account))
                trace.append(item.map { [$0.file.fileId.id, $0.file.isVideoSticker, $0.stringRepresentations] as [Any] } as Any)
            case "seed":
                let entry = CachedStickerQueryResult(items: (a[3] as! [Any]).map(searchFixtureFile), hash: a[4] as! Int64, timestamp: Int32(Date().timeIntervalSince1970) - (a[5] as! Int32))
                _ = try host.first(account.postbox.transaction { $0.putItemCacheEntry(id: cacheId(a), entry: CodableEntry(entry)!) })
            case "cache":
                let entry = try host.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: cacheId(a))?.get(CachedStickerQueryResult.self) })
                trace.append(entry.map { [$0.hash, $0.items.map { $0.fileId.id }] as [Any] } as Any)
            case "category":
                let group = try JSONDecoder().decode(EmojiSearchCategories.Group.self, from: JSONSerialization.data(withJSONObject: a[1]))
                trace.append(try collect(_internal_searchStickers(account: account, category: group, scope: .init(rawValue: a[2] as! Int32))))
            case "stickers", "emoji":
                let query = a[1] as? String
                let keys = a[2] as! [String]
                let language = a[3] as! String
                let scope = SearchStickersScope(rawValue: a[4] as! Int32)
                trace.append(try collect(op == "emoji" ? _internal_searchEmoji(account: account, query: query, emoticon: keys, inputLanguageCode: language, scope: scope) : _internal_searchStickers(account: account, query: query, emoticon: keys, inputLanguageCode: language, scope: scope)))
            case "gifBot":
                try host.seedUsers(a[1] as! [Int64], in: account)
                _ = try host.first(account.postbox.transaction { tx in
                    updateSearchBotsConfiguration(transaction: tx, configuration: SearchBotsConfiguration(imageBotUsername: nil, gifBotUsername: a[2] as? String, venueBotUsername: nil))
                })
            case "gif":
                let values = Atomic<[Any]>(value: [])
                let signal = _internal_searchGifs(account: account, query: a[1] as! String, nextOffset: a[2] as! String)
                let completed = try host.terminal(signal |> beforeNext { page in
                    let row = page.map { p in
                        [p.query, p.botId.toInt64(), p.peerId.toInt64(), p.queryId, p.nextOffset as Any, String(describing: p.presentation), p.results.map { [$0.id, $0.type] }] as [Any]
                    }
                    _ = values.modify { $0 + [row as Any] }
                })
                trace.append([completed, values.with { $0 }] as [Any])
            case "greetingLater":
                let values = try entries(a[1] as! [[Any]])
                let written = Atomic<Bool>(value: false)
                let observed = Atomic<[Any]>(value: [])
                let found = XCTestExpectation(description: "Greeting sticker")
                _ = try host.first(account.postbox.transaction { $0.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudGreetingStickers, items: []) })
                let subscription = _internal_randomGreetingSticker(account: account).start(next: { sticker in
                    _ = observed.modify { $0 + [[sticker?.file.fileId.id as Any, written.with { $0 }] as [Any]] }
                }, completed: { found.fulfill() })
                defer { subscription.dispose() }
                _ = written.swap(true)
                _ = try host.first(account.postbox.transaction { $0.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudGreetingStickers, items: values) })
                host.wait(for: [found], timeout: 20)
                trace.append(observed.with { $0 })
            case "equal":
                trace.append(item(a[1], a[2]) == item(a[3], a[4]))
            case "merge":
                let first = try host.first(_internal_searchStickerSets(postbox: account.postbox, query: a[1] as! String))
                let second = try host.first(_internal_searchEmojiSets(postbox: account.postbox, query: a[2] as! String))
                let sets = first.merge(with: second)
                let infos = sets.infos.map { [$0.0.namespace, $0.0.id] as [Any] }
                let rows = sets.entries.map { [$0.index.collectionIndex, $0.index.collectionId.namespace, $0.index.itemIndex.id] as [Any] }
                trace.append([infos, rows])
            case "context":
                let query = a[2] as? String
                let keys = a[3] as! [String]
                let language = a[4] as! String
                let scope = SearchStickersScope(rawValue: a[5] as! Int32)
                if a[1] as! Bool {
                    emojiContext = EmojiSearchContext(account: account, query: query, emoticon: keys, inputLanguageCode: language, scope: scope)
                } else {
                    stickerContext = StickerSearchContext(account: account, query: query, emoticon: keys, inputLanguageCode: language, scope: scope)
                }
            case "more":
                if a[1] as! Bool { emojiContext!.loadMore() } else { stickerContext!.loadMore() }
            case "states":
                let values = Atomic<[Any]>(value: [])
                if a[1] as! Bool {
                    _ = try host.first(emojiContext!.state |> beforeNext { state in
                        let row = [state.items.map { $0.fileId.id }, state.canLoadMore, state.isLoadingMore] as [Any]
                        _ = values.modify { $0 + [row] }
                    } |> filter { !$0.isLoadingMore })
                } else {
                    _ = try host.first(stickerContext!.state |> beforeNext { state in
                        let items = state.items.map { [$0.file.fileId.id, $0.stringRepresentations] as [Any] }
                        _ = values.modify { $0 + [[items, state.canLoadMore, state.isLoadingMore] as [Any]] }
                    } |> filter { !$0.isLoadingMore })
                }
                trace.append(values.with { $0 })
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["wire"] = Dictionary(uniqueKeysWithValues: replies.keys.map { ($0, engine.payloads($0).map { Array($0) }) })
    }
    return result
}
#endif
