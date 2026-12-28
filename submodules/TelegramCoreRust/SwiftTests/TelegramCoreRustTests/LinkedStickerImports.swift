#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias ImportFields = [String: Any]
private typealias ImportValues = [Any]

private func importCloud(_ spec: ImportFields) -> CloudDocumentMediaResource {
    CloudDocumentMediaResource(datacenterId: spec["dc"] as! Int, fileId: spec["id"] as! Int64,
        accessHash: spec["hash"] as! Int64, size: spec["size"] as? Int64,
        fileReference: (spec["ref"] as? [UInt8]).map { Data($0) }, fileName: spec["name"] as? String)
}

private func importFile(_ spec: ImportFields) -> TelegramMediaFile {
    let resource = importCloud(spec)
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: resource.fileId),
        partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [],
        immediateThumbnailData: nil, mimeType: spec["mime"] as! String, size: resource.size,
        attributes: [.FileName(fileName: spec["name"] as! String)], alternativeRepresentations: [])
}

private func importDimensions(_ spec: ImportFields) -> PixelDimensions {
    PixelDimensions(width: spec["width"] as! Int32, height: spec["height"] as! Int32)
}

private func importMetadata(_ sticker: ImportSticker) -> Any {
    guard let item = sticker.stickerPackItem else { return NSNull() }
    let file = item.file._parse()
    let sizes = file.attributes.compactMap { attribute -> [Int32]? in
        if case let .ImageSize(size) = attribute { return [size.width, size.height] }
        return nil
    }
    let durations = file.attributes.compactMap { attribute -> Double? in
        if case let .Video(duration, _, _, _, _, _, _) = attribute { return duration }
        return nil
    }
    let previews = file.previewRepresentations.map { preview -> ImportValues in
        [preview.dimensions.width, preview.dimensions.height, (preview.resource as? LocalFileMediaResource)?.fileId as Any]
    }
    return [item.index.index, item.index.id, item.getStringRepresentationsOfIndexKeys(), file.fileName as Any,
        file.mimeType, file.attributes.contains(.Animated), sizes, durations, previews] as ImportValues
}

func observeLinkedStickerImports(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let collection = ItemCollectionId(namespace: input["namespace"] as! Int32, id: input["id"] as! Int64)
    let hash = input["hash"] as! Int64
    let pack = StickerPackReference.id(id: collection.id, accessHash: hash)
    func sticker(_ spec: ImportFields) -> ImportSticker {
        let source: MediaResourceReference
        if let id = spec["local"] as? Int64 {
            source = .standalone(resource: LocalFileMediaResource(fileId: id))
        } else if let media = spec["packFile"] as? ImportFields {
            let file = importFile(media)
            source = .media(media: .stickerPack(stickerPack: pack, media: file), resource: file.resource)
        } else {
            source = .standalone(resource: importCloud(spec["cloud"] as! ImportFields))
        }
        let thumb: MediaResourceReference? = (spec["thumb"] as? Int64).map { .standalone(resource: LocalFileMediaResource(fileId: $0)) }
        return ImportSticker(resource: source, thumbnailResource: thumb, emojis: spec["emojis"] as! [String],
            dimensions: importDimensions(spec), duration: spec["duration"] as? Double,
            mimeType: spec["mime"] as! String, keywords: spec["keywords"] as! String)
    }
    func collect<T, E>(_ signal: Signal<T, E>, _ encode: @escaping (T) -> Any) throws -> Any {
        let values = signal |> map { [encode($0)] } |> reduceLeft(value: [Any](), f: +)
        switch try host.first(dematerialize(signal: values)) {
        case let .Next(items): return items
        case let .Error(error): return String(describing: error)
        case .Completion: return "completed"
        }
    }
    var result: ImportFields = [:]
    try host.withAccount { account, rpc in
        let api = TelegramEngine(account: account).stickers
        let box = account.postbox
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            rpc.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        var trace: ImportValues = []
        for a in input["actions"] as! [ImportValues] {
            switch a[0] as! String {
            case "users": try host.seedUsers(a[1] as! [Int64], in: account)
            case "store":
                let resource = LocalFileMediaResource(fileId: a[1] as! Int64)
                box.mediaBox.storeResourceData(resource.id, data: Data(a[2] as! [UInt8]), synchronous: true)
            case "read":
                let spec = a[1] as! ImportFields
                let document = importCloud(spec)
                let resource: MediaResource
                if let size = spec["preview"] as? String {
                    resource = CloudDocumentSizeMediaResource(datacenterId: spec["dc"] as! Int32,
                        documentId: document.fileId, accessHash: document.accessHash, sizeSpec: size, fileReference: document.fileReference)
                } else {
                    resource = document
                }
                let data = try host.first(box.mediaBox.resourceData(resource))
                trace.append([data.complete, data.read().map { Array($0) } as Any] as ImportValues)
            case "seed":
                let info = StickerPackCollectionInfo(id: collection, flags: [], accessHash: hash,
                    title: a[1] as! String, shortName: a[2] as! String, thumbnail: nil, thumbnailFileId: nil,
                    immediateThumbnailData: nil, hash: a[3] as! Int32, count: a[4] as! Int32)
                let rows = (a[5] as! [ImportFields]).map { spec -> StickerPackItem in
                    let file = importFile(spec)
                    return StickerPackItem(index: ItemCollectionItemIndex(index: spec["index"] as! Int32, id: file.fileId.id), file: file, indexKeys: [])
                }
                _ = try host.first(box.transaction { tx in
                    tx.replaceItemCollectionInfos(namespace: collection.namespace, itemCollectionInfos: [(collection, info)])
                    tx.replaceItemCollectionItems(collectionId: collection, items: rows)
                    cacheStickerPack(transaction: tx, info: info, items: rows)
                })
            case "installed":
                trace.append(try host.first(box.transaction { tx -> ImportValues in
                    let info = tx.getItemCollectionInfo(collectionId: collection) as? StickerPackCollectionInfo
                    return [info?.title as Any, tx.getItemCollectionItems(collectionId: collection).map(\.index.id)]
                }))
            case "cache":
                let key = (a[1] as? String).map { CachedStickerPack.cacheKey(shortName: $0) } ?? CachedStickerPack.cacheKey(collection)
                trace.append(try host.first(box.transaction { tx -> Any in
                    let id = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStickerPacks, key: key)
                    guard let value = tx.retrieveItemCacheEntry(id: id)?.get(CachedStickerPack.self) else { return NSNull() }
                    return [value.info?.title as Any, value.items.map(\.index.id)] as ImportValues
                }))
            case "metadata": trace.append(importMetadata(sticker(a[1] as! ImportFields)))
            case "create":
                let spec = a[1] as! ImportFields
                let content: CreateStickerSetType.ContentType
                switch spec["content"] as! String {
                case "image": content = .image
                case "animation": content = .animation
                case "video": content = .video
                default: throw CocoaError(.featureUnsupported)
                }
                let type = (spec["colored"] as? Bool).map { CreateStickerSetType.emoji(content: content, textColored: $0) } ?? .stickers(content: content)
                let signal = api.createStickerSet(title: spec["title"] as! String, shortName: spec["short"] as! String,
                    stickers: (spec["items"] as! [ImportFields]).map(sticker), thumbnail: (spec["thumbnail"] as? ImportFields).map(sticker),
                    type: type, software: spec["software"] as? String)
                trace.append(try collect(signal) { status -> Any in
                    switch status {
                    case let .progress(fraction, count, total): return ["progress", fraction, count, total] as ImportValues
                    case let .complete(info, items):
                        let rows = items.map { [$0.index.index, $0.index.id, $0.getStringRepresentationsOfIndexKeys()] as ImportValues }
                        return ["complete", info.id.namespace, info.id.id, info.title, info.shortName, rows] as ImportValues
                    }
                })
            case "upload":
                let spec = a[1] as! ImportFields
                let id = spec["peer"] as! Int64
                let peer: EnginePeer
                if let secret = spec["secret"] as? ImportFields {
                    let peerId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(secret["id"] as! Int64))
                    peer = EnginePeer(TelegramSecretChat(id: peerId, creationDate: secret["date"] as! Int32, regularPeerId: PeerId(id),
                        accessHash: secret["hash"] as! Int64, role: SecretChatRole(rawValue: secret["role"] as! Int32)!,
                        embeddedState: SecretChatEmbeddedPeerState(rawValue: secret["state"] as! Int32)!, messageAutoremoveTimeout: secret["timeout"] as? Int32))
                } else {
                    peer = EnginePeer(host.fixtureUser(id))
                }
                let source = EngineMediaResource(LocalFileMediaResource(fileId: spec["local"] as! Int64))
                let thumb = (spec["thumb"] as? Int64).map { EngineMediaResource(LocalFileMediaResource(fileId: $0)) }
                let signal = api.uploadSticker(peer: peer, resource: source, thumbnail: thumb, alt: spec["alt"] as! String,
                    dimensions: importDimensions(spec), duration: spec["duration"] as? Double, mimeType: spec["mime"] as! String)
                var events: ImportValues = []
                let completed = try host.terminal(signal |> afterNext { status in
                    switch status {
                    case let .progress(value): events.append(["progress", value] as ImportValues)
                    case let .complete(resource, mime):
                        let doc = resource._asResource() as! CloudDocumentMediaResource
                        events.append(["complete", doc.fileId, mime, doc.fileReference.map { Array($0) } as Any] as ImportValues)
                    }
                })
                trace.append([completed, events] as ImportValues)
            case "renameResult": trace.append(try collect(api.renameStickerSetWithResult(packReference: pack, title: a[1] as! String)) { $0 })
            case "rename": trace.append(try host.terminal(api.renameStickerSet(packReference: pack, title: a[1] as! String)))
            case "delete": trace.append(try host.terminal(api.deleteStickerSet(packReference: pack)))
            case "add": trace.append(try collect(api.addStickerToStickerSet(packReference: pack, sticker: sticker(a[1] as! ImportFields))) { $0 })
            case "replaceResult", "replace":
                let old = FileMediaReference.standalone(media: importFile(a[1] as! ImportFields))
                let new = sticker(a[2] as! ImportFields)
                if a[0] as! String == "replaceResult" {
                    trace.append(try collect(api.replaceStickerWithResult(previousSticker: old, sticker: new)) { $0 })
                } else {
                    trace.append(try host.terminal(api.replaceSticker(previousSticker: old, sticker: new)))
                }
            case "reorder":
                trace.append(try host.terminal(api.reorderSticker(sticker: .standalone(media: importFile(a[1] as! ImportFields)), position: a[2] as! Int)))
            case "remove": trace.append(try host.terminal(api.deleteStickerFromStickerSet(sticker: .standalone(media: importFile(a[1] as! ImportFields)))))
            case "mine":
                let sets = try host.first(api.getMyStickerSets())
                trace.append(sets.map { [$0.0.id.namespace, $0.0.id.id, $0.0.title, $0.1?.index.id as Any] as ImportValues })
            case "suggest": trace.append(try host.first(api.getStickerSetShortNameSuggestion(title: a[1] as! String)) as Any)
            case "validate":
                trace.append(try collect(api.validateStickerSetShortNameInteractive(shortName: a[1] as! String)) { status -> Any in
                    switch status {
                    case .checking: return "checking"
                    case let .invalidFormat(error): return ["invalidFormat", String(describing: error)]
                    case let .availability(value): return ["availability", String(describing: value)]
                    }
                })
            case "requests": trace.append(rpc.payloads(a[1] as! String).map { Array($0) })
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["rpc"] = Dictionary(uniqueKeysWithValues: replies.keys.map { method in
            (method, rpc.payloads(method).map { Array($0) })
        })
    }
    return result
}
#endif
