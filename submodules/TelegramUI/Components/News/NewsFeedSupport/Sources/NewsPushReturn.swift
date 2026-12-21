import Foundation

/// Whether News's next showing is the return from a screen pushed over it (a channel opened from a post), which only
/// offers For you's fresh feed: the pop already shows the stored one. A tab switch is no push, and leaving the tab ends a
/// push's return that never came (popped to the root while another tab was selected; the review of 2026-12-16), so the
/// next showing decides as any open.
public struct NewsPushReturn: Equatable {
    private var isPending = false

    public init() {
    }

    /// For you's opening may swap the feed (`newsForYouOpening`'s `mayReplace`).
    public var mayReplace: Bool {
        return !self.isPending
    }

    /// News left the screen: `pushedOver` when a screen was pushed over it rather than another tab selected.
    public mutating func disappeared(pushedOver: Bool) {
        self.isPending = pushedOver
    }

    /// News is no longer the selected tab.
    public mutating func leftTab() {
        self.isPending = false
    }

    /// News is on screen again: whether this showing's open may swap the feed. The return is used up.
    public mutating func appeared() -> Bool {
        let mayReplace = self.mayReplace
        self.isPending = false
        return mayReplace
    }
}
