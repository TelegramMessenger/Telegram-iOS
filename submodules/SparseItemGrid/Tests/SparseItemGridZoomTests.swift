import XCTest
import UIKit
@testable import SparseItemGrid

/// The user's call (2026-11-16): no zoom on SparseItemGrid. There is no pinch, and a level is a column count set at
/// once (the killswitch Media pane's stored level), with no transition to wait for.
final class SparseItemGridZoomTests: XCTestCase {
    func testTheGridHasNoPinch() {
        let (grid, _, _) = makeGrid(count: 300, testCase: self)
        XCTAssertFalse(grid.view.gestureRecognizers?.contains { $0 is UIPinchGestureRecognizer } ?? false)
    }

    func testASetLevelChangesTheColumnsAtOnce() {
        let (grid, _, _) = makeGrid(count: 300, testCase: self)
        guard let before = grid.frameForItem(at: 0)?.width else {
            return XCTFail("item 0 laid out")
        }
        grid.setZoomLevel(level: SparseItemGrid.ZoomLevel(rawValue: 5))
        guard let after = grid.frameForItem(at: 0)?.width else {
            return XCTFail("item 0 laid out at the new level")
        }
        XCTAssertLessThan(after, before)
        XCTAssertNotNil(grid.hitTestResultForScrolling(), "no zoom transition runs (the grid answers nil during one)")
    }
}
