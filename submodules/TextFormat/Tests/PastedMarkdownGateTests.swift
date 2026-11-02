import XCTest
import Postbox
import TelegramCore
import TextFormat

final class PastedMarkdownGateTests: XCTestCase {
    private func para(_ runs: [ChatInputRun], style: ChatInputParagraphStyle = .body, list: ChatInputListMembership? = nil) -> ChatInputBlock {
        return .paragraph(ChatInputParagraph(style: style, list: list, runs: runs))
    }

    func test_singlePlainParagraph_isNotRicher() {
        let content = ChatInputContent(blocks: [para([ChatInputRun(text: "hello world")])])
        XCTAssertFalse(pastedMarkdownContentIsRicherThanPlain(content))
    }

    func test_multiplePlainParagraphs_isNotRicher() {
        let content = ChatInputContent(blocks: [
            para([ChatInputRun(text: "line one")]),
            para([ChatInputRun(text: "line two")])
        ])
        XCTAssertFalse(pastedMarkdownContentIsRicherThanPlain(content))
    }

    func test_emptyContent_isNotRicher() {
        XCTAssertFalse(pastedMarkdownContentIsRicherThanPlain(ChatInputContent(blocks: [])))
    }

    func test_inlineBold_isRicher() {
        var bold = ChatInputInlineAttributes(); bold.bold = true
        let content = ChatInputContent(blocks: [para([ChatInputRun(text: "hi", attributes: bold)])])
        XCTAssertTrue(pastedMarkdownContentIsRicherThanPlain(content))
    }

    func test_heading_isRicher() {
        let content = ChatInputContent(blocks: [para([ChatInputRun(text: "Title")], style: .heading1)])
        XCTAssertTrue(pastedMarkdownContentIsRicherThanPlain(content))
    }

    func test_codeBlock_isRicher() {
        let content = ChatInputContent(blocks: [.code(ChatInputCode(language: nil, runs: [ChatInputRun(text: "print(1)")]))])
        XCTAssertTrue(pastedMarkdownContentIsRicherThanPlain(content))
    }

    // MARK: - Source blank lines (`pastedMarkdownContentResolvingBlankLines`)

    private var blankLine: ChatInputBlock {
        return para([])
    }

    func test_blankLines_keptWhenEntityExpressible() {
        var bold = ChatInputInlineAttributes(); bold.bold = true
        let content = ChatInputContent(blocks: [
            para([ChatInputRun(text: "Position:", attributes: bold), ChatInputRun(text: " Butler\nEmployment: Full-time")]),
            blankLine,
            para([ChatInputRun(text: "Second paragraph")]),
            blankLine,
            .code(ChatInputCode(language: nil, runs: [ChatInputRun(text: "print(1)")]))
        ])
        XCTAssertEqual(pastedMarkdownContentResolvingBlankLines(content), content)
    }

    /// #70, Dmitry's Claude reply: a paragraph, a bold "Key:" line with its list, the next one with a numbered list.
    /// A rich message keeps the blank lines between its text paragraphs and lists, as the source and WhatsApp show.
    func test_blankLines_keptBetweenParagraphsAndListsOfRichContent() {
        var bold = ChatInputInlineAttributes(); bold.bold = true
        let bullet = ChatInputListMembership(marker: .bullet, level: 0)
        let ordered = ChatInputListMembership(marker: .ordered, level: 0)
        let content = ChatInputContent(blocks: [
            para([ChatInputRun(text: "Intro")]),
            blankLine,
            para([ChatInputRun(text: "Kit:", attributes: bold)]),
            para([ChatInputRun(text: "Mold")], list: bullet),
            para([ChatInputRun(text: "Lid")], list: bullet),
            blankLine,
            para([ChatInputRun(text: "Steps:", attributes: bold)]),
            para([ChatInputRun(text: "Pour")], list: ordered),
            blankLine,
            para([ChatInputRun(text: "Done")])
        ])
        XCTAssertEqual(pastedMarkdownContentResolvingBlankLines(content), content)
    }

    /// A heading, a code block or a quote is already set apart by the rich renderer's block spacing: a blank line
    /// beside it would double the gap.
    func test_blankLines_besideAHeadingCodeOrQuoteOfRichContent_dropped() {
        let item = para([ChatInputRun(text: "item")], list: ChatInputListMembership(marker: .bullet, level: 0))
        let code = ChatInputBlock.code(ChatInputCode(language: nil, runs: [ChatInputRun(text: "x = 1")]))
        let quote = ChatInputBlock.blockQuote(ChatInputBlockQuote(content: ChatInputContent(blocks: [para([ChatInputRun(text: "quoted")])]), collapsed: false))
        let content = ChatInputContent(blocks: [
            item, blankLine, para([ChatInputRun(text: "Title")], style: .heading2), blankLine,
            para([ChatInputRun(text: "Body")]), blankLine, code, blankLine, quote, blankLine, item
        ])
        XCTAssertEqual(pastedMarkdownContentResolvingBlankLines(content), ChatInputContent(blocks: [
            item, para([ChatInputRun(text: "Title")], style: .heading2), para([ChatInputRun(text: "Body")]), code, quote, item
        ]))
    }

    /// A blank line between two items of one list would split it in two (an ordered one numbering from 1 again).
    func test_blankLine_betweenItemsOfOneListOfRichContent_dropped() {
        let ordered = ChatInputListMembership(marker: .ordered, level: 0)
        let bullet = ChatInputListMembership(marker: .bullet, level: 0)
        let content = ChatInputContent(blocks: [
            para([ChatInputRun(text: "one")], list: ordered), blankLine, para([ChatInputRun(text: "two")], list: ordered),
            blankLine, para([ChatInputRun(text: "dot")], list: bullet)
        ])
        XCTAssertEqual(pastedMarkdownContentResolvingBlankLines(content), ChatInputContent(blocks: [
            para([ChatInputRun(text: "one")], list: ordered), para([ChatInputRun(text: "two")], list: ordered),
            blankLine, para([ChatInputRun(text: "dot")], list: bullet)
        ]))
    }

    /// A display formula (`$$…$$`) is a body paragraph of one formula run in the model, but it is sent as a formula
    /// block, which the renderer sets apart like a code block.
    func test_blankLines_besideADisplayFormulaOfRichContent_dropped() {
        var formula = ChatInputInlineAttributes(); formula.formula = "E=mc^2"
        let item = para([ChatInputRun(text: "item")], list: ChatInputListMembership(marker: .bullet, level: 0))
        let display = para([ChatInputRun(text: "E=mc^2", attributes: formula)])
        let content = ChatInputContent(blocks: [para([ChatInputRun(text: "Text")]), blankLine, display, blankLine, item])
        XCTAssertEqual(pastedMarkdownContentResolvingBlankLines(content), ChatInputContent(blocks: [para([ChatInputRun(text: "Text")]), display, item]))
    }

    /// Several blank lines in a row are one gap in a rich message; none is kept at either end.
    func test_blankLines_ofRichContent_collapseAndAreNotKeptAtTheEdges() {
        let item = para([ChatInputRun(text: "item")], list: ChatInputListMembership(marker: .bullet, level: 0))
        let content = ChatInputContent(blocks: [blankLine, item, blankLine, blankLine, para([ChatInputRun(text: "Body")]), blankLine])
        XCTAssertEqual(pastedMarkdownContentResolvingBlankLines(content), ChatInputContent(blocks: [item, blankLine, para([ChatInputRun(text: "Body")])]))
    }

    /// A host that sends a quote as a rich message (the attachment menu's editor) reads quote-bearing content as rich:
    /// no blank line beside the quote, which the renderer already sets apart.
    func test_blankLines_besideAQuote_inAHostWhereQuotesNeedARichMessage_dropped() {
        let quote = ChatInputBlock.blockQuote(ChatInputBlockQuote(content: ChatInputContent(blocks: [para([ChatInputRun(text: "quoted")])]), collapsed: false))
        let content = ChatInputContent(blocks: [para([ChatInputRun(text: "Intro")]), blankLine, quote, blankLine, para([ChatInputRun(text: "Outro")])])
        XCTAssertEqual(pastedMarkdownContentResolvingBlankLines(content), content)
        XCTAssertEqual(pastedMarkdownContentResolvingBlankLines(content, entityExpressibleOptions: [.quotesRequireRichContent]), ChatInputContent(blocks: [
            para([ChatInputRun(text: "Intro")]), quote, para([ChatInputRun(text: "Outro")])
        ]))
    }

    func test_blankLines_doNotMakePlainTextRicher() {
        let content = ChatInputContent(blocks: [para([ChatInputRun(text: "one")]), blankLine, para([ChatInputRun(text: "two")])])
        XCTAssertFalse(pastedMarkdownContentIsRicherThanPlain(pastedMarkdownContentResolvingBlankLines(content)))
    }
}
