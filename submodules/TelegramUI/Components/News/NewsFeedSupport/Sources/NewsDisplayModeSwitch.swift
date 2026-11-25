import Foundation
import CoreGraphics

// The header's Compact / Expanded switch, the pinch and the stored choice (`NewsScreenNode`, `NewsHeaderView`,
// `NewsDisplayModeButtonComponent`). The mode is a Bool here (`intoExpanded`): `NewsFeedDisplayMode` is
// TelegramUIPreferences', which this module does not link.

/// The animation that leads into a mode. It ends on the arrows of the action a tap then takes: outward (Expand) in
/// Compact, inward (Collapse) in Expanded.
public func newsDisplayModeAnimationName(intoExpanded: Bool) -> String {
    return intoExpanded ? "anim_expandtocollapse" : "anim_collapsetoexpand"
}

/// The frame the animation into the new mode starts on when a change is turned back while the animation into the old
/// one still plays. The two are each other's reverse, so the new one starts as far from its end as the old one had come
/// from its start. `reachedFrame` is the old animation's last drawn frame of its `reachedLastFrame`, `lastFrame` the new
/// one's last. Nil while the old one's length is unknown: the new one plays from its start.
public func newsDisplayModeReverseStartFrame(reachedFrame: Int, reachedLastFrame: Int, lastFrame: Int) -> Int? {
    guard reachedLastFrame > 0 else {
        return nil
    }
    let progress = CGFloat(reachedFrame) / CGFloat(reachedLastFrame)
    return max(0, min(lastFrame, Int(round((1.0 - progress) * CGFloat(lastFrame)))))
}

/// Whether the header's switch and the pinch may change the feed's mode now. Not with the search open (it hides the
/// row), and not while the pages move: a tab's shutter, a swipe from its `.began` and its release's settle. A change
/// then would morph only the page on screen and switch the one sliding beside it at once.
public func newsDisplayModeSwitchIsAvailable(isSearchActive: Bool, isTabSwitching: Bool, isPagerDragging: Bool, pagerFraction: CGFloat, isPagerSettling: Bool) -> Bool {
    return !isSearchActive && !isTabSwitching && !newsPagerIsSwiping(isDragging: isPagerDragging, fraction: pagerFraction) && !isPagerSettling
}

/// Whether the switch's arrows play their animation for a change of mode: only a change made with News on screen
/// (`isAnimated`), and not under Reduce Motion, the app's or the system's.
public func newsDisplayModeArrowsAnimate(isAnimated: Bool, appReducesMotion: Bool, systemReducesMotion: Bool) -> Bool {
    return isAnimated && !appReducesMotion && !systemReducesMotion
}

/// Whether a change of mode ends the header's glass hold before the switch updates. While the transition's glass
/// finishes above the bar its capsules are out of the window, and an animation that starts out of the window stops on
/// its end frame. A change that does not animate is left to the hold's own comparison of the bar's content.
public func newsDisplayModeChangeHandsOverGlassFirst(arrowsAnimate: Bool, isGlassHeld: Bool) -> Bool {
    return arrowsAnimate && isGlassHeld
}

/// The stored choice as the screen takes it. The first read applies at once; a later one (another account's News, the
/// tab bar's menu on another screen) morphs. A read while the screen's own save is out is an older choice of its own,
/// not a change: two quick taps of the switch save twice, and the first save's report would turn the feed back. Such a
/// read still counts as the first, so later changes morph.
public struct NewsDisplayModeReports {
    public enum Action: Equatable {
        case ignore
        case apply(animated: Bool)
    }

    public private(set) var savesInFlight = 0
    public private(set) var hasReceived = false

    public init() {
    }

    public mutating func saveStarted() {
        self.savesInFlight += 1
    }

    public mutating func saveEnded() {
        self.savesInFlight = max(0, self.savesInFlight - 1)
    }

    /// A stored choice was read.
    public mutating func reported() -> Action {
        if self.savesInFlight > 0 {
            self.hasReceived = true
            return .ignore
        }
        let animated = self.hasReceived
        self.hasReceived = true
        return .apply(animated: animated)
    }
}
