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

    // MARK: - ScrollChainLockState: the rule as a host applies it over time, with its hold

    /// A host's hold (a chat's focused poll add-option field) is never undone by the lock: the jump to the poll stays
    /// while the page pins, and the history's scrolling stays off (final review I1, 2026-11-17).
    func testTheLockNeverReturnsAHeldTrailer() {
        var state = ScrollChainLockState()
        XCTAssertEqual(state.decide(isLocked: true, isChained: false, isHeld: true, isMoving: false, isAtTop: false),
                       ScrollChainLockDecision(returnsToTop: false, blocksScroll: true))
        XCTAssertEqual(state.decide(isLocked: false, isChained: false, isHeld: true, isMoving: false, isAtTop: false),
                       ScrollChainLockDecision(returnsToTop: false, blocksScroll: true))
    }

    /// Rejoining the chain under the lock (the hold ended with the page below the pin) is the lock beginning: a trailer
    /// left off its top returns at rest, once, or the page's next drag would snap it to its top.
    func testRejoiningTheChainUnderTheLockReturnsATrailerLeftOffItsTop() {
        var state = ScrollChainLockState()
        _ = state.decide(isLocked: true, isChained: true, isHeld: false, isMoving: false, isAtTop: true)
        _ = state.decide(isLocked: true, isChained: false, isHeld: true, isMoving: false, isAtTop: false)
        XCTAssertEqual(state.decide(isLocked: true, isChained: true, isHeld: false, isMoving: false, isAtTop: false),
                       ScrollChainLockDecision(returnsToTop: true, blocksScroll: false))
        XCTAssertEqual(state.decide(isLocked: true, isChained: true, isHeld: false, isMoving: false, isAtTop: false),
                       ScrollChainLockDecision(returnsToTop: false, blocksScroll: false), "once")
    }

    /// Unheld, the state is `scrollChainLockDecision` with the lock's beginning tracked: the lock that begins returns a
    /// chained trailer at rest, a lock already applied does not, and unchained the lock returns and blocks.
    func testTheStateIsTheRuleWithTheLocksBeginning() {
        var state = ScrollChainLockState()
        XCTAssertEqual(state.decide(isLocked: true, isChained: true, isHeld: false, isMoving: false, isAtTop: false),
                       ScrollChainLockDecision(returnsToTop: true, blocksScroll: false))
        XCTAssertEqual(state.decide(isLocked: true, isChained: true, isHeld: false, isMoving: false, isAtTop: false),
                       ScrollChainLockDecision(returnsToTop: false, blocksScroll: false))
        XCTAssertEqual(state.decide(isLocked: false, isChained: true, isHeld: false, isMoving: false, isAtTop: false),
                       ScrollChainLockDecision(returnsToTop: false, blocksScroll: false))
        XCTAssertEqual(state.decide(isLocked: true, isChained: true, isHeld: false, isMoving: true, isAtTop: false),
                       ScrollChainLockDecision(returnsToTop: false, blocksScroll: false), "begins while moving: left to the chain")
        XCTAssertEqual(state.decide(isLocked: true, isChained: false, isHeld: false, isMoving: false, isAtTop: false),
                       ScrollChainLockDecision(returnsToTop: true, blocksScroll: true))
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
