import CoreGraphics

/// What a released drag of the page does (plan 2: the page on CoreList's engine).
public enum ProfilePageRelease: Equatable {
    /// The engine's own deceleration (stopping dead at the page's end, as `bounces = false` did).
    case free
    /// Rests where it is.
    case stop
    /// The pull's stretch springs back to the top (`smooth(0.42)`).
    case returnToTop
    /// The end overscroll springs back to the end (`smooth(0.42)`).
    case returnToEnd(CGFloat)
    /// A spring to rest or the hidden stop (`smooth(0.45)`, `profileScrollSnap`'s `.settle`).
    case settle(CGFloat)
    /// A deceleration that rests on the target (`profileScrollSnap`'s `.decelerate`).
    case decelerate(CGFloat)
}

/// Today's `scrollViewWillEndDragging` and the pan's `.ended` as one rule. A drag the pull held (`isHeld`) that ends
/// outside a plain scroll (stretched, past the end, or on the expanded photo) returns to the edge it left or stays;
/// otherwise, where the page snaps (`snaps`: no loan, editing, search or pane navigation content), `profileScrollSnap`
/// decides from the release velocity (pt/s, offset-signed) and the engine's projected rest; elsewhere it glides.
/// `scrollsPastEnd`: under a scroll chain (plan 4) past the end is the pinned tab's content (one combined offset): a
/// release that comes to rest there glides, wherever it starts; one from there that comes back into the page snaps as a
/// release at the end would.
public func profilePageRelease(offset: CGFloat, velocity: CGFloat, projectedRest: CGFloat, maxOffset: CGFloat, isHeld: Bool, isPhotoExpanded: Bool, snaps: Bool, collapsedScroll: CGFloat, hiddenScroll: CGFloat, pinnedOffset: CGFloat?, scrollsPastEnd: Bool = false) -> ProfilePageRelease {
    let maxOffset = max(0.0, maxOffset)
    let isPlainScroll = offset >= 0.0 && (offset <= maxOffset + 0.5 || scrollsPastEnd) && !isPhotoExpanded
    if isHeld && !isPlainScroll {
        if offset < -0.5 {
            return .returnToTop
        }
        if offset > maxOffset + 0.5 {
            return .returnToEnd(maxOffset)
        }
        return .stop
    }
    guard snaps else {
        return .free
    }
    var offset = offset
    if scrollsPastEnd {
        if projectedRest > maxOffset + 0.5 {
            // It comes to rest in the tab: the chain's motion, from the page's range too (a fling up carries on).
            return .free
        }
        if offset > maxOffset + 0.5 {
            if projectedRest >= maxOffset - 0.5 {
                // It comes to rest on the pin.
                return .free
            }
            offset = maxOffset
        }
    }
    switch profileScrollSnap(offset: offset, velocity: velocity, proposedTarget: projectedRest, collapsedScroll: collapsedScroll, hiddenScroll: hiddenScroll, pinnedOffset: pinnedOffset, maxOffset: maxOffset) {
    case let .settle(target):
        return .settle(target)
    case let .decelerate(target):
        return .decelerate(target)
    case nil:
        return .free
    }
}
