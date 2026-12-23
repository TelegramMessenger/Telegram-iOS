import Foundation

/// A screen update asked for while the screen is updating, kept for the next main-queue turn. The screen's host traps on
/// a nested update (`ComponentHostView`: `precondition(!isUpdating)`), and a page's pass reaches the header model
/// synchronously: a list's offset report changes its page's state (the hidden row's reveal, the visible rows), which the
/// header model follows and turns into a screen update. One flush serves every request kept meanwhile; the kept
/// transition is the latest, except that an immediate one never replaces an animated one.
public struct ChatListV2DeferredUpdate<Transition> {
    public private(set) var pending: Transition?

    public init() {
        self.pending = nil
    }

    /// Keeps `transition`. True when nothing was kept before it, so the caller schedules the flush.
    public mutating func keep(_ transition: Transition, isImmediate: (Transition) -> Bool) -> Bool {
        if let pending = self.pending {
            if !isImmediate(transition) || isImmediate(pending) {
                self.pending = transition
            }
            return false
        }
        self.pending = transition
        return true
    }

    /// The kept transition, once.
    public mutating func take() -> Transition? {
        let pending = self.pending
        self.pending = nil
        return pending
    }
}

/// Whether a hidden row (the archive hidden by default, a hidden General topic) at `index` counts as on screen, with
/// `firstVisible ... lastVisible` the rows that have height and intersect the viewport: from the row just above the first
/// visible one, collapsed too, as the old list counted it (CLN:2939, `max(0, firstIndex - 1)`). A hidden row stays
/// collapsed (no height) until the page's data catches up with its reveal; counted only by its height, a pass in between
/// read it as gone and undid the reveal.
public func chatListV2CountsHiddenRow(index: Int, firstVisible: Int, lastVisible: Int) -> Bool {
    return index >= firstVisible - 1 && index <= lastVisible
}
