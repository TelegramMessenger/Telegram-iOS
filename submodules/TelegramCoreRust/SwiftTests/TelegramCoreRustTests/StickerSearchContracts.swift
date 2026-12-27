import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class StickerSearchContracts: OfflineAccountCase {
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
    private typealias SearchEmission = (items: [FoundStickerItem], isFinalResult: Bool)

    private func collect(_ signal: Signal<SearchEmission, NoError>) throws -> [SearchEmission] {
        try first(signal |> map { [$0] } |> reduceLeft(value: [SearchEmission](), f: +))
    }

    private func ids(_ emissions: [SearchEmission]) -> [[Int64]] {
        emissions.map { $0.items.map(\.file.fileId.id) }
    }

    private func category(_ identifiers: [String], kind: EmojiSearchCategories.Group.Kind = .generic) -> EmojiSearchCategories.Group {
        EmojiSearchCategories.Group(id: 1, title: "Fixture category", identifiers: identifiers, kind: kind)
    }

    private func file(_ id: Int64, text: String = "🙂", mime: String = "image/webp", premium: Bool = false, emoji: Bool = false, namespace: Int32 = Namespaces.Media.CloudFile) -> TelegramMediaFile {
        let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: 71, size: 100, fileReference: nil, fileName: "fixture")
        let effect = CloudDocumentSizeMediaResource(datacenterId: 2, documentId: id, accessHash: 71, sizeSpec: "f", fileReference: nil)
        let thumbnails: [TelegramMediaFile.VideoThumbnail] = premium ? [.init(dimensions: .init(width: 32, height: 32), resource: effect)] : []
        let sticker: TelegramMediaFileAttribute = emoji
            ? .CustomEmoji(isPremium: false, isSingleColor: false, alt: text, packReference: nil)
            : .Sticker(displayText: text, packReference: nil, maskData: nil)
        return TelegramMediaFile(
            fileId: MediaId(namespace: namespace, id: id), partialReference: nil, resource: resource, previewRepresentations: [],
            videoThumbnails: thumbnails, immediateThumbnailData: nil, mimeType: mime, size: 100,
            attributes: [.FileName(fileName: "fixture"), sticker], alternativeRepresentations: []
        )
    }

    private func installItems(_ account: Account, _ rows: [(TelegramMediaFile, [String])], namespace: Int32 = Namespaces.ItemCollection.CloudStickerPacks) throws {
        let id = ItemCollectionId(namespace: namespace, id: 80)
        let info = StickerPackCollectionInfo(id: id, flags: [], accessHash: 10, title: "Fixture Set", shortName: "fixture_set", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 9, count: Int32(rows.count))
        let entries = rows.enumerated().map { index, row in
            StickerPackItem(index: .init(index: Int32(index), id: row.0.fileId.id), file: row.0, indexKeys: row.1.map { ValueBoxKey($0).toMemoryBuffer() })
        }
        _ = try first(account.postbox.transaction { transaction in
            transaction.replaceItemCollections(namespace: namespace, itemCollections: [(id, info, entries)])
        })
    }

    private func savedAndRecent(_ account: Account, saved: [(TelegramMediaFile, [String])] = [], recent: [TelegramMediaFile] = [], allPremium: [TelegramMediaFile] = []) throws {
        let savedEntries = try saved.enumerated().map { index, row in
            OrderedItemListEntry(id: ValueBoxKey("saved-\(index)").toMemoryBuffer(), contents: try XCTUnwrap(CodableEntry(SavedStickerItem(file: row.0, stringRepresentations: row.1))))
        }
        func entries(_ files: [TelegramMediaFile]) throws -> [OrderedItemListEntry] {
            try files.enumerated().map { index, file in
                OrderedItemListEntry(id: ValueBoxKey("sticker-\(index)").toMemoryBuffer(), contents: try XCTUnwrap(CodableEntry(RecentMediaItem(file))))
            }
        }
        let recentEntries = try entries(recent)
        let allPremiumEntries = try entries(allPremium)
        _ = try first(account.postbox.transaction { transaction in
            transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudSavedStickers, items: savedEntries)
            transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudRecentStickers, items: recentEntries)
            transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudAllPremiumStickers, items: allPremiumEntries)
        })
    }

    private func configure(_ account: Account, premium: Bool, normalBatch: Double, premiumLimit: Double, timeout: Double = 86400) throws {
        let user = fixtureUser(1000).withUpdatedFlags(premium ? .isPremium : [])
        let config = AppConfiguration(data: .dictionary([
            "stickers_emoji_cache_time": .number(timeout),
            "stickers_normal_by_emoji_per_premium_num": .number(normalBatch),
            "stickers_premium_by_emoji_num ": .number(premiumLimit)
        ]), hash: 1)
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [user], update: { _, current in current })
            transaction.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(config))
        })
    }

    private func cacheId(_ key: String, emoji: Bool) -> ItemCacheEntryId {
        let collection = emoji ? Namespaces.CachedItemCollection.cachedEmojiQueryResults : Namespaces.CachedItemCollection.cachedStickerQueryResults
        return ItemCacheEntryId(collectionId: collection, key: CachedStickerQueryResult.cacheKey(key))
    }

    private func seedCache(_ account: Account, key: String, files: [TelegramMediaFile], hash: Int64, age: Int32 = 0, emoji: Bool = false) throws {
        let id = cacheId(key, emoji: emoji)
        let entry = try XCTUnwrap(CodableEntry(CachedStickerQueryResult(items: files, hash: hash, timestamp: Int32(Date().timeIntervalSince1970) - age)))
        _ = try first(account.postbox.transaction { transaction in
            transaction.putItemCacheEntry(id: id, entry: entry)
        })
    }

    private func readCache(_ account: Account, key: String, emoji: Bool = false) throws -> CachedStickerQueryResult? {
        let id = cacheId(key, emoji: emoji)
        return try first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: id)?.get(CachedStickerQueryResult.self) })
    }

    private func string(_ value: String) -> Data {
        let bytes = Data(value.utf8)
        var result = Data([UInt8(bytes.count)])
        result.append(bytes)
        result.append(Data(count: (4 - result.count % 4) % 4))
        return result
    }

    private func document(_ id: Int64, mime: String = "image/webp", premium: Bool = false, emoji: Bool = false) -> Data {
        let identity = wireWords(0x8fd4c4d8, premium ? 2 : 0) + wireLong(id) + wireLong(id + 1000)
        let metadata = Data([2, 3, 7, 0]) + wireWords(7200) + string(mime) + wireLong(150)
        let effect = premium ? wireVector([wireWords(0xde33b094, 0) + string("f") + wireWords(32, 32, 6144)]) : Data()
        let attribute = wireWords(emoji ? 0xfd149899 : 0x6319d612, 0) + string("🙂") + wireWords(0xffb62b95)
        let filename = wireWords(0x15590068) + string("fixture")
        return identity + metadata + effect + wireWords(2) + wireVector([attribute, filename])
    }

    private func found(_ documents: [Data], hash: Int64) -> Data {
        wireWords(0x82c9e290, 0) + wireLong(hash) + wireVector(documents)
    }

    private func stickers(_ documents: [Data], hash: Int64) -> Data {
        wireWords(0x30a6ec7e) + wireLong(hash) + wireVector(documents)
    }

    private func queryPayload(_ query: String, emoticon: String, hash: Int64, emoji: Bool = false, language: String = "en") -> Data {
        let header = wireWords(0x29b1c66a, emoji ? 1 : 0) + string(query) + string(emoticon)
        return header + wireVector([string(language)]) + wireWords(0, 128) + wireLong(hash)
    }

    private func emoticonPayload(_ emoticon: String, hash: Int64) -> Data {
        wireWords(0xd5a5d3a1) + string(emoticon) + wireLong(hash)
    }

    func testCategoryHeartSearchUsesBothLocalKeysAndPrefersSavedRecentThenGroupedInstalled() throws {
        try withAccount { account, engine in
            try savedAndRecent(account, saved: [(file(11), ["❤️favorite", "saved"]), (file(19), ["unrelated"])],
                               recent: [file(12, text: "❤️extra", mime: "video/webm"), file(18, text: "❤️ignored")])
            try installItems(account, [
                (file(11), ["❤️"]), (file(13, premium: true), ["❤"]),
                (file(14, mime: "application/x-tgsticker"), ["❤️"]), (file(15), ["❤"]),
                (file(16, namespace: Namespaces.Media.LocalFile), ["❤️"]), (file(17), ["other"])
            ])
            let result = try collect(_internal_searchStickers(account: account, category: category(["❤"], kind: .greeting), scope: [.installed]))
            XCTAssertEqual(ids(result), [[11, 12, 13, 14, 15]])
            XCTAssertEqual(result.map(\.isFinalResult), [true])
            XCTAssertEqual(result.first?.items.map(\.stringRepresentations), [["❤️favorite", "saved"], ["❤️"], ["❤"], ["❤️"], ["❤"]])

            let normal = try collect(_internal_searchStickers(account: account, query: nil, emoticon: ["❤"], inputLanguageCode: "en", scope: [.installed]))
            XCTAssertEqual(ids(normal), [[11, 12, 14]])
            XCTAssertEqual(normal.map(\.isFinalResult), [true])
            let empty = try collect(_internal_searchStickers(account: account, category: category(["❤"]), scope: []))
            XCTAssertEqual(ids(empty), [[]])
            XCTAssertEqual(empty.map(\.isFinalResult), [true])
            XCTAssertTrue(engine.payloads("messages.getStickers").isEmpty)
        }
    }

    func testPremiumCategoryReadsSavedRecentInstalledAndGlobalListsWithoutTransport() throws {
        try withAccount { account, engine in
            try configure(account, premium: true, normalBatch: 2, premiumLimit: 0)
            try savedAndRecent(account,
                saved: [(file(11, premium: true), ["favorite"]), (file(18), ["premium"])],
                recent: [file(12, mime: "video/webm", premium: true)],
                allPremium: [file(11, premium: true), file(13, premium: true), file(14, premium: true), file(15, mime: "application/x-tgsticker"), file(16)])
            try installItems(account, [(file(12, premium: true), ["duplicate"]), (file(13, premium: true), ["installed"]), (file(17), ["premium"])])
            let group = category(["token"], kind: .premium)
            let result = try collect(_internal_searchStickers(account: account, category: group))
            XCTAssertEqual(ids(result), [[11, 12, 13, 14, 15, 16]])
            XCTAssertEqual(result.map(\.isFinalResult), [true])
            XCTAssertEqual(result.first?.items.map(\.stringRepresentations), [["favorite"], ["token"], [], [], [], []])
            let remoteOnly = try collect(_internal_searchStickers(account: account, category: group, scope: [.remote]))
            XCTAssertEqual(ids(remoteOnly), [[]])
            XCTAssertEqual(remoteOnly.map(\.isFinalResult), [true])
            XCTAssertTrue(engine.payloads("messages.getStickers").isEmpty)
        }
    }

    func testCategoryNetworkUsesOrderedEmoticonsAndStoresFreshHashBeforeErrorFallback() throws {
        try withAccount { account, engine in
            try configure(account, premium: true, normalBatch: 0, premiumLimit: 0)
            let method = "messages.getStickers"
            try seedCache(account, key: "🙃🙂", files: [file(21), file(22, premium: true)], hash: -333)
            try seedCache(account, key: "🙂🙃", files: [file(99)], hash: 999)
            engine.enqueue(method, [
                .value(stickers([document(31), document(32, premium: true), document(33, mime: "video/webm"), wireWords(0x36f8c871) + wireLong(99)], hash: 444)),
                .value(wireWords(0xf1749a22)), .error("STICKERSET_INVALID")
            ])
            let group = category(["🙃", "🙂"])
            let initial = try collect(_internal_searchStickers(account: account, category: group, scope: .remote))
            XCTAssertEqual(ids(initial), [[22, 21, 21], [32, 33, 31]])
            XCTAssertEqual(initial.map(\.isFinalResult), [false, true])
            let cached = try XCTUnwrap(readCache(account, key: "🙃🙂"))
            XCTAssertEqual(cached.hash, 444)
            XCTAssertEqual(cached.items.map(\.fileId.id), [31, 32, 33])
            XCTAssertEqual(try readCache(account, key: "🙂🙃")?.hash, 999)
            for _ in 0 ..< 2 {
                let fallback = try collect(_internal_searchStickers(account: account, category: group, scope: .remote))
                XCTAssertEqual(ids(fallback), [[32, 33, 31, 33, 31], [32, 33, 31, 33, 31]])
                XCTAssertEqual(fallback.map(\.isFinalResult), [false, true])
            }
            let expected: [Data] = [emoticonPayload("🙃🙂", hash: -333), emoticonPayload("🙃🙂", hash: 444), emoticonPayload("🙃🙂", hash: 444)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testCategoryStaleCacheUsesZeroHashAndNonPremiumResultsRespectConfiguredLimit() throws {
        try withAccount { account, engine in
            try configure(account, premium: false, normalBatch: 2, premiumLimit: 1, timeout: 60)
            let method = "messages.getStickers"
            try seedCache(account, key: "❤️", files: [file(21), file(22, premium: true)], hash: -333, age: 120)
            try savedAndRecent(account, recent: [file(60, text: "❤️", premium: true), file(61, text: "❤️")])
            try installItems(account, [(file(62, premium: true), ["❤️"]), (file(63), ["❤"])])
            engine.enqueue(method, [.value(stickers([document(64, premium: true), document(65, mime: "video/webm"), document(66)], hash: 47)), .error("STICKERSET_INVALID")])
            let group = category(["❤"])
            let initial = try collect(_internal_searchStickers(account: account, category: group))
            XCTAssertEqual(ids(initial), [[], [61, 63, 65, 66, 62]])
            XCTAssertEqual(initial.map(\.isFinalResult), [false, true])
            let cached = try collect(_internal_searchStickers(account: account, category: group))
            XCTAssertEqual(ids(cached), [[61, 63, 65, 66, 65, 66, 62], [61, 63, 65, 66, 65, 66, 62]])
            let expected: [Data] = [emoticonPayload("❤️", hash: 0), emoticonPayload("❤️", hash: 47)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testLegacyTextSearchInterleavesPremiumBatchesAndKeepsPriorCacheOnHashZero() throws {
        try withAccount { account, engine in
            try configure(account, premium: true, normalBatch: 1, premiumLimit: 0)
            let method = "messages.searchStickers"
            try savedAndRecent(account, saved: [(file(51), ["smileSaved"])], recent: [file(52, text: "smileRecent")])
            try installItems(account, [(file(53, premium: true), ["smile"]), (file(54, mime: "video/webm"), ["smile"])])
            try seedCache(account, key: "phrase", files: [file(51), file(61, premium: true), file(62, mime: "video/webm"), file(63)], hash: 190)
            engine.enqueue(method, [
                .value(found([document(51), document(71, premium: true), document(72, mime: "video/webm"), document(73), document(74), wireWords(0x36f8c871) + wireLong(99)], hash: 0)),
                .error("SEARCH_INVALID")
            ])
            let cached: [Int64] = [51, 53, 52, 61, 54, 62, 63, 62, 63]
            func search() throws -> [SearchEmission] {
                try collect(_internal_searchStickers(account: account, query: "phrase", emoticon: ["smile"], inputLanguageCode: "pt-BR"))
            }
            let first = try search()
            XCTAssertEqual(ids(first), [cached, [51, 53, 52, 71, 54, 72, 73, 74]])
            XCTAssertEqual(first.map(\.isFinalResult), [false, true])
            XCTAssertEqual(first.last?.items.prefix(5).map(\.stringRepresentations), [["smileSaved"], ["smile"], ["smile"], [], ["smile"]])
            let unchanged = try XCTUnwrap(readCache(account, key: "phrase"))
            XCTAssertEqual(unchanged.hash, 190)
            XCTAssertEqual(unchanged.items.map(\.fileId.id), [51, 61, 62, 63])
            XCTAssertEqual(ids(try search()), [cached, cached])
            let expected: [Data] = Array(repeating: queryPayload("phrase", emoticon: "smile", hash: 190, language: "pt-BR"), count: 2)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testLegacyEmoticonSearchUsesHeartNormalizationAndCachesZeroHash() throws {
        try withAccount { account, engine in
            try configure(account, premium: true, normalBatch: 0, premiumLimit: 0)
            let method = "messages.getStickers"
            try installItems(account, [(file(21, premium: true), ["❤️"]), (file(22), ["❤️"])])
            try seedCache(account, key: "❤️", files: [file(31, premium: true), file(32, mime: "application/x-tgsticker")], hash: 630)
            engine.enqueue(method, [
                .value(stickers([document(21), document(41), document(42, premium: true), document(43, mime: "application/x-tgsticker")], hash: 0)),
                .value(wireWords(0xf1749a22))
            ])
            func search() throws -> [SearchEmission] {
                try collect(_internal_searchStickers(account: account, query: "", emoticon: ["❤"], inputLanguageCode: "en"))
            }
            let result = try search()
            XCTAssertEqual(ids(result), [[21, 31, 22, 32, 32], [21, 42, 22, 43, 41]])
            XCTAssertEqual(result.map(\.isFinalResult), [false, true])
            let stored = try XCTUnwrap(readCache(account, key: "❤️"))
            XCTAssertEqual(stored.hash, 0)
            XCTAssertEqual(stored.items.map(\.fileId.id), [21, 41, 42, 43])
            XCTAssertNil(try readCache(account, key: "❤"))
            let fallback = try search()
            XCTAssertEqual(ids(fallback), [[21, 42, 22, 43, 41, 43, 41], [21, 42, 22, 43, 41, 43, 41]])
            let expected: [Data] = [emoticonPayload("❤️", hash: 630), emoticonPayload("❤️", hash: 0)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testLegacyEmoticonSearchKeepsLocalGroupsAndCapsPremiumRemoteResults() throws {
        try withAccount { account, engine in
            try configure(account, premium: false, normalBatch: 2, premiumLimit: 1)
            let method = "messages.getStickers"
            try savedAndRecent(account, saved: [(file(11, premium: true), ["🙂favourite"]), (file(12), ["🙂saved"])])
            try installItems(account, [(file(13, premium: true), ["🙂"]), (file(14, mime: "video/webm"), ["🙂"]), (file(15), ["🙂"])])
            engine.enqueue(method, [.value(stickers([document(12), document(17), document(18, mime: "video/webm"), document(19, premium: true)], hash: 5))])
            let emptyScope = try collect(_internal_searchStickers(account: account, query: nil, emoticon: ["🙂"], inputLanguageCode: "en", scope: []))
            XCTAssertEqual(ids(emptyScope), [[]])
            XCTAssertEqual(emptyScope.map(\.isFinalResult), [true])
            let result = try collect(_internal_searchStickers(account: account, query: nil, emoticon: ["🙂"], inputLanguageCode: "en"))
            XCTAssertEqual(ids(result), [[], [12, 14, 15, 18, 17, 11]])
            XCTAssertEqual(result.map(\.isFinalResult), [false, true])
            XCTAssertEqual(result.last?.items.map(\.stringRepresentations), [["🙂saved"], ["🙂"], ["🙂"], [], [], ["🙂favourite"]])
            let expected: [Data] = [emoticonPayload("🙂", hash: 0)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testLegacyEmojiEmptyQueryUsesCacheOnlyAndInstalledEmojiCharmMatchesRemainExact() throws {
        try withAccount { account, engine in
            try installItems(account, [
                (file(31, emoji: true), ["❤️", "exact"]),
                (file(32, emoji: true), ["❤"]),
                (file(33, emoji: true), ["❤️more"]),
                (file(34, emoji: true), [""])
            ], namespace: Namespaces.ItemCollection.CloudEmojiPacks)
            try installItems(account, [(file(39), ["❤️"])])
            try seedCache(account, key: "", files: [file(34, emoji: true), file(35, emoji: true), file(35, emoji: true)], hash: 999, emoji: true)
            let local = try collect(_internal_searchEmoji(account: account, query: nil, emoticon: ["❤"], inputLanguageCode: "en", scope: .installed))
            XCTAssertEqual(ids(local), [[31]])
            XCTAssertEqual(local.first?.items.first?.stringRepresentations, ["❤️", "exact"])
            let empty = try collect(_internal_searchEmoji(account: account, query: nil, emoticon: [""], inputLanguageCode: "en"))
            XCTAssertEqual(ids(empty), [[34, 35]])
            XCTAssertEqual(empty.map(\.isFinalResult), [true])
            XCTAssertEqual(empty.first?.items.map(\.stringRepresentations), [[""], []])
            let noScope = try collect(_internal_searchEmoji(account: account, query: "unused", emoticon: ["❤️"], inputLanguageCode: "en", scope: []))
            XCTAssertEqual(ids(noScope), [[]])
            XCTAssertEqual(noScope.map(\.isFinalResult), [true])
            XCTAssertTrue(engine.payloads("messages.searchStickers").isEmpty)
            XCTAssertTrue(engine.payloads("messages.searchCustomEmoji").isEmpty)
        }
    }

    func testLegacyEmojiTextSearchIgnoresStaleCacheAndDeduplicatesAcrossInstalledAndServerFiles() throws {
        try withAccount { account, engine in
            let method = "messages.searchStickers"
            try configure(account, premium: false, normalBatch: 2, premiumLimit: 0, timeout: 60)
            try installItems(account, [(file(31, emoji: true), ["❤️"])], namespace: Namespaces.ItemCollection.CloudEmojiPacks)
            try seedCache(account, key: "emoji words", files: [file(39, emoji: true)], hash: 999, age: 120, emoji: true)
            engine.enqueue(method, [
                .value(found([document(31, emoji: true), wireWords(0x36f8c871) + wireLong(99), document(32, emoji: true), document(32, emoji: true), document(33, emoji: true)], hash: 0)),
                .error("SEARCH_INVALID")
            ])
            func search() throws -> [SearchEmission] {
                try collect(_internal_searchEmoji(account: account, query: "emoji words", emoticon: ["❤"], inputLanguageCode: "fr"))
            }
            let result = try search()
            XCTAssertEqual(ids(result), [[31], [31, 32, 33]])
            XCTAssertEqual(result.map(\.isFinalResult), [false, true])
            XCTAssertEqual(result.last?.items.map(\.stringRepresentations), [["❤️"], [], []])
            let cached = try XCTUnwrap(readCache(account, key: "emoji words", emoji: true))
            XCTAssertEqual(cached.hash, 0)
            XCTAssertEqual(cached.items.map(\.fileId.id), [31, 32, 32, 33])
            XCTAssertEqual(ids(try search()), [[31, 32, 33], [31, 32, 33]])
            let expected: [Data] = Array(repeating: queryPayload("emoji words", emoticon: "❤️", hash: 0, emoji: true, language: "fr"), count: 2)
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testGreetingSelectionUsesStoredMediaAndReturnsNilForWrongListEntryType() throws {
        try withAccount { account, _ in
            let greeting = file(55, mime: "video/webm")
            let entry = OrderedItemListEntry(id: ValueBoxKey("one").toMemoryBuffer(), contents: try XCTUnwrap(CodableEntry(RecentMediaItem(greeting))))
            _ = try first(account.postbox.transaction { transaction in
                transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudGreetingStickers, items: [entry])
            })
            let selected = try XCTUnwrap(first(_internal_randomGreetingSticker(account: account)))
            XCTAssertEqual(selected.file.fileId.id, 55)
            XCTAssertTrue(selected.file.isVideoSticker)
            XCTAssertEqual(selected.stringRepresentations, [])
            let wrong = OrderedItemListEntry(id: ValueBoxKey("wrong").toMemoryBuffer(), contents: try XCTUnwrap(CodableEntry(category(["🙂"]))))
            _ = try first(account.postbox.transaction { transaction in
                transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudGreetingStickers, items: [wrong])
            })
            XCTAssertNil(try first(_internal_randomGreetingSticker(account: account)))
        }
    }

    func testGIFSearchUsesConfiguredBotAndCursorThenReusesResolvedPeerOnRPCError() throws {
        try withAccount { account, engine in
            try seedUsers([1000], in: account)
            _ = try first(account.postbox.transaction { transaction in
                updateSearchBotsConfiguration(transaction: transaction, configuration: SearchBotsConfiguration(imageBotUsername: nil, gifBotUsername: "@fixture_gif", venueBotUsername: nil))
            })
            let resolve = "contacts.resolveUsername"
            let inline = "messages.getInlineBotResults"
            let bot = wireWords(0xb1b8cc83, 0x4003, 0) + wireLong(11) + wireLong(1011) + string("GIF Bot") + wireWords(1)
            let resolved = wireWords(0x7f077ad9, 0x59511722) + wireLong(11) + wireVector([]) + wireVector([bot])
            engine.enqueue(resolve, [.value(resolved)])
            let message = wireWords(0x8c7f65e2, 0) + string("GIF")
            let item = wireWords(0x11965f3a, 0) + string("gif-1") + string("gif") + message
            let result = wireWords(0xe021f2f6, 3) + wireLong(9_007_199_254_740_993) + string("cursor/2") + wireVector([item]) + wireWords(0) + wireVector([])
            engine.enqueue(inline, [.value(result), .error("BOT_INLINE_DISABLED")])

            let firstPage = try XCTUnwrap(first(_internal_searchGifs(account: account, query: "dance", nextOffset: "cursor/1")))
            XCTAssertEqual(firstPage.query, "dance")
            XCTAssertEqual(firstPage.botId, PeerId(11))
            XCTAssertEqual(firstPage.peerId, account.peerId)
            XCTAssertEqual(firstPage.queryId, 9_007_199_254_740_993)
            XCTAssertEqual(firstPage.nextOffset, "cursor/2")
            XCTAssertEqual(firstPage.presentation, .media)
            XCTAssertEqual(firstPage.results.map(\.id), ["gif-1"])
            XCTAssertEqual(firstPage.results.map(\.type), ["gif"])
            XCTAssertNil(try first(_internal_searchGifs(account: account, query: "dance", nextOffset: "cursor/2")))

            let expectedResolve: [Data] = [wireWords(0x725afbbc, 0) + string("fixture_gif")]
            let prefix = wireWords(0x514e999d, 0, 0xf21158c6) + wireLong(11) + wireLong(1011)
            let target = wireWords(0xdde8a54c) + wireLong(1000) + wireLong(2000) + string("dance")
            let expectedInline: [Data] = [prefix + target + string("cursor/1"), prefix + target + string("cursor/2")]
            XCTAssertEqual(engine.payloads(resolve), expectedResolve)
            XCTAssertEqual(engine.payloads(inline), expectedInline)
        }
    }

    func testGIFSearchFallsBackToDefaultBotAndCompletesWhenUsernameDoesNotResolve() throws {
        try withAccount { account, engine in
            let method = "contacts.resolveUsername"
            engine.enqueue(method, [.error("USERNAME_NOT_OCCUPIED")])
            let completed = expectation(description: "Unresolved GIF bot completed")
            let subscription = _internal_searchGifs(account: account, query: "dance").start(next: { _ in
                XCTFail("Unresolved GIF bot emitted an inline collection")
            }, completed: { completed.fulfill() })
            defer { subscription.dispose() }
            wait(for: [completed], timeout: 5)
            let expected: [Data] = [wireWords(0x725afbbc, 0) + string("gif")]
            XCTAssertEqual(engine.payloads(method), expected)
            XCTAssertTrue(engine.payloads("messages.getInlineBotResults").isEmpty)
        }
    }

    func testCategoryPremiumBatchesInterleaveCachedAndFreshFilesAndKeepRemainingNormals() throws {
        try withAccount { account, engine in
            try configure(account, premium: true, normalBatch: 1, premiumLimit: 0)
            let method = "messages.getStickers"
            try installItems(account, [(file(11), ["🙂"]), (file(12, premium: true), ["🙂"])])
            try seedCache(account, key: "🙂", files: [file(21), file(22, premium: true)], hash: 18)
            engine.enqueue(method, [.value(stickers([
                document(31, premium: true), document(32), document(33, mime: "video/webm"), document(34)
            ], hash: 19))])

            let result = try collect(_internal_searchStickers(account: account, category: category(["🙂"])))
            XCTAssertEqual(ids(result), [[11, 12, 21, 22, 21], [11, 12, 33, 31, 32, 34]])
            XCTAssertEqual(result.map(\.isFinalResult), [false, true])
            XCTAssertEqual(try readCache(account, key: "🙂")?.hash, 19)
            let expected: [Data] = [emoticonPayload("🙂", hash: 18)]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    @MainActor
    func testEmojiContextDropsExpiredCacheAndClosesPaginationOnNotModified() throws {
        try withAccount { account, engine in
            try configure(account, premium: false, normalBatch: 2, premiumLimit: 0, timeout: 60)
            try installItems(account, [
                (file(21, emoji: true), ["❤️"]), (file(21, emoji: true), ["❤️"]), (file(22, emoji: true), ["other"])
            ], namespace: Namespaces.ItemCollection.CloudEmojiPacks)
            try seedCache(account, key: "context", files: [file(99, emoji: true)], hash: 898, age: 120, emoji: true)
            let method = "messages.searchStickers"
            let localContext = EmojiSearchContext(account: account, query: "context", emoticon: ["❤"], inputLanguageCode: "en", scope: .installed)
            let local = try first(localContext.state |> filter { !$0.isLoadingMore })
            XCTAssertEqual(local.items.map(\.fileId.id), [21])
            XCTAssertFalse(local.canLoadMore)
            XCTAssertTrue(engine.payloads(method).isEmpty)

            let page = wireWords(0x82c9e290, 1, 4) + wireLong(49) + wireVector([document(21, emoji: true), wireWords(0x36f8c871) + wireLong(22), document(23, emoji: true)])
            engine.enqueue(method, [.value(page), .value(wireWords(0x6010c534, 0))])
            let context = EmojiSearchContext(account: account, query: "context", emoticon: ["❤"], inputLanguageCode: "en", scope: [.installed, .remote])
            let firstPage = try first(context.state |> filter { !$0.isLoadingMore && $0.canLoadMore })
            XCTAssertEqual(firstPage.items.map(\.fileId.id), [21, 23])
            context.loadMore()
            let last = try first(context.state |> filter { !$0.isLoadingMore && !$0.canLoadMore })
            XCTAssertEqual(last.items.map(\.fileId.id), [21, 23])
            XCTAssertEqual(try readCache(account, key: "context", emoji: true)?.hash, 49)
            let expected: [Data] = [
                queryPayload("context", emoticon: "❤️", hash: 0, emoji: true),
                wireWords(0x29b1c66a, 1) + string("context") + string("❤️") + wireVector([string("en")]) + wireWords(4, 128) + wireLong(0)
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

}
