import XCTest
import UIKit
import TelegramCore
@testable import TextFormat

/// Editing a media message's caption never sends a rich message (issue #236).
///
/// A caption is text + entities only: `messages.sendMedia` has no `rich_message`, and Telegram Android never
/// offers rich blocks in a caption (its rich editor opens only for a message that is already rich). Saving
/// a caption edit as a rich message with an empty text left the photo without its caption. A caption whose
/// content only a rich message can carry is saved, once the user confirms, as its text with the formatting
/// entities can express; nothing the user typed is dropped.
final class MediaCaptionEditRouteTests: XCTestCase {
    private func p(_ text: String, bold: Bool = false) -> ChatInputBlock {
        return .paragraph(ChatInputParagraph(style: .body, runs: [ChatInputRun(text: text, attributes: ChatInputInlineAttributes(bold: bold))]))
    }

    private func button(_ label: String) -> ChatInputButton {
        return ChatInputButton(label: [ChatInputRun(text: label)], action: .url("https://telegram.org"))
    }

    /// An inline pill as the editor's "+ ▸ Button" inserts it: a run of one `U+FFFC` carrying the button.
    private func buttonParagraph(_ label: String) -> ChatInputBlock {
        return .paragraph(ChatInputParagraph(style: .body, runs: [ChatInputRun(text: "\u{FFFC}", attributes: ChatInputInlineAttributes(entity: .button(self.button(label))))]))
    }

    /// The caption of the issue's message: a bold title line, then body text.
    private var caption: [ChatInputBlock] {
        return [
            p("REDO NFT-Backed Loans are live", bold: true),
            p(""),
            p("Need liquidity without selling your Dog?"),
        ]
    }

    private let captionText = "REDO NFT-Backed Loans are live\n\nNeed liquidity without selling your Dog?"

    /// What the edit sends after the user confirms: the caption text and its entities.
    private func sentCaption(_ content: ChatInputContent) -> (text: String, entities: [MessageTextEntity]) {
        let text = trimChatInputText(convertMarkdownToAttributes(expandedInputStateAttributedString(attributedString(from: chatInputContentForMediaCaption(content)))))
        let entities = generateTextEntities(text.string, enabledTypes: .all, currentEntities: generateChatInputTextEntities(text))
        return (text.string, entities)
    }

    // MARK: - Route

    func test_captionWithInlineButton_isNotSentRich() {
        let content = ChatInputContent(blocks: self.caption + [self.buttonParagraph("Test")])
        XCTAssertFalse(content.isEntityExpressible())
        XCTAssertEqual(chatComposerEditRoute(content: content, isMediaCaption: true), .captionNeedsFormattingRemoved)
    }

    func test_captionWithButtonRow_isNotSentRich() {
        let content = ChatInputContent(blocks: self.caption + [.buttonRow(ChatInputButtonRow(buttons: [self.button("Test")]))])
        XCTAssertEqual(chatComposerEditRoute(content: content, isMediaCaption: true), .captionNeedsFormattingRemoved)
    }

    func test_captionWithOtherRichBlocks_isNotSentRich() {
        let contents: [ChatInputContent] = [
            ChatInputContent(blocks: self.caption + [.paragraph(ChatInputParagraph(style: .heading1, runs: [ChatInputRun(text: "Heading")]))]),
            ChatInputContent(blocks: self.caption + [.paragraph(ChatInputParagraph(list: ChatInputListMembership(marker: .bullet, level: 0), runs: [ChatInputRun(text: "Item")]))]),
            ChatInputContent(blocks: self.caption + [.table(ChatInputTable(rows: [ChatInputTableRow(cells: [ChatInputTableCell(runs: [ChatInputRun(text: "A")]), ChatInputTableCell(runs: [ChatInputRun(text: "B")])])]))]),
            ChatInputContent(blocks: self.caption + [.paragraph(ChatInputParagraph(runs: [ChatInputRun(text: "x^2", attributes: ChatInputInlineAttributes(formula: "x^2"))]))]),
        ]
        for content in contents {
            XCTAssertEqual(chatComposerEditRoute(content: content, isMediaCaption: true), .captionNeedsFormattingRemoved, "\(content.blocks.last!)")
        }
    }

    func test_plainCaption_isSentAsTextAndEntities() {
        let content = ChatInputContent(blocks: self.caption)
        XCTAssertEqual(chatComposerEditRoute(content: content, isMediaCaption: true), .textEntities)
    }

    /// A text message (no media, or only a link preview) still saves as a rich message.
    func test_textMessageWithButton_isStillSentRich() {
        let content = ChatInputContent(blocks: self.caption + [self.buttonParagraph("Test")])
        XCTAssertEqual(chatComposerEditRoute(content: content, isMediaCaption: false), .rich)
        XCTAssertEqual(chatComposerEditRoute(content: ChatInputContent(blocks: self.caption), isMediaCaption: false), .textEntities)
    }

    // MARK: - The caption that is saved

    /// The button goes, the caption stays, with its bold title and no stray `U+FFFC` from the pill.
    func test_captionWithInlineButton_keepsTheCaption() {
        let sent = self.sentCaption(ChatInputContent(blocks: self.caption + [self.buttonParagraph("Test")]))
        XCTAssertEqual(sent.text, self.captionText)
        XCTAssertEqual(sent.entities, [MessageTextEntity(range: 0 ..< 30, type: .Bold)])
    }

    /// A pill inside a line of text leaves the line's text whole.
    func test_inlineButtonWithinText_keepsTheText() {
        let content = ChatInputContent(blocks: [
            .paragraph(ChatInputParagraph(runs: [
                ChatInputRun(text: "Open "),
                ChatInputRun(text: "\u{FFFC}", attributes: ChatInputInlineAttributes(entity: .button(self.button("Test")))),
                ChatInputRun(text: " now"),
            ])),
        ])
        XCTAssertEqual(self.sentCaption(content).text, "Open  now")
    }

    func test_captionWithButtonRow_keepsTheCaption() {
        let sent = self.sentCaption(ChatInputContent(blocks: self.caption + [.buttonRow(ChatInputButtonRow(buttons: [self.button("Test")]))]))
        XCTAssertEqual(sent.text, self.captionText)
    }

    /// Text in any other rich block stays in the caption as text.
    func test_captionWithOtherRichBlocks_keepsAllTheirText() {
        let content = ChatInputContent(blocks: self.caption + [
            .paragraph(ChatInputParagraph(style: .heading1, runs: [ChatInputRun(text: "Heading")])),
            .paragraph(ChatInputParagraph(list: ChatInputListMembership(marker: .bullet, level: 0), runs: [ChatInputRun(text: "Item")])),
            .table(ChatInputTable(rows: [ChatInputTableRow(cells: [ChatInputTableCell(runs: [ChatInputRun(text: "A")]), ChatInputTableCell(runs: [ChatInputRun(text: "B")])])])),
            .paragraph(ChatInputParagraph(runs: [ChatInputRun(text: "x^2", attributes: ChatInputInlineAttributes(formula: "x^2"))])),
        ])
        XCTAssertEqual(self.sentCaption(content).text, self.captionText + "\nHeading\n\u{2022} Item\nA\tB\nx^2")
    }

    /// A quote with an author stays one quote, and its author's line follows it.
    func test_authoredQuote_staysOneQuoteFollowedByTheAuthor() {
        let content = ChatInputContent(blocks: [
            .blockQuote(ChatInputBlockQuote(content: ChatInputContent(blocks: [p("one"), p("two")]), collapsed: false, author: [ChatInputRun(text: "Ann")])),
            self.buttonParagraph("Test"),
        ])
        XCTAssertEqual(chatComposerEditRoute(content: content, isMediaCaption: true), .captionNeedsFormattingRemoved)
        let sent = self.sentCaption(content)
        XCTAssertEqual(sent.text, "one\ntwo\nAnn")
        XCTAssertEqual(sent.entities, [MessageTextEntity(range: 0 ..< 7, type: .BlockQuote(isCollapsed: false))])
    }

    /// Put back into the composer, the caption is entity-expressible, so the edit then takes the text route
    /// instead of asking again.
    func test_captionWithoutRichFormatting_isEntityExpressible() {
        let content = ChatInputContent(blocks: self.caption + [
            self.buttonParagraph("Test"),
            .paragraph(ChatInputParagraph(style: .heading1, runs: [ChatInputRun(text: "Heading")])),
            .buttonRow(ChatInputButtonRow(buttons: [self.button("Test")])),
        ])
        let flattened = chatInputContentForMediaCaption(content)
        XCTAssertTrue(flattened.isEntityExpressible())
        XCTAssertTrue(chatInputContent(from: attributedString(from: flattened)).isEntityExpressible())
        XCTAssertEqual(chatComposerEditRoute(content: flattened, isMediaCaption: true), .textEntities)
    }
}
