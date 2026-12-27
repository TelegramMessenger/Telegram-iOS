import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class StickerImportContracts: OfflineAccountCase {
    private let pack = StickerPackReference.id(id: 51, accessHash: 551)
    private let collection = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 51)
    private let partMethod = "upload.saveFilePart"
    private let uploadMethod = "messages.uploadMedia"
    private let createMethod = "stickers.createStickerSet"
    private let notModified = wireWords(0xd3f924eb)
    private let bytes = Data([1, 2, 3])
    private let thumbnail = Data([7, 8])

    func testImportItemDerivesFormatSpecificMetadataAndThumbnailSize() throws {
        let source = LocalFileMediaResource(fileId: 10)
        let thumb = LocalFileMediaResource(fileId: 11)
        let dimensions = PixelDimensions(width: 128, height: 256)
        for (mime, name, animated) in [
            ("image/webp", "sticker.webp", false),
            ("application/x-tgsticker", "sticker.tgs", true),
            ("video/webm", "sticker.webm", true)
        ] {
            let sticker = ImportSticker(resource: .standalone(resource: source), thumbnailResource: .standalone(resource: thumb), emojis: ["A"], dimensions: dimensions, duration: nil, mimeType: mime, keywords: "word")
            let item = try XCTUnwrap(sticker.stickerPackItem)
            let file = item.file._parse()
            XCTAssertEqual(item.index, ItemCollectionItemIndex(index: 0, id: 0))
            XCTAssertTrue(item.indexKeys.isEmpty)
            XCTAssertEqual(file.fileName, name)
            XCTAssertEqual(file.mimeType, mime)
            XCTAssertEqual(file.attributes.contains(.Animated), animated)
            XCTAssertTrue(file.attributes.contains(.ImageSize(size: dimensions)))
            XCTAssertEqual(file.previewRepresentations.map(\.dimensions), [PixelDimensions(width: 320, height: 320)])
            XCTAssertEqual(file.previewRepresentations.map(\.resource.id), [thumb.id])
            let durations = file.attributes.compactMap { value -> Double? in
                if case let .Video(duration, _, _, _, _, _, _) = value { return duration }
                return nil
            }
            XCTAssertEqual(durations, mime == "video/webm" ? [3] : [])
        }
    }

    func testCreateEmojiPackSerializesCloudItemsThumbnailAndSoftwareAndParsesKeywords() throws {
        try withAccount { account, rpc in
            try seedUsers([1000], in: account)
            let engine = TelegramEngine(account: account).stickers
            let a = importSticker(resource: cloud(101, ref: bytes), emojis: ["A", "B"], keywords: "first")
            let b = importSticker(resource: cloud(102, ref: nil), emojis: ["C"])
            let thumb = importSticker(resource: cloud(103, ref: thumbnail), emojis: [])
            let packTag1 = wireWords(0x12b299d4) + tlString("A") + wireVector([wireLong(101), wireLong(102)])
            let packTag2 = wireWords(0x12b299d4) + tlString("B") + wireVector([wireLong(101)])
            let keywords1 = wireWords(0xfcfeb29c) + wireLong(101) + wireVector([tlString("one"), tlString("two")])
            let keywords2 = wireWords(0xfcfeb29c) + wireLong(102) + wireVector([tlString("three")])
            let docs = [document(102), wireWords(0x36f8c871) + wireLong(777), document(101), document(104)]
            rpc.enqueue(createMethod, [.value(stickerSet(title: "Emoji Pack", flags: 0x280, documents: docs, packs: [packTag1, packTag2], keywords: [keywords1, keywords2]))])
            let result = try only(engine.createStickerSet(title: "Emoji Pack", shortName: "fixture", stickers: [a, b], thumbnail: thumb, type: .emoji(content: .video, textColored: true), software: "Importer"))
            guard case let .complete(info, items) = result else {
                XCTFail("Expected one completed sticker set")
                return
            }
            XCTAssertEqual(info.id, ItemCollectionId(namespace: Namespaces.ItemCollection.CloudEmojiPacks, id: 51))
            XCTAssertEqual(info.title, "Emoji Pack")
            XCTAssertEqual(info.shortName, "Fixture")
            XCTAssertEqual(items.map(\.index.index), [0, 1, 2])
            XCTAssertEqual(items.map(\.index.id), [102, 101, 104])
            XCTAssertEqual(items.map { $0.indexKeys.map { String(decoding: $0.makeData(), as: UTF8.self) } }, [["A", "three"], ["A", "B", "one", "two"], []])
            var expected = wireWords(0x9021ab67, 0x7c, 0xf21158c6) + wireLong(1000) + wireLong(2000)
            expected += tlString("Emoji Pack") + tlString("fixture") + inputDocument(103, ref: thumbnail)
            expected += wireVector([item(101, ref: bytes, emoji: "AB", keywords: "first"), item(102, ref: Data(), emoji: "C")]) + tlString("Importer")
            XCTAssertEqual(rpc.payloads(createMethod), [expected])
            XCTAssertTrue(rpc.payloads(partMethod).isEmpty)
            XCTAssertTrue(rpc.payloads(uploadMethod).isEmpty)
        }
    }

    func testCreatingAnimatedPackUploadsLocalStickerAndReportsProgress() throws {
        try withAccount { account, rpc in
            try seedUsers([1000], in: account)
            let engine = TelegramEngine(account: account).stickers
            let source = LocalFileMediaResource(fileId: 14)
            account.postbox.mediaBox.storeResourceData(source.id, data: bytes, synchronous: true)
            rpc.enqueue(partMethod, [.value(wireWords(0x997275b5))])
            rpc.enqueue(uploadMethod, [.value(mediaDocument(105))])
            rpc.enqueue(createMethod, [.value(stickerSet(title: "Animated", documents: [document(105)]))])
            let sticker = importSticker(resource: source, emojis: ["A"], mime: "application/x-tgsticker")
            let result = observe(engine.createStickerSet(title: "Animated", shortName: "fixture", stickers: [sticker], thumbnail: nil, type: .stickers(content: .animation), software: ""))
            XCTAssertNil(result.error)
            XCTAssertEqual(result.values.count, 2)
            guard case let .progress(progress, count, total)? = result.values.first,
                  case let .complete(info, items)? = result.values.last else {
                XCTFail("Expected byte progress followed by a completed set")
                return
            }
            XCTAssertEqual(progress, 1)
            XCTAssertEqual(count, 1)
            XCTAssertEqual(total, 1)
            XCTAssertEqual(info.title, "Animated")
            XCTAssertEqual(items.map(\.index.id), [105])
            let part = try XCTUnwrap(rpc.payloads(partMethod).first)
            let file = verifyPart(part, data: bytes)
            let payload = uploadRequest(peer: 1000, file: file, thumb: nil, alt: "A", mime: "application/x-tgsticker", duration: nil)
            XCTAssertEqual(rpc.payloads(uploadMethod), [payload])
            var expected = wireWords(0x9021ab67, 2, 0xf21158c6) + wireLong(1000) + wireLong(2000)
            expected += tlString("Animated") + tlString("fixture") + wireVector([item(105, ref: bytes, emoji: "A")])
            XCTAssertEqual(rpc.payloads(createMethod), [expected])
        }
    }

    func testUploadVideoStickerIncludesThumbnailAndCopiesBytesToCloudResources() throws {
        try withAccount { account, rpc in
            let peer = EnginePeer(fixtureUser(1301))
            let source = LocalFileMediaResource(fileId: 20)
            let thumb = LocalFileMediaResource(fileId: 21)
            account.postbox.mediaBox.storeResourceData(source.id, data: bytes, synchronous: true)
            account.postbox.mediaBox.storeResourceData(thumb.id, data: thumbnail, synchronous: true)
            let thumbnailSize = wireWords(0x75c78e60) + tlString("m") + wireWords(320, 320, 2)
            rpc.enqueue(partMethod, [.value(wireWords(0x997275b5)), .value(wireWords(0x997275b5))])
            rpc.enqueue(uploadMethod, [.value(mediaDocument(201, mime: "video/webm", thumb: thumbnailSize))])
            let engine = TelegramEngine(account: account).stickers
            let upload = engine.uploadSticker(peer: peer, resource: EngineMediaResource(source), thumbnail: EngineMediaResource(thumb), alt: "X", dimensions: PixelDimensions(width: 128, height: 256), duration: 2.5, mimeType: "video/webm")
            let result = observe(upload)
            XCTAssertNil(result.error)
            guard case let .complete(resource, mediaType)? = result.values.last else {
                XCTFail("Expected a completed video upload")
                return
            }
            XCTAssertEqual(mediaType, "video/webm")
            let document = try XCTUnwrap(resource._asResource() as? CloudDocumentMediaResource)
            XCTAssertEqual(document.fileId, 201)
            XCTAssertEqual(document.fileReference, bytes)

            let partRequests = rpc.payloads(partMethod)
            XCTAssertEqual(partRequests.count, 2)
            let file = verifyPart(try XCTUnwrap(partRequests.first { $0.suffix(4) == tlBytes(bytes) }), data: bytes)
            let thumbFile = verifyPart(try XCTUnwrap(partRequests.first { $0.suffix(4) == tlBytes(thumbnail) }), data: thumbnail)
            XCTAssertEqual(rpc.payloads(uploadMethod), [uploadRequest(peer: 1301, file: file, thumb: thumbFile, alt: "X", mime: "video/webm", duration: 2.5)])
            let thumbResource = CloudDocumentSizeMediaResource(datacenterId: 2, documentId: 201, accessHash: 701, sizeSpec: "m", fileReference: bytes)
            let stored = try first(account.postbox.mediaBox.resourceData(document))
            let preview = try first(account.postbox.mediaBox.resourceData(thumbResource))
            XCTAssertTrue(stored.complete)
            XCTAssertTrue(preview.complete)
            XCTAssertEqual(stored.read(), bytes)
            XCTAssertEqual(preview.read(), thumbnail)
        }
    }

    func testInvalidUploadFailsBeforeOrAfterDocumentRequestAsAppropriate() throws {
        try withAccount { account, rpc in
            let source = LocalFileMediaResource(fileId: 22)
            account.postbox.mediaBox.storeResourceData(source.id, data: bytes, synchronous: true)
            let engine = TelegramEngine(account: account).stickers
            let unsupported = TelegramSecretChat(id: PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(20)), creationDate: 7200, regularPeerId: PeerId(1301), accessHash: 99, role: .creator, embeddedState: .terminated, messageAutoremoveTimeout: nil)
            let rejected = engine.uploadSticker(peer: EnginePeer(unsupported), resource: EngineMediaResource(source), thumbnail: nil, alt: "", dimensions: PixelDimensions(width: 128, height: 256), duration: nil, mimeType: "image/webp")
            XCTAssertFalse(try terminal(rejected))
            XCTAssertTrue(rpc.payloads(partMethod).isEmpty)
            XCTAssertTrue(rpc.payloads(uploadMethod).isEmpty)

            rpc.enqueue(partMethod, [.error("FILE_PART_INVALID"), .value(wireWords(0x997275b5)), .value(wireWords(0x997275b5))])
            rpc.enqueue(uploadMethod, [.value(wireWords(0x3ded6320)), .error("MEDIA_INVALID")])
            let peer = EnginePeer(fixtureUser(1301))
            for _ in 0..<3 {
                let signal = engine.uploadSticker(peer: peer, resource: EngineMediaResource(source), thumbnail: nil, alt: "", dimensions: PixelDimensions(width: 128, height: 256), duration: nil, mimeType: "image/webp")
                let outcome = observe(signal)
                XCTAssertNotNil(outcome.error)
                XCTAssertFalse(outcome.values.contains { value in
                    if case .complete = value { return true }
                    return false
                })
            }
            XCTAssertEqual(rpc.payloads(partMethod).count, 3)
            XCTAssertEqual(rpc.payloads(uploadMethod).count, 2)
        }
    }

    func testRenameAndDeleteUpdateInstalledPackAndBothCacheKeys() throws {
        try withAccount { account, rpc in
            try installPack(account: account)
            let engine = TelegramEngine(account: account).stickers
            let rename = "stickers.renameStickerSet"
            let delete = "stickers.deleteStickerSet"
            rpc.enqueue(rename, [.value(stickerSet(title: "Renamed", documents: [document(101)])), .value(notModified), .error("STICKERSET_INVALID")])
            XCTAssertTrue(try only(engine.renameStickerSetWithResult(packReference: pack, title: "Renamed")))
            XCTAssertEqual(try cachedTitle(.name("fixture"), account: account), "Renamed")
            XCTAssertEqual(try installedItems(account: account), [101])
            XCTAssertTrue(try terminal(engine.renameStickerSet(packReference: pack, title: "Same")))
            XCTAssertFalse(try terminal(engine.renameStickerSet(packReference: pack, title: "Bad")))
            let renamePrefix = wireWords(0x124b1c00) + inputPack()
            XCTAssertEqual(rpc.payloads(rename), ["Renamed", "Same", "Bad"].map { renamePrefix + tlString($0) })

            rpc.enqueue(delete, [.error("STICKERSET_INVALID"), .value(wireWords(0x997275b5))])
            XCTAssertFalse(try terminal(engine.deleteStickerSet(packReference: pack)))
            XCTAssertEqual(try cachedTitle(pack, account: account), "Renamed")
            XCTAssertTrue(try terminal(engine.deleteStickerSet(packReference: pack)))
            XCTAssertNil(try cachedTitle(pack, account: account))
            XCTAssertNil(try cachedTitle(.name("Fixture"), account: account))
            XCTAssertNil(try first(account.postbox.transaction { $0.getItemCollectionInfo(collectionId: self.collection) }))
            let deleteRequest = wireWords(0x87704394) + inputPack()
            XCTAssertEqual(rpc.payloads(delete), [deleteRequest, deleteRequest])
        }
    }

    func testStickerMutationsUpdateInstalledOrderingAndCache() throws {
        try withAccount { account, rpc in
            try installPack(account: account)
            let engine = TelegramEngine(account: account).stickers
            let add = "stickers.addStickerToSet"
            let replace = "stickers.replaceSticker"
            let reorder = "stickers.changeStickerPosition"
            let remove = "stickers.removeStickerFromSet"
            let original = FileMediaReference.standalone(media: file(101, resource: cloud(101, ref: bytes)))
            let new = importSticker(resource: cloud(102, ref: thumbnail), emojis: ["B"], keywords: "added")
            let replacement = importSticker(resource: cloud(103, ref: bytes), emojis: ["C"])
            rpc.enqueue(add, [.value(stickerSet(documents: [document(101), document(102)]))])
            rpc.enqueue(replace, [.value(stickerSet(documents: [document(103), document(102)])), .error("STICKER_INVALID")])
            rpc.enqueue(reorder, [.value(stickerSet(documents: [document(102), document(103)])), .value(notModified)])
            rpc.enqueue(remove, [.value(stickerSet(documents: [document(102)]))])
            XCTAssertTrue(try only(engine.addStickerToStickerSet(packReference: pack, sticker: new)))
            XCTAssertEqual(try installedItems(account: account), [101, 102])
            XCTAssertTrue(try only(engine.replaceStickerWithResult(previousSticker: original, sticker: replacement)))
            XCTAssertEqual(try installedItems(account: account), [103, 102])
            XCTAssertFalse(try terminal(engine.replaceSticker(previousSticker: original, sticker: replacement)))
            let newReference = FileMediaReference.standalone(media: file(103, resource: cloud(103, ref: bytes)))
            XCTAssertTrue(try terminal(engine.reorderSticker(sticker: newReference, position: 1)))
            XCTAssertEqual(try installedItems(account: account), [102, 103])
            XCTAssertTrue(try terminal(engine.reorderSticker(sticker: newReference, position: 1)))
            XCTAssertEqual(try installedItems(account: account), [102, 103])
            XCTAssertTrue(try terminal(engine.deleteStickerFromStickerSet(sticker: newReference)))
            XCTAssertEqual(try installedItems(account: account), [102])
            let cached = try first(account.postbox.transaction { transaction in
                transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStickerPacks, key: CachedStickerPack.cacheKey(shortName: "fixture")))?.get(CachedStickerPack.self)?.items.map(\.index.id)
            })
            XCTAssertEqual(cached, [102])
            XCTAssertEqual(rpc.payloads(add), [wireWords(0x8653febe) + inputPack() + item(102, ref: thumbnail, emoji: "B", keywords: "added")])
            let replacePayload = wireWords(0x4696459a) + inputDocument(101, ref: bytes) + item(103, ref: bytes, emoji: "C")
            XCTAssertEqual(rpc.payloads(replace), [replacePayload, replacePayload])
            let reorderPayload = wireWords(0xffb6d4ca) + inputDocument(103, ref: bytes) + wireWords(1)
            XCTAssertEqual(rpc.payloads(reorder), [reorderPayload, reorderPayload])
            XCTAssertEqual(rpc.payloads(remove), [wireWords(0xf7760f51) + inputDocument(103, ref: bytes)])
            XCTAssertTrue(rpc.payloads(uploadMethod).isEmpty)
        }
    }

    func testExpiredAddStickerReferenceRefetchesPackAndRetriesWithNewReference() throws {
        try withAccount { account, rpc in
            let engine = TelegramEngine(account: account).stickers
            let add = "stickers.addStickerToSet"
            let get = "messages.getStickerSet"
            let stale = cloud(101, ref: bytes)
            let oldFile = file(101, resource: stale)
            let reference = MediaResourceReference.media(media: .stickerPack(stickerPack: pack, media: oldFile), resource: stale)
            let sticker = ImportSticker(resource: reference, emojis: ["A"], dimensions: PixelDimensions(width: 128, height: 256), duration: nil, mimeType: "image/webp", keywords: "renew")
            let updated = stickerSet(documents: [document(101, ref: thumbnail)])
            rpc.enqueue(add, [.error("FILE_REFERENCE_EXPIRED"), .value(updated)])
            rpc.enqueue(get, [.value(updated)])
            XCTAssertTrue(try only(engine.addStickerToStickerSet(packReference: pack, sticker: sticker)))
            XCTAssertEqual(rpc.payloads(get), [wireWords(0xc8a0ec74) + inputPack() + wireWords(0)])
            let prefix = wireWords(0x8653febe) + inputPack()
            XCTAssertEqual(rpc.payloads(add), [
                prefix + item(101, ref: bytes, emoji: "A", keywords: "renew"),
                prefix + item(101, ref: thumbnail, emoji: "A", keywords: "renew")
            ])
            XCTAssertEqual(try cachedTitle(pack, account: account), "Fixture Pack")
        }
    }

    func testMyStickerSetsMapsCoverKindsAndReturnsEmptyOnError() throws {
        try withAccount { account, rpc in
            let engine = TelegramEngine(account: account).stickers
            let method = "messages.getMyStickers"
            let mask = wireWords(0x6410a5d2) + setInfo(id: 52, title: "Masks", flags: 8, count: 1) + document(202)
            let emoji = wireWords(0x40d13c0e) + setInfo(id: 53, title: "Emoji", flags: 128, count: 1) + wireVector([]) + wireVector([]) + wireVector([document(203)])
            let noCover = wireWords(0x6410a5d2) + setInfo(id: 54, title: "Empty", flags: 0, count: 1) + wireWords(0x36f8c871) + wireLong(204)
            let ignored = wireWords(0x77b15d1c) + setInfo(id: 55, title: "Ignored", flags: 0, count: 1)
            rpc.enqueue(method, [.value(wireWords(0xfaff629d, 4) + wireVector([mask, emoji, noCover, ignored])), .error("INTERNAL")])
            let result = try first(engine.getMyStickerSets())
            XCTAssertEqual(result.map { $0.0.title }, ["Masks", "Emoji", "Empty"])
            XCTAssertEqual(result.map { $0.0.id.namespace }, [Namespaces.ItemCollection.CloudMaskPacks, Namespaces.ItemCollection.CloudEmojiPacks, Namespaces.ItemCollection.CloudStickerPacks])
            XCTAssertEqual(result.map { $0.1?.index.id }, [202, 203, nil])
            XCTAssertTrue(try first(engine.getMyStickerSets()).isEmpty)
            let expected = wireWords(0xd0b5e1fc) + wireLong(0) + wireWords(100)
            XCTAssertEqual(rpc.payloads(method), [expected, expected])
        }
    }

    func testStickerShortNameSuggestionAndAvailabilityPreserveWireAndErrors() throws {
        try withAccount { account, rpc in
            let engine = TelegramEngine(account: account).stickers
            let suggest = "stickers.suggestShortName"
            let check = "stickers.checkShortName"
            rpc.enqueue(suggest, [.value(wireWords(0x85fea03f) + tlString("fixture_pack")), .error("TITLE_INVALID")])
            XCTAssertEqual(try first(engine.getStickerSetShortNameSuggestion(title: "Fixture Pack")), "fixture_pack")
            XCTAssertNil(try first(engine.getStickerSetShortNameSuggestion(title: "bad")))
            XCTAssertEqual(rpc.payloads(suggest), ["Fixture Pack", "bad"].map { wireWords(0x4dafc503) + tlString($0) })
            let invalid = try first(engine.validateStickerSetShortNameInteractive(shortName: "_bad"))
            XCTAssertEqual(invalid, .invalidFormat(.startsWithUnderscore))
            XCTAssertTrue(rpc.payloads(check).isEmpty)
            rpc.enqueue(check, [
                .value(wireWords(0x997275b5)),
                .value(wireWords(0xbc799737)),
                .error("SHORT_NAME_OCCUPIED"),
                .error("SHORT_NAME_INVALID")
            ])
            let cases: [(String, AddressNameAvailability)] = [
                ("fresh", .available), ("taken", .taken), ("occupied", .taken), ("invalid", .invalid)
            ]
            for (name, expected) in cases {
                let result = observe(engine.validateStickerSetShortNameInteractive(shortName: name))
                XCTAssertEqual(result.values, [.checking, .availability(expected)])
                XCTAssertNil(result.error)
            }
            XCTAssertEqual(rpc.payloads(check), cases.map { wireWords(0x284b3639) + tlString($0.0) })
        }
    }

    private func observe<T, E>(_ signal: Signal<T, E>) -> (values: [T], error: E?) {
        let ended = expectation(description: "Signal ended")
        let values = Atomic<[T]>(value: [])
        let error = Atomic<E?>(value: nil)
        let disposable = signal.start(next: { value in
            _ = values.modify { $0 + [value] }
        }, error: { failure in
            _ = error.swap(failure)
            ended.fulfill()
        }, completed: {
            ended.fulfill()
        })
        defer { disposable.dispose() }
        wait(for: [ended], timeout: 5)
        return (values.with { $0 }, error.with { $0 })
    }

    private func only<T, E>(_ signal: Signal<T, E>) throws -> T {
        let result = observe(signal)
        XCTAssertNil(result.error)
        XCTAssertEqual(result.values.count, 1)
        return try XCTUnwrap(result.values.first)
    }

    private func cachedTitle(_ reference: StickerPackReference, account: Account) throws -> String? {
        try first(account.postbox.transaction { cachedStickerPack(transaction: $0, reference: reference)?.0.title })
    }

    private func installPack(account: Account) throws {
        let info = StickerPackCollectionInfo(id: collection, flags: [], accessHash: 551, title: "Installed", shortName: "Fixture", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 19, count: 1)
        let sticker = StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: 101), file: file(101, resource: cloud(101, ref: bytes)), indexKeys: [])
        _ = try first(account.postbox.transaction { transaction in
            transaction.replaceItemCollectionInfos(namespace: self.collection.namespace, itemCollectionInfos: [(self.collection, info)])
            transaction.replaceItemCollectionItems(collectionId: self.collection, items: [sticker])
            cacheStickerPack(transaction: transaction, info: info, items: [sticker])
        })
    }

    private func installedItems(account: Account) throws -> [Int64] {
        try first(account.postbox.transaction { $0.getItemCollectionItems(collectionId: self.collection).map(\.index.id) })
    }

    private func cloud(_ id: Int64, ref: Data?) -> CloudDocumentMediaResource {
        CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 500, size: 3, fileReference: ref, fileName: "fixture.webp")
    }

    private func file(_ id: Int64, resource: TelegramMediaResource) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 3, attributes: [.FileName(fileName: "fixture.webp")], alternativeRepresentations: [])
    }

    private func importSticker(resource: MediaResource, emojis: [String], keywords: String = "", mime: String = "image/webp") -> ImportSticker {
        ImportSticker(resource: .standalone(resource: resource), emojis: emojis, dimensions: PixelDimensions(width: 128, height: 256), duration: nil, mimeType: mime, keywords: keywords)
    }

    private func setInfo(id: Int64 = 51, title: String, flags: UInt32, count: UInt32) -> Data {
        var result = wireWords(0x2dd14edc, flags) + wireLong(id) + wireLong(id + 500)
        result += tlString(title) + tlString("Fixture") + wireWords(count, 19)
        return result
    }

    private func stickerSet(title: String = "Fixture Pack", flags: UInt32 = 0, documents: [Data], packs: [Data] = [], keywords: [Data] = []) -> Data {
        var result = wireWords(0x6e153f16) + setInfo(title: title, flags: flags, count: UInt32(documents.count))
        result += wireVector(packs) + wireVector(keywords) + wireVector(documents)
        return result
    }

    private func document(_ id: Int64, ref: Data = Data([1, 2, 3]), mime: String = "image/webp", thumb: Data? = nil) -> Data {
        var result = wireWords(0x8fd4c4d8, thumb == nil ? 0 : 1) + wireLong(id) + wireLong(id + 500)
        result += tlBytes(ref) + wireWords(7200) + tlString(mime) + wireLong(3)
        if let thumb { result += wireVector([thumb]) }
        result += wireWords(2) + wireVector([wireWords(0x15590068) + tlString("fixture.webp")])
        return result
    }

    private func mediaDocument(_ id: Int64, mime: String = "image/webp", thumb: Data? = nil) -> Data {
        wireWords(0x52d8ccd9, 1) + document(id, mime: mime, thumb: thumb)
    }

    private func inputPack() -> Data {
        wireWords(0x9de7a269) + wireLong(51) + wireLong(551)
    }

    private func inputDocument(_ id: Int64, ref: Data) -> Data {
        wireWords(0x1abfb575) + wireLong(id) + wireLong(id + 500) + tlBytes(ref)
    }

    private func item(_ id: Int64, ref: Data, emoji: String, keywords: String? = nil) -> Data {
        var result = wireWords(0x32da9e9c, keywords == nil ? 0 : 2) + inputDocument(id, ref: ref) + tlString(emoji)
        if let keywords { result += tlString(keywords) }
        return result
    }

    private func verifyPart(_ payload: Data, data: Data) -> Data {
        XCTAssertEqual(Data(payload.prefix(4)), wireWords(0xb304a621))
        XCTAssertEqual(Data(payload.dropFirst(12)), wireWords(0) + tlBytes(data))
        return wireWords(0xf52ff27f) + Data(payload.dropFirst(4).prefix(8)) + wireWords(1) + tlString("file.jpg") + tlString("")
    }

    private func uploadRequest(peer: Int64, file: Data, thumb: Data?, alt: String, mime: String, duration: Double?) -> Data {
        var result = wireWords(0x14967978, 0, 0xdde8a54c) + wireLong(peer) + wireLong(peer + 1000)
        result += wireWords(0x037c9330, thumb == nil ? 0 : 4) + file
        if let thumb { result += thumb }
        var attributes = [wireWords(0x6319d612, 0) + tlString(alt) + wireWords(0xffb62b95)]
        if let duration {
            attributes.append(wireWords(0x34b22519, 0) + wireLong(Int64(bitPattern: duration.bitPattern)) + wireWords(128, 256))
        }
        attributes.append(wireWords(0x6c37c15c, 128, 256))
        return result + tlString(mime) + wireVector(attributes)
    }

    private func tlString(_ value: String) -> Data {
        tlBytes(Data(value.utf8))
    }

    private func tlBytes(_ data: Data) -> Data {
        let count = data.count + 1
        return Data([UInt8(data.count)]) + data + Data(count: (4 - count % 4) % 4)
    }
}
