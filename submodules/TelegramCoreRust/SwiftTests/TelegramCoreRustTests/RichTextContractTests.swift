import XCTest
import Postbox
@testable import TelegramCore

final class RichTextContractTests: XCTestCase {
    private var samples: [(tag: Int32, value: RichText, visible: String)] {
        let label = RichText.plain("Aβ")
        let link = "https://example.test/path"
        let button = InstantPageButton(text: .bold(label), action: .url(link), color: .danger, isLink: true)
        return [
            (0, .empty, ""),
            (1, label, "Aβ"),
            (2, .bold(label), "Aβ"),
            (3, .italic(label), "Aβ"),
            (4, .underline(label), "Aβ"),
            (5, .strikethrough(label), "Aβ"),
            (6, .fixed(label), "Aβ"),
            (7, .url(text: label, url: link, webpageId: MediaId(namespace: 3, id: 9007199254740993)), "Aβ"),
            (8, .email(text: label, email: "test@example.test"), "Aβ"),
            (9, .concat([.empty, .italic(label), .plain("!"), .bold(.plain("猫"))]), "Aβ!猫"),
            (10, .subscript(label), "Aβ"),
            (11, .superscript(label), "Aβ"),
            (12, .marked(label), "Aβ"),
            (13, .phone(text: label, phone: "+123"), "Aβ"),
            (14, .image(id: MediaId(namespace: 5, id: 17), dimensions: .init(width: 320, height: 180)), ""),
            (15, .anchor(text: label, name: "index"), "Aβ"),
            (16, .formula(latex: "x^{2}"), "x^{2}"),
            (17, .textCustomEmoji(fileId: 9007199254740995, alt: "🌙"), "🌙"),
            (18, .textAutoEmail(text: label), "Aβ"),
            (19, .textAutoPhone(text: label), "Aβ"),
            (20, .textAutoUrl(text: label), "Aβ"),
            (21, .textBankCard(text: label), "Aβ"),
            (22, .textBotCommand(text: label), "Aβ"),
            (23, .textCashtag(text: label), "Aβ"),
            (24, .textHashtag(text: label), "Aβ"),
            (25, .textMention(text: label), "Aβ"),
            (26, .textMentionName(text: label, peerId: 998), "Aβ"),
            (27, .textSpoiler(text: label), "Aβ"),
            (28, .textDate(text: label, date: 164, format: .full(timeFormat: .short, dateFormat: .long, dayOfWeek: true)), "Aβ"),
            (29, .textButton(button), "Aβ"),
            (30, .textTonAddress(text: label), "Aβ"),
            (7, .url(text: .plain("local"), url: "tg://test", webpageId: nil), "local"),
            (9, .concat([]), ""),
            (28, .textDate(text: .plain("now"), date: 0, format: nil), "now"),
            (28, .textDate(text: .plain("soon"), date: -1, format: .relative), "soon")
        ]
    }

    private func stored(_ value: RichText) -> PostboxDecoder {
        let encoder = PostboxEncoder()
        value.encode(encoder)
        return PostboxDecoder(buffer: encoder.makeReadBufferAndReset())
    }

    func testEveryPostboxTagAndVisibleString() {
        for (tag, value, visible) in samples {
            XCTAssertEqual(stored(value).decodeOptionalInt32ForKey("r"), tag)
            let decoded = RichText(decoder: stored(value))
            XCTAssertEqual(decoded, value, "Tag \(tag)")
            XCTAssertEqual(decoded.plainText, visible, "Tag \(tag)")
        }
    }

    func testPostboxPayloadKeysAndWidths() {
        let url = stored(.url(text: .plain("Go"), url: "https://example.test", webpageId: MediaId(namespace: 3, id: 9007199254740993)))
        XCTAssertEqual(url.decodeOptionalStringForKey("u"), "https://example.test")
        XCTAssertEqual(url.decodeOptionalInt32ForKey("w.n"), 3)
        XCTAssertEqual(url.decodeOptionalInt64ForKey("w.i"), 9007199254740993)
        let image = stored(.image(id: MediaId(namespace: 5, id: 81), dimensions: .init(width: 640, height: 480)))
        XCTAssertEqual(image.decodeOptionalInt32ForKey("i.n"), 5)
        XCTAssertEqual(image.decodeOptionalInt64ForKey("i.i"), 81)
        XCTAssertEqual(image.decodeOptionalInt32ForKey("sw"), 640)
        XCTAssertEqual(image.decodeOptionalInt32ForKey("sh"), 480)
        let emoji = stored(.textCustomEmoji(fileId: Int64.max, alt: "⭐"))
        XCTAssertEqual(emoji.decodeOptionalInt64ForKey("ce.f"), Int64.max)
        XCTAssertEqual(emoji.decodeOptionalStringForKey("ce.a"), "⭐")
        let date = stored(.textDate(text: .empty, date: -30, format: .full(timeFormat: .short, dateFormat: .long, dayOfWeek: true)))
        XCTAssertEqual(date.decodeOptionalInt32ForKey("dt"), -30)
        XCTAssertEqual(date.decodeOptionalInt32ForKey("df"), 50)
        XCTAssertEqual(stored(.textMentionName(text: .empty, peerId: 71)).decodeOptionalInt64ForKey("mn.p"), 71)
    }

    func testUnknownAndIncompletePostboxRecords() {
        let cases: [(Int32, RichText)] = [
            (-1, .empty), (Int32.max, .empty), (1, .plain("")), (9, .concat([])),
            (14, .image(id: MediaId(namespace: 0, id: 0), dimensions: .init(width: 0, height: 0))),
            (16, .formula(latex: "")), (17, .textCustomEmoji(fileId: 0, alt: ""))
        ]
        for (tag, expected) in cases {
            let encoder = PostboxEncoder()
            encoder.encodeInt32(tag, forKey: "r")
            let decoded = RichText(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset()))
            XCTAssertEqual(decoded, expected)
        }
        let encoder = PostboxEncoder()
        encoder.encodeInt32(7, forKey: "r")
        encoder.encodeObject(RichText.plain("name"), forKey: "t")
        encoder.encodeInt64(17, forKey: "w.i")
        let decoded = RichText(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset()))
        XCTAssertEqual(decoded, .url(text: .plain("name"), url: "", webpageId: nil))
    }

    func testEqualityDistinguishesTagsAndHiddenMetadata() {
        let values = samples
        for left in values {
            for right in values where left.tag != right.tag {
                XCTAssertNotEqual(left.value, right.value)
            }
        }
        let label = RichText.plain("same")
        let pairs: [(RichText, RichText)] = [
            (.url(text: label, url: "a", webpageId: nil), .url(text: label, url: "b", webpageId: nil)),
            (.url(text: label, url: "a", webpageId: nil), .url(text: label, url: "a", webpageId: MediaId(namespace: 3, id: 7))),
            (.textCustomEmoji(fileId: 1, alt: "a"), .textCustomEmoji(fileId: 2, alt: "a")),
            (.textMentionName(text: label, peerId: 1), .textMentionName(text: label, peerId: 2)),
            (.textDate(text: label, date: 1, format: nil), .textDate(text: label, date: 1, format: .relative)),
            (.concat([label]), .concat([.plain("sa"), .plain("me")])),
            (.anchor(text: label, name: "one"), .anchor(text: label, name: "two"))
        ]
        for (left, right) in pairs {
            XCTAssertEqual(left.plainText, right.plainText)
            XCTAssertNotEqual(left, right)
        }
    }

    private func page(_ blocks: [InstantPageBlock]) -> InstantPage {
        InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "https://example.test/page", views: nil)
    }

    private func flatBufferPage(_ page: InstantPage) throws -> InstantPage {
        let content = TelegramMediaWebpageLoadedContent(
            url: page.url, displayUrl: "example.test", hash: 1, type: nil, websiteName: nil, title: nil,
            text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil,
            isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil,
            attributes: [], instantPage: page
        )
        let encoder = PostboxEncoder()
        content.encode(encoder)
        let data = encoder.makeData()
        let stored = PostboxDecoder(buffer: MemoryBuffer(data: data))
        XCTAssertFalse(try XCTUnwrap(stored.decodeDataForKey("ipd")).isEmpty)
        let decoded = TelegramMediaWebpageLoadedContent(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))
        return try XCTUnwrap(decoded.instantPage)._parse()
    }

    func testInstantPageFlatBuffersPreserveEveryRichTextVariant() throws {
        let values = samples
        let decoded = try flatBufferPage(page(values.map { .paragraph($0.value) }))
        XCTAssertEqual(decoded.blocks.count, values.count)
        for (block, sample) in zip(decoded.blocks, values) {
            guard case let .paragraph(text) = block else { return XCTFail("Expected paragraph") }
            XCTAssertEqual(text, sample.value, "Tag \(sample.tag)")
            XCTAssertEqual(text.plainText, sample.visible)
        }
    }

    func testButtonActionsAndLinkStyleSurviveRichTextStorage() throws {
        let actions: [ReplyMarkupButtonAction] = [
            .url("https://example.test"),
            .urlAuth(url: "https://example.test/login", buttonId: 54),
            .openWebView(url: "https://example.test/app", simple: true),
            .callback(requiresPassword: true, data: MemoryBuffer(data: Data([0, 255, 43]))),
            .openWebApp, .payment,
            .switchInline(samePeer: true, query: "find", peerTypes: .init(rawValue: 3)),
            .openUserProfile(peerId: PeerId(55)), .copyText(payload: "42"), .disabled
        ]
        let buttons = actions.map {
            RichText.textButton(InstantPageButton(text: .plain("Go"), action: $0, color: .success, isLink: true))
        }
        let text = RichText.concat(buttons)
        let decoded = RichText(decoder: stored(text))
        XCTAssertEqual(decoded, text)
        let result = try flatBufferPage(page([.paragraph(text)]))
        XCTAssertEqual(result.blocks, [.paragraph(text)])
    }

    func testKeyboardOnlyActionBecomesDisabledWhenStoredOnAPage() throws {
        let button = InstantPageButton(text: .plain("Phone"), action: .requestPhone, color: .primary)
        let result = try flatBufferPage(page([.paragraph(.textButton(button))]))
        let expected = InstantPageButton(text: .plain("Phone"), action: .disabled, color: .primary)
        XCTAssertEqual(result.blocks, [.paragraph(.textButton(expected))])
    }

    func testNestedTextTraversalKeepsRepeatedRunsAndUniqueReferences() throws {
        let star = RichText.textCustomEmoji(fileId: 17, alt: "⭐")
        let moon = RichText.textCustomEmoji(fileId: 5, alt: "🌙")
        let button = InstantPageButton(text: .italic(.concat([.plain("Go"), moon])), action: .openUserProfile(peerId: PeerId(41)), color: nil)
        let title = RichText.textMentionName(text: .bold(.concat([.plain("Hi "), star])), peerId: 52)
        let body = RichText.concat([.textButton(button), .textSpoiler(text: star), .textMentionName(text: .plain("!"), peerId: 52)])
        let decoded = try flatBufferPage(page([.title(title), .paragraph(body)]))
        XCTAssertEqual(decoded.customEmojiFileIds, [17, 5])
        XCTAssertEqual(decoded.referencedUserIds, [PeerId(52), PeerId(41)])
        XCTAssertEqual(decoded.customEmojiTextRuns.map { $0.text }, ["\n", "Hi ", "⭐", "\n", "Go", "🌙", "⭐", "!"])
        XCTAssertEqual(decoded.customEmojiTextRuns.compactMap { $0.customEmojiFileId }, [17, 5, 17])
        XCTAssertEqual(body.plainText, "Go🌙⭐!")
    }
}
