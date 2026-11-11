import XCTest
import TelegramCore
@testable import TranslateUI

final class RichMessageTranslationTests: XCTestCase {
    private func page(_ blocks: [InstantPageBlock]) -> InstantPage {
        return InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
    }

    private func caption(_ text: String) -> InstantPageCaption {
        return InstantPageCaption(text: .plain(text), credit: .empty)
    }

    private let spanish = "El gobierno anunció hoy nuevas medidas para mejorar la educación pública en todo el país."

    func testTextCoversEveryTextBearingBlockInReadingOrder() {
        let text = instantPageTranslationText(self.page([
            .title(.plain("Title")),
            .heading(text: .bold(.plain("Heading")), level: 2),
            .paragraph(.concat([.plain("Some "), .italic(.plain("styled")), .plain(" "), .url(text: .plain("link"), url: "https://t.me", webpageId: nil)])),
            .list(items: [
                .text(.plain("First item"), nil, nil),
                .blocks([.paragraph(.plain("Nested item"))], nil, nil)
            ], ordered: false),
            .blockQuote(blocks: [.paragraph(.plain("Quoted"))], caption: .plain("Quote author"), collapsed: nil),
            .pullQuote(text: .plain("Pulled"), caption: .empty),
            .preformatted(text: .plain("let x = 1"), language: "swift"),
            .details(title: .plain("Details title"), blocks: [.paragraph(.plain("Hidden body"))], expanded: false),
            .table(title: .plain("Table title"), rows: [
                InstantPageTableRow(cells: [
                    InstantPageTableCell(text: .plain("Cell A"), header: true, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1),
                    InstantPageTableCell(text: nil, header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
                ])
            ], bordered: false, striped: false, compact: false),
            .footer(.plain("Footer"))
        ]))
        XCTAssertEqual(text, [
            "Title",
            "Heading",
            "Some styled link",
            "First item",
            "Nested item",
            "Quoted",
            "Quote author",
            "Pulled",
            "let x = 1",
            "Details title",
            "Hidden body",
            "Table title",
            "Cell A",
            "Footer"
        ].joined(separator: "\n"))
    }

    func testTextSkipsBlocksWithoutReadableText() {
        let text = instantPageTranslationText(self.page([
            .divider,
            .anchor("a"),
            .formula(latex: "x^2"),
            .paragraph(.empty),
            .paragraph(.plain("Only this"))
        ]))
        XCTAssertEqual(text, "Only this")
    }

    func testTextIncludesMediaCaptions() {
        let mediaId = EngineMedia.Id(namespace: 0, id: 1)
        let text = instantPageTranslationText(self.page([
            .image(id: mediaId, caption: self.caption("A photo caption"), url: nil, webpageId: nil, spoiler: false),
            .collage(items: [.paragraph(.plain("Inside collage"))], caption: self.caption("Collage caption"))
        ]))
        XCTAssertEqual(text, "A photo caption\nInside collage\nCollage caption")
    }

    func testHeadingAndListOnlyPageIsStillTranslatable() {
        // `InstantPage.plainText` keeps only paragraphs, code and quotes, so a page of a heading and a list
        // would look empty to it and never offer Translate.
        let page = self.page([
            .heading(text: .plain("Noticias de hoy"), level: 1),
            .list(items: [.text(.plain(self.spanish), nil, nil)], ordered: true)
        ])
        XCTAssertEqual(page.plainText, "")
        let result = translationAvailability(text: instantPageTranslationText(page), showTranslate: true, showTranslateIfTopical: false, translateButtonAvailable: true, dontTranslateLanguages: ["en"])
        XCTAssertTrue(result.canTranslate)
        XCTAssertEqual(result.language, "es")
    }

    func testRichMessageInADoNotTranslateLanguageIsNotOffered() {
        let page = self.page([.paragraph(.plain(self.spanish))])
        let result = translationAvailability(text: instantPageTranslationText(page), showTranslate: true, showTranslateIfTopical: false, translateButtonAvailable: true, dontTranslateLanguages: ["en", "es"])
        XCTAssertFalse(result.canTranslate)
        XCTAssertEqual(result.language, "es")
    }

    func testTranslateSettingOffHidesTheItem() {
        let page = self.page([.paragraph(.plain(self.spanish))])
        let result = translationAvailability(text: instantPageTranslationText(page), showTranslate: false, showTranslateIfTopical: false, translateButtonAvailable: true, dontTranslateLanguages: ["en"])
        XCTAssertFalse(result.canTranslate)
        XCTAssertNil(result.language)
    }

    func testEmptyRichPageIsNotTranslatable() {
        let page = self.page([.divider])
        let result = translationAvailability(text: instantPageTranslationText(page), showTranslate: true, showTranslateIfTopical: true, translateButtonAvailable: true, dontTranslateLanguages: [])
        XCTAssertFalse(result.canTranslate)
    }

    func testATextlessRichMessageTranslatesItsPage() {
        let page = self.page([.paragraph(.plain(self.spanish))])
        XCTAssertEqual(richMessageTranslationPage(messageText: "", richText: RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)), page)
    }
    
    func testAPartialRichMessageTranslatesItsFullPageOnceFetched() {
        let partial = InstantPage(blocks: [.paragraph(.plain("Opening"))], media: [:], isComplete: false, rtl: false, url: "", views: nil)
        let full = self.page([.paragraph(.plain("Opening")), .paragraph(.plain("The rest"))])
        XCTAssertEqual(richMessageTranslationPage(messageText: "", richText: RichTextMessageAttribute(instantPage: partial, fullInstantPage: full)), full)
        XCTAssertEqual(richMessageTranslationPage(messageText: "", richText: RichTextMessageAttribute(instantPage: partial, fullInstantPage: nil)), partial)
    }
    
    func testAMessageWithTextTranslatesItsText() {
        let page = self.page([.paragraph(.plain(self.spanish))])
        XCTAssertNil(richMessageTranslationPage(messageText: "Hola", richText: RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)))
        XCTAssertNil(richMessageTranslationPage(messageText: "", richText: nil))
    }
    
    func testTopicalChannelsOnlyOfferUkrainianAndRussianWhenTheButtonIsUnavailable() {
        let russian = self.page([.paragraph(.plain("Сегодня правительство объявило о новых мерах по улучшению образования."))])
        let spanish = self.page([.paragraph(.plain(self.spanish))])
        XCTAssertTrue(translationAvailability(text: instantPageTranslationText(russian), showTranslate: false, showTranslateIfTopical: true, translateButtonAvailable: false, dontTranslateLanguages: ["en"]).canTranslate)
        XCTAssertFalse(translationAvailability(text: instantPageTranslationText(spanish), showTranslate: false, showTranslateIfTopical: true, translateButtonAvailable: false, dontTranslateLanguages: ["en"]).canTranslate)
    }
}
