import XCTest
import UIKit
import AsyncDisplayKit
@testable import SparseItemGrid

/// VoiceOver without a scroll view, as MediaGrid's (`MediaGridAccessibilityTests`): the viewport lists the items on
/// screen plus a row each side, a focused item scrolls in with part of the next row showing, and the three-finger swipe
/// pages the band.
final class SparseItemGridAccessibilityTests: XCTestCase {
    private let height: CGFloat = 844.0

    private func makeAccessibleGrid() -> (SparseItemGrid, ASDisplayNode) {
        let (grid, binding, _) = makeGrid(count: 3000, testCase: self)
        binding.accessibilityLabels = true
        guard let viewport = grid.viewportNode else {
            XCTFail("a viewport")
            return (grid, grid)
        }
        return (grid, viewport)
    }

    private func itemElements(_ viewport: ASDisplayNode) -> [UIAccessibilityElement] {
        return (viewport.accessibilityElements ?? []).compactMap { $0 as? UIAccessibilityElement }
    }

    func testElementsListTheItemsOnScreenPlusARowEachSide() {
        let (grid, viewport) = self.makeAccessibleGrid()
        grid.scrollWithDelta(2000.0)
        let elements = self.itemElements(viewport)
        XCTAssertFalse(elements.isEmpty)
        let frames = elements.map(\.accessibilityFrameInContainerSpace)
        guard let rowHeight = grid.frameForItem(at: 0)?.height else {
            return XCTFail("a layout")
        }
        for frame in frames {
            XCTAssertTrue(frame.maxY > -rowHeight - 2.0 && frame.minY < self.height + rowHeight + 2.0, "\(frame) within a row of the screen")
        }
        XCTAssertTrue(frames.contains { $0.maxY <= 0.5 }, "the row wholly above the screen")
        XCTAssertTrue(frames.contains { $0.minY >= self.height - 0.5 }, "the row wholly below the screen")
        let onScreen = (0 ..< 3000).filter { index in
            guard let frame = grid.frameForItem(at: index) else {
                return false
            }
            return frame.minY >= 0.0 && frame.maxY <= self.height
        }
        XCTAssertEqual(elements.filter { $0.accessibilityFrameInContainerSpace.minY >= 0.0 && $0.accessibilityFrameInContainerSpace.maxY <= self.height }.count, onScreen.count)
        XCTAssertTrue(elements.allSatisfy { $0.accessibilityContainer as AnyObject? === viewport.view })
    }

    func testFocusingARowBelowTheBandScrollsItInWithPartOfTheNextRow() {
        let (grid, viewport) = self.makeAccessibleGrid()
        grid.scrollWithDelta(2000.0)
        var focusedRects: [CGRect] = []
        grid.accessibilityItemFocused = { rect in
            focusedRects.append(rect)
        }
        guard let below = self.itemElements(viewport).first(where: { $0.accessibilityFrameInContainerSpace.maxY > self.height + 1.0 }) else {
            return XCTFail("a row below the band")
        }
        let frame = below.accessibilityFrameInContainerSpace
        below.accessibilityElementDidBecomeFocused()
        XCTAssertEqual(grid.scrollingOffset, 2000.0 + frame.maxY - (self.height - 22.0), accuracy: 0.5)
        XCTAssertEqual(below.accessibilityFrameInContainerSpace.maxY, self.height - 22.0, accuracy: 0.5, "the element's frame follows the scroll")
        XCTAssertEqual(focusedRects.last?.maxY ?? .nan, self.height - 22.0, accuracy: 0.5, "the host is told where it is now")
    }

    func testFocusingARowInsideTheBandLeavesTheOffset() {
        let (grid, viewport) = self.makeAccessibleGrid()
        grid.scrollWithDelta(2000.0)
        guard let inside = self.itemElements(viewport).first(where: { $0.accessibilityFrameInContainerSpace.minY > 100.0 && $0.accessibilityFrameInContainerSpace.maxY < self.height - 100.0 }) else {
            return XCTFail("a row inside the band")
        }
        inside.accessibilityElementDidBecomeFocused()
        XCTAssertEqual(grid.scrollingOffset, 2000.0)
    }

    func testAccessibilityScrollPages() {
        let (grid, viewport) = self.makeAccessibleGrid()
        grid.scrollWithDelta(2000.0)
        XCTAssertTrue(viewport.accessibilityScroll(.down))
        XCTAssertEqual(grid.scrollingOffset, 2000.0 + self.height, accuracy: 0.5, "a page of the band")
        XCTAssertTrue(viewport.accessibilityScroll(.up))
        XCTAssertEqual(grid.scrollingOffset, 2000.0, accuracy: 0.5)
        grid.scrollWithDelta(-2000.0)
        XCTAssertFalse(viewport.accessibilityScroll(.up), "nothing above the top")
        XCTAssertFalse(viewport.accessibilityScroll(.left))
    }
}
