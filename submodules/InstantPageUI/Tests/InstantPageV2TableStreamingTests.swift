import XCTest
import UIKit
import Display
@testable import InstantPageUI

/// A streamed reply's table grows from draft to draft (rows arrive, cell text grows) while the page keeps its table view
/// (`instantPageV2MatchItems` pairs tables by kind). The view has to show every cell of its latest item, and the reveal
/// has to reach each cell in reading order.
final class InstantPageV2TableStreamingTests: XCTestCase {
    private let theme = InstantPageTheme.chatMessageGeometryTheme()
    private let cellWidth: CGFloat = 100.0
    private let rowHeight: CGFloat = 40.0

    private func cellLayout(_ string: String) -> InstantPageV2Layout {
        let attributed = NSAttributedString(string: string, attributes: [.font: UIFont.systemFont(ofSize: 15.0)])
        let (item, _, size) = layoutTextItem(attributed, boundingWidth: self.cellWidth, offset: .zero, computeRevealCharacterRects: true)
        guard let item else {
            preconditionFailure("layoutTextItem produced no item")
        }
        return InstantPageV2Layout(contentSize: size, items: [.text(InstantPageV2TextItem(frame: CGRect(origin: .zero, size: size), textItem: item))], detailsIndices: [])
    }

    private func cell(_ text: String, row: Int, column: Int, header: Bool = false) -> InstantPageV2TableCell {
        return InstantPageV2TableCell(
            frame: CGRect(x: CGFloat(column) * self.cellWidth, y: CGFloat(row) * self.rowHeight, width: self.cellWidth, height: self.rowHeight),
            isHeader: header,
            horizontalAlignment: .natural,
            verticalAlignment: .top,
            backgroundColor: header ? .lightGray : nil,
            subLayout: self.cellLayout(text)
        )
    }

    /// `rows` rows of two cells, the first a header row, laid out row by row (as a table without spans is), with a
    /// grid line between every two rows and columns.
    private func table(rows: [[String]], cellsInOrder: (([InstantPageV2TableCell]) -> [InstantPageV2TableCell])? = nil) -> InstantPageV2LaidOutItem {
        var cells: [InstantPageV2TableCell] = []
        for (row, texts) in rows.enumerated() {
            for (column, text) in texts.enumerated() {
                cells.append(self.cell(text, row: row, column: column, header: row == 0))
            }
        }
        if let cellsInOrder {
            cells = cellsInOrder(cells)
        }
        let height = CGFloat(rows.count) * self.rowHeight
        let width = 2.0 * self.cellWidth
        let horizontalLines = (1 ..< max(1, rows.count)).map { CGRect(x: 0.0, y: CGFloat($0) * self.rowHeight, width: width, height: 1.0) }
        let verticalLines = [CGRect(x: self.cellWidth, y: 0.0, width: 1.0, height: height)]
        return .table(InstantPageV2TableItem(
            frame: CGRect(x: 0.0, y: 0.0, width: width, height: height),
            titleSubLayout: nil,
            titleFrame: nil,
            contentSize: CGSize(width: width, height: height),
            contentInset: 0.0,
            cells: cells,
            horizontalLines: horizontalLines,
            verticalLines: verticalLines,
            bordered: true,
            striped: false,
            borderColor: .gray
        ))
    }

    private func layout(_ item: InstantPageV2LaidOutItem) -> InstantPageV2Layout {
        return InstantPageV2Layout(contentSize: item.frame.size, items: [item], detailsIndices: [])
    }

    private func cellTexts(_ tableView: InstantPageV2TableView) -> [String] {
        return tableView.cellSubViews.compactMap { cellView in
            (cellView.itemViews.first as? InstantPageV2TextView)?.item.textItem.attributedString.string
        }
    }

    func testATableThatGainsRowsShowsEveryCellInItsReusedView() throws {
        let pageView = InstantPageV2View(renderContext: nil)
        pageView.update(layout: self.layout(self.table(rows: [["Type", "Thrust"], ["Ion", "10"]])), theme: self.theme, animation: .None)
        let tableView = try XCTUnwrap(pageView.itemViews.first as? InstantPageV2TableView)

        let grown = [["Type", "Thrust"], ["Ion", "10,000"], ["Fusion", "50,000"], ["Warp", "100,000,000"]]
        pageView.update(layout: self.layout(self.table(rows: grown)), theme: self.theme, animation: .None)

        XCTAssertTrue(pageView.itemViews.first === tableView, "the table keeps its view")
        XCTAssertEqual(self.cellTexts(tableView), grown.flatMap { $0 })
        for (cellView, cell) in zip(tableView.cellSubViews, tableView.item.cells) {
            XCTAssertEqual(cellView.frame, cell.frame)
            XCTAssertTrue(cellView.superview === tableView.contentView)
        }
        // A line between every two rows and the column line; a background for each header cell.
        let sublayers = tableView.contentView.layer.sublayers ?? []
        let cellLayers = Set(tableView.cellSubViews.map { ObjectIdentifier($0.layer) })
        let plainLayers = sublayers.filter { !cellLayers.contains(ObjectIdentifier($0)) }
        XCTAssertEqual(plainLayers.filter { $0.backgroundColor == UIColor.gray.cgColor }.count, 4)
        XCTAssertEqual(plainLayers.filter { $0.backgroundColor == UIColor.lightGray.cgColor }.count, 2)
        // Lines draw over the cells.
        let lastCellIndex = try XCTUnwrap(sublayers.lastIndex { cellLayers.contains(ObjectIdentifier($0)) })
        let firstLineIndex = try XCTUnwrap(sublayers.firstIndex { $0.backgroundColor == UIColor.gray.cgColor })
        XCTAssertGreaterThan(firstLineIndex, lastCellIndex)
    }

    func testATableThatLosesRowsDropsTheirCells() throws {
        let pageView = InstantPageV2View(renderContext: nil)
        pageView.update(layout: self.layout(self.table(rows: [["A", "B"], ["C", "D"], ["E", "F"]])), theme: self.theme, animation: .None)
        let tableView = try XCTUnwrap(pageView.itemViews.first as? InstantPageV2TableView)

        pageView.update(layout: self.layout(self.table(rows: [["A", "B"], ["C", "D"]])), theme: self.theme, animation: .None)

        XCTAssertEqual(self.cellTexts(tableView), ["A", "B", "C", "D"])
        XCTAssertEqual(tableView.contentView.subviews.count, 4)
    }

    /// Cells listed out of reading order (a right-to-left table's, or one whose spanning cell completes after the cells
    /// beside it): the reveal reaches them in reading order, each with its own share.
    func testTheRevealReachesCellsInReadingOrderWhateverOrderTheyAreListedIn() throws {
        let item = self.table(rows: [["First", "Second"], ["Third", "Fourth"]], cellsInOrder: { $0.reversed() })
        let layout = self.layout(item)
        let pageView = InstantPageV2View(renderContext: nil)
        pageView.update(layout: layout, theme: self.theme, animation: .None)
        let tableView = try XCTUnwrap(pageView.itemViews.first as? InstantPageV2TableView)
        let map = layout.computeRevealCostMap()

        // Just past the first row: "First" and "Second" whole, nothing of the second row.
        pageView.applyReveal(revealedCount: Int(2.0 * self.cellWidth) + 1, costMap: map, animated: false)

        for cellView in tableView.cellSubViews {
            let textView = try XCTUnwrap(cellView.itemViews.first as? InstantPageV2TextView)
            let text = textView.item.textItem.attributedString.string
            let shown = textView.currentRevealCharacterCount ?? text.count
            if text == "First" || text == "Second" {
                XCTAssertEqual(shown, (text as NSString).length, "\(text) is revealed")
            } else {
                XCTAssertEqual(shown, 0, "\(text) is not revealed yet")
            }
        }
    }
}
