import CoreGraphics

/// Where a released scroll comes to rest.
public enum ProfileScrollSnap: Equatable {
    /// At rest or hidden, for a release inside the header's range: the page's own settle, `smooth(0.45)` on the motion
    /// clock from the release's velocity (F §3.7), so a slow release starts slowly and the title's morph shows (UIKit's
    /// deceleration to a changed target starts at its fastest).
    case settle(CGFloat)
    /// UIKit's deceleration to the target: the tabs' pin, whose end hands the fling on to the tab (today's, C §3.4); and
    /// the header's stops for a release from above them, already gliding at the finger's speed, which a spring over that
    /// distance would only speed up.
    case decelerate(CGFloat)
}

/// Where a released scroll settles, or nil to let it decelerate freely. Inside the header's range (below the hidden
/// stop) the projection `offset + 0.2·velocity` (pt/s, positive up the page) settles at rest or hidden at the collapsed
/// scroll's half (F §3.7; the hidden stop is below the buttons at the user's request, 2026-11-11), never past the page's
/// end; where it leaves the page free, UIKit's own target (`proposedTarget`, where the deceleration would stop) is held
/// to the same rule. From above the hidden stop UIKit's own target decides, so a flick back to the top reaches it as
/// UIKit's glide would (the projection is far shorter). Within 32 pt of the tabs' pin it pins (today's, C §3.4).
public func profileScrollSnap(offset: CGFloat, velocity: CGFloat, proposedTarget: CGFloat, collapsedScroll: CGFloat, hiddenScroll: CGFloat, pinnedOffset: CGFloat?, maxOffset: CGFloat) -> ProfileScrollSnap? {
    let maxOffset = max(0.0, maxOffset)
    func snap(_ position: CGFloat, settles: Bool) -> ProfileScrollSnap? {
        let position = min(max(position, 0.0), maxOffset)
        if position < hiddenScroll {
            let target = position < collapsedScroll / 2.0 ? 0.0 : min(hiddenScroll, maxOffset)
            return settles ? .settle(target) : .decelerate(target)
        }
        if let pinnedOffset, abs(position - pinnedOffset) < 32.0 {
            return .decelerate(pinnedOffset)
        }
        return nil
    }
    if offset < hiddenScroll {
        let projection = offset + 0.2 * velocity
        // Tabs that pin before the hidden stop end the page at the pin: a release whose projection reaches it glides there
        // on UIKit's deceleration, whose end hands the fling on to the tab (today's, C §3.4); a spring would lose it.
        if let pinnedOffset, pinnedOffset < hiddenScroll, offset < pinnedOffset, projection >= pinnedOffset {
            return .decelerate(min(pinnedOffset, maxOffset))
        }
        return snap(projection, settles: true) ?? snap(proposedTarget, settles: true)
    }
    return snap(proposedTarget, settles: false)
}

/// The page's offset for the settle's value: a spring that starts fast toward its target can pass it, but the page never
/// goes past its top (into the pull's stretch) or its end.
public func profileSettleOffset(_ value: CGFloat, maxOffset: CGFloat) -> CGFloat {
    return min(max(value, 0.0), max(0.0, maxOffset))
}

/// The page's content height: the tabs' end when it has tabs, else at least the viewport; and always far enough for a
/// release's stop, as the prototype's `maxScroll = max(collapsedScroll, …)`, so a page never rests with the avatar
/// half-drawn into the island: the hidden stop without tabs, the collapsed header with them (the tabs' pin bounds it).
public func profileContentHeight(contentBottom: CGFloat, panesMaxY: CGFloat?, viewportHeight: CGFloat, collapsedScroll: CGFloat, hiddenScroll: CGFloat) -> CGFloat {
    if let panesMaxY {
        return max(panesMaxY, viewportHeight + collapsedScroll)
    }
    return max(viewportHeight, contentBottom, viewportHeight + hiddenScroll)
}
