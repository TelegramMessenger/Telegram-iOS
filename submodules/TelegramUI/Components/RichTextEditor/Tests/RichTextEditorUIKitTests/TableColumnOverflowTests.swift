#if canImport(UIKit)
import XCTest
import RichTextEditorCore
@testable import RichTextEditorUIKit

/// A row with more cells than the table has columns (issue #295). `TableMap` drops the cells past the
/// last column and every layout path falls back to their declared index; drawing indexed the column
/// geometry by that index and trapped ("Index out of range" in `TableBlockBox.draw`), crashing the
/// composer while it displayed such a table.
@available(iOS 13.0, *)
final class TableColumnOverflowTests: XCTestCase {
    private func cell(_ id: String, _ text: String, isHeader: Bool = false) -> Cell {
        Cell(id: BlockID(id), blocks: [.paragraph(ParagraphBlock(id: BlockID(id + "p"), runs: [TextRun(text: text)]))],
             isHeader: isHeader)
    }

    /// One column, rows of three cells (what `RTFImport` made of a web table with a nested table in its
    /// first cell). The header row's extra cells take the fill pass's fallback; the body row's the cell walk.
    private func overflowingTable(columns: [ColumnSpec] = [ColumnSpec(width: 100)]) -> TableBlock {
        TableBlock(id: BlockID("t"), columns: columns, rows: [
            Row(id: BlockID("r0"), cells: [cell("a", "A", isHeader: true), cell("b", "B", isHeader: true),
                                           cell("c", "C", isHeader: true)]),
            Row(id: BlockID("r1"), cells: [cell("d", "D"), cell("e", "E"), cell("f", "F")]),
        ])
    }

    private func drawn(_ box: TableBlockBox) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 320, height: 400)).image { context in
            box.draw(in: context.cgContext, imageProvider: { _ in nil })
        }
    }

    func test_draw_rowWithMoreCellsThanColumns_doesNotTrap() {
        let box = TableBlockBox(table: overflowingTable(), mapper: AttributedStringMapper(), width: 300)
        box.frame = CGRect(x: 0, y: 0, width: 300, height: 400); box.recompute()
        XCTAssertEqual(box.columnWidths.count, 1)
        XCTAssertNotNil(drawn(box).cgImage)
    }

    func test_draw_tableWithNoColumns_doesNotTrap() {
        let box = TableBlockBox(table: overflowingTable(columns: []), mapper: AttributedStringMapper(), width: 300)
        box.frame = CGRect(x: 0, y: 0, width: 300, height: 400); box.recompute()
        XCTAssertTrue(box.columnWidths.isEmpty)
        XCTAssertNotNil(drawn(box).cgImage)
    }

    /// The same table through the canvas, rendered: the crash's own path (`TableContentView.draw`).
    func test_canvas_rendersRowWithMoreCellsThanColumns() {
        let v = DocumentCanvasView()
        v.setBlocks([.table(overflowingTable())], width: 300)
        v.frame = CGRect(x: 0, y: 0, width: 300, height: 400); v.layoutIfNeeded()
        func contentViews(in view: UIView) -> [TableContentView] {
            ((view as? TableContentView).map { [$0] } ?? []) + view.subviews.flatMap(contentViews(in:))
        }
        guard let content = contentViews(in: v).first else { return XCTFail("the table's content view is not in the canvas") }
        // `layer.render(in:)` runs `TableContentView.draw(_:)`, which `drawHierarchy` skipped.
        let img = UIGraphicsImageRenderer(bounds: content.bounds).image { context in content.layer.render(in: context.cgContext) }
        XCTAssertNotNil(img.cgImage)
    }
}
#endif
