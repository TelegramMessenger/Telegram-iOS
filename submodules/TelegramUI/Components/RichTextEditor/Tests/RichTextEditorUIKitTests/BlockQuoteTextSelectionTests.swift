#if canImport(UIKit)
import XCTest
import UIKit
@testable import RichTextEditorUIKit
import RichTextEditorCore

/// Text inside a block quote is selectable as text outside it is (issue #199): a double tap selects a word, a
/// triple tap a paragraph, the Select item the word at the caret, and a selection's end can be moved across the
/// quote's boundary.
final class BlockQuoteTextSelectionTests: XCTestCase {
    /// [ "Intro words", quote[ "First line", "Second line" ], "Outro words" ]
    private func canvas() -> DocumentCanvasView {
        let v = DocumentCanvasView()
        v.setBlocks([
            .paragraph(ParagraphBlock(id: BlockID("i"), runs: [TextRun(text: "Intro words")])),
            .blockQuote(BlockQuote(id: BlockID("q"), children: [
                .paragraph(ParagraphBlock(id: BlockID("q1"), runs: [TextRun(text: "First line")])),
                .paragraph(ParagraphBlock(id: BlockID("q2"), runs: [TextRun(text: "Second line")])),
            ], collapsed: false)),
            .paragraph(ParagraphBlock(id: BlockID("o"), runs: [TextRun(text: "Outro words")])),
        ], width: 320)
        v.frame = CGRect(x: 0, y: 0, width: 320, height: 600)
        v.layoutIfNeeded()
        return v
    }

    private func region(_ v: DocumentCanvasView, _ id: String) -> LeafTextRegion {
        return v.allLeafRegions().first { $0.ref == .paragraph(BlockID(id)) }!
    }

    private func point(_ v: DocumentCanvasView, _ r: LeafTextRegion, offset: Int) -> CGPoint {
        let caret = v.caretRect(for: DocumentTextPosition(r.globalStart + offset))
        return CGPoint(x: caret.midX, y: caret.midY)
    }

    func testATapInsideTheQuoteLandsInTheQuote() {
        let v = canvas()
        let r = region(v, "q2")
        v.handleTap(at: point(v, r, offset: 2), time: 100)
        XCTAssertEqual(v.selFrom, v.selTo)
        XCTAssertEqual(v.selFrom, r.globalStart + 2)
    }

    func testADoubleTapInsideTheQuoteSelectsTheWord() {
        let v = canvas()
        let r = region(v, "q2")
        let p = point(v, r, offset: 2)
        v.handleTap(at: p, time: 100)
        v.handleTap(at: p, time: 100.1)
        XCTAssertEqual(v.selFrom, r.globalStart, "\"Second\"")
        XCTAssertEqual(v.selTo, r.globalStart + 6, "\"Second\"")
    }

    /// The second tap of a double tap often fires the near-caret loupe instead of a tap.
    func testADoubleTapWhoseSecondTapIsTheLoupeSelectsTheWord() {
        let v = canvas()
        let r = region(v, "q1")
        let p = point(v, r, offset: 7)
        v.handleTap(at: p, time: 100)
        XCTAssertTrue(v.handleLoupeBegan(at: p, time: 100.1))
        XCTAssertEqual(v.selFrom, r.globalStart + 6, "\"line\"")
        XCTAssertEqual(v.selTo, r.globalStart + 10, "\"line\"")
    }

    func testATripleTapInsideTheQuoteSelectsTheLine() {
        let v = canvas()
        let r = region(v, "q1")
        let p = point(v, r, offset: 3)
        v.handleTap(at: p, time: 100)
        v.handleTap(at: p, time: 100.1)
        v.handleTap(at: p, time: 100.2)
        XCTAssertEqual(v.selFrom, r.globalStart)
        XCTAssertEqual(v.selTo, r.globalStart + r.length)
    }

    func testSelectWordInsideTheQuote() {
        let v = canvas()
        let r = region(v, "q2")
        v.selectWord(at: r.globalStart + 8)
        XCTAssertEqual(v.selFrom, r.globalStart + 7, "\"line\"")
        XCTAssertEqual(v.selTo, r.globalStart + 11, "\"line\"")
    }

    /// Dragging the selection's end handle out of the quote, and its start handle out of the other side.
    func testASelectionInsideTheQuoteExtendsAcrossItsBoundary() {
        let v = canvas()
        let q = region(v, "q2")
        let intro = region(v, "i")
        let outro = region(v, "o")
        v.selectWord(at: q.globalStart + 2)
        XCTAssertEqual(v.selectionDragPosition(forTouch: point(v, outro, offset: 5)), outro.globalStart + 5)
        XCTAssertEqual(v.selectionDragPosition(forTouch: point(v, intro, offset: 3)), intro.globalStart + 3)
        v.setSelectionForTesting(anchor: intro.globalStart + 3, head: outro.globalStart + 5)
        XCTAssertEqual(v.selFrom, intro.globalStart + 3)
        XCTAssertEqual(v.selTo, outro.globalStart + 5)
        XCTAssertFalse(v.selectionRects(globalFrom: v.selFrom, globalTo: v.selTo).isEmpty)
    }
}
#endif
