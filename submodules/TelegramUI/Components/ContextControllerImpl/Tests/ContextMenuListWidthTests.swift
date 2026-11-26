import XCTest
import CoreGraphics
@testable import ContextControllerImpl

/// A list menu's widths: 220pt at least, its items laid out in 240pt (longer titles truncate). A menu whose titles run
/// long in some languages widens both (Profile v2's video chat menu: 20pt, the user's call of 2026-11-26).
final class ContextMenuListWidthTests: XCTestCase {
    func testTheStandardWidths() {
        let widths = contextMenuListStandardWidths(minimumListWidth: nil, listWidthIncrease: 0.0)
        XCTAssertEqual(widths.min, 220.0)
        XCTAssertEqual(widths.max, 240.0)
    }

    func testAnIncreaseWidensTheFloorAndTheItemsWidth() {
        let widths = contextMenuListStandardWidths(minimumListWidth: nil, listWidthIncrease: 20.0)
        XCTAssertEqual(widths.min, 240.0)
        XCTAssertEqual(widths.max, 260.0)
    }

    func testAnIncreaseAddsToALoweredFloor() {
        let widths = contextMenuListStandardWidths(minimumListWidth: 180.0, listWidthIncrease: 20.0)
        XCTAssertEqual(widths.min, 200.0)
        XCTAssertEqual(widths.max, 260.0)
    }
}
