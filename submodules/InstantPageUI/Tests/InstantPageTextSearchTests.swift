import XCTest
import UIKit
import TelegramCore
@testable import InstantPageUI

/// In-article search of the Instant View reader: which ranges a query matches, and which text items it looks in.
final class InstantPageTextSearchTests: XCTestCase {
    func test_matchesCaseInsensitively_inOrder() {
        let ranges = instantPageTextSearchRanges(query: "hello", in: "Hello world, hello HELLO")
        XCTAssertEqual(ranges, [NSRange(location: 0, length: 5), NSRange(location: 13, length: 5), NSRange(location: 19, length: 5)])
    }

    func test_emptyOrWhitespaceQuery_matchesNothing() {
        XCTAssertEqual(instantPageTextSearchRanges(query: "", in: "abc"), [])
        XCTAssertEqual(instantPageTextSearchRanges(query: "  ", in: "a  b"), [])
    }

    func test_noMatch() {
        XCTAssertEqual(instantPageTextSearchRanges(query: "xyz", in: "abc"), [])
    }

    func test_matchesDoNotOverlap() {
        XCTAssertEqual(instantPageTextSearchRanges(query: "aa", in: "aaaaa"), [NSRange(location: 0, length: 2), NSRange(location: 2, length: 2)])
    }

    func test_yoMatchesYe_bothWays() {
        let text = "Ёлка, ёж и еж"
        XCTAssertEqual(instantPageTextSearchRanges(query: "елка", in: text), [NSRange(location: 0, length: 4)])
        XCTAssertEqual(instantPageTextSearchRanges(query: "ёж", in: text), [NSRange(location: 6, length: 2), NSRange(location: 11, length: 2)])
    }

    func test_searchStaysInsideRange() {
        let ranges = instantPageTextSearchRanges(query: "ab", in: "ab ab ab", range: NSRange(location: 1, length: 6))
        XCTAssertEqual(ranges, [NSRange(location: 3, length: 2)])
    }

    func test_rangesIndexUTF16() {
        // An emoji takes two UTF-16 units: the ranges must index the attributed string, not characters.
        XCTAssertEqual(instantPageTextSearchRanges(query: "b", in: "😀b"), [NSRange(location: 2, length: 1)])
    }

    private func attributed(_ string: String) -> NSAttributedString {
        // The layout drops text without a font.
        return NSAttributedString(string: string, attributes: [.font: UIFont.systemFont(ofSize: 17.0)])
    }

    private func textItem(_ string: String, offset: CGPoint = .zero) -> InstantPageTextItem {
        let (item, _, _) = layoutTextItemWithString(self.attributed(string), boundingWidth: 300.0, offset: offset)
        return item!
    }

    func test_searchableItems_descendIntoDetailsInPageOrder() {
        let theme = instantPageThemeForType(.light, settings: .defaultSettings)
        let first = self.textItem("first")
        let inner = self.textItem("inner")
        let innerDetails = layoutDetailsItem(theme: theme, title: self.attributed("inner title"), boundingWidth: 300.0, items: [inner], contentSize: CGSize(width: 300.0, height: 40.0), safeInset: 0.0, rtl: false, initiallyExpanded: false, index: 1)
        let outerBody = self.textItem("outer body")
        let outerDetails = layoutDetailsItem(theme: theme, title: self.attributed("outer title"), boundingWidth: 300.0, items: [outerBody, innerDetails], contentSize: CGSize(width: 300.0, height: 80.0), safeInset: 0.0, rtl: false, initiallyExpanded: false, index: 0)
        let last = self.textItem("last")

        let result = instantPageSearchableTextItems([first, outerDetails, last])
        XCTAssertEqual(result.map { $0.textItem.plainText() }, ["first", "outer title", "outer body", "inner title", "inner", "last"])
        XCTAssertEqual(result.map { $0.detailsPath.map(\.index) }, [[], [], [0], [0], [0, 1], []])

        if case let .detailsTitle(details) = result[1].container {
            XCTAssertTrue(details === outerDetails)
        } else {
            XCTFail("a details title must be placed in its details block")
        }
        if case let .detailsTitle(details) = result[3].container {
            XCTAssertTrue(details === innerDetails)
        } else {
            XCTFail("a nested details title must be placed in its details block")
        }
        if case .none = result[4].container {
        } else {
            XCTFail("text in a details block is an item of the block's list")
        }
    }

    func test_searchableItems_includeTableCellsWithTheirOffsets() {
        let theme = instantPageThemeForType(.light, settings: .defaultSettings)
        let styleStack = InstantPageTextStyleStack()
        styleStack.push(.fontSize(17.0))
        styleStack.push(.textColor(.black))
        let rows = [
            InstantPageTableRow(cells: [
                InstantPageTableCell(text: .plain("a1"), header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1),
                InstantPageTableCell(text: .plain("b1"), header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
            ]),
            InstantPageTableRow(cells: [
                InstantPageTableCell(text: .plain("a2"), header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1),
                InstantPageTableCell(text: nil, header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
            ])
        ]
        let webpage = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 0), content: .Pending(0, nil))
        let table = layoutTableItem(rtl: false, rows: rows, styleStack: styleStack, theme: theme, bordered: true, striped: false, boundingWidth: 300.0, horizontalInset: 17.0, media: [:], webpage: webpage)

        let result = instantPageSearchableTextItems([table])
        XCTAssertEqual(result.map { $0.textItem.plainText() }, ["a1", "b1", "a2"])
        for entry in result {
            guard case let .scrollable(item, offset) = entry.container else {
                XCTFail("a table cell must be placed in its table")
                continue
            }
            XCTAssertTrue(item === table)
            // The offset is the one hit testing uses for the same cell.
            let probe = entry.textItem.frame.origin.offsetBy(dx: offset.x + 1.0, dy: offset.y + 1.0)
            let hit = table.textItemAtLocation(probe)
            XCTAssertTrue(hit?.0 === entry.textItem)
            XCTAssertEqual(hit?.1, offset)
        }
    }

    func test_displayedRange_coversAllLines() {
        let item = self.textItem("one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen")
        XCTAssertGreaterThan(item.lines.count, 1)
        XCTAssertEqual(item.displayedRange, NSRange(location: 0, length: (item.attributedString.string as NSString).length))
    }
}
