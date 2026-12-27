import XCTest
import Postbox
@testable import TelegramCore

final class EntityModelTests: XCTestCase {
    private typealias Entity = MessageTextEntity
    private typealias Kind = MessageTextEntityType

    func testEntityTagsAndPayloadsInBothCodecs() throws {
        let cases: [(Int32, Kind, [String: Any])] = [
            (0, .Unknown, [:]), (1, .Mention, [:]), (2, .Hashtag, [:]), (3, .BotCommand, [:]),
            (4, .Url, [:]), (5, .Email, [:]), (6, .Bold, [:]), (7, .Italic, [:]), (8, .Code, [:]),
            (9, .Pre(language: nil), [:]), (9, .Pre(language: "rust"), ["language": "rust"]),
            (10, .TextUrl(url: "https://t.me"), ["url": "https://t.me"]),
            (11, .TextMention(peerId: PeerId(71)), ["peerId": 71]),
            (12, .PhoneNumber, [:]), (13, .Strikethrough, [:]),
            (14, .BlockQuote(isCollapsed: true), ["cl": true]),
            (14, .BlockQuote(isCollapsed: false), ["cl": false]),
            (15, .Underline, [:]), (16, .BankCard, [:]), (17, .Spoiler, [:]),
            (18, .CustomEmoji(stickerPack: nil, fileId: 9007199254740993), ["f": 9007199254740993]),
            (18, .CustomEmoji(stickerPack: .name("set"), fileId: 91), ["s": ["r": 1, "n": "set"], "f": 91]),
            (19, .FormattedDate(format: nil, date: -8), ["date": -8]),
            (19, .FormattedDate(format: .relative, date: 123), ["date": 123, "format": 1]),
            (20, .TonAddress, [:]), (.max, .Custom(type: -44), ["type": -44])
        ]
        for (tag, kind, payload) in cases {
            let entity = Entity(range: 2..<9, type: kind)
            var fields: [String: Any] = ["start": 2, "end": 9, "_rawValue": tag]
            fields.merge(payload) { _, value in value }
            let data = try JSONSerialization.data(withJSONObject: fields, options: .sortedKeys)
            XCTAssertEqual(try JSONDecoder().decode(Entity.self, from: data), entity)
            let encoded = try JSONEncoder().encode(entity)
            let object = try JSONSerialization.jsonObject(with: encoded)
            XCTAssertEqual(try JSONSerialization.data(withJSONObject: object, options: .sortedKeys), data)

            let storage = PostboxEncoder()
            entity.encode(storage)
            let bytes = storage.makeData()
            let reader = PostboxDecoder(buffer: MemoryBuffer(data: bytes))
            XCTAssertEqual(reader.decodeOptionalInt32ForKey("start"), 2)
            XCTAssertEqual(reader.decodeOptionalInt32ForKey("end"), 9)
            XCTAssertEqual(reader.decodeOptionalInt32ForKey("_rawValue"), tag)
            XCTAssertEqual(Entity(decoder: PostboxDecoder(buffer: MemoryBuffer(data: bytes))), entity)
        }
    }

    func testPostboxReadsStoredDateFieldsAndWritesCanonicalFlags() {
        let storage = PostboxEncoder()
        storage.encodeInt32(19, forKey: "_rawValue")
        storage.encodeInt32(62, forKey: "format")
        storage.encodeInt32(123, forKey: "date")
        storage.encodeInt32(2, forKey: "start")
        storage.encodeInt32(5, forKey: "end")
        let decoded = Entity(decoder: PostboxDecoder(buffer: storage.makeReadBufferAndReset()))
        let format = Kind.DateTimeFormat.full(timeFormat: .short, dateFormat: .short, dayOfWeek: true)
        XCTAssertEqual(decoded, Entity(range: 2..<5, type: .FormattedDate(format: format, date: 123)))
        let output = PostboxEncoder()
        decoded.encode(output)
        let fields = PostboxDecoder(buffer: output.makeReadBufferAndReset())
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("format"), 42)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("date"), 123)
    }

    func testCodableDefaultsUnknownTagsAndClampsReversedRanges() throws {
        let cases: [(String, Entity)] = [
            (#"{}"#, Entity(range: 0..<0, type: .Unknown)),
            (#"{"start":8,"end":2,"_rawValue":99}"#, Entity(range: 8..<8, type: .Unknown)),
            (#"{"start":4,"end":"5","_rawValue":14}"#, Entity(range: 4..<4, type: .BlockQuote(isCollapsed: false))),
            (#"{"start":-3,"end":1,"_rawValue":10}"#, Entity(range: -3..<1, type: .TextUrl(url: ""))),
            (#"{"_rawValue":11}"#, Entity(range: 0..<0, type: .TextMention(peerId: PeerId(0)))),
            (#"{"_rawValue":2147483647}"#, Entity(range: 0..<0, type: .Custom(type: 0)))
        ]
        for (json, expected) in cases {
            let decoded = try JSONDecoder().decode(Entity.self, from: Data(json.utf8))
            XCTAssertEqual(decoded, expected)
        }
    }

    func testMissingEmojiAndDatePayloadsFailJSONButDefaultInPostbox() {
        let cases: [(Int32, Kind)] = [
            (18, .CustomEmoji(stickerPack: nil, fileId: 0)),
            (19, .FormattedDate(format: nil, date: 0))
        ]
        for (tag, expected) in cases {
            let data = Data("{\"_rawValue\":\(tag)}".utf8)
            XCTAssertThrowsError(try JSONDecoder().decode(Entity.self, from: data))
            let storage = PostboxEncoder()
            storage.encodeInt32(tag, forKey: "_rawValue")
            let decoded = Entity(decoder: PostboxDecoder(buffer: storage.makeReadBufferAndReset()))
            XCTAssertEqual(decoded, Entity(range: 0..<0, type: expected))
        }
    }

    func testDateFlagsPreferRelativeThenShortAndDiscardUnknownBits() {
        let cases: [(Int32, Kind.DateTimeFormat, Int32)] = [
            (0, .full(timeFormat: nil, dateFormat: nil, dayOfWeek: false), 0),
            (63, .relative, 1),
            (62, .full(timeFormat: .short, dateFormat: .short, dayOfWeek: true), 42),
            (20, .full(timeFormat: .long, dateFormat: .long, dayOfWeek: false), 20),
            (98, .full(timeFormat: .short, dateFormat: nil, dayOfWeek: true), 34),
            (16, .full(timeFormat: nil, dateFormat: .long, dayOfWeek: false), 16)
        ]
        for (bits, expected, canonical) in cases {
            let format = Kind.DateTimeFormat(rawValue: bits)
            XCTAssertEqual(format, expected)
            XCTAssertEqual(format.rawValue, canonical)
        }
    }

    func testClippingPreservesInputOrderAndExcludesTouchingEndpoints() {
        let entities = [
            Entity(range: 8..<15, type: .Italic), Entity(range: 0..<4, type: .Bold),
            Entity(range: 1..<20, type: .TextUrl(url: "link")), Entity(range: 2..<7, type: .Code),
            Entity(range: 10..<12, type: .Mention)
        ]
        let result = messageTextEntitiesInRange(entities: entities, range: NSRange(location: 4, length: 6), onlyQuoteable: false)
        XCTAssertEqual(result, [
            Entity(range: 4..<6, type: .Italic), Entity(range: 0..<6, type: .TextUrl(url: "link")),
            Entity(range: 0..<3, type: .Code)
        ])
    }

    func testQuotingKeepsOnlySupportedFormattingAndCustomEmoji() {
        let emoji = Kind.CustomEmoji(stickerPack: nil, fileId: 42)
        let types: [Kind] = [
            .Unknown, .Mention, .Hashtag, .BotCommand, .Url, .Email, .Bold, .Italic, .Code,
            .Pre(language: "swift"), .TextUrl(url: "link"), .TextMention(peerId: PeerId(1)),
            .PhoneNumber, .Strikethrough, .BlockQuote(isCollapsed: false), .Underline, .BankCard,
            .Spoiler, emoji, .FormattedDate(format: nil, date: 3), .TonAddress, .Custom(type: 8)
        ]
        let entities = types.map { Entity(range: 2..<6, type: $0) }
        let result = messageTextEntitiesInRange(entities: entities, range: NSRange(location: 3, length: 2), onlyQuoteable: true)
        let supported: [Kind] = [.Bold, .Italic, .Strikethrough, .Underline, .Spoiler, emoji]
        XCTAssertEqual(result, supported.map { Entity(range: 0..<2, type: $0) })
    }

    func testTrimmingAndTruncationUseUTF16Offsets() {
        let entities = [
            Entity(range: 0..<9, type: .Bold),
            Entity(range: 2..<4, type: .CustomEmoji(stickerPack: nil, fileId: 80)),
            Entity(range: 4..<7, type: .Code)
        ]
        let result = trimStringWithEntities(string: " \n🚀abc \n", entities: entities, maxLength: 3)
        XCTAssertEqual(result.string, "🚀a")
        XCTAssertEqual(result.entities, [
            Entity(range: 0..<3, type: .Bold),
            Entity(range: 0..<2, type: .CustomEmoji(stickerPack: nil, fileId: 80)),
            Entity(range: 2..<3, type: .Code)
        ])
    }

    func testAttributePreservesMentionOrderAndDeduplicatesEmojiReferences() {
        let mention = Entity(range: 0..<2, type: .TextMention(peerId: PeerId(3)))
        let emoji = Entity(range: 2..<4, type: .CustomEmoji(stickerPack: nil, fileId: 90))
        let other = Entity(range: 4..<5, type: .TextMention(peerId: PeerId(7)))
        let attribute = TextEntitiesMessageAttribute(entities: [mention, emoji, other, emoji, mention])
        let storage = PostboxEncoder()
        attribute.encode(storage)
        let decoded = TextEntitiesMessageAttribute(decoder: PostboxDecoder(buffer: storage.makeReadBufferAndReset()))
        XCTAssertEqual(decoded.entities, [mention, emoji, other, emoji, mention])
        XCTAssertEqual(decoded.associatedPeerIds, [PeerId(3), PeerId(7), PeerId(3)])
        XCTAssertEqual(decoded.associatedMediaIds, [MediaId(namespace: 5, id: 90)])
        XCTAssertEqual(mention.associatedPeerIds, [PeerId(3)])
        XCTAssertTrue(emoji.associatedPeerIds.isEmpty)
    }
}
