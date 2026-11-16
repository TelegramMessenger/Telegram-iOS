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

/// `scrollChainLockDecision` as a host applies it over time (the embedded chat's history), with the host's own hold.
/// - A held trailer (`isHeld`: the chat holds its history's scrolling off by itself, a poll's add-option field focused)
///   is never moved by the lock, and its scrolling stays off: the lock returning it to its top undid the jump to the
///   poll while the page pinned (final review I1, 2026-11-17).
/// - The lock begins when it is first applied, and again when the trailer joins the page's chain under it: a held
///   trailer leaves the chain (the page unlinks it) and may rejoin off its top with the page below the pin, where the
///   chain's next drag would snap it there.
public struct ScrollChainLockState {
    private var appliedLock = false
    private var wasChained = false

    public init() {
    }

    public mutating func decide(isLocked: Bool, isChained: Bool, isHeld: Bool, isMoving: Bool, isAtTop: Bool) -> ScrollChainLockDecision {
        let joinedChain = isChained && !self.wasChained
        let lockBegan = isLocked && (!self.appliedLock || joinedChain)
        self.appliedLock = isLocked
        self.wasChained = isChained
        if isHeld {
            return ScrollChainLockDecision(returnsToTop: false, blocksScroll: true)
        }
        return scrollChainLockDecision(isLocked: isLocked, lockBegan: lockBegan, isChained: isChained, isMoving: isMoving, isAtTop: isAtTop)
    }
}
