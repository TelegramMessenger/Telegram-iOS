import Foundation
import XCTest
import Postbox
@testable import TelegramCore

final class RecentMediaTests: XCTestCase {
    private func mediaFile(_ id: Int64, name: String) -> TelegramMediaFile {
        TelegramMediaFile(
            fileId: MediaId(namespace: 5, id: id), partialReference: nil,
            resource: LocalFileMediaResource(fileId: id), previewRepresentations: [],
            videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 24,
            attributes: [.FileName(fileName: name)], alternativeRepresentations: []
        )
    }

    private func postboxDecoder(_ bytes: Data) -> PostboxDecoder {
        PostboxDecoder(buffer: MemoryBuffer(data: bytes))
    }

    func testMediaAndCustomEmojiKeysUseTheirPersistedByteLayout() {
        let mediaId = MediaId(namespace: 5, id: 0x0102_0304_0506_0708)
        let mediaBytes = Data([0x05, 0, 0, 0, 0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01])
        let taggedBytes = Data([0, 0x05, 0, 0, 0, 0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01])
        XCTAssertEqual(RecentMediaItemId(mediaId).rawValue.makeData(), mediaBytes)
        XCTAssertEqual(RecentMediaItemId(MemoryBuffer(data: mediaBytes)).mediaId, mediaId)
        XCTAssertEqual(RecentEmojiItemId(mediaId).rawValue.makeData(), taggedBytes)
        guard case let .media(decodedEmojiId) = RecentEmojiItemId(MemoryBuffer(data: taggedBytes)).id else {
            return XCTFail("Expected a custom emoji media identifier")
        }
        XCTAssertEqual(decodedEmojiId, mediaId)
        XCTAssertEqual(RecentReactionItemId(mediaId).rawValue.makeData(), taggedBytes)
        XCTAssertEqual(RecentReactionItemId(MemoryBuffer(data: taggedBytes)).id, .custom(mediaId))
        let giftBytes = Data([0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01])
        XCTAssertEqual(RecentStarGiftItemId(0x0102_0304_0506_0708).rawValue.makeData(), giftBytes)
        XCTAssertEqual(RecentStarGiftItemId(MemoryBuffer(data: giftBytes)).id, 0x0102_0304_0506_0708)
    }

    func testTextKeysCountUTF8BytesAndStarsUsesItsOwnMarker() {
        let textBytes = Data([1, 6, 0, 0xc3, 0xa9, 0xf0, 0x9f, 0x94, 0xa5])
        XCTAssertEqual(RecentEmojiItemId("é🔥").rawValue.makeData(), textBytes)
        guard case let .text(text) = RecentEmojiItemId(MemoryBuffer(data: textBytes)).id else {
            return XCTFail("Expected text emoji")
        }
        XCTAssertEqual(text, "é🔥")
        XCTAssertEqual(RecentReactionItemId("é🔥").rawValue.makeData(), textBytes)
        XCTAssertEqual(RecentReactionItemId(MemoryBuffer(data: textBytes)).id, .builtin("é🔥"))
        XCTAssertEqual(RecentReactionItemId(.stars).rawValue.makeData(), Data([2]))
        XCTAssertEqual(RecentReactionItemId(MemoryBuffer(data: Data([2]))).id, .stars)
        let invalidUTF8 = MemoryBuffer(data: Data([1, 1, 0, 0xff]))
        guard case let .text(fallback) = RecentEmojiItemId(invalidUTF8).id else {
            return XCTFail("Expected the text fallback")
        }
        XCTAssertEqual(fallback, ".")
        XCTAssertEqual(RecentReactionItemId(invalidUTF8).id, .builtin("."))
    }

    func testLegacyRecentFileDecodesFromPostboxAndReencodesAsFlatBuffers() throws {
        initializeAccountManagement()
        let legacy = PostboxEncoder()
        legacy.encodeObject(mediaFile(51, name: "saved.webp"), forKey: "m")
        legacy.encodeString("unused", forKey: "s")
        legacy.encodeInt64(8, forKey: "star")
        let oldBytes = legacy.makeData()
        let decoder = AdaptedPostboxDecoder()
        let item = try decoder.decode(RecentMediaItem.self, from: oldBytes)
        let custom = try decoder.decode(RecentReactionItem.self, from: oldBytes)
        let emoji = try decoder.decode(RecentEmojiItem.self, from: oldBytes)
        XCTAssertEqual(item.media.fileId, MediaId(namespace: 5, id: 51))
        XCTAssertEqual(item.media.fileName, "saved.webp")
        XCTAssertEqual(custom.id.id, .custom(MediaId(namespace: 5, id: 51)))
        guard case let .file(emojiFile) = emoji.content else {
            return XCTFail("Expected the legacy emoji file")
        }
        XCTAssertEqual(emojiFile.fileName, "saved.webp")

        let encoder = AdaptedPostboxEncoder()
        let migrated = try encoder.encode(item)
        let mediaPayload = try XCTUnwrap(postboxDecoder(migrated).decodeDataForKey("md"))
        XCTAssertFalse(mediaPayload.isEmpty)
        XCTAssertNil(postboxDecoder(migrated).decodeObjectForKey("m"))
        let reread = try decoder.decode(RecentMediaItem.self, from: migrated)
        XCTAssertEqual(reread.media._parse().size, 24)
        XCTAssertEqual(reread, item)
        XCTAssertEqual(postboxDecoder(try encoder.encode(reread)).decodeDataForKey("md"), mediaPayload)

        let migratedReaction = try encoder.encode(custom)
        XCTAssertEqual(postboxDecoder(migratedReaction).decodeDataForKey("md"), mediaPayload)
        let rereadReaction = try decoder.decode(RecentReactionItem.self, from: migratedReaction)
        XCTAssertEqual(rereadReaction, custom)
        XCTAssertEqual(postboxDecoder(try encoder.encode(rereadReaction)).decodeDataForKey("md"), mediaPayload)
        let emojiRecord = postboxDecoder(try encoder.encode(emoji))
        XCTAssertEqual((emojiRecord.decodeObjectForKey("m") as? TelegramMediaFile)?.fileName, "saved.webp")
        XCTAssertNil(emojiRecord.decodeOptionalStringForKey("s"))
    }

    func testModernFlatBufferTakesPrecedenceOverLegacyReactionKeys() throws {
        initializeAccountManagement()
        let file = mediaFile(9_007_199_254_740_993, name: "current.webp")
        let encoder = AdaptedPostboxEncoder()
        let modern = try encoder.encode(RecentMediaItem(file))
        let payload = try XCTUnwrap(postboxDecoder(modern).decodeDataForKey("md"))
        let mixed = PostboxEncoder()
        mixed.encodeData(payload, forKey: "md")
        mixed.encodeObject(mediaFile(11, name: "legacy.webp"), forKey: "m")
        mixed.encodeInt64(17, forKey: "star")
        mixed.encodeString("👍", forKey: "s")
        let decoder = AdaptedPostboxDecoder()
        let item = try decoder.decode(RecentMediaItem.self, from: mixed.makeData())
        let reaction = try decoder.decode(RecentReactionItem.self, from: mixed.makeData())
        XCTAssertEqual(item.media.fileName, "current.webp")
        XCTAssertEqual(reaction.id.id, .custom(MediaId(namespace: 5, id: 9_007_199_254_740_993)))
        XCTAssertEqual(postboxDecoder(try encoder.encode(reaction)).decodeDataForKey("md"), payload)
        XCTAssertNotEqual(item, RecentMediaItem(mediaFile(11, name: "legacy.webp")))
    }

    func testTextEmojiBuiltinReactionAndStarsHaveDistinctRecords() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let unicode = Data(#"{"s":"é🔥"}"#.utf8)
        let emoji = try decoder.decode(RecentEmojiItem.self, from: unicode)
        let builtin = try decoder.decode(RecentReactionItem.self, from: unicode)
        XCTAssertEqual(emoji.content, .text("é🔥"))
        XCTAssertEqual(builtin.content, .builtin("é🔥"))
        XCTAssertEqual(builtin.id.id, .builtin("é🔥"))
        XCTAssertEqual(try decoder.decode([String: String].self, from: encoder.encode(emoji)), ["s": "é🔥"])
        XCTAssertEqual(try decoder.decode([String: String].self, from: encoder.encode(builtin)), ["s": "é🔥"])

        let stars = try decoder.decode(RecentReactionItem.self, from: Data(#"{"star":28,"s":"ignored"}"#.utf8))
        XCTAssertEqual(stars.content, .stars)
        XCTAssertEqual(stars.id.id, .stars)
        XCTAssertEqual(try decoder.decode([String: Int64].self, from: encoder.encode(stars)), ["star": 0])
        XCTAssertNotEqual(stars, builtin)
        XCTAssertThrowsError(try decoder.decode(RecentReactionItem.self, from: Data("{}".utf8)))
        XCTAssertThrowsError(try decoder.decode(RecentEmojiItem.self, from: Data("{}".utf8)))
    }

    func testRecentStarGiftStoresNestedGiftUnderItsOwnKey() throws {
        let literal = Data(#"{"g":{"id":9007199254740993,"giftId":270,"title":"Paper Star","number":4,"slug":"paper-star-4","ownerName":"Ada","attributes":[],"availability":{"issued":4,"total":16}}}"#.utf8)
        let decoder = JSONDecoder()
        let gift = try decoder.decode(RecentStarGiftItem.self, from: literal)
        XCTAssertEqual(gift.starGift.id, 9_007_199_254_740_993)
        XCTAssertEqual(gift.starGift.giftId, 270)
        XCTAssertEqual(gift.starGift.title, "Paper Star")
        XCTAssertEqual(gift.starGift.slug, "paper-star-4")
        XCTAssertEqual(gift.starGift.owner, .name("Ada"))
        XCTAssertEqual(gift.starGift.availability, .init(issued: 4, total: 16))
        let encoded = try JSONEncoder().encode(gift)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["g"])
        XCTAssertEqual(try decoder.decode(RecentStarGiftItem.self, from: encoded), gift)
    }

    func testDownloadKeyUsesMessageOrderAndUTF8ByteLength() {
        let id = MessageId(peerId: PeerId(8_606_843_652), namespace: 287_454_020, id: -42)
        let literal = Data([
            0xd6, 0xff, 0xff, 0xff, 0x44, 0x33, 0x22, 0x11,
            0x04, 0x03, 0x02, 0x01, 0x02, 0x00, 0x00, 0x00,
            0x05, 0x00, 0x00, 0x00, 0x64, 0x6c, 0x2f, 0xc3, 0xa9
        ])
        XCTAssertEqual(RecentDownloadItem.Id(id: id, resourceId: "dl/é").rawValue.makeData(), literal)
        XCTAssertEqual(RecentDownloadItem.Id(id: id, resourceId: "").rawValue.makeData(), Data([
            0xd6, 0xff, 0xff, 0xff, 0x44, 0x33, 0x22, 0x11,
            0x04, 0x03, 0x02, 0x01, 0x02, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x00, 0x00
        ]))
    }

    func testDownloadDefaultsToUnseenAndPreservesFieldsWhenMarkedSeen() throws {
        let bare = #""messageId":{"peerId":{"iv":8606843652},"namespace":287454020,"id":-42},"resourceId":"dl/é","timestamp":2147483647"#
        let decoder = JSONDecoder()
        let missing = try decoder.decode(RecentDownloadItem.self, from: Data(("{" + bare + "}").utf8))
        let explicitNull = try decoder.decode(RecentDownloadItem.self, from: Data(("{" + bare + #", "isSeen":null}"#).utf8))
        let seen = missing.withSeen()
        XCTAssertEqual(missing.messageId, MessageId(peerId: PeerId(8_606_843_652), namespace: 287_454_020, id: -42))
        XCTAssertEqual(missing.resourceId, "dl/é")
        XCTAssertEqual(missing.timestamp, 2_147_483_647)
        XCTAssertFalse(missing.isSeen)
        XCTAssertEqual(explicitNull, missing)
        XCTAssertTrue(seen.isSeen)
        XCTAssertEqual(seen.messageId, missing.messageId)
        XCTAssertEqual(seen.resourceId, "dl/é")
        XCTAssertEqual(seen.timestamp, 2_147_483_647)
        XCTAssertNotEqual(seen, missing)
        XCTAssertNotEqual(RecentDownloadItem(messageId: missing.messageId, resourceId: "other", timestamp: 2_147_483_647, isSeen: false), missing)
        XCTAssertNotEqual(RecentDownloadItem(messageId: missing.messageId, resourceId: "dl/é", timestamp: 1, isSeen: false), missing)
        XCTAssertNotEqual(RecentDownloadItem(messageId: MessageId(peerId: PeerId(8_606_843_652), namespace: 287_454_020, id: -41), resourceId: "dl/é", timestamp: 2_147_483_647, isSeen: false), missing)
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(seen)) as? [String: Any])
        XCTAssertEqual(Set(raw.keys), ["messageId", "resourceId", "timestamp", "isSeen"])
        XCTAssertEqual(raw["isSeen"] as? Bool, true)
        XCTAssertEqual(try decoder.decode(RecentDownloadItem.self, from: JSONEncoder().encode(seen)), seen)
    }

    func testRenderedDownloadsCompareMessageVersionAndRowValues() {
        func row(id: Int32 = 40, version: UInt32 = 2, timestamp: Int32 = 19, seen: Bool = false, resource: String = "doc", size: Int64 = 99) -> RenderedRecentDownloadItem {
            let message = Message(
                stableId: 1, stableVersion: version, id: MessageId(peerId: PeerId(81), namespace: 0, id: id),
                globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0,
                flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                author: nil, text: "", attributes: [], media: [], peers: .init(), associatedMessages: .init(),
                associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]
            )
            return RenderedRecentDownloadItem(message: message, timestamp: timestamp, isSeen: seen, resourceId: resource, size: size)
        }

        let original = row()
        XCTAssertEqual(original, row())
        XCTAssertNotEqual(original, row(id: 41))
        XCTAssertNotEqual(original, row(version: 3))
        XCTAssertNotEqual(original, row(timestamp: 20))
        XCTAssertNotEqual(original, row(seen: true))
        XCTAssertNotEqual(original, row(resource: "other"))
        XCTAssertNotEqual(original, row(size: 9_007_199_254_740_993))
    }
}
