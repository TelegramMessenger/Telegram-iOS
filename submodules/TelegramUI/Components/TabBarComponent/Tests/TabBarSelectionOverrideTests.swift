import XCTest
@testable import TabBarComponent

/// A tapped item shows as selected before its tab becomes current; the owner's selection takes over again.
final class TabBarSelectionOverrideTests: XCTestCase {
    func testTappedItemStaysSelectedUntilTheOwnerCatchesUp() {
        XCTAssertEqual(tabBarRetainedOverrideSelectedId(override: 3, previousSelectedId: 1, selectedId: 1, ids: [1, 2, 3]), 3)
    }
    
    func testOwnerSelectingTheTappedItemEndsTheOverride() {
        XCTAssertNil(tabBarRetainedOverrideSelectedId(override: 3, previousSelectedId: 1, selectedId: 3, ids: [1, 2, 3]))
    }
    
    func testOwnerSelectingAnotherItemWins() {
        XCTAssertNil(tabBarRetainedOverrideSelectedId(override: 3, previousSelectedId: 3, selectedId: 1, ids: [1, 2, 3]))
    }
    
    /// Hiding the selected Calls tab: the bar must not keep the lens on an item it no longer has.
    func testRemovedItemEndsTheOverride() {
        XCTAssertNil(tabBarRetainedOverrideSelectedId(override: 1, previousSelectedId: 1, selectedId: 2, ids: [2, 3]))
        XCTAssertNil(tabBarRetainedOverrideSelectedId(override: 1, previousSelectedId: 2, selectedId: 2, ids: [2, 3]))
    }
    
    func testNoOverride() {
        XCTAssertNil(tabBarRetainedOverrideSelectedId(override: nil as Int?, previousSelectedId: 1, selectedId: 2, ids: [1, 2]))
    }
}
