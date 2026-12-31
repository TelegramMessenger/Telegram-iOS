import XCTest
import TelegramApi
import Postbox
@testable import TelegramCore

/// The entities the server detects in a rich message's text by itself (a bare link, an email, a phone number, a
/// mention, a hashtag, …) come back as their own `RichText` kinds, which the server refuses in any input
/// (400 RICH_MESSAGE_RICH_TEXT_INVALID, issue #455): `apiRichText()` sends their text, and the server detects them again.
/// Each test reads back what goes on the wire.
final class RichTextServerDetectedEntitiesTests: XCTestCase {
    private func sent(_ text: RichText) -> RichText {
        return RichText(apiText: text.apiRichText())
    }

    private func sent(_ blocks: [InstantPageBlock]) -> [InstantPageBlock] {
        let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
        guard case let .inputRichMessage(input) = RichTextMessageAttribute(instantPage: page, fullInstantPage: nil).apiInputRichMessage(users: []) else {
            XCTFail("Expected a rich message")
            return []
        }
        return input.blocks.map { InstantPageBlock(apiBlock: $0) }
    }

    func test_anAutoUrlIsSentAsItsText() {
        XCTAssertEqual(
            self.sent(.concat([.plain("Test C link "), .textAutoUrl(text: .plain("https://telegram.org"))])),
            .concat([.plain("Test C link "), .plain("https://telegram.org")])
        )
    }

    func test_everyServerDetectedKindIsSentAsItsText() {
        let kinds: [RichText] = [
            .textAutoUrl(text: .plain("x")),
            .textAutoEmail(text: .plain("x")),
            .textAutoPhone(text: .plain("x")),
            .textBankCard(text: .plain("x")),
            .textTonAddress(text: .plain("x")),
            .textBotCommand(text: .plain("x")),
            .textCashtag(text: .plain("x")),
            .textHashtag(text: .plain("x")),
            .textMention(text: .plain("x"))
        ]
        for kind in kinds {
            XCTAssertEqual(self.sent(kind), .plain("x"), "\(kind)")
        }
    }

    func test_whatTheUserMadeIsSentAsItIs() {
        let kept: [RichText] = [
            .url(text: .plain("site"), url: "https://telegram.org", webpageId: nil),
            .url(text: .plain("site"), url: "https://telegram.org", webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 7)),
            .email(text: .plain("mail"), email: "a@b.c"),
            .phone(text: .plain("call"), phone: "+123"),
            .textMentionName(text: .plain("Dmitry"), peerId: 42),
            .textDate(text: .plain("today"), date: 100, format: nil),
            .textCustomEmoji(fileId: 5, alt: "🙂"),
            .formula(latex: "x^2"),
            .anchor(text: .plain("a"), name: "n"),
            .textSpoiler(text: .plain("s")),
            .marked(.plain("m")),
            .bold(.italic(.underline(.strikethrough(.fixed(.subscript(.superscript(.plain("deep"))))))))
        ]
        for text in kept {
            XCTAssertEqual(self.sent(text), text, "\(text)")
        }
    }

    func test_styleAroundAndInsideADetectedEntityIsKept() {
        XCTAssertEqual(
            self.sent(.bold(.textAutoUrl(text: .italic(.plain("https://telegram.org"))))),
            .bold(.italic(.plain("https://telegram.org")))
        )
    }

    func test_aDetectedEntityInsideAUserLinkLeavesTheLink() {
        XCTAssertEqual(
            self.sent(.url(text: .textAutoUrl(text: .plain("https://telegram.org")), url: "https://t.me", webpageId: nil)),
            .url(text: .plain("https://telegram.org"), url: "https://t.me", webpageId: nil)
        )
    }

    func test_detectedEntitiesInsideEachOtherAreAllSentAsText() {
        XCTAssertEqual(self.sent(.textMention(text: .textAutoUrl(text: .bold(.plain("x"))))), .bold(.plain("x")))
    }

    func test_aDetectedEntityThatHeldSeveralPartsLeavesThemInItsConcat() {
        XCTAssertEqual(
            self.sent(.concat([.plain("a "), .textHashtag(text: .concat([.plain("#"), .bold(.plain("tag"))])), .plain(" b")])),
            .concat([.plain("a "), .plain("#"), .bold(.plain("tag")), .plain(" b")])
        )
    }

    func test_anInlineButtonLabelIsSentWithoutDetectedEntities() {
        let button = InstantPageButton(text: .textMention(text: .plain("@durov")), action: .url("https://t.me/durov"), color: nil)
        guard case let .textButton(sentButton) = self.sent(.textButton(button)) else {
            return XCTFail("Expected a button")
        }
        XCTAssertEqual(sentButton.text, .plain("@durov"))
    }

    /// The reported page, and the places Dmitry checked: a checklist under a paragraph with a link, a table cell, a
    /// section (details, a quote of several blocks) and a caption. Its checklist state is what a checkbox edit is for.
    func test_aPageIsSentWithoutDetectedEntitiesAnywhere() {
        let link: RichText = .textAutoUrl(text: .plain("https://telegram.org"))
        let plainLink: RichText = .plain("https://telegram.org")
        let userLink: RichText = .url(text: .plain("site"), url: "https://telegram.org", webpageId: nil)
        func page(_ link: RichText) -> [InstantPageBlock] {
            return [
                .paragraph(.concat([.plain("Test C link "), link, .plain(" "), userLink])),
                .list(items: [.text(.concat([.plain("Task C "), link]), nil, true)], ordered: false),
                .heading(text: .bold(link), level: 2),
                .details(title: link, blocks: [.paragraph(link), .list(items: [.text(.textHashtag(text: .plain("#done")), nil, true)], ordered: false)], expanded: false),
                .blockQuote(blocks: [.paragraph(link), .paragraph(.textCashtag(text: .plain("$TON")))], caption: link, collapsed: true),
                .table(title: link, rows: [InstantPageTableRow(cells: [
                    InstantPageTableCell(text: .italic(link), header: true, alignment: .center, verticalAlignment: .middle, colspan: 2, rowspan: 1),
                    InstantPageTableCell(text: nil, header: false, alignment: .left, verticalAlignment: .top, colspan: 0, rowspan: 0)
                ])], bordered: true, striped: false, compact: true),
                .image(id: MediaId(namespace: Namespaces.Media.CloudImage, id: 1), caption: InstantPageCaption(text: link, credit: .textBotCommand(text: .plain("/start"))), url: nil, webpageId: nil, spoiler: false)
            ]
        }
        XCTAssertEqual(self.sent(page(link)), [
            .paragraph(.concat([.plain("Test C link "), plainLink, .plain(" "), userLink])),
            .list(items: [.text(.concat([.plain("Task C "), plainLink]), nil, true)], ordered: false),
            .heading(text: .bold(plainLink), level: 2),
            .details(title: plainLink, blocks: [.paragraph(plainLink), .list(items: [.text(.plain("#done"), nil, true)], ordered: false)], expanded: false),
            .blockQuote(blocks: [.paragraph(plainLink), .paragraph(.plain("$TON"))], caption: plainLink, collapsed: true),
            .table(title: plainLink, rows: [InstantPageTableRow(cells: [
                InstantPageTableCell(text: .italic(plainLink), header: true, alignment: .center, verticalAlignment: .middle, colspan: 2, rowspan: 1),
                InstantPageTableCell(text: nil, header: false, alignment: .left, verticalAlignment: .top, colspan: 0, rowspan: 0)
            ])], bordered: true, striped: false, compact: true),
            .image(id: MediaId(namespace: Namespaces.Media.CloudImage, id: 1), caption: InstantPageCaption(text: plainLink, credit: .plain("/start")), url: nil, webpageId: nil, spoiler: false)
        ])
    }

    /// A reply that quotes part of a received rich message sends the quote as `quote_rich`.
    func test_aRichReplyQuoteIsSentWithoutDetectedEntities() {
        let quote = EngineMessageReplyQuote(richText: [.concat([.plain("see "), .textAutoUrl(text: .plain("https://telegram.org"))]), .textMention(text: .plain("@durov"))], offset: 4, media: nil)
        let fields = apiReplyQuoteFields(quote, peer: { _ in nil })
        XCTAssertEqual(fields.rich.map { $0.map(RichText.init(apiText:)) }, [.concat([.plain("see "), .plain("https://telegram.org")]), .plain("@durov")])
    }

    /// The rich message itself keeps them: a received link stays a link on screen (only what is sent loses them).
    func test_aReceivedPageKeepsItsDetectedEntities() {
        let text: RichText = .concat([.plain("Test C link "), .textAutoUrl(text: .plain("https://telegram.org"))])
        let received = RichText(apiText: .textConcat(Api.RichText.Cons_textConcat(texts: [
            .textPlain(Api.RichText.Cons_textPlain(text: "Test C link ")),
            .textAutoUrl(Api.RichText.Cons_textAutoUrl(text: .textPlain(Api.RichText.Cons_textPlain(text: "https://telegram.org"))))
        ])))
        XCTAssertEqual(received, text)
    }
}
