import Foundation
import XCTest
@testable import TelegramCore

final class EngineMediaReadsTests: XCTestCase {
    func testSearchReusesUnchangedMessagesAcrossMergedPages() {
        let peer = SparseFixtures.channelId
        let newest = SparseFixtures.message(peer, 3, timestamp: 300)
        let oldest = SparseFixtures.message(peer, 1, timestamp: 100)
        let middle = SparseFixtures.message(peer, 2, timestamp: 200)
        let first = EngineSearchMessagesResult(SearchMessagesResult(messages: [newest, oldest], readStates: [:], threadInfo: [:], totalCount: 3, completed: false), previous: [])
        let next = EngineSearchMessagesResult(SearchMessagesResult(messages: [newest, middle, oldest], readStates: [:], threadInfo: [:], totalCount: 3, completed: true), previous: first.messages)
        XCTAssertEqual(next.messages.map { $0.id.id }, [3, 2, 1])
        XCTAssertTrue(next.messages[0] === first.messages[0])
        XCTAssertTrue(next.messages[2] === first.messages[1])
        XCTAssertTrue(next.completed)
        let changed = EngineSearchMessagesResult(SearchMessagesResult(messages: [newest.withUpdatedText("edited")], readStates: [:], threadInfo: [:], totalCount: 1, completed: true), previous: next.messages)
        XCTAssertEqual(changed.messages.map { $0.text }, ["edited"])
    }

    func testStickerKeysDropOnlyEmojiPresentationSelectors() {
        XCTAssertEqual(localStickerKey("❤\u{fe0f}"), "❤")
        XCTAssertEqual(localStickerKey("👍🏽"), "👍🏽")
        XCTAssertEqual(localStickerKey("👩‍💻"), "👩‍💻")
    }

    func testCachedStickerSliceKeepsAllKeysAndDecodesOnlyRequestedItems() throws {
        func item(_ id: Int64, _ key: String) -> StickerPackItem {
            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [], alternativeRepresentations: [])
            return StickerPackItem(index: EngineItemCollectionItemIndex(index: Int32(id), id: id), file: file, indexKeys: [EngineMemoryBuffer(data: Data(key.utf8))])
        }
        let id = EngineItemCollectionId(namespace: Namespaces.ItemCollection.CloudAnimatedEmoji, id: 0)
        let info = StickerPackCollectionInfo(id: id, flags: [], accessHash: 0, title: "Test", shortName: "test", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 7, count: 2)
        let items = [item(1, "❤\u{fe0f}"), item(2, "👍🏽")]
        let entry = try XCTUnwrap(EngineCodableEntry(CachedStickerPack(info: info, items: items, hash: 7)))
        let slice = try XCTUnwrap(localCachedStickerSlice(entry: entry, keys: ["❤"]))
        XCTAssertEqual(slice.keys, ["❤", "👍🏽"])
        XCTAssertEqual(slice.hash, 7)
        XCTAssertEqual(slice.items.mapValues { $0.file.fileId.id }, ["❤": 1])
        let missing = try XCTUnwrap(EngineCodableEntry(CachedStickerPack(info: nil, items: items, hash: 7)))
        XCTAssertNil(localCachedStickerSlice(entry: missing, keys: ["❤"]))
    }
}
