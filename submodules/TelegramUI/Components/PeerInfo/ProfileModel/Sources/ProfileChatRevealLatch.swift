import CoreGraphics

/// The chat tabs' reveal (`profileChatWallpaperReveal`) and the look switch dispatched for it. A tab change (a swipe let go)
/// and the pin run the switch on the next main-queue turn; a layout in between (the tabs' own update) computes the reveal
/// from the old tab with the swipe already gone, and applying it would snap the backdrop back before the switch animates
/// from there. While a switch is pending, layouts keep the reveal on screen.
public struct ProfileChatRevealLatch: Equatable {
    /// The reveal on screen.
    public private(set) var applied: CGFloat = 0.0
    private var generation = 0
    private var pendingGeneration: Int?

    public init() {
    }

    public var isSwitchPending: Bool {
        return self.pendingGeneration != nil
    }

    /// A switch is dispatched: until it runs (`endSwitch`), layouts keep the applied reveal.
    public mutating func beginSwitch() -> Int {
        self.generation += 1
        self.pendingGeneration = self.generation
        return self.generation
    }

    /// The switch runs: whether it is the latest one dispatched (an older one stands down, the newer still pending).
    public mutating func endSwitch(_ generation: Int) -> Bool {
        guard self.pendingGeneration == generation else {
            return false
        }
        self.pendingGeneration = nil
        return true
    }

    /// The reveal a layout applies: `computed`, unless a switch is pending.
    public func reveal(computed: CGFloat) -> CGFloat {
        return self.pendingGeneration != nil ? self.applied : computed
    }

    public mutating func apply(_ reveal: CGFloat) {
        self.applied = reveal
    }

    /// How a layout outside the look switch moves the reveal to `reveal(computed:)`.
    public enum Motion: Equatable {
        /// Nothing to move: the same reveal, or a switch pending (it holds the one on screen).
        case unchanged
        /// A swipe under way: at once, with the finger.
        case follow
        /// Any other change (a swipe let go on its own tab, the wallpaper arriving under a pinned chat tab): eased
        /// over the switch's duration.
        case ease
    }

    public func motion(computed: CGFloat, isSwiping: Bool) -> Motion {
        let target = self.reveal(computed: computed)
        if abs(target - self.applied) <= 0.001 {
            return .unchanged
        }
        return isSwiping ? .follow : .ease
    }
}
