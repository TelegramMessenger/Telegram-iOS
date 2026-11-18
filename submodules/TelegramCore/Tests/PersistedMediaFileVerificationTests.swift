import Foundation
import XCTest
import Postbox
import FlatBuffers
import FlatSerialization
@testable import TelegramCore

/// A serialized media file stored in Postbox (a sticker pack's item, a featured pack's top item, a recent or saved
/// sticker, a reaction's or effect's animation) is read through FlatBuffers, which release builds do not verify. One
/// such file whose attribute offset was garbage sent every chat opening into a wild read, SIGBUS, on every launch
/// (#273, bugs.telegram.org/c/68083). These files are verified on decode now: a malformed one becomes a blank
/// placeholder in a pack, is dropped from a featured pack's top items, and fails the record's decoding elsewhere.
final class PersistedMediaFileVerificationTests: XCTestCase {
    private static let logger: Logger = {
        let path = NSTemporaryDirectory() + "persisted-media-file-verification-logs"
        let logger = Logger(rootPath: path, basePath: path)
        logger.logToFile = false
        logger.logToConsole = false
        return logger
    }()

    override func setUp() {
        super.setUp()
        // A malformed file is logged.
        Logger.setSharedLogger(PersistedMediaFileVerificationTests.logger)
    }

    private func emojiFile(id: Int64) -> TelegramMediaFile {
        return TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id),
            partialReference: nil,
            resource: CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: 1, size: 3000, fileReference: Data(repeating: 7, count: 40), fileName: nil),
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: Data(repeating: 1, count: 300),
            mimeType: "application/x-tgsticker",
            size: 3000,
            attributes: [
                .ImageSize(size: PixelDimensions(width: 100, height: 100)),
                .CustomEmoji(isPremium: true, isSingleColor: true, alt: "✅", packReference: .id(id: 42, accessHash: 43))
            ],
            alternativeRepresentations: []
        )
    }

    private func serialized(_ file: TelegramMediaFile) -> Data {
        var builder = FlatBufferBuilder(initialSize: 1024)
        let value = file.encodeToFlatBuffers(builder: &builder)
        builder.finish(offset: value)
        return builder.data
    }

    /// The crash's shape: the root table and the attribute count are intact, the second attribute's offset points
    /// 1.36 GB past the buffer (the report's table position, 0x5100d0a8).
    private func malformed(_ data: Data) -> Data {
        var bytes = [UInt8](data)
        func u32(_ position: Int) -> Int {
            return Int(UInt32(bytes[position]) | UInt32(bytes[position + 1]) << 8 | UInt32(bytes[position + 2]) << 16 | UInt32(bytes[position + 3]) << 24)
        }
        let root = u32(0)
        let vtable = root - Int(Int32(bitPattern: UInt32(u32(root))))
        let attributesFieldOffset = Int(UInt16(bytes[vtable + 4 + 2 * 9]) | UInt16(bytes[vtable + 4 + 2 * 9 + 1]) << 8)
        let attributesReference = root + attributesFieldOffset
        let attributes = attributesReference + u32(attributesReference)
        precondition(u32(attributes) == 2)
        let secondElement = attributes + 4 + 4
        let value = UInt32(0x5100d0a8 - secondElement)
        for i in 0 ..< 4 {
            bytes[secondElement + i] = UInt8((value >> (8 * UInt32(i))) & 0xff)
        }
        return Data(bytes)
    }

    /// `record` with the serialized `file` inside it replaced by its malformed copy; records keep the bytes verbatim.
    private func record(_ record: Data, withMalformed file: TelegramMediaFile) throws -> Data {
        let original = self.serialized(file)
        let range = try XCTUnwrap(record.range(of: original))
        var result = record
        result.replaceSubrange(range, with: self.malformed(original))
        return result
    }

    private func encoded(_ item: StickerPackItem) -> Data {
        let encoder = PostboxEncoder()
        item.encode(encoder)
        return encoder.makeData()
    }

    func testMalformedBytesAreTheCrashShape() {
        let data = self.malformed(self.serialized(self.emojiFile(id: 7)))
        var byteBuffer = ByteBuffer(data: data)
        XCTAssertThrowsError(try getCheckedRoot(byteBuffer: &byteBuffer) as TelegramCore_TelegramMediaFile)
    }

    func testStickerPackItemKeepsAValidFile() {
        let data = self.encoded(StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: 7), file: self.emojiFile(id: 7), indexKeys: []))
        let item = StickerPackItem(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))
        XCTAssertEqual(item.file.fileId, MediaId(namespace: Namespaces.Media.CloudFile, id: 7))
        XCTAssertNotNil(item.file._wrapped)
        XCTAssertTrue(item.file.isCustomTemplateEmoji)
    }

    func testStickerPackItemWithMalformedFileDecodesAsPlaceholder() throws {
        let file = self.emojiFile(id: 7)
        let indexKeys = [MemoryBuffer(data: "✅".data(using: .utf8)!)]
        let data = try self.record(self.encoded(StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: 7), file: file, indexKeys: indexKeys)), withMalformed: file)
        let item = StickerPackItem(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))
        XCTAssertEqual(item.index, ItemCollectionItemIndex(index: 0, id: 7))
        XCTAssertEqual(item.file.fileId, MediaId(namespace: Namespaces.Media.LocalFile, id: 7))
        XCTAssertFalse(item.file.isCustomTemplateEmoji)
        XCTAssertFalse(item.file.isCustomEmoji)
        // It keeps its stored keys (Postbox removes their index entries by them), and sticker search skips it.
        XCTAssertEqual(item.indexKeys, indexKeys)
        XCTAssertTrue(item.hasMalformedFilePlaceholder)
        XCTAssertFalse(StickerPackItem(decoder: PostboxDecoder(buffer: MemoryBuffer(data: self.encoded(StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: 7), file: file, indexKeys: indexKeys))))).hasMalformedFilePlaceholder)
        // Decoding the same record again gives an equal item, so views holding it do not change on every update.
        XCTAssertEqual(item, StickerPackItem(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data))))

        // The placeholder is written back as a valid file.
        let reread = StickerPackItem(decoder: PostboxDecoder(buffer: MemoryBuffer(data: self.encoded(item))))
        XCTAssertEqual(reread.file.fileId, MediaId(namespace: Namespaces.Media.LocalFile, id: 7))
        XCTAssertNotNil(reread.file._wrapped)
    }

    func testStickerPackItemFromMalformedSerializedFileIsNil() {
        let data = self.malformed(self.serialized(self.emojiFile(id: 7)))
        XCTAssertNil(StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: 7), serializedFile: data, indexKeys: []))
        XCTAssertNotNil(StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: 7), serializedFile: self.serialized(self.emojiFile(id: 7)), indexKeys: []))
    }

    func testFeaturedStickerPackDropsAMalformedTopItem() throws {
        let info = StickerPackCollectionInfo(
            id: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudEmojiPacks, id: 1),
            flags: [.isEmoji],
            accessHash: 1,
            title: "Pack",
            shortName: "pack",
            thumbnail: nil,
            thumbnailFileId: nil,
            immediateThumbnailData: nil,
            hash: 0,
            count: 2
        )
        let items = [7, 8].map { id in
            StickerPackItem(index: ItemCollectionItemIndex(index: Int32(id), id: Int64(id)), file: self.emojiFile(id: Int64(id)), indexKeys: [])
        }
        let entry = try XCTUnwrap(CodableEntry(FeaturedStickerPackItem(info: StickerPackCollectionInfo.Accessor(info), topItems: items, unread: true)))

        let valid = try XCTUnwrap(CodableEntry(data: entry.data).get(FeaturedStickerPackItem.self))
        XCTAssertEqual(valid.topItems.map(\.file.fileId.id), [7, 8])

        let malformed = try XCTUnwrap(CodableEntry(data: self.record(entry.data, withMalformed: self.emojiFile(id: 8))).get(FeaturedStickerPackItem.self))
        XCTAssertEqual(malformed.topItems.map(\.file.fileId.id), [7])
        XCTAssertEqual(malformed.info.id, info.id)
        XCTAssertTrue(malformed.unread)
    }

    func testRecentMediaItemWithMalformedFileFailsToDecode() throws {
        let file = self.emojiFile(id: 7)
        let entry = try XCTUnwrap(CodableEntry(RecentMediaItem(file)))
        let decoded = try XCTUnwrap(CodableEntry(data: entry.data).get(RecentMediaItem.self))
        XCTAssertEqual(decoded.media.fileId.id, 7)
        // A decoded item writes its serialized file back unchanged.
        XCTAssertEqual(try XCTUnwrap(CodableEntry(decoded)).data, entry.data)
        XCTAssertNil(CodableEntry(data: try self.record(entry.data, withMalformed: file)).get(RecentMediaItem.self))
    }

    func testSavedStickerItemWithMalformedFileFailsToDecode() throws {
        let file = self.emojiFile(id: 7)
        let entry = try XCTUnwrap(CodableEntry(SavedStickerItem(file: file, stringRepresentations: ["✅"])))
        XCTAssertEqual(CodableEntry(data: entry.data).get(SavedStickerItem.self)?.file.fileId.id, 7)
        XCTAssertNil(CodableEntry(data: try self.record(entry.data, withMalformed: file)).get(SavedStickerItem.self))
    }

    func testRecentReactionItemWithMalformedFileFailsToDecode() throws {
        let file = self.emojiFile(id: 7)
        let entry = try XCTUnwrap(CodableEntry(RecentReactionItem(.custom(TelegramMediaFile.Accessor(file)))))
        XCTAssertNotNil(CodableEntry(data: entry.data).get(RecentReactionItem.self))
        XCTAssertNil(CodableEntry(data: try self.record(entry.data, withMalformed: file)).get(RecentReactionItem.self))
    }

    func testAvailableReactionsWithMalformedFileFailToDecode() throws {
        let reaction = AvailableReactions.Reaction(
            isEnabled: true,
            isPremium: false,
            value: .builtin("👍"),
            title: "Like",
            staticIcon: self.emojiFile(id: 1),
            appearAnimation: self.emojiFile(id: 2),
            selectAnimation: self.emojiFile(id: 3),
            activateAnimation: self.emojiFile(id: 4),
            effectAnimation: self.emojiFile(id: 5),
            aroundAnimation: self.emojiFile(id: 6),
            centerAnimation: self.emojiFile(id: 7)
        )
        let entry = try XCTUnwrap(CodableEntry(AvailableReactions(hash: 1, reactions: [reaction])))
        XCTAssertNotNil(CodableEntry(data: entry.data).get(AvailableReactions.self))
        for id in 1 ... 7 {
            // A failed decode leaves no cached reactions, whose hash 0 makes the next sync fetch them all again.
            XCTAssertNil(CodableEntry(data: try self.record(entry.data, withMalformed: self.emojiFile(id: Int64(id)))).get(AvailableReactions.self), "file \(id)")
        }
    }

    func testAvailableMessageEffectsWithMalformedFileFailToDecode() throws {
        let effect = AvailableMessageEffects.MessageEffect(
            id: 1,
            isPremium: false,
            emoticon: "🔥",
            staticIcon: TelegramMediaFile.Accessor(self.emojiFile(id: 1)),
            effectSticker: TelegramMediaFile.Accessor(self.emojiFile(id: 2)),
            effectAnimation: TelegramMediaFile.Accessor(self.emojiFile(id: 3))
        )
        let entry = try XCTUnwrap(CodableEntry(AvailableMessageEffects(hash: 1, messageEffects: [effect])))
        XCTAssertNotNil(CodableEntry(data: entry.data).get(AvailableMessageEffects.self))
        for id in 1 ... 3 {
            XCTAssertNil(CodableEntry(data: try self.record(entry.data, withMalformed: self.emojiFile(id: Int64(id)))).get(AvailableMessageEffects.self), "file \(id)")
        }
    }
}
