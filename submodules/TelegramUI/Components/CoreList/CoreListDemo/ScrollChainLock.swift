import Foundation

/// What a scroll chain's trailer does about its host's lock (a profile tab while the page is below its pin).
public struct ScrollChainLockDecision: Equatable {
    /// The trailer goes back to its top.
    public let returnsToTop: Bool
    /// The trailer's own scrolling is off (`PhysicsScrollEngine.isScrollEnabled`).
    public let blocksScroll: Bool

    public init(returnsToTop: Bool, blocksScroll: Bool) {
        self.returnsToTop = returnsToTop
        self.blocksScroll = blocksScroll
    }
}

/// The lock's rule for a trailer (MediaGrid's, shared by the profile's list tabs).
/// - Unchained, the trailer scrolls alone: the lock returns it to its top and blocks it.
/// - Chained, the page and the trailer share one drag: the lock returns the trailer to its top only as the lock begins
///   (`lockBegan`) with nothing moving, and never blocks it, since a blocked trailer halts and stalls the chain.
public func scrollChainLockDecision(isLocked: Bool, lockBegan: Bool, isChained: Bool, isMoving: Bool, isAtTop: Bool) -> ScrollChainLockDecision {
    guard isLocked else {
        return ScrollChainLockDecision(returnsToTop: false, blocksScroll: false)
    }
    if !isChained {
        return ScrollChainLockDecision(returnsToTop: !isAtTop, blocksScroll: true)
    }
    return ScrollChainLockDecision(returnsToTop: lockBegan && !isMoving && !isAtTop, blocksScroll: false)
}
