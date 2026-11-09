import XCTest
import Foundation
import Postbox
import TelegramCore
import RichTextEditorCore
@testable import ChatRichTextEditorComposer

final class CollapsedQuoteWireProbeTests: XCTestCase {
    private func para(_ id: String, _ text: String) -> Block {
        .paragraph(ParagraphBlock(id: BlockID(id), runs: [TextRun(text: text)]))
    }
    private func foldedQuote(children: [Block], author: String = "") -> Document {
        Document(blocks: [.blockQuote(BlockQuote(
            id: BlockID("q"), children: children, collapsed: true,
            author: author.isEmpty ? [] : [TextRun(text: author)]))])
    }
    /// The composer's own send chain, up to the shape the Api encoder branches on.
    private func sent(_ document: Document) -> (collapsed: Bool?, innerBlocks: Int, entityExpressible: Bool) {
        let content = chatInputContent(fromDocument: document, media: [:], emojiFiles: [:])
        let page = instantPage(from: content)
        guard case let .blockQuote(blocks, _, collapsed)? = page.blocks.first else {
            return (nil, -1, content.isEntityExpressible())
        }
        return (collapsed, blocks.count, content.isEntityExpressible())
    }

    /// A folded quote is never entity-expressible, so the composer always takes the RICH path for
    /// one. That is the only path that could carry a fold at all, and it is intact.
    func test_aFoldedQuoteAlwaysTakesTheRichPath() {
        XCTAssertFalse(sent(foldedQuote(children: [para("a", "one")])).entityExpressible)
        XCTAssertFalse(sent(foldedQuote(children: [para("a", "one"), para("b", "two")])).entityExpressible)
    }

    func test_theClientChainPreservesTheFlagForEveryShape() {
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one")])).collapsed, true)
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one"), para("b", "two")])).collapsed, true)
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one")], author: "Ada")).collapsed, true)
    }

    /// A one-paragraph quote lands on `pageBlockBlockquote`, whose `flags` carry `collapsed` — so
    /// this shape DOES fold when sent and when re-opened for editing.
    func test_aSingleParagraphQuoteKeepsAShapeTheWireCanExpress() {
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one")])).innerBlocks, 1)
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one")], author: "Ada")).innerBlocks, 1,
                       "an author line rides in the caption and does not change the block count")
    }

    func test_aMultiBlockQuoteKeepsItsChildrenAndCollapsedState() {
        let result = sent(foldedQuote(children: [para("a", "one"), para("b", "two")]))
        XCTAssertEqual(result.innerBlocks, 2)
        XCTAssertEqual(result.collapsed, true)
    }
}
