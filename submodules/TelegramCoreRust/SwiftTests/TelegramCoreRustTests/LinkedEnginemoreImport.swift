#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private typealias Fields = [String: Any]

private func importedNumber(_ value: Any?) -> Int64 {
    (value as? NSNumber)?.int64Value ?? 0
}

private func importedBytes(_ value: Any?) -> Data {
    Data(value as! [UInt8])
}

private func importedCloud(_ id: Int64, _ reference: Data) -> CloudDocumentMediaResource {
    CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 500, size: 3, fileReference: reference, fileName: "fixture.webp")
}

private func importedFile(_ spec: Fields) -> TelegramMediaFile {
    let id = importedNumber(spec["id"])
    let resource: TelegramMediaResource = spec["local"] as? Bool == true ? LocalFileMediaResource(fileId: id) : importedCloud(id, Data([1, 2, 3]))
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 3, attributes: [.FileName(fileName: "fixture.webp")], alternativeRepresentations: [])
}

private func importedReference(_ spec: Fields) -> FileMediaReference {
    if let pack = spec["pack"] as? NSNumber {
        return .stickerPack(stickerPack: .id(id: pack.int64Value, accessHash: pack.int64Value + 500), media: importedFile(spec))
    }
    return .standalone(media: importedFile(spec))
}

private func importedSticker(_ spec: Fields) -> ImportSticker {
    let source: MediaResourceReference
    if let local = spec["local"] as? NSNumber {
        source = .standalone(resource: LocalFileMediaResource(fileId: local.int64Value))
    } else if let packed = spec["packed"] as? Fields {
        let reference = importedReference(packed)
        source = reference.resourceReference(reference.media.resource)
    } else {
        source = .standalone(resource: importedCloud(importedNumber(spec["cloud"]), Data([1, 2, 3])))
    }
    let thumbnail = (spec["thumbnail"] as? NSNumber).map { MediaResourceReference.standalone(resource: LocalFileMediaResource(fileId: $0.int64Value)) }
    return ImportSticker(resource: source, thumbnailResource: thumbnail, emojis: ["A"], dimensions: PixelDimensions(width: 512, height: 512), duration: nil, mimeType: "image/webp", keywords: spec["keywords"] as? String ?? "")
}

private func importedOutcome<T, E>(_ host: OfflineAccountCase, _ signal: Signal<T, E>, pending: inout [Disposable], until: ((Any) -> Bool)?, _ describe: @escaping (T) -> Any?) -> [Any] {
    let values = Atomic<[Any]>(value: [])
    let terminal = Atomic<String?>(value: nil)
    let finished = host.expectation(description: "Sticker signal reached its expected state")
    finished.assertForOverFulfill = false
    pending.append(signal.start(next: { value in
        guard let described = describe(value) else {
            return
        }
        let _ = values.modify { $0 + [described] }
        if let until, until(described) {
            finished.fulfill()
        }
    }, error: { error in
        let _ = terminal.swap("error \(error)")
        finished.fulfill()
    }, completed: {
        let _ = terminal.swap("done")
        finished.fulfill()
    }))
    host.wait(for: [finished], timeout: 30.0)
    return [values.with { $0 }, terminal.with { $0 } ?? "pending"]
}

private func importedStatus(_ status: CreateStickerSetStatus) -> Any? {
    switch status {
    case let .progress(fraction, count, total):
        return ["progress", fraction, count, total] as [Any]
    case let .complete(info, items):
        return ["complete", info.id.namespace, info.id.id, items.map { [$0.file.fileId.id, $0.getStringRepresentationsOfIndexKeys()] as [Any] }] as [Any]
    }
}

func observeLinkedEnginemoreImport(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: Fields = [:]
    let held = DispatchGroup()
    held.enter()
    defer { held.leave() }
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        if let route = input["parts"] as? Fields {
            let accepted = importedBytes(route["accept"])
            let refused = (route["refuse"] as? [UInt8]).map { Data($0) }
            let stalled = route["stallLaterParts"] as? Bool == true
            engine.route("upload.saveFilePart", { payload in
                if let refused, payload.range(of: refused) != nil {
                    return .error("FILE_PART_INVALID")
                }
                if stalled, Array(payload.dropFirst(12).prefix(4)) != [0, 0, 0, 0] {
                    return .after(held, delay: .seconds(3600), accepted)
                }
                return .value(accepted)
            })
        }
        let own = input["own"] as? String ?? "full"
        if own == "full" {
            try host.seedUsers([1000], in: account)
        } else if own == "unaddressable" {
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                updatePeersCustom(transaction: transaction, peers: [TelegramUser(id: PeerId(1000), accessHash: nil, firstName: "Me", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)], update: { _, updated in updated })
                return true
            })
        }
        for (id, data) in input["files"] as? [String: [UInt8]] ?? [:] {
            account.postbox.mediaBox.storeResourceData(LocalFileMediaResource(fileId: Int64(id)!).id, data: Data(data), synchronous: true)
        }
        for (id, size) in input["large"] as? [String: Int] ?? [:] {
            account.postbox.mediaBox.storeResourceData(LocalFileMediaResource(fileId: Int64(id)!).id, data: Data(repeating: 5, count: size), synchronous: true)
        }
        let stickers = TelegramEngine(account: account).stickers
        var pending: [Disposable] = []
        defer {
            pending.forEach { $0.dispose() }
        }
        for action in input["actions"] as? [Fields] ?? [] {
            let pack = StickerPackReference.id(id: 51, accessHash: 551)
            switch action["do"] as! String {
            case "upload":
                let peer = EnginePeer(host.fixtureUser(20))
                let thumbnail = (action["thumbnail"] as? NSNumber).map { EngineMediaResource(LocalFileMediaResource(fileId: $0.int64Value)) }
                let signal = stickers.uploadSticker(peer: peer, resource: EngineMediaResource(LocalFileMediaResource(fileId: importedNumber(action["local"]))), thumbnail: thumbnail, alt: "A", dimensions: PixelDimensions(width: 512, height: 512), duration: nil, mimeType: "image/webp")
                trace.append(importedOutcome(host, signal, pending: &pending, until: { value in (value as? Float) == 1.0 }, { status -> Any? in
                    if case let .progress(value) = status {
                        return value == 1.0 ? value : nil
                    }
                    return "complete"
                }).last!)
            case "create":
                let type: CreateStickerSetType = .stickers(content: .image)
                let signal = stickers.createStickerSet(title: "T", shortName: "s", stickers: (action["stickers"] as! [Fields]).map(importedSticker), thumbnail: nil, type: type, software: action["software"] as? String)
                if action["stalled"] as? Bool == true {
                    trace.append(importedOutcome(host, signal, pending: &pending, until: { _ in true }, importedStatus))
                } else {
                    trace.append(importedOutcome(host, signal, pending: &pending, until: nil, { status -> Any? in
                        if case .progress = status {
                            return nil
                        }
                        return importedStatus(status)
                    }))
                }
            case "add":
                trace.append(importedOutcome(host, stickers.addStickerToStickerSet(packReference: pack, sticker: importedSticker(action["sticker"] as! Fields)), pending: &pending, until: nil, { $0 }))
            case "addUnfinished":
                let terminal = Atomic<String?>(value: nil)
                pending.append(stickers.addStickerToStickerSet(packReference: pack, sticker: importedSticker(action["sticker"] as! Fields)).start(error: { error in
                    let _ = terminal.swap("error \(error)")
                }, completed: {
                    let _ = terminal.swap("done")
                }))
                let uploading = XCTNSPredicateExpectation(predicate: NSPredicate(block: { _, _ in engine.payloads("upload.saveFilePart").count > 1 }), object: nil)
                host.wait(for: [uploading], timeout: 30.0)
                usleep(500000)
                trace.append(terminal.with { $0 } ?? "pending")
            case "replace":
                trace.append(importedOutcome(host, stickers.replaceStickerWithResult(previousSticker: importedReference(action["previous"] as! Fields), sticker: importedSticker(action["sticker"] as! Fields)), pending: &pending, until: nil, { $0 }))
            case "reorder":
                trace.append(importedOutcome(host, stickers.reorderSticker(sticker: importedReference(action["sticker"] as! Fields), position: Int(importedNumber(action["position"]))), pending: &pending, until: nil, { _ in "value" }).last!)
            case "remove":
                trace.append(importedOutcome(host, stickers.deleteStickerFromStickerSet(sticker: importedReference(action["sticker"] as! Fields)), pending: &pending, until: nil, { _ in "value" }).last!)
            case "reorderUnanswered":
                let terminal = Atomic<String?>(value: nil)
                pending.append(stickers.reorderSticker(sticker: importedReference(action["sticker"] as! Fields), position: 1).start(error: { error in
                    let _ = terminal.swap("error \(error)")
                }, completed: {
                    let _ = terminal.swap("done")
                }))
                let refetched = XCTNSPredicateExpectation(predicate: NSPredicate(block: { _, _ in engine.payloads("messages.getStickerSet").count > 0 }), object: nil)
                host.wait(for: [refetched], timeout: 30.0)
                usleep(500000)
                trace.append(terminal.with { $0 } ?? "pending")
            case "mine":
                let sets = try host.first(stickers.getMyStickerSets())
                trace.append(sets.map { [$0.0.id.namespace, $0.0.id.id, $0.0.title, $0.1.map { $0.file.fileId.id } as Any? ?? NSNull()] as [Any] })
            case "cached":
                let id = ItemCollectionId(namespace: Int32(importedNumber(action["namespace"])), id: 51)
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    guard let value = transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStickerPacks, key: CachedStickerPack.cacheKey(id)))?.get(CachedStickerPack.self) else {
                        return NSNull()
                    }
                    return [value.info?.id.namespace as Any? ?? NSNull(), value.items.map { [$0.file.fileId.id, $0.getStringRepresentationsOfIndexKeys()] as [Any] }] as [Any]
                }))
            default:
                trace.append("unknown")
            }
        }
        for method in input["methods"] as? [String] ?? [] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
