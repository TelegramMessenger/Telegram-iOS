import XCTest
@testable import CoreListDemo

/// `scrollChainLockDecision`: a profile tab's lock (the page below the pin). Unchained, the tab scrolls alone, so the lock
/// returns it to its top and blocks it; chained, the page and the tab share one drag, so the lock only returns the tab to
/// its top as the lock begins with nothing moving, and never blocks it (a blocked trailer would stall the chain).
final class ScrollChainLockTests: XCTestCase {
    private func decide(isLocked: Bool, lockBegan: Bool = false, isChained: Bool, isMoving: Bool = false, isAtTop: Bool) -> ScrollChainLockDecision {
        return scrollChainLockDecision(isLocked: isLocked, lockBegan: lockBegan, isChained: isChained, isMoving: isMoving, isAtTop: isAtTop)
    }

    func testUnlockedNothing() {
        for isChained in [false, true] {
            for isAtTop in [false, true] {
                XCTAssertEqual(self.decide(isLocked: false, lockBegan: true, isChained: isChained, isAtTop: isAtTop),
                               ScrollChainLockDecision(returnsToTop: false, blocksScroll: false))
            }
        }
    }

    func testUnchainedReturnsAndBlocks() {
        XCTAssertEqual(self.decide(isLocked: true, isChained: false, isAtTop: false), ScrollChainLockDecision(returnsToTop: true, blocksScroll: true))
        XCTAssertEqual(self.decide(isLocked: true, isChained: false, isAtTop: true), ScrollChainLockDecision(returnsToTop: false, blocksScroll: true))
    }

    func testChainedReturnsOnlyAsItBeginsAtRest() {
        XCTAssertEqual(self.decide(isLocked: true, lockBegan: true, isChained: true, isMoving: false, isAtTop: false),
                       ScrollChainLockDecision(returnsToTop: true, blocksScroll: false))
        XCTAssertEqual(self.decide(isLocked: true, lockBegan: false, isChained: true, isMoving: false, isAtTop: false),
                       ScrollChainLockDecision(returnsToTop: false, blocksScroll: false))
        XCTAssertEqual(self.decide(isLocked: true, lockBegan: true, isChained: true, isMoving: true, isAtTop: false),
                       ScrollChainLockDecision(returnsToTop: false, blocksScroll: false))
        XCTAssertEqual(self.decide(isLocked: true, lockBegan: true, isChained: true, isMoving: false, isAtTop: true),
                       ScrollChainLockDecision(returnsToTop: false, blocksScroll: false))
    }
}
