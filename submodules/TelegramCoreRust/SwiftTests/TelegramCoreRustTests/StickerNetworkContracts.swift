import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class StickerNetworkContracts: OfflineAccountCase {
    @MainActor
    func testStickerContextOrdersRemoteFilesAndDeduplicatesEachPage() throws {
        try withAccount { account, engine in
            engine.enqueue("messages.searchStickers", [
                .value(self.found([self.document(11), self.document(12, mime: "video/webm"), self.document(13, premium: true), self.document(11), self.emptyDocument(99)], hash: 74, next: 15)),
                .value(self.unchanged(next: 22)),
                .value(self.found([self.document(12), self.document(14), self.document(14)], hash: 91))
            ])
            let context = StickerSearchContext(account: account, query: "hearts", emoticon: ["❤"], inputLanguageCode: "en", scope: [.remote])
            let initial = try self.first(context.state |> filter { !$0.isLoadingMore })
            XCTAssertEqual(initial.items.map(\.file.fileId.id), [12, 11])
            XCTAssertEqual(initial.items.map(\.file.mimeType), ["video/webm", "image/webp"])
            XCTAssertEqual(initial.items.map(\.stringRepresentations), [[], []])
            XCTAssertTrue(initial.canLoadMore)

            context.loadMore()
            let unchanged = try self.first(context.state |> filter { !$0.isLoadingMore })
            XCTAssertEqual(unchanged.items.map(\.file.fileId.id), [12, 11])
            XCTAssertTrue(unchanged.canLoadMore)

            context.loadMore()
            let last = try self.first(context.state |> filter { !$0.isLoadingMore })
            XCTAssertEqual(last.items.map(\.file.fileId.id), [12, 11, 14])
            XCTAssertFalse(last.canLoadMore)
            context.loadMore()

            let expected: [Data] = [
                self.search("hearts", emoticon: "❤️"),
                self.search("hearts", emoticon: "❤️", offset: 15),
                self.search("hearts", emoticon: "❤️", offset: 22)
            ]
            XCTAssertEqual(engine.payloads("messages.searchStickers"), expected)
            let cached = try self.cache(account, key: "hearts")
            XCTAssertEqual(cached?.hash, 74)
            XCTAssertEqual(cached?.items.map(\.fileId.id), [11, 12, 13, 11])
            XCTAssertEqual(cached?.items.map(\.isPremiumSticker), [false, false, true, false])
        }
    }

    @MainActor
    func testStickerContextUsesWarmCacheOnErrorAndDropsStaleCache() throws {
        try withAccount { account, engine in
            engine.enqueue("messages.searchStickers", [
                .value(self.found([self.document(21)], hash: 123)),
                .error("STICKER_SEARCH_FIXTURE"),
                .value(self.found([self.document(22)], hash: 0))
            ])
            let original = StickerSearchContext(account: account, query: "moon", emoticon: [], inputLanguageCode: "en", scope: [.remote])
            let loaded = try self.first(original.state |> filter { !$0.isLoadingMore })
            XCTAssertEqual(loaded.items.map(\.file.fileId.id), [21])
            let warm = StickerSearchContext(account: account, query: "moon", emoticon: [], inputLanguageCode: "en", scope: [.remote])
            let recovered = try self.first(warm.state |> filter { !$0.isLoadingMore })
            XCTAssertEqual(recovered.items.map(\.file.fileId.id), [21])
            XCTAssertFalse(recovered.canLoadMore)

            try self.setCache(account, key: "moon", items: loaded.items.map(\.file), hash: 123, timestamp: 0)
            let stale = StickerSearchContext(account: account, query: "moon", emoticon: [], inputLanguageCode: "en", scope: [.remote])
            let refreshed = try self.first(stale.state |> filter { !$0.isLoadingMore })
            XCTAssertEqual(refreshed.items.map(\.file.fileId.id), [22])
            XCTAssertFalse(refreshed.canLoadMore)
            let cached = try self.cache(account, key: "moon")
            XCTAssertEqual(cached?.timestamp, 0)
            XCTAssertEqual(cached?.items.map(\.fileId.id), [21])

            let expected: [Data] = [self.search("moon"), self.search("moon", hash: 123), self.search("moon")]
            XCTAssertEqual(engine.payloads("messages.searchStickers"), expected)
        }
    }

    @MainActor
    func testEmojiContextKeepsInstalledMatchAndStopsPaginationOnError() throws {
        try withAccount { account, engine in
            let installed = self.localFile(31)
            try self.install(account, namespace: Namespaces.ItemCollection.CloudEmojiPacks, id: 100, items: [
                StickerPackItem(index: .init(index: 0, id: 31), file: installed, indexKeys: [ValueBoxKey("❤️").toMemoryBuffer()]),
                StickerPackItem(index: .init(index: 1, id: 32), file: self.localFile(32), indexKeys: [ValueBoxKey("🧊").toMemoryBuffer()])
            ])
            engine.enqueue("messages.searchStickers", [
                .value(self.found([self.document(31, customEmoji: true), self.document(33, customEmoji: true), self.document(33, customEmoji: true)], hash: 0, next: 5)),
                .value(self.found([self.document(33, customEmoji: true), self.document(34, customEmoji: true)], hash: 50, next: 8)),
                .error("EMOJI_PAGE_FIXTURE"),
                .value(self.unchanged())
            ])

            let context = EmojiSearchContext(account: account, query: "heart", emoticon: ["❤"], inputLanguageCode: "en", scope: [.installed, .remote])
            let initial = try self.first(context.state |> filter { !$0.isLoadingMore })
            XCTAssertEqual(initial.items.map(\.fileId.id), [31, 33])
            XCTAssertEqual(initial.items.map(\.mimeType), ["application/x-local-sticker", "image/webp"])
            XCTAssertTrue(initial.canLoadMore)

            context.loadMore()
            let second = try self.first(context.state |> filter { !$0.isLoadingMore })
            XCTAssertEqual(second.items.map(\.fileId.id), [31, 33, 34])
            XCTAssertTrue(second.canLoadMore)

            context.loadMore()
            let failed = try self.first(context.state |> filter { !$0.isLoadingMore })
            XCTAssertEqual(failed.items.map(\.fileId.id), [31, 33, 34])
            XCTAssertFalse(failed.canLoadMore)
            context.loadMore()

            let warm = EmojiSearchContext(account: account, query: "heart", emoticon: ["❤"], inputLanguageCode: "en", scope: [.installed, .remote])
            let retained = try self.first(warm.state |> filter { !$0.isLoadingMore })
            XCTAssertEqual(retained.items.map(\.fileId.id), [31, 33])
            XCTAssertFalse(retained.canLoadMore)
            let expected: [Data] = [
                self.search("heart", emoji: true, emoticon: "❤️"),
                self.search("heart", emoji: true, emoticon: "❤️", offset: 5),
                self.search("heart", emoji: true, emoticon: "❤️", offset: 8),
                self.search("heart", emoji: true, emoticon: "❤️")
            ]
            XCTAssertEqual(engine.payloads("messages.searchStickers"), expected)
            let cached = try self.cache(account, key: "heart", emoji: true)
            XCTAssertEqual(cached?.hash, 0)
            XCTAssertEqual(cached?.items.map(\.fileId.id), [31, 33, 33])
        }
    }

    @MainActor
    func testLegacyStickerSearchReusesSortedEmoticonCacheKey() throws {
        try withAccount { account, engine in
            engine.enqueue("messages.getStickers", [
                .value(wireWords(0x30a6ec7e) + wireLong(787) + wireVector([self.document(41), self.document(42, mime: "video/webm"), self.emptyDocument(49)])),
                .value(wireWords(0xf1749a22)),
                .error("LEGACY_STICKER_FIXTURE")
            ])

            let context = StickerSearchContext(account: account, query: nil, emoticon: ["b", "a"], inputLanguageCode: "en", scope: [.remote])
            let loaded = try self.first(context.state |> filter { !$0.isLoadingMore })
            XCTAssertEqual(loaded.items.map(\.file.fileId.id), [42, 41])
            XCTAssertFalse(loaded.canLoadMore)
            context.loadMore()

            let warm = try self.first(_internal_searchStickers(account: account, query: "", emoticon: ["a", "b"], inputLanguageCode: "en", scope: [.remote]) |> filter { $0.isFinalResult })
            XCTAssertEqual(warm.items.map(\.file.fileId.id), [42, 41, 42, 41])
            let recovered = try self.first(_internal_searchStickers(account: account, query: nil, emoticon: ["b", "a"], inputLanguageCode: "en", scope: [.remote]) |> filter { $0.isFinalResult })
            XCTAssertEqual(recovered.items.map(\.file.fileId.id), [42, 41, 42, 41])

            let expected: [Data] = [
                wireWords(0xd5a5d3a1) + self.string("ba") + wireLong(0),
                wireWords(0xd5a5d3a1) + self.string("ab") + wireLong(787),
                wireWords(0xd5a5d3a1) + self.string("ba") + wireLong(787)
            ]
            XCTAssertEqual(engine.payloads("messages.getStickers"), expected)
            XCTAssertEqual(try self.cache(account, key: "ab")?.items.map(\.fileId.id), [41, 42])
        }
    }

    @MainActor
    func testLegacyCustomEmojiResolvesDocumentsAndUsesCachedHash() throws {
        try withAccount { account, engine in
            let stored = self.localFile(51)
            _ = try self.first(account.postbox.transaction { transaction in
                transaction.storeMediaIfNotPresent(media: stored)
            })
            let ids = wireVector([wireLong(52), wireLong(51), wireLong(52)])
            engine.enqueue("messages.searchCustomEmoji", [
                .value(wireWords(0x7a1e11d1) + wireLong(808) + ids),
                .value(wireWords(0x481eadfa)),
                .error("LEGACY_EMOJI_FIXTURE")
            ])
            engine.enqueue("messages.getCustomEmojiDocuments", [.value(wireVector([self.document(52, customEmoji: true), self.emptyDocument(53)]))])

            let context = EmojiSearchContext(account: account, query: nil, emoticon: ["❤"], inputLanguageCode: "en", scope: [.remote])
            let loaded = try self.first(context.state |> filter { !$0.isLoadingMore })
            XCTAssertEqual(loaded.items.map(\.fileId.id), [52, 51])
            XCTAssertEqual(loaded.items.map(\.mimeType), ["image/webp", "application/x-local-sticker"])
            XCTAssertFalse(loaded.canLoadMore)
            context.loadMore()

            let cached = try self.first(_internal_searchEmoji(account: account, query: "", emoticon: ["❤️"], inputLanguageCode: "en", scope: [.remote]) |> filter { $0.isFinalResult })
            XCTAssertEqual(cached.items.map(\.file.fileId.id), [52, 51])
            let recovered = try self.first(_internal_searchEmoji(account: account, query: nil, emoticon: ["❤"], inputLanguageCode: "en", scope: [.remote]) |> filter { $0.isFinalResult })
            XCTAssertEqual(recovered.items.map(\.file.fileId.id), [52, 51])
            let empty = try self.first(_internal_searchEmoji(account: account, query: nil, emoticon: [], inputLanguageCode: "en", scope: [.remote]))
            XCTAssertTrue(empty.isFinalResult)
            XCTAssertTrue(empty.items.isEmpty)

            let prefix = wireWords(0x2c11c0d7) + self.string("❤️")
            let expected: [Data] = [prefix + wireLong(0), prefix + wireLong(808), prefix + wireLong(808)]
            let expectedDocuments: [Data] = [wireWords(0xd9ab0f54) + wireVector([wireLong(52)])]
            XCTAssertEqual(engine.payloads("messages.searchCustomEmoji"), expected)
            XCTAssertEqual(engine.payloads("messages.getCustomEmojiDocuments"), expectedDocuments)
            XCTAssertEqual(try self.cache(account, key: "❤️", emoji: true)?.items.map(\.fileId.id), [52, 51, 52])
        }
    }

    func testRemoteSetSearchParsesAllCoverKindsAndMarksInstalledEmojiPacks() throws {
        try withAccount { account, engine in
            try self.install(account, namespace: Namespaces.ItemCollection.CloudEmojiPacks, id: 62, items: [])
            try self.install(account, namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 61, items: [])
            let single = wireWords(0x6410a5d2) + self.pack(61, title: "Single") + self.document(611)
            let multiple = wireWords(0x3407e51b) + self.pack(62, title: "Multiple") + wireVector([self.emptyDocument(620), self.document(621), self.document(622)])
            let empty = wireWords(0x77b15d1c) + self.pack(63, title: "Empty")
            let emoji = wireWords(0x12b299d4) + self.string("🙂") + wireVector([wireLong(641)])
            let keywords = wireWords(0xfcfeb29c) + wireLong(641) + wireVector([self.string("smile"), self.string("happy")])
            var full = wireWords(0x40d13c0e) + self.pack(64, title: "Full")
            full += wireVector([emoji])
            full += wireVector([keywords])
            full += wireVector([self.document(641), self.document(642)])
            let reply = wireWords(0x8af09dd2) + wireLong(9) + wireVector([single, multiple, empty, full])
            engine.enqueue("messages.searchStickerSets", [.value(reply), .value(wireWords(0x0d54b65d)), .error("SET_FIXTURE")])
            engine.enqueue("messages.searchEmojiStickerSets", [.value(reply), .value(wireWords(0x0d54b65d)), .error("EMOJI_SET_FIXTURE")])

            let stickers = try self.first(_internal_searchStickerSetsRemotely(network: account.network, query: "party"))
            XCTAssertEqual(stickers.infos.map { $0.0.namespace }, Array(repeating: Namespaces.ItemCollection.CloudStickerPacks, count: 4))
            XCTAssertEqual(stickers.infos.map { $0.0.id }, [61, 62, 63, 64])
            XCTAssertEqual(stickers.infos.map { ($0.1 as? StickerPackCollectionInfo)?.title }, ["Single", "Multiple", "Empty", "Full"])
            XCTAssertEqual(stickers.infos.map { $0.2?.index.id }, [611, 621, nil, 641])
            XCTAssertEqual(stickers.infos.map { $0.3 }, [false, false, false, false])
            XCTAssertEqual(stickers.entries.map(\.index.collectionIndex), [1000, 1001, 1001, 1003, 1003])
            XCTAssertEqual(stickers.entries.map(\.index.collectionId.id), [61, 62, 62, 64, 64])
            XCTAssertEqual(stickers.entries.map(\.index.itemIndex.id), [611, 621, 622, 641, 642])
            XCTAssertEqual(stickers.entries.compactMap { ($0.item as? StickerPackItem)?.getStringRepresentationsOfIndexKeys() }, [[], [], [], ["🙂", "smile", "happy"], []])

            let emojiSets = try self.first(_internal_searchEmojiSetsRemotely(postbox: account.postbox, network: account.network, query: "party"))
            XCTAssertEqual(emojiSets.infos.map { $0.0.namespace }, Array(repeating: Namespaces.ItemCollection.CloudEmojiPacks, count: 4))
            XCTAssertEqual(emojiSets.infos.map { $0.0.id }, [61, 62, 63, 64])
            XCTAssertEqual(emojiSets.infos.map { $0.3 }, [false, true, false, false])
            XCTAssertEqual(emojiSets.entries.map(\.index.itemIndex.id), [611, 621, 622, 641, 642])

            XCTAssertTrue(try self.terminal(_internal_searchStickerSetsRemotely(network: account.network, query: "current")))
            XCTAssertTrue(try self.terminal(_internal_searchEmojiSetsRemotely(postbox: account.postbox, network: account.network, query: "current")))
            let failedStickers = try self.first(_internal_searchStickerSetsRemotely(network: account.network, query: "error"))
            let failedEmoji = try self.first(_internal_searchEmojiSetsRemotely(postbox: account.postbox, network: account.network, query: "error"))
            XCTAssertTrue(failedStickers.infos.isEmpty)
            XCTAssertTrue(failedStickers.entries.isEmpty)
            XCTAssertTrue(failedEmoji.infos.isEmpty)
            XCTAssertTrue(failedEmoji.entries.isEmpty)

            let expected: [Data] = ["party", "current", "error"].map { wireWords(0x35705b8a, 0) + self.string($0) + wireLong(0) }
            let expectedEmoji: [Data] = ["party", "current", "error"].map { wireWords(0x92b4494c, 0) + self.string($0) + wireLong(0) }
            XCTAssertEqual(engine.payloads("messages.searchStickerSets"), expected)
            XCTAssertEqual(engine.payloads("messages.searchEmojiStickerSets"), expectedEmoji)
        }
    }

    @MainActor
    func testPremiumStickerContextInterleavesInstalledAndRemoteFiles() throws {
        try withAccount { account, engine in
            let premium = self.fixtureUser(1000).withUpdatedFlags(.isPremium)
            let saved = SavedStickerItem(file: self.localFile(71), stringRepresentations: ["smile"])
            let recent = RecentMediaItem(self.localFile(72, mime: "video/webm", stickerText: "smile"))
            let greeting = RecentMediaItem(self.localFile(79))
            let savedEntry = OrderedItemListEntry(id: ValueBoxKey("saved").toMemoryBuffer(), contents: try XCTUnwrap(CodableEntry(saved)))
            let recentEntry = OrderedItemListEntry(id: ValueBoxKey("recent").toMemoryBuffer(), contents: try XCTUnwrap(CodableEntry(recent)))
            let greetingEntry = OrderedItemListEntry(id: ValueBoxKey("greeting").toMemoryBuffer(), contents: try XCTUnwrap(CodableEntry(greeting)))
            _ = try self.first(account.postbox.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [premium], update: { _, updated in updated })
                transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudSavedStickers, items: [savedEntry])
                transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudRecentStickers, items: [recentEntry])
                transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudGreetingStickers, items: [greetingEntry])
            })
            try self.install(account, namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 109, items: [
                StickerPackItem(index: .init(index: 0, id: 73), file: self.localFile(73), indexKeys: [ValueBoxKey("smile").toMemoryBuffer()]),
                StickerPackItem(index: .init(index: 1, id: 74), file: self.localFile(74), indexKeys: [ValueBoxKey("frown").toMemoryBuffer()])
            ])
            let empty = StickerSearchContext(account: account, query: "smile", emoticon: ["smile"], inputLanguageCode: "en", scope: [])
            XCTAssertTrue(try self.first(empty.state |> filter { !$0.isLoadingMore }).items.isEmpty)
            let local = StickerSearchContext(account: account, query: "smile", emoticon: ["smile"], inputLanguageCode: "en", scope: [.installed])
            let installed = try self.first(local.state |> filter { !$0.isLoadingMore })
            XCTAssertEqual(installed.items.map(\.file.fileId.id), [71, 72, 73])
            XCTAssertEqual(installed.items.map(\.stringRepresentations), [["smile"], ["smile"], ["smile"]])
            XCTAssertEqual(try self.first(_internal_randomGreetingSticker(account: account))?.file.fileId.id, 79)

            engine.enqueue("messages.searchStickers", [
                .value(self.found([self.document(75), self.document(76, premium: true), self.document(77, mime: "video/webm"), self.document(78, premium: true), self.document(71)], hash: 24))
            ])
            let all = StickerSearchContext(account: account, query: "smile", emoticon: ["smile"], inputLanguageCode: "en", scope: [.installed, .remote])
            let found = try self.first(all.state |> filter { !$0.isLoadingMore })
            XCTAssertEqual(found.items.map(\.file.fileId.id), [71, 72, 76, 73, 77, 78, 75])
            XCTAssertEqual(found.items.map(\.file.isPremiumSticker), [false, false, true, false, false, true, false])
            let expected: [Data] = [self.search("smile", emoticon: "smile")]
            XCTAssertEqual(engine.payloads("messages.searchStickers"), expected)
        }
    }

    func testExplicitLegacySearchesUseSeparateStickerAndEmojiCaches() throws {
        try withAccount { account, engine in
            engine.enqueue("messages.searchStickers", [
                .value(self.found([self.document(81), self.document(82, mime: "video/webm"), self.emptyDocument(80)], hash: 40)),
                .value(self.found([self.document(83, customEmoji: true), self.document(83, customEmoji: true), self.emptyDocument(84)], hash: 41)),
                .value(self.unchanged()),
                .error("EXPLICIT_EMOJI_FIXTURE")
            ])
            let sticker = _internal_searchStickers(account: account, query: "animal", emoticon: ["🐱"], inputLanguageCode: "en", scope: [.remote])
            let emoji = _internal_searchEmoji(account: account, query: "animal", emoticon: ["🐱"], inputLanguageCode: "en", scope: [.remote])
            XCTAssertEqual(try self.first(sticker |> filter { $0.isFinalResult }).items.map(\.file.fileId.id), [82, 81])
            XCTAssertEqual(try self.first(emoji |> filter { $0.isFinalResult }).items.map(\.file.fileId.id), [83])
            XCTAssertEqual(try self.first(sticker |> filter { $0.isFinalResult }).items.map(\.file.fileId.id), [82, 81, 82, 81])
            XCTAssertEqual(try self.first(emoji |> filter { $0.isFinalResult }).items.map(\.file.fileId.id), [83])
            XCTAssertEqual(try self.cache(account, key: "animal")?.hash, 40)
            XCTAssertEqual(try self.cache(account, key: "animal", emoji: true)?.hash, 41)
            let expected: [Data] = [
                self.search("animal", emoticon: "🐱"),
                self.search("animal", emoji: true, emoticon: "🐱"),
                self.search("animal", emoticon: "🐱", hash: 40),
                self.search("animal", emoji: true, emoticon: "🐱", hash: 41)
            ]
            XCTAssertEqual(engine.payloads("messages.searchStickers"), expected)
        }
    }

    private func string(_ value: String) -> Data {
        let bytes = Data(value.utf8)
        var result = Data([UInt8(bytes.count)])
        result.append(bytes)
        result.append(Data(count: (4 - result.count % 4) % 4))
        return result
    }

    private func search(_ query: String, emoji: Bool = false, emoticon: String = "", offset: UInt32 = 0, hash: Int64 = 0) -> Data {
        var payload = wireWords(0x29b1c66a, emoji ? 1 : 0)
        payload += self.string(query)
        payload += self.string(emoticon)
        payload += wireVector([self.string("en")])
        payload += wireWords(offset, 128)
        payload += wireLong(hash)
        return payload
    }

    private func document(_ id: Int64, mime: String = "image/webp", customEmoji: Bool = false, premium: Bool = false) -> Data {
        var payload = wireWords(0x8fd4c4d8, premium ? 2 : 0)
        payload += wireLong(id)
        payload += wireLong(id + 1000)
        payload += Data([2, 3, 7, 0])
        payload += wireWords(7200)
        payload += self.string(mime)
        payload += wireLong(150)
        if premium {
            let size = wireWords(0xde33b094, 0) + self.string("f") + wireWords(128, 128, 6144)
            payload += wireVector([size])
        }
        payload += wireWords(2)
        let attribute = wireWords(customEmoji ? 0xfd149899 : 0x6319d612, 0) + self.string("🙂") + wireWords(0xffb62b95)
        payload += wireVector([attribute])
        return payload
    }

    private func emptyDocument(_ id: Int64) -> Data {
        return wireWords(0x36f8c871) + wireLong(id)
    }

    private func pack(_ id: Int64, title: String) -> Data {
        var payload = wireWords(0x2dd14edc, 0)
        payload += wireLong(id)
        payload += wireLong(id + 1000)
        payload += self.string(title)
        payload += self.string("fixture_\(id)")
        payload += wireWords(4, 1)
        return payload
    }

    private func found(_ documents: [Data], hash: Int64, next: UInt32? = nil) -> Data {
        var payload = wireWords(0x82c9e290, next == nil ? 0 : 1)
        if let next {
            payload += wireWords(next)
        }
        payload += wireLong(hash)
        payload += wireVector(documents)
        return payload
    }

    private func unchanged(next: UInt32? = nil) -> Data {
        if let next {
            return wireWords(0x6010c534, 1, next)
        }
        return wireWords(0x6010c534, 0)
    }

    private func localFile(_ id: Int64, mime: String = "application/x-local-sticker", stickerText: String? = nil) -> TelegramMediaFile {
        let attributes: [TelegramMediaFileAttribute] = stickerText.map { [.Sticker(displayText: $0, packReference: nil, maskData: nil)] } ?? []
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
            resource: CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: 5, size: 15, fileReference: nil, fileName: nil),
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime,
            size: 15, attributes: attributes, alternativeRepresentations: [])
    }

    private func install(_ account: Account, namespace: ItemCollectionId.Namespace, id: Int64, items: [StickerPackItem]) throws {
        let collectionId = ItemCollectionId(namespace: namespace, id: id)
        let info = StickerPackCollectionInfo(id: collectionId, flags: [], accessHash: 0, title: "Installed", shortName: "installed", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: Int32(items.count))
        _ = try self.first(account.postbox.transaction { transaction in
            transaction.replaceItemCollections(namespace: namespace, itemCollections: [(collectionId, info, items)])
        })
    }

    private func cache(_ account: Account, key: String, emoji: Bool = false) throws -> CachedStickerQueryResult? {
        let collection = emoji ? Namespaces.CachedItemCollection.cachedEmojiQueryResults : Namespaces.CachedItemCollection.cachedStickerQueryResults
        let id = ItemCacheEntryId(collectionId: collection, key: CachedStickerQueryResult.cacheKey(key))
        return try self.first(account.postbox.transaction { transaction in
            transaction.retrieveItemCacheEntry(id: id)?.get(CachedStickerQueryResult.self)
        })
    }

    private func setCache(_ account: Account, key: String, items: [TelegramMediaFile], hash: Int64, timestamp: Int32) throws {
        let id = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStickerQueryResults, key: CachedStickerQueryResult.cacheKey(key))
        let entry = try XCTUnwrap(CodableEntry(CachedStickerQueryResult(items: items, hash: hash, timestamp: timestamp)))
        _ = try self.first(account.postbox.transaction { transaction in
            transaction.putItemCacheEntry(id: id, entry: entry)
        })
    }
}
