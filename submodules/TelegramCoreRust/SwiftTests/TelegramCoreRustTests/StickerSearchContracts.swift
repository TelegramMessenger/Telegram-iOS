import Foundation
import Postbox
import XCTest
@testable import TelegramCore

final class StickerSearchContracts: XCTestCase {
    private let dimensions = PixelDimensions(width: 384, height: 192)

    func testFoundStickerEqualityUsesMediaValueAndOrderedSearchTerms() {
        let original = FoundStickerItem(file: makeFile(id: 11), stringRepresentations: ["🙂", "smile"])
        XCTAssertEqual(original.file.fileId, MediaId(namespace: Namespaces.Media.CloudFile, id: 11))
        XCTAssertEqual(original.stringRepresentations, ["🙂", "smile"])
        XCTAssertEqual(original, FoundStickerItem(file: makeFile(id: 11), stringRepresentations: ["🙂", "smile"]))
        XCTAssertNotEqual(original, FoundStickerItem(file: makeFile(id: 12), stringRepresentations: ["🙂", "smile"]))
        XCTAssertNotEqual(original, FoundStickerItem(file: makeFile(id: 11, name: "replacement.webp"), stringRepresentations: ["🙂", "smile"]))
        XCTAssertNotEqual(original, FoundStickerItem(file: makeFile(id: 11), stringRepresentations: ["smile", "🙂"]))
        XCTAssertNotEqual(original, FoundStickerItem(file: makeFile(id: 11), stringRepresentations: ["🙂", "smile", "smile"]))
    }

    func testSearchScopeAndBothContextStateContracts() {
        let installed: SearchStickersScope = .installed
        let remote: SearchStickersScope = .remote
        XCTAssertEqual(installed.rawValue, 1)
        XCTAssertEqual(remote.rawValue, 2)
        XCTAssertEqual(installed.union(remote).rawValue, 3)
        XCTAssertEqual(SearchStickersScope(rawValue: 7).subtracting([.installed, .remote]).rawValue, 4)
        XCTAssertTrue(installed.intersection(remote).isEmpty)

        let file = makeFile(id: 11)
        let match = FoundStickerItem(file: file, stringRepresentations: ["🙂"])
        let stickers = StickerSearchContext.State(items: [match], canLoadMore: true, isLoadingMore: false)
        XCTAssertEqual(stickers.items, [match])
        XCTAssertTrue(stickers.canLoadMore)
        XCTAssertFalse(stickers.isLoadingMore)
        XCTAssertNotEqual(stickers, .init(items: [match], canLoadMore: false, isLoadingMore: false))
        XCTAssertNotEqual(stickers, .init(items: [match], canLoadMore: true, isLoadingMore: true))
        XCTAssertNotEqual(stickers, .init(items: [], canLoadMore: true, isLoadingMore: false))

        let emoji = EmojiSearchContext.State(items: [file], canLoadMore: false, isLoadingMore: true)
        XCTAssertEqual(emoji.items.map(\.fileId.id), [11])
        XCTAssertFalse(emoji.canLoadMore)
        XCTAssertTrue(emoji.isLoadingMore)
        XCTAssertNotEqual(emoji, .init(items: [file], canLoadMore: true, isLoadingMore: true))
        XCTAssertNotEqual(emoji, .init(items: [file], canLoadMore: false, isLoadingMore: false))
    }

    func testFoundStickerSetsConcatenatesMetadataAndEntriesInInputOrder() {
        let pack = makePack(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 51, title: "First", shortName: "first", count: 2)
        let otherInfo = makePack(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 51, title: "Remote", shortName: "remote", count: 2)
        let first = makeItem(index: 0, id: 201)
        let second = makeItem(index: 1, id: 202)
        let firstEntry = ItemCollectionViewEntry(index: .init(collectionIndex: 0, collectionId: pack.id, itemIndex: first.index), item: first)
        let secondEntry = ItemCollectionViewEntry(index: .init(collectionIndex: 0, collectionId: pack.id, itemIndex: second.index), item: second)
        let local = FoundStickerSets(infos: [(pack.id, pack, first, true)], entries: [firstEntry])
        let remote = FoundStickerSets(infos: [(otherInfo.id, otherInfo, nil, false)], entries: [secondEntry])

        let appended = local.withUpdatedInfosAndEntries(infos: remote.infos, entries: remote.entries)
        XCTAssertEqual(appended.infos.map { $0.0.id }, [51, 51])
        XCTAssertEqual(appended.infos.map { ($0.1 as? StickerPackCollectionInfo)?.title }, ["First", "Remote"])
        XCTAssertEqual(appended.infos.map { $0.2?.index.id }, [201, nil])
        XCTAssertEqual(appended.infos.map { $0.3 }, [true, false])
        XCTAssertEqual(appended.entries.map { $0.index.itemIndex.id }, [201, 202])
        XCTAssertEqual(local.infos.count, 1)
        XCTAssertEqual(local.entries.map { $0.index.itemIndex.id }, [201])

        let merged = remote.merge(with: local)
        XCTAssertEqual(merged.infos.map { $0.3 }, [false, true])
        XCTAssertEqual(merged.entries.map { $0.index.itemIndex.id }, [202, 201])
        XCTAssertTrue(FoundStickerSets().infos.isEmpty)
        XCTAssertTrue(FoundStickerSets().entries.isEmpty)
    }

    func testInstalledStickerSearchMatchesWordOrShortNamePrefix() throws {
        try withCatalog { postbox in
            let result = try self.stickerSets(postbox, query: "CAF")
            self.assertSets(result, ids: [12, 11, 14], titles: ["Garden Crew", "Winter   CaFe Friends", "Café Noon"], topIds: [nil, 110, 140], namespace: Namespaces.ItemCollection.CloudStickerPacks)
            XCTAssertEqual(result.entries.map { $0.index.collectionIndex }, [1, 1, 2])
            XCTAssertEqual(result.entries.map { $0.index.collectionId.id }, [11, 11, 14])
            XCTAssertEqual(result.entries.map { $0.index.itemIndex.index }, [0, 2, 0])
            XCTAssertEqual(result.entries.map { $0.index.itemIndex.id }, [110, 112, 140])
            XCTAssertEqual(result.entries.compactMap { ($0.item as? StickerPackItem)?.file.fileId.id }, [110, 112, 140])

            let infix = try self.stickerSets(postbox, query: "afe")
            XCTAssertTrue(infix.infos.isEmpty)
            XCTAssertTrue(infix.entries.isEmpty)
            let inTitleOnly = try self.stickerSets(postbox, query: "Fri")
            XCTAssertEqual(inTitleOnly.infos.map { $0.0.id }, [11])
            XCTAssertEqual(inTitleOnly.entries.map { $0.index.collectionIndex }, [0, 0])
        }
    }

    func testInstalledEmojiSearchIsNamespaceScopedAndDistinguishesAccentAndEmptyQuery() throws {
        try withCatalog { postbox in
            let result = try self.emojiSets(postbox, query: "cAF")
            self.assertSets(result, ids: [11, 23], titles: ["Spark Café", "Weather"], topIds: [210, nil], namespace: Namespaces.ItemCollection.CloudEmojiPacks)
            XCTAssertEqual(result.entries.map { $0.index.collectionIndex }, [0])
            XCTAssertEqual(result.entries.map { $0.index.itemIndex.id }, [210])

            let accented = try self.emojiSets(postbox, query: "CAFÉ")
            XCTAssertEqual(accented.infos.map { $0.0.id }, [11])
            XCTAssertEqual(accented.entries.map { $0.index.itemIndex.id }, [210])
            let emptyQuery = try self.emojiSets(postbox, query: "")
            self.assertSets(emptyQuery, ids: [11, 22, 23], titles: ["Spark Café", "Night Symbols", "Weather"], topIds: [210, 220, nil], namespace: Namespaces.ItemCollection.CloudEmojiPacks)
            XCTAssertEqual(emptyQuery.entries.map { $0.index.collectionIndex }, [0, 1, 1])
            XCTAssertEqual(emptyQuery.entries.map { $0.index.itemIndex.id }, [210, 220, 221])
            let missed = try self.emojiSets(postbox, query: "winter")
            XCTAssertTrue(missed.infos.isEmpty)
            XCTAssertTrue(missed.entries.isEmpty)
        }
    }

    func testInstalledStickerSearchUsesSameSnapshotForFirstItemAndEntries() throws {
        try withCatalog { postbox in
            let id = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 11)
            XCTAssertEqual(try self.stickerSets(postbox, query: "winter").infos.first?.2?.index.id, 110)
            let replacement = self.makeItem(index: 4, id: 911)
            let _: Bool = try self.firstValue { receive in
                let subscription = postbox.transaction { transaction -> Bool in
                    transaction.replaceItemCollectionItems(collectionId: id, items: [replacement])
                    return true
                }.start(next: receive)
                return { subscription.dispose() }
            }
            let result = try self.stickerSets(postbox, query: "winter")
            XCTAssertEqual(result.infos.map { $0.0 }, [id])
            XCTAssertEqual(result.infos.first?.2?.index.id, 911)
            XCTAssertEqual(result.entries.map { $0.index.itemIndex.id }, [911])
            XCTAssertEqual(result.entries.map { $0.index.itemIndex.index }, [4])
        }
    }

    func testWebMImportUsesDefaultDurationAndNormalizedThumbnailDimensions() throws {
        let resource = self.cloudResource(id: 52)
        let thumbnail = LocalFileMediaResource(fileId: 53)
        let source = makeImport(resource: resource, thumbnail: thumbnail, mimeType: "video/webm", duration: nil)
        let item = try XCTUnwrap(source.stickerPackItem)
        let file = item.file._parse()
        XCTAssertEqual(source.resource.resource.id, MediaResourceId("telegram-cloud-document-2-52"))
        XCTAssertEqual(source.thumbnailResource?.resource.id, MediaResourceId("telegram-local-file-53"))
        XCTAssertEqual(source.emojis, ["🙂", "🎉"])
        XCTAssertEqual(source.keywords, "smile,party")
        XCTAssertEqual(source.dimensions, dimensions)
        XCTAssertNil(source.duration)
        XCTAssertEqual(item.index, ItemCollectionItemIndex(index: 0, id: 0))
        XCTAssertTrue(item.indexKeys.isEmpty)
        XCTAssertEqual(file.fileId, MediaId(namespace: 0, id: 0))
        XCTAssertTrue(file.resource === resource)
        XCTAssertEqual(file.mimeType, "video/webm")
        XCTAssertNil(file.size)
        XCTAssertNil(file.partialReference)
        XCTAssertNil(file.immediateThumbnailData)
        XCTAssertTrue(file.videoThumbnails.isEmpty)
        XCTAssertTrue(file.alternativeRepresentations.isEmpty)
        XCTAssertEqual(file.attributes, [
            .FileName(fileName: "sticker.webm"), .Animated,
            .Sticker(displayText: "", packReference: nil, maskData: nil),
            .Video(duration: 3, size: dimensions, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil),
            .ImageSize(size: dimensions)
        ])
        XCTAssertTrue(file.isVideoSticker)

        let preview = try XCTUnwrap(file.previewRepresentations.first)
        XCTAssertEqual(file.previewRepresentations.count, 1)
        XCTAssertEqual(preview.dimensions, PixelDimensions(width: 320, height: 320))
        XCTAssertTrue(preview.resource === thumbnail)
        XCTAssertTrue(preview.progressiveSizes.isEmpty)
        XCTAssertNil(preview.immediateThumbnailData)
    }

    func testWebMImportPreservesAnExplicitFractionalDuration() throws {
        let source = makeImport(resource: LocalFileMediaResource(fileId: 61), mimeType: "video/webm", duration: 1.125)
        let file = try XCTUnwrap(source.stickerPackItem).file._parse()
        XCTAssertEqual(source.duration, 1.125)
        XCTAssertEqual(file.attributes[3], .Video(duration: 1.125, size: dimensions, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil))
        XCTAssertTrue(file.previewRepresentations.isEmpty)
        XCTAssertEqual(file.resource.id, MediaResourceId("telegram-local-file-61"))
    }

    func testTGSImportHasAnimatedStickerAttributesWithoutVideoDuration() throws {
        let source = makeImport(resource: LocalFileMediaResource(fileId: 62), mimeType: "application/x-tgsticker", duration: 9)
        let file = try XCTUnwrap(source.stickerPackItem).file._parse()
        XCTAssertEqual(file.mimeType, "application/x-tgsticker")
        XCTAssertEqual(file.attributes, [
            .FileName(fileName: "sticker.tgs"), .Animated,
            .Sticker(displayText: "", packReference: nil, maskData: nil), .ImageSize(size: dimensions)
        ])
        XCTAssertTrue(file.isAnimatedSticker)
        XCTAssertFalse(file.isVideoSticker)
        XCTAssertTrue(file.previewRepresentations.isEmpty)
    }

    func testStaticAndUnknownImportKeepTheirMIMEWithoutAnimatedAttributes() throws {
        for mimeType in ["image/webp", "image/png", "Video/webm"] {
            let source = makeImport(resource: LocalFileMediaResource(fileId: 63), mimeType: mimeType, duration: 9)
            let item = try XCTUnwrap(source.stickerPackItem)
            let file = item.file._parse()
            XCTAssertEqual(file.mimeType, mimeType)
            XCTAssertEqual(file.attributes, [.FileName(fileName: "sticker.webp"), .ImageSize(size: dimensions)])
            XCTAssertFalse(file.isAnimatedSticker)
            XCTAssertFalse(file.isVideoSticker)
            XCTAssertTrue(item.getStringRepresentationsOfIndexKeys().isEmpty)
        }
    }

    func testImportRejectsUnsupportedMainResourceButIgnoresUnsupportedThumbnail() throws {
        let unsupported = NonTelegramResource()
        XCTAssertNil(makeImport(resource: unsupported, thumbnail: LocalFileMediaResource(fileId: 64), mimeType: "image/webp").stickerPackItem)
        let accepted = makeImport(resource: LocalFileMediaResource(fileId: 65), thumbnail: unsupported, mimeType: "image/webp")
        let file = try XCTUnwrap(accepted.stickerPackItem).file._parse()
        XCTAssertEqual(file.resource.id, MediaResourceId("telegram-local-file-65"))
        XCTAssertTrue(file.previewRepresentations.isEmpty)
    }

    func testStickerSetContentTypeIsIndependentOfTextColoring() {
        let cases: [(CreateStickerSetType, String)] = [
            (.stickers(content: .image), "image"), (.stickers(content: .animation), "animation"),
            (.stickers(content: .video), "video"), (.emoji(content: .image, textColored: true), "image"),
            (.emoji(content: .animation, textColored: false), "animation"), (.emoji(content: .video, textColored: true), "video")
        ]
        for (type, expected) in cases {
            let content: String
            switch type.contentType {
            case .image: content = "image"
            case .animation: content = "animation"
            case .video: content = "video"
            }
            XCTAssertEqual(content, expected)
        }
    }

    private final class NonTelegramResource: MediaResource {
        let id = MediaResourceId("other-resource")
        let size: Int64? = nil

        func isEqual(to other: MediaResource) -> Bool {
            return other === self
        }
    }

    private func makeImport(resource: MediaResource, thumbnail: MediaResource? = nil, mimeType: String, duration: Double? = nil) -> ImportSticker {
        return ImportSticker(
            resource: .standalone(resource: resource), thumbnailResource: thumbnail.map { .standalone(resource: $0) },
            emojis: ["🙂", "🎉"], dimensions: dimensions, duration: duration, mimeType: mimeType, keywords: "smile,party"
        )
    }

    private func cloudResource(id: Int64) -> CloudDocumentMediaResource {
        return CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: 5, size: 15, fileReference: nil, fileName: nil)
    }

    private func makeFile(id: Int64, name: String = "sticker.webp") -> TelegramMediaFile {
        return TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
            resource: cloudResource(id: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
            mimeType: "image/webp", size: 15, attributes: [.FileName(fileName: name)], alternativeRepresentations: []
        )
    }

    private func makeItem(index: Int32, id: Int64) -> StickerPackItem {
        return StickerPackItem(index: ItemCollectionItemIndex(index: index, id: id), file: makeFile(id: id), indexKeys: [ValueBoxKey("🙂").toMemoryBuffer()])
    }

    private func makePack(namespace: Int32, id: Int64, title: String, shortName: String, count: Int32) -> StickerPackCollectionInfo {
        return StickerPackCollectionInfo(
            id: ItemCollectionId(namespace: namespace, id: id), flags: [], accessHash: 1, title: title, shortName: shortName,
            thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: count
        )
    }

    private func stickerSets(_ postbox: Postbox, query: String) throws -> FoundStickerSets {
        return try firstValue { receive in
            let subscription = _internal_searchStickerSets(postbox: postbox, query: query).start(next: receive)
            return { subscription.dispose() }
        }
    }

    private func emojiSets(_ postbox: Postbox, query: String) throws -> FoundStickerSets {
        return try firstValue { receive in
            let subscription = _internal_searchEmojiSets(postbox: postbox, query: query).start(next: receive)
            return { subscription.dispose() }
        }
    }

    private func assertSets(_ result: FoundStickerSets, ids: [Int64], titles: [String], topIds: [Int64?], namespace: Int32, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(result.infos.map { $0.0.id }, ids, file: file, line: line)
        XCTAssertEqual(result.infos.map { $0.0.namespace }, Array(repeating: namespace, count: ids.count), file: file, line: line)
        XCTAssertEqual(result.infos.compactMap { ($0.1 as? StickerPackCollectionInfo)?.title }, titles, file: file, line: line)
        XCTAssertEqual(result.infos.map { $0.2?.index.id }, topIds, file: file, line: line)
        XCTAssertTrue(result.infos.allSatisfy { $0.3 }, file: file, line: line)
    }

    private func withCatalog(_ body: (Postbox) throws -> Void) throws {
        initializeAccountManagement()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sticker-search-" + UUID().uuidString, isDirectory: true)
        var postbox: Postbox?
        defer {
            if let mediaBox = postbox?.mediaBox {
                let _: Bool? = try? firstValue { receive in
                    let subscription = mediaBox.storageBox.all().start(next: { _ in receive(true) })
                    return { subscription.dispose() }
                }
                let _: Bool? = try? firstValue { receive in
                    let subscription = mediaBox.cacheStorageBox.all().start(next: { _ in receive(true) })
                    return { subscription.dispose() }
                }
                mediaBox.dataQueue.sync {}
            }
            postbox = nil
            Postbox.sharedQueue.sync {}
            try? FileManager.default.removeItem(at: directory)
        }
        postbox = try openFixture(at: directory)
        try seedCatalog(XCTUnwrap(postbox))
        try body(XCTUnwrap(postbox))
    }

    private func openFixture(at directory: URL) throws -> Postbox {
        let encryption = ValueBoxEncryptionParameters(
            forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))),
            salt: try XCTUnwrap(.init(data: Data(count: 16)))
        )
        let opened: PostboxResult = try firstValue { receive in
            let subscription = openPostbox(
                basePath: directory.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption,
                timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: false,
                isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: false
            ).start(next: { result in
                if case .upgrading = result { return }
                receive(result)
            })
            return { subscription.dispose() }
        }
        guard case let .postbox(postbox) = opened else {
            throw NSError(domain: "StickerSearchContracts.openPostbox", code: 1)
        }
        return postbox
    }

    private func seedCatalog(_ postbox: Postbox) throws {
        let stickers = Namespaces.ItemCollection.CloudStickerPacks
        let emoji = Namespaces.ItemCollection.CloudEmojiPacks
        let packs: [(StickerPackCollectionInfo, [StickerPackItem])] = [
            (makePack(namespace: stickers, id: 12, title: "Garden Crew", shortName: "CaF_Remote", count: 0), []),
            (makePack(namespace: stickers, id: 13, title: "Decaf Toast", shortName: "toast", count: 1), [makeItem(index: 0, id: 130)]),
            (makePack(namespace: stickers, id: 11, title: "Winter   CaFe Friends", shortName: "winter", count: 2), [makeItem(index: 0, id: 110), makeItem(index: 2, id: 112)]),
            (makePack(namespace: stickers, id: 14, title: "Café Noon", shortName: "cafe_noon", count: 1), [makeItem(index: 0, id: 140)]),
            (makePack(namespace: emoji, id: 11, title: "Spark Café", shortName: "spark", count: 1), [makeItem(index: 0, id: 210)]),
            (makePack(namespace: emoji, id: 22, title: "Night Symbols", shortName: "night", count: 2), [makeItem(index: 0, id: 220), makeItem(index: 1, id: 221)]),
            (makePack(namespace: emoji, id: 23, title: "Weather", shortName: "caf_weather", count: 0), [])
        ]
        let _: Bool = try firstValue { receive in
            let subscription = postbox.transaction { transaction -> Bool in
                for namespace in [stickers, emoji] {
                    let collections = packs.filter { $0.0.id.namespace == namespace }.map { ($0.0.id, $0.0 as ItemCollectionInfo, $0.1 as [ItemCollectionItem]) }
                    transaction.replaceItemCollections(namespace: namespace, itemCollections: collections)
                }
                return true
            }.start(next: receive)
            return { subscription.dispose() }
        }
    }

    private func firstValue<T>(_ start: (@escaping (T) -> Void) -> () -> Void) throws -> T {
        let received = expectation(description: "Receive Postbox fixture result")
        let lock = NSLock()
        var value: T?
        let dispose = start { result in
            lock.lock()
            let first = value == nil
            if first { value = result }
            lock.unlock()
            if first { received.fulfill() }
        }
        defer { dispose() }
        wait(for: [received], timeout: 10)
        lock.lock()
        defer { lock.unlock() }
        return try XCTUnwrap(value)
    }
}
