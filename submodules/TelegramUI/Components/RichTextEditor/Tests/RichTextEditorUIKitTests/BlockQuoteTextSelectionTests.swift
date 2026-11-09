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

    /// The handle pan's `.began` → `.changed` path (`handleSelectionHandlePan`): grab an endpoint at its caret, then
    /// move the touch.
    private func drag(_ v: DocumentCanvasView, from: Int, to point: CGPoint) {
        let grab = v.caretRect(for: DocumentTextPosition(from))
        let grabPoint = CGPoint(x: grab.midX, y: grab.midY)
        guard let end = v.nearerSelectionEndpoint(toGlobal: from) else { return XCTFail("no endpoint at \(from)") }
        v.captureSelectionDragOffset(endpoint: end, touch: grabPoint)
        let target = v.selectionDragPosition(forTouch: point)
        if end == .anchor { v.setSelectionAnchor(global: target) } else { v.setSelectionHead(global: target) }
    }

    /// Dragging the selected word's end handle out of the quote to the line below, then its start handle out to the
    /// line above: the selection spans the quote, and its highlight covers both quote lines.
    func testDraggingTheHandlesOutOfTheQuoteSelectsAcrossIt() {
        let v = canvas()
        let q1 = region(v, "q1"), q2 = region(v, "q2")
        let intro = region(v, "i"), outro = region(v, "o")
        v.selectWord(at: q2.globalStart + 2)
        drag(v, from: v.selTo, to: point(v, outro, offset: 5))
        XCTAssertEqual(v.selFrom, q2.globalStart)
        XCTAssertEqual(v.selTo, outro.globalStart + 5)
        drag(v, from: v.selFrom, to: point(v, intro, offset: 3))
        XCTAssertEqual(v.selFrom, intro.globalStart + 3)
        XCTAssertEqual(v.selTo, outro.globalStart + 5)
        let highlight = v.selectionRects(globalFrom: v.selFrom, globalTo: v.selTo)
        for (name, r) in [("First line", q1), ("Second line", q2)] {
            let line = v.caretRect(for: DocumentTextPosition(r.globalStart + 1))
            XCTAssertTrue(highlight.contains { $0.intersects(line) }, "the highlight covers \(name)")
        }
    }
}
#endif
