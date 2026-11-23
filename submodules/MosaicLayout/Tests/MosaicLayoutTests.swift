import XCTest
import CoreGraphics
import MosaicLayout

final class MosaicLayoutTests: XCTestCase {
    // Issue #289: a rich message's InstantPage collage holding one 1280x511 photo (aspect ratio above 2, which
    // forces the line-packing path) trapped on `1 ..< count - 1` with count 1 when its channel post was opened.
    func testSingleWideItemFillsWidth() {
        let (frames, size) = chatMessageBubbleMosaicLayout(maxSize: CGSize(width: 330.0, height: 330.0), itemSizes: [CGSize(width: 1280.0, height: 511.0)])
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames[0].0, CGRect(x: 0.0, y: 0.0, width: 330.0, height: 131.0))
        XCTAssertEqual(frames[0].1, [.top, .bottom, .left, .right])
        XCTAssertEqual(size, CGSize(width: 330.0, height: 131.0))
    }

    // One item that does not force the line packing used to get a zero frame, so the collage showed nothing.
    func testSingleRegularItemFillsWidth() {
        let (frames, size) = chatMessageBubbleMosaicLayout(maxSize: CGSize(width: 330.0, height: 330.0), itemSizes: [CGSize(width: 1280.0, height: 960.0)])
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames[0].0, CGRect(x: 0.0, y: 0.0, width: 330.0, height: 247.0))
        XCTAssertEqual(frames[0].1, [.top, .bottom, .left, .right])
        XCTAssertEqual(size, CGSize(width: 330.0, height: 247.0))
    }

    // A tall single item is capped at the maximum height, like the album cells it stands for.
    func testSingleTallItemIsCappedAtMaxHeight() {
        let (frames, size) = chatMessageBubbleMosaicLayout(maxSize: CGSize(width: 330.0, height: 330.0), itemSizes: [CGSize(width: 500.0, height: 1000.0)])
        XCTAssertEqual(frames.map(\.0), [CGRect(x: 0.0, y: 0.0, width: 330.0, height: 330.0)])
        XCTAssertEqual(size, CGSize(width: 330.0, height: 330.0))
    }

    // An unresolved item (no dimensions) still reserves a visible cell.
    func testSingleUnresolvedItemIsSquare() {
        let (frames, _) = chatMessageBubbleMosaicLayout(maxSize: CGSize(width: 330.0, height: 330.0), itemSizes: [CGSize()])
        XCTAssertEqual(frames.map(\.0), [CGRect(x: 0.0, y: 0.0, width: 330.0, height: 330.0)])
    }

    // Malformed dimensions (no width, a negative side) never give a cell of infinite or negative height.
    func testSingleItemWithMalformedSizeGetsMaxHeight() {
        for itemSize in [CGSize(width: 0.0, height: 100.0), CGSize(width: 1280.0, height: -511.0), CGSize(width: -1280.0, height: 511.0)] {
            let (frames, size) = chatMessageBubbleMosaicLayout(maxSize: CGSize(width: 330.0, height: 330.0), itemSizes: [itemSize])
            XCTAssertEqual(frames.map(\.0), [CGRect(x: 0.0, y: 0.0, width: 330.0, height: 330.0)], "\(itemSize)")
            XCTAssertEqual(size, CGSize(width: 330.0, height: 330.0), "\(itemSize)")
        }
    }

    func testNoItems() {
        let (frames, size) = chatMessageBubbleMosaicLayout(maxSize: CGSize(width: 330.0, height: 330.0), itemSizes: [])
        XCTAssertTrue(frames.isEmpty)
        XCTAssertEqual(size, CGSize())
    }

    // Two items where one is wider than 2:1 take the line packing with the smallest count it accepts: one row each.
    func testTwoItemsWithWideItemStackInRows() {
        let (frames, _) = chatMessageBubbleMosaicLayout(maxSize: CGSize(width: 330.0, height: 330.0), itemSizes: [CGSize(width: 1280.0, height: 511.0), CGSize(width: 1000.0, height: 1000.0)])
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames[0].1, [.top, .left, .right])
        XCTAssertEqual(frames[1].1, [.bottom, .left, .right])
        XCTAssertGreaterThan(frames[1].0.minY, frames[0].0.maxY)
    }
}
