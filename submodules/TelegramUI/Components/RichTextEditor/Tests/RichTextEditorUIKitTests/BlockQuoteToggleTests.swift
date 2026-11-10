#if canImport(UIKit)
import XCTest
import UIKit
@testable import RichTextEditorUIKit
import RichTextEditorCore

/// `toggleBlockQuote`, the composer's Format ▸ Quote: text already in a quote leaves it one level, as the engine
/// editor's Quote does (`RichTextEngineEditorView.wrapInBlockQuote`, design §8.1) and the legacy field's does. Plain
/// `wrapInBlockQuote` keeps nesting (`BlockQuoteEditTests.test_wrapInBlockQuote_nestsWhenAlreadyInsideQuote`).
final class BlockQuoteToggleTests: XCTestCase {
    private func canvas(_ blocks: [Block]) -> DocumentCanvasView {
        let c = DocumentCanvasView()
        c.setBlocks(blocks, width: 320)
        c.frame = CGRect(x: 0, y: 0, width: 320, height: 600)
        c.layoutIfNeeded()
        return c
    }
    private func para(_ id: String, _ text: String) -> Block {
        .paragraph(ParagraphBlock(id: BlockID(id), runs: [TextRun(text: text)]))
    }
    private func region(_ c: DocumentCanvasView, _ id: String) -> LeafTextRegion {
        c.allLeafRegions().first { $0.ref == .paragraph(BlockID(id)) }!
    }
    private func depth(_ blocks: [Block]) -> Int {
        blocks.map { if case let .blockQuote(q) = $0 { return 1 + depth(q.children) } else { return 0 } }.max() ?? 0
    }
    /// [ "Intro", quote[ "First line", "Second line" ], "Outro" ]
    private func quoted() -> DocumentCanvasView {
        canvas([para("i", "Intro"),
                .blockQuote(BlockQuote(id: BlockID("q"), children: [para("q1", "First line"), para("q2", "Second line")], collapsed: false)),
                para("o", "Outro")])
    }

    func test_caretInAQuote_removesTheQuote() {
        let c = quoted()
        let r = region(c, "q2")
        c.setSelectionForTesting(anchor: r.globalStart + 3, head: r.globalStart + 3)
        c.toggleBlockQuote()
        XCTAssertEqual(depth(c.currentBlocks()), 0, "\(c.currentBlocks())")
        XCTAssertEqual(c.currentBlocks().count, 4, "the quote's two lines are back at the top level")
    }

    func test_selectionInsideAQuote_removesTheQuote() {
        let c = quoted()
        let a = region(c, "q1"), b = region(c, "q2")
        c.setSelectionForTesting(anchor: a.globalStart + 2, head: b.globalStart + 4)
        c.toggleBlockQuote()
        XCTAssertEqual(depth(c.currentBlocks()), 0, "\(c.currentBlocks())")
    }

    /// Select All over a document that is one quote: the structural range starts and ends outside the quote, and
    /// every text region it touches is in it.
    func test_selectAllOverAQuote_removesTheQuote() {
        let c = canvas([.blockQuote(BlockQuote(id: BlockID("q"), children: [para("q1", "First line"), para("q2", "Second line")], collapsed: false))])
        c.setSelectionForTesting(anchor: 0, head: c.documentSizeValue)
        c.toggleBlockQuote()
        XCTAssertEqual(depth(c.currentBlocks()), 0, "\(c.currentBlocks())")
    }

    /// In a nested quote, one level comes off: the inner quote's lines go back to the outer quote.
    func test_caretInANestedQuote_removesOneLevel() {
        let inner = BlockQuote(id: BlockID("q2"), children: [para("n", "Nested")], collapsed: false)
        let c = canvas([.blockQuote(BlockQuote(id: BlockID("q1"), children: [para("a", "Outer"), .blockQuote(inner)], collapsed: false))])
        let r = region(c, "n")
        c.setSelectionForTesting(anchor: r.globalStart + 1, head: r.globalStart + 1)
        c.toggleBlockQuote()
        XCTAssertEqual(depth(c.currentBlocks()), 1, "\(c.currentBlocks())")
    }

    /// A selection of the quote's lines that ends at the start of the next line (Shift+→ at the quote's end, a handle
    /// dropped at the next line's left edge) touches only the quote: the end of a range is exclusive.
    func test_selectionEndingAtTheNextLinesStart_removesTheQuote() {
        let c = quoted()
        let q1 = region(c, "q1"), outro = region(c, "o")
        c.setSelectionForTesting(anchor: q1.globalStart, head: outro.globalStart)
        c.toggleBlockQuote()
        XCTAssertEqual(depth(c.currentBlocks()), 0, "\(c.currentBlocks())")
    }

    /// Inside a table cell (in a quote) Quote does nothing, as `wrapInBlockQuote` does there.
    func test_caretInATableCellInAQuote_changesNothing() {
        let cell = Cell(id: BlockID("c"), blocks: [para("cp", "Cell")])
        let table = Block.table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 200)], rows: [Row(id: BlockID("r"), cells: [cell])]))
        let c = canvas([.blockQuote(BlockQuote(id: BlockID("q"), children: [para("q1", "Line"), table], collapsed: false))])
        let r = region(c, "cp")
        c.setSelectionForTesting(anchor: r.globalStart + 1, head: r.globalStart + 1)
        c.toggleBlockQuote()
        XCTAssertEqual(depth(c.currentBlocks()), 1, "\(c.currentBlocks())")
    }

    /// A selection from plain text into a quote wraps: it is not all in one quote.
    func test_selectionFromPlainTextIntoAQuote_wraps() {
        let c = quoted()
        let a = region(c, "i"), b = region(c, "q1")
        c.setSelectionForTesting(anchor: a.globalStart + 1, head: b.globalStart + 2)
        c.toggleBlockQuote()
        XCTAssertEqual(depth(c.currentBlocks()), 2, "as wrapInBlockQuote does: \(c.currentBlocks())")
    }

    func test_plainText_isQuotedOneLevel() {
        let c = canvas([para("a", "Alpha"), para("b", "Beta")])
        let r = region(c, "a")
        c.setSelectionForTesting(anchor: r.globalStart + 1, head: r.globalStart + 1)
        c.toggleBlockQuote()
        XCTAssertEqual(depth(c.currentBlocks()), 1, "\(c.currentBlocks())")
        c.toggleBlockQuote()
        XCTAssertEqual(depth(c.currentBlocks()), 0, "Quote twice is no quote: \(c.currentBlocks())")
    }
}
#endif
