import XCTest
import Postbox
@testable import TelegramCore

final class InputModelContracts: XCTestCase {
    private typealias Content = ChatInputContent
    private typealias Block = ChatInputBlock
    private typealias Run = ChatInputRun
    private typealias Inline = ChatInputInlineEntity

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    private func object<T: Encodable>(_ value: T) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    private func stored<T: Codable>(_ value: T) throws -> T {
        let data = try AdaptedPostboxEncoder().encode(value)
        return try AdaptedPostboxDecoder().decode(T.self, from: data)
    }

    private func paragraph(_ text: String) -> Block {
        .paragraph(.init(runs: [Run(text: text)]))
    }

    private func quote(_ blocks: [Block], collapsed: Bool = false, author: [Run] = []) -> Block {
        .blockQuote(.init(content: Content(blocks: blocks), collapsed: collapsed, author: author))
    }

    private func position(_ index: Int, _ offset: Int) -> ChatInputPosition {
        ChatInputPosition(path: [.init(blockIndex: index)], offset: offset)
    }

    private var button: ChatInputButton {
        ChatInputButton(label: [Run(text: "Go")], action: .url("https://t.me"), color: .danger, isLink: true)
    }

    private var file: TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: 5, id: 17), partialReference: nil,
                          resource: LocalFileMediaResource(fileId: 17), previewRepresentations: [],
                          videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4",
                          size: 200, attributes: [], alternativeRepresentations: [])
    }

    private var map: TelegramMediaMap {
        TelegramMediaMap(latitude: 21.5, longitude: -34, heading: nil, accuracyRadius: nil, venue: nil)
    }

    private var image: TelegramMediaImage {
        TelegramMediaImage(imageId: MediaId(namespace: 0, id: 99), representations: [], immediateThumbnailData: nil,
                           reference: nil, partialReference: nil, flags: [])
    }

    private var mixed: Content {
        Content(blocks: [
            .table(.init()), paragraph("A🚀"), .media(.init(items: [])),
            .code(.init(runs: [Run(text: "xy")])), .details(.init(content: .init())),
            .pullQuote(.init(runs: [Run(text: "B")], author: [Run(text: "omitted")])),
            quote([paragraph("hidden")], collapsed: true), .buttonRow(.init(buttons: [button])),
            quote([paragraph("D"), paragraph("E")])
        ])
    }

    func testFlatProjectionAndEveryUTF16Boundary() {
        let value = mixed
        XCTAssertEqual(value.plainText, "A🚀\nxy\nB\n \nD\nE")
        XCTAssertEqual(value.length, 14)
        XCTAssertEqual(value.blocks.map(value.blockIsFlatParticipating), [false, true, false, true, false, true, true, false, true])
        let expected = [
            position(1, 0), position(1, 1), position(1, 2), position(1, 3),
            position(3, 0), position(3, 1), position(3, 2), position(5, 0), position(5, 1),
            position(6, 0), position(6, 1), position(8, 0), position(8, 1), position(8, 2), position(8, 3)
        ]
        for (offset, point) in expected.enumerated() {
            XCTAssertEqual(value.position(forFlatOffset: offset), point)
            XCTAssertEqual(value.flatOffset(for: point), offset)
        }
    }

    func testClampingAndNestedOrHiddenPositions() {
        let value = mixed
        XCTAssertEqual(value.position(forFlatOffset: -9), position(1, 0))
        XCTAssertEqual(value.position(forFlatOffset: 99), position(8, 3))
        XCTAssertEqual(value.flatOffset(for: .init(path: [], offset: 8)), 0)
        XCTAssertEqual(value.flatOffset(for: position(-4, 3)), 0)
        XCTAssertEqual(value.flatOffset(for: position(100, 90)), 14)
        XCTAssertEqual(value.flatOffset(for: position(2, 20)), 3)
        XCTAssertEqual(value.flatOffset(for: position(5, -2)), 7)
        let path = [ChatInputPathStep(blockIndex: 8, slot: 1), ChatInputPathStep(blockIndex: 1)]
        XCTAssertEqual(value.flatOffset(for: .init(path: path, offset: 1)), 11)
        XCTAssertEqual(Content().flatOffset(for: position(1, 3)), 0)
        XCTAssertEqual(Content().position(forFlatOffset: 7), position(0, 0))
        let hidden = Content(blocks: [.table(.init()), .details(.init(content: .init()))])
        XCTAssertEqual(hidden.position(forFlatOffset: 9), position(1, 0))
    }

    func testSelectionsNormalizeDirectionAndPreserveCarets() {
        let value = mixed
        let reverse = ChatInputSelection(start: position(6, 1), end: position(1, 1))
        XCTAssertFalse(reverse.isCollapsed)
        XCTAssertEqual(reverse.nsRange(in: value), NSRange(location: 1, length: 9))
        let forward = ChatInputSelection(nsRange: NSRange(location: 1, length: 9), in: value)
        XCTAssertEqual(forward.start, position(1, 1))
        XCTAssertEqual(forward.end, position(6, 1))
        let caret = ChatInputSelection(nsRange: NSRange(location: 4, length: 0), in: value)
        XCTAssertTrue(caret.isCollapsed)
        XCTAssertEqual(caret.start, position(3, 0))
    }

    func testStructuralEmptinessDiffersFromWhitespaceAndProjection() {
        XCTAssertTrue(Content().isEmpty)
        XCTAssertTrue(Content().isEmptyWhitespaceTrimmed)
        for block in [paragraph(""), .code(.init()), .pullQuote(.init())] {
            let content = Content(blocks: [block])
            XCTAssertTrue(content.isEmpty)
            XCTAssertTrue(content.isEmptyWhitespaceTrimmed)
        }
        let blank = Content(blocks: [paragraph(" "), .code(.init(runs: [Run(text: "\t")])), .pullQuote(.init(runs: [Run(text: "\n")]))])
        XCTAssertFalse(blank.isEmpty)
        XCTAssertTrue(blank.isEmptyWhitespaceTrimmed)
        XCTAssertFalse(mixed.isEmptyWhitespaceTrimmed)
        for block in [quote([]), .media(.init(items: [])), .table(.init()), .details(.init(content: .init())), .buttonRow(.init(buttons: []))] {
            let content = Content(blocks: [block])
            XCTAssertEqual(content.plainText, "")
            XCTAssertFalse(content.isEmpty)
            XCTAssertFalse(content.isEmptyWhitespaceTrimmed)
        }
    }

    func testRichContentRequirementsForFormattingAndNestedQuotes() {
        let formula = Run(text: "\u{fffc}", attributes: .init(formula: "x^2"))
        let action = Run(text: "\u{fffc}", attributes: .init(entity: .button(button)))
        let code = Block.code(.init(language: "swift", runs: [Run(text: "1")]))
        let simple = quote([paragraph("one"), paragraph("two")], collapsed: true)
        XCTAssertTrue(Content(blocks: [paragraph("x"), code, simple]).isEntityExpressible())
        XCTAssertFalse(Content(blocks: [simple]).isEntityExpressible(options: .quotesRequireRichContent))
        let rich: [Block] = [
            .paragraph(.init(runs: [formula])), .paragraph(.init(runs: [action])),
            .paragraph(.init(list: .init(marker: .ordered, level: 1))),
            .code(.init(runs: [formula])), .code(.init(runs: [action])),
            .media(.init(items: [])), .table(.init()), .pullQuote(.init()),
            quote([paragraph("x")], author: [Run(text: "author")]), quote([code]), quote([simple]),
            quote([.table(.init())]), .details(.init(content: .init())), .buttonRow(.init(buttons: [button]))
        ]
        for block in rich { XCTAssertFalse(Content(blocks: [block]).isEntityExpressible()) }
        XCTAssertNil(chatInputCodeLanguageForSending(nil))
        XCTAssertNil(chatInputCodeLanguageForSending(" \n\t"))
        XCTAssertEqual(chatInputCodeLanguageForSending(" \nC++ 20\t"), "C++ 20")
    }

    func testInlineTagsAndEmojiCacheIdentity() throws {
        let cases: [(Inline, String)] = [
            (.mention(PeerId(7)), #"{"kind":0,"peerId":7}"#),
            (.url("tg://abc"), #"{"kind":1,"url":"tg://abc"}"#),
            (.date(-8), #"{"kind":2,"date":-8}"#),
            (.customEmoji(fileId: 17, file: file, enableAnimation: true), #"{"kind":3,"fileId":17,"enableAnimation":true}"#)
        ]
        for (entity, json) in cases {
            XCTAssertEqual(try decode(Inline.self, json), entity)
            XCTAssertEqual(try object(entity) as NSDictionary, try decodeObject(json))
        }
        let cached = Inline.customEmoji(fileId: 17, file: file, enableAnimation: true)
        XCTAssertNotEqual(cached, .customEmoji(fileId: 17, file: nil, enableAnimation: false))
        XCTAssertNotEqual(cached, .mention(PeerId(17)))
        guard case let .customEmoji(id, reference, animated) = try stored(cached) else { return XCTFail("Expected emoji") }
        XCTAssertEqual(id, 17)
        XCTAssertNil(reference)
        XCTAssertTrue(animated)
        let action = Inline.button(button)
        XCTAssertEqual(try stored(action), action)
        let bytes = try AdaptedPostboxEncoder().encode(action)
        XCTAssertEqual(PostboxDecoder(buffer: MemoryBuffer(data: bytes)).decodeOptionalInt32ForKey("kind"), 4)
        XCTAssertThrowsError(try decode(Inline.self, #"{"kind":5}"#))
    }

    private func decodeObject(_ json: String) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)
    }

    func testBlockTagsAndNestedPayloads() throws {
        let label = Run(text: "hi", attributes: .init(bold: true, italic: true, monospace: true, strikethrough: true, underline: true, spoiler: true))
        let child = Content(blocks: [paragraph("nested")])
        let cases: [(Int, String, Block)] = [
            (0, "paragraph", .paragraph(.init(style: .heading2, list: .init(marker: .checklist, level: 2, checked: true), runs: [label]))),
            (1, "code", .code(.init(language: "swift", runs: [label]))),
            (3, "media", .media(.init(items: [], displayWidth: 123, alignment: .right, displayMode: .slideshow, caption: [label]))),
            (4, "table", .table(.init(columns: [.init(width: 70)], compact: true, bordered: false))),
            (5, "pullQuote", .pullQuote(.init(runs: [label], author: [label]))),
            (6, "blockQuote", .blockQuote(.init(content: child, collapsed: true, author: [label]))),
            (7, "details", .details(.init(content: child, title: [label], expanded: false))),
            (8, "buttonRow", .buttonRow(.init(buttons: [])))
        ]
        for (tag, key, block) in cases {
            let fields = try object(block)
            XCTAssertEqual(fields["kind"] as? Int, tag)
            XCTAssertEqual(Set(fields.keys), ["kind", key])
        }
        let value = Content(schemaVersion: 6, blocks: cases.map { $0.2 })
        let decoded = try JSONDecoder().decode(Content.self, from: JSONEncoder().encode(value))
        XCTAssertEqual(decoded, value)
        XCTAssertEqual(decoded.plainText, "hi\nhi\nhi\n ")
    }

    func testMalformedBlocksAreDroppedWithoutLosingValidNeighbors() throws {
        let data = #"{"schemaVersion":"bad","blocks":[{"kind":1,"code":{"runs":[]}},{"kind":2},{"kind":0},{"kind":99},{"kind":5,"pullQuote":{"runs":[]}},{"kind":6,"blockQuote":{"content":{"blocks":[]},"collapsed":false}},{"kind":7,"details":{"content":{"blocks":[]}}}]}"#
        let decoded = try decode(Content.self, data)
        XCTAssertEqual(decoded.schemaVersion, 1)
        XCTAssertEqual(decoded.blocks, [.code(.init()), .pullQuote(.init()), quote([]), .details(.init(content: .init()))])
        XCTAssertThrowsError(try decode(Block.self, #"{"kind":2}"#))
        XCTAssertThrowsError(try decode(Content.self, "{}"))
    }

    func testStyleTagsRetainTheRetiredValueGap() throws {
        let styles: [(ChatInputParagraphStyle, Int)] = [(.body, 0), (.heading1, 2), (.heading2, 3), (.heading3, 4)]
        for (style, tag) in styles {
            XCTAssertEqual(try object(style)["kind"] as? Int, tag)
            XCTAssertEqual(try decode(ChatInputParagraphStyle.self, "{\"kind\":\(tag)}"), style)
            XCTAssertEqual(Content(blocks: [.paragraph(.init(style: style))]).isEntityExpressible(), tag == 0)
        }
        XCTAssertEqual(try decode(ChatInputParagraphStyle.self, #"{"kind":1}"#), .body)
        let legacy = try decode(ChatInputListMembership.self, #"{"marker":{"raw":0},"level":2}"#)
        XCTAssertNil(legacy.checked)
        XCTAssertEqual(legacy.marker, .bullet)
    }

    private func checkRaw<T: Codable & Equatable>(_ cases: [T]) throws {
        for (index, value) in cases.enumerated() {
            XCTAssertEqual(try object(value)["raw"] as? Int, index)
            XCTAssertEqual(try decode(T.self, "{\"raw\":\(index)}"), value)
        }
        XCTAssertThrowsError(try decode(T.self, #"{"raw":99}"#))
    }

    func testRawEnumsUseKeyedStorageAndRejectUnknownValues() throws {
        try checkRaw([ChatInputListMarker.bullet, .ordered, .checklist])
        try checkRaw([ChatInputMediaKind.image, .video, .location, .audio, .document])
        try checkRaw([ChatInputMediaAlignment.left, .center, .right])
        try checkRaw([ChatInputTextAlignment.left, .center, .right, .justified])
        try checkRaw([ChatInputTableVerticalAlignment.top, .middle, .bottom])
        XCTAssertEqual(try object(ChatInputMediaDisplayMode.mosaic)["raw"] as? String, "mosaic")
        XCTAssertEqual(try decode(ChatInputMediaDisplayMode.self, #"{"raw":"slideshow"}"#), .slideshow)
        XCTAssertThrowsError(try decode(ChatInputMediaDisplayMode.self, #"{"raw":"grid"}"#))
    }

    func testLegacyTableHeadersMoveIntoCellsAndRetainSpans() throws {
        let table = try decode(ChatInputTable.self, #"{"rows":[{"height":28,"isHeader":true,"cells":[{},{"colspan":2,"rowspan":3}]}]}"#)
        XCTAssertTrue(table.bordered)
        XCTAssertFalse(table.compact)
        XCTAssertTrue(table.columns.isEmpty)
        let row = try XCTUnwrap(table.rows.first)
        XCTAssertTrue(row.isHeader)
        XCTAssertEqual(row.height, 28)
        XCTAssertEqual(row.cells, [.init(isHeader: true), .init(isHeader: true, colspan: 2, rowspan: 3)])
        XCTAssertNil(try object(row)["isHeader"])
        XCTAssertFalse(ChatInputTableRow(isHeader: true).isHeader)
        let color = ChatInputColor(red: 0.2, green: 0.3, blue: 0.4, alpha: 0.8)
        let cell = ChatInputTableCell(runs: [Run(text: "A")], background: color, horizontalAlignment: .justified,
                                      verticalAlignment: .bottom, colspan: 2, rowspan: 4)
        let header = ChatInputTableRow(height: 45, isHeader: true, cells: [cell])
        XCTAssertTrue(header.isHeader)
        XCTAssertFalse(cell.isHeader)
        XCTAssertFalse(ChatInputTableRow(cells: [cell, .init(isHeader: true)]).isHeader)
        XCTAssertEqual(try JSONDecoder().decode(ChatInputTableRow.self, from: JSONEncoder().encode(header)), header)
    }

    private struct LegacyAttachment: Encodable {
        let media: AdaptedPostboxEncoder.RawObjectData
        let mediaType: Int32
        let kind: ChatInputMediaKind
        let naturalSize: ChatInputSize
        let alignment = ChatInputMediaAlignment.center
        let caption: [Run] = []
    }

    func testLegacyAttachmentsAndModernGalleriesUseTheSameMediaTags() throws {
        initializeAccountManagement()
        let size = ChatInputSize(width: 83.5, height: 46)
        let cases: [(Int32, Media, ChatInputMediaKind)] = [(0, image, .image), (1, file, .video), (2, map, .location)]
        var items: [ChatInputMediaItem] = []
        for (tag, media, kind) in cases {
            let item = ChatInputMediaItem(media: media, kind: kind, naturalSize: size, isSpoiler: true)
            items.append(item)
            let data = try AdaptedPostboxEncoder().encode(item)
            XCTAssertEqual(PostboxDecoder(buffer: MemoryBuffer(data: data)).decodeOptionalInt32ForKey("mediaType"), tag)
            let legacy = LegacyAttachment(media: PostboxEncoder().encodeObjectToRawData(media), mediaType: tag, kind: kind, naturalSize: size)
            let bytes = try AdaptedPostboxEncoder().encode(legacy)
            let decoded = try AdaptedPostboxDecoder().decode(ChatInputMedia.self, from: bytes)
            XCTAssertEqual(decoded.items.count, 1)
            XCTAssertEqual(decoded.items.first?.isSpoiler, false)
            XCTAssertEqual(decoded.displayMode, .mosaic)
            XCTAssertEqual(decoded.kind, kind)
            XCTAssertEqual(decoded.naturalSize, size)
            XCTAssertTrue(decoded.media.isEqual(to: media))
            XCTAssertEqual(decoded, ChatInputMedia(media: media, kind: kind, naturalSize: size))
        }
        let gallery = ChatInputMedia(items: items, displayWidth: 200, alignment: .left, displayMode: .slideshow, caption: [Run(text: "hello")])
        let restored = try stored(gallery)
        XCTAssertEqual(restored, gallery)
        XCTAssertEqual(restored.items.map { $0.isSpoiler }, [true, true, true])
        let invalid = LegacyAttachment(media: PostboxEncoder().encodeObjectToRawData(map), mediaType: 99, kind: .location, naturalSize: size)
        let invalidData = try AdaptedPostboxEncoder().encode(invalid)
        XCTAssertThrowsError(try AdaptedPostboxDecoder().decode(ChatInputMedia.self, from: invalidData))
        XCTAssertThrowsError(try AdaptedPostboxDecoder().decode(ChatInputMediaItem.self, from: invalidData))
    }
}
