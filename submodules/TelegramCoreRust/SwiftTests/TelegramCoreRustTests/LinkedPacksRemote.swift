#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias RemoteFields = [String: Any]

private func remoteData(_ value: Any) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func remoteID(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func remoteFileItem(_ id: Int64) -> StickerPackItem {
    let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 2, size: 10, fileReference: Data(), fileName: nil)
    let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 10, attributes: [], alternativeRepresentations: [])
    return StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: id), file: file, indexKeys: [])
}

private func remoteSets(_ sets: FoundStickerSets) -> Any {
    let infos = sets.infos.map { entry -> [Any] in
        [entry.0.namespace, entry.0.id, (entry.1 as! StickerPackCollectionInfo).title, (entry.2 as? StickerPackItem)?.file.fileId.id as Any, entry.3]
    }
    let entries = sets.entries.map { [$0.index.collectionIndex, $0.index.collectionId.id, ($0.item as! StickerPackItem).file.fileId.id] as [Any] }
    return [infos, entries] as [Any]
}

private func remoteMedia(_ spec: RemoteFields) -> AnyMediaReference {
    let id = remoteID(spec["id"]!)
    let media: Media
    switch spec["kind"] as! String {
    case "photo":
        let resource = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: id, accessHash: id + 1, sizeSpec: "x", size: 10, fileReference: Data([1, 2]))
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 10), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        let reference: TelegramMediaImageReference? = spec["local"] == nil ? .cloud(imageId: id, accessHash: id + 1, fileReference: Data([1, 2])) : nil
        media = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [representation], immediateThumbnailData: nil, reference: reference, partialReference: nil, flags: [])
    default:
        let resource: TelegramMediaResource
        if spec["local"] != nil {
            resource = LocalFileMediaResource(fileId: id)
        } else {
            resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 2, size: 10, fileReference: Data([1, 2]), fileName: nil)
        }
        var attributes: [TelegramMediaFileAttribute] = []
        if let pack = spec["sticker"] as? String {
            attributes.append(.Sticker(displayText: "a", packReference: .name(pack), maskData: nil))
        }
        media = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 10, attributes: attributes, alternativeRepresentations: [])
    }
    if let pack = spec["pack"] as? String {
        return .stickerPack(stickerPack: .name(pack), media: media)
    }
    if let user = spec["avatarOf"] {
        let peerId = remoteID(user)
        return .avatarList(peer: .user(id: peerId, accessHash: peerId + 1000), media: media)
    }
    return .standalone(media: media)
}

func observeLinkedPacksRemote(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observations: [Any] = []
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { reply -> ScriptedEngine.Reply in
                if let text = reply as? String {
                    return .error(text)
                }
                return .value(remoteData(reply))
            })
        }
        let stickers = TelegramEngine(account: account).stickers

        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }

        func every<T>(_ signal: Signal<T, NoError>, _ encode: @escaping (T) -> Any) throws -> Any {
            try host.first(signal |> map { [encode($0)] } |> reduceLeft(value: [Any](), f: +))
        }

        func found(_ result: (items: [FoundStickerItem], isFinalResult: Bool)) -> Any {
            [result.items.map { $0.file.fileId.id }, result.isFinalResult] as [Any]
        }

        func files(_ result: (items: [TelegramMediaFile], isFinalResult: Bool)) -> Any {
            [result.items.map { $0.fileId.id }, result.isFinalResult] as [Any]
        }

        func group(_ step: RemoteFields) -> EmojiSearchCategories.Group {
            EmojiSearchCategories.Group(id: 1, title: "group", identifiers: step["identifiers"] as! [String], kind: .generic)
        }

        let keywordResult = Atomic<[[Any]]?>(value: nil)
        let keywordDisposable = MetaDisposable()
        defer { keywordDisposable.dispose() }

        func awaitKeywords(_ timeout: TimeInterval) -> Any {
            let deadline = Date(timeIntervalSinceNow: timeout)
            while keywordResult.with({ $0 }) == nil && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            return keywordResult.with { $0 } as Any
        }

        for step in input["steps"] as! [RemoteFields] {
            switch step["op"] as! String {
            case "users":
                try host.seedUsers((step["ids"] as! [Any]).map(remoteID), in: account)
            case "install":
                let namespace = (step["namespace"] as! NSNumber).int32Value
                let packs = step["packs"] as! [RemoteFields]
                try transaction { transaction in
                    let infos = packs.map { pack -> StickerPackCollectionInfo in
                        let id = remoteID(pack["id"]!)
                        return StickerPackCollectionInfo(id: ItemCollectionId(namespace: namespace, id: id), flags: [], accessHash: id + 1000, title: pack["title"] as! String, shortName: pack["short"] as! String, thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: Int32(id), count: 1)
                    }
                    transaction.replaceItemCollectionInfos(namespace: namespace, itemCollectionInfos: infos.map { ($0.id, $0) })
                    for (info, pack) in zip(infos, packs) {
                        transaction.replaceItemCollectionItems(collectionId: info.id, items: (pack["items"] as! [Any]).map { remoteFileItem(remoteID($0)) })
                    }
                }
            case "localSets":
                let query = step["query"] as! String
                let signal = step["emoji"] as! Bool ? stickers.searchEmojiSets(query: query) : stickers.searchStickerSets(query: query)
                observations.append(remoteSets(try host.first(signal)))
            case "remoteSets":
                let query = step["query"] as! String
                let signal = step["emoji"] as! Bool ? stickers.searchEmojiSetsRemotely(query: query) : stickers.searchStickerSetsRemotely(query: query)
                observations.append(remoteSets(try host.first(signal)))
            case "stickers":
                observations.append(try every(stickers.searchStickers(query: step["query"] as? String, emoticon: step["emoticon"] as! [String], inputLanguageCode: step["language"] as! String, scope: [.remote]), found))
            case "categoryStickers":
                observations.append(try every(stickers.searchStickers(category: group(step), scope: [.remote]), found))
            case "emoji":
                observations.append(try every(stickers.searchEmoji(query: step["query"] as? String, emoticon: step["emoticon"] as! [String], inputLanguageCode: step["language"] as! String), files))
            case "categoryEmoji":
                observations.append(try every(stickers.searchEmoji(category: group(step)), files))
            case "contexts":
                let sticker = stickers.stickerSearchContext(query: step["query"] as? String, emoticon: step["emoticon"] as! [String], inputLanguageCode: "", scope: [])
                let emoji = stickers.emojiSearchContext(query: step["query"] as? String, emoticon: step["emoticon"] as! [String], inputLanguageCode: "", scope: [])
                let stickerState = try host.first(sticker.state |> filter { !$0.isLoadingMore })
                let emojiState = try host.first(emoji.state |> filter { !$0.isLoadingMore })
                observations.append([stickerState.items.count, stickerState.canLoadMore, emojiState.items.count, emojiState.canLoadMore] as [Any])
            case "gifs":
                observations.append(try every(stickers.searchGifs(query: step["query"] as! String, nextOffset: step["offset"] as! String)) { result -> Any in
                    [result?.results.map { $0.id } as Any, result?.nextOffset as Any] as [Any]
                })
            case "greeting":
                let id = remoteID(step["id"]!)
                try transaction { transaction in
                    let file = remoteFileItem(id).file._parse()
                    transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudGreetingStickers, items: [OrderedItemListEntry(id: RecentMediaItemId(file.fileId).rawValue, contents: CodableEntry(RecentMediaItem(file))!)])
                }
                observations.append(try host.first(stickers.randomGreetingSticker())?.file.fileId.id as Any)
            case "archived":
                let namespace: ArchivedStickerPacksNamespace = (step["namespace"] as! String) == "emoji" ? .emoji : .stickers
                observations.append(try host.first(stickers.archivedStickerPacks(namespace: namespace)).map { [$0.info.id.id, $0.topItems.map { $0.file.fileId.id }] as [Any] })
            case "removeArchived":
                let id = remoteID(step["id"]!)
                let info = StickerPackCollectionInfo(id: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: id), flags: [], accessHash: id + 1000, title: "", shortName: "", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: 0)
                observations.append(try host.terminal(stickers.removeArchivedStickerPack(info: info) |> ignoreValues))
            case "attached":
                let references = try host.first(stickers.stickerPacksAttachedToMedia(media: remoteMedia(step)))
                observations.append(references.map { reference -> [Any] in
                    switch reference {
                    case let .id(id, accessHash):
                        return [id, accessHash]
                    default:
                        return [String(describing: reference)]
                    }
                })
            case "attachedPending":
                let answered = Atomic<Bool>(value: false)
                let subscription = stickers.stickerPacksAttachedToMedia(media: remoteMedia(step)).start(next: { _ in
                    let _ = answered.swap(true)
                })
                Thread.sleep(forTimeInterval: 1.0)
                subscription.dispose()
                observations.append(answered.with { $0 })
            case "keywordInstall":
                let code = step["code"] as! String
                let collectionId = emojiKeywordColletionIdForCode(code)
                let timestamp = (step["timestamp"] as! NSNumber).int32Value
                try transaction { transaction in
                    var infos = transaction.getItemCollectionsInfos(namespace: Namespaces.ItemCollection.EmojiKeywords).filter { $0.0 != collectionId }
                    infos.append((collectionId, EmojiKeywordCollectionInfo(languageCode: step["language"] as! String, inputLanguageCode: code, version: (step["version"] as! NSNumber).int32Value, timestamp: timestamp)))
                    transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.EmojiKeywords, itemCollectionInfos: infos)
                    let items = (step["items"] as! [[Any]]).enumerated().map { index, row -> EmojiKeywordItem in
                        let keyword = row[0] as! String
                        let id = (step["base"] as? NSNumber)?.intValue ?? 0
                        return EmojiKeywordItem(index: ItemCollectionItemIndex(index: Int32(id + index), id: Int64(id + index)), collectionId: collectionId.id, keyword: keyword, emoticons: row[1] as! [String], indexKeys: stringIndexTokens(keyword, transliteration: .none).map { $0.toMemoryBuffer() })
                    }
                    transaction.replaceItemCollectionItems(collectionId: collectionId, items: items)
                }
            case "keywordStart":
                let _ = keywordResult.swap(nil)
                keywordDisposable.set(stickers.searchEmojiKeywords(inputLanguageCode: step["code"] as! String, query: step["query"] as! String, completeMatch: step["exact"] as! Bool).start(next: { items in
                    let _ = keywordResult.swap(items.map { [$0.keyword, $0.emoticons] as [Any] })
                }))
            case "keywordPeek":
                observations.append(awaitKeywords(0.3))
            case "keywordResult":
                observations.append(awaitKeywords(5))
            case "keywordOperations":
                let peerId = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(1), id: PeerId.Id._internalFromInt64Value(remoteID(step["peer"]!)))
                observations.append(try transaction { transaction -> [Any] in
                    var rows: [Any] = []
                    transaction.operationLogEnumerateEntries(peerId: peerId, tag: OperationLogTags.SynchronizeEmojiKeywords) { entry in
                        if let operation = entry.contents as? SynchronizeEmojiKeywordsOperation {
                            rows.append([operation.inputLanguageCode, operation.languageCode as Any, operation.fromVersion as Any] as [Any])
                        }
                        return true
                    }
                    return rows
                })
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
