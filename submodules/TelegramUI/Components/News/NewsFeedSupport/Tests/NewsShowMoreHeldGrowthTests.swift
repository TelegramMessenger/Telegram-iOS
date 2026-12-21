import XCTest
import CoreGraphics
@testable import NewsFeedSupport

final class NewsShowMoreHeldGrowthTests: XCTestCase {
    func testAnExpansionThatEndsOnScreenHoldsNothing() {
        XCTAssertEqual(newsShowMoreHeldGrowth(growth: 200.0, newEdge: 700.0, visibleBottom: 874.0), 0.0)
        XCTAssertEqual(newsShowMoreHeldGrowth(growth: 200.0, newEdge: 874.0, visibleBottom: 874.0), 0.0)
    }

    func testAnExpansionPastTheScreenHoldsWhatLiesBeyondIt() {
        // The cut's edge at 600 on an 874 pt screen, 1500 pt of hidden lines: 274 pt animate, 1226 come at once.
        XCTAssertEqual(newsShowMoreHeldGrowth(growth: 1500.0, newEdge: 2100.0, visibleBottom: 874.0), 1226.0)
    }

    func testAnEdgeAlreadyOffScreenHoldsTheWholeGrowth() {
        XCTAssertEqual(newsShowMoreHeldGrowth(growth: 300.0, newEdge: 1300.0, visibleBottom: 874.0), 300.0)
    }

    func testAShrinkHoldsNothing() {
        XCTAssertEqual(newsShowMoreHeldGrowth(growth: -300.0, newEdge: 1300.0, visibleBottom: 874.0), 0.0)
        XCTAssertEqual(newsShowMoreHeldGrowth(growth: 0.0, newEdge: 1300.0, visibleBottom: 874.0), 0.0)
    }

    func testASliverIsNotHeld() {
        XCTAssertEqual(newsShowMoreHeldGrowth(growth: 300.0, newEdge: 874.5, visibleBottom: 874.0), 0.0)
        XCTAssertEqual(newsShowMoreHeldGrowth(growth: 300.0, newEdge: 875.0, visibleBottom: 874.0), 1.0)
    }
}
