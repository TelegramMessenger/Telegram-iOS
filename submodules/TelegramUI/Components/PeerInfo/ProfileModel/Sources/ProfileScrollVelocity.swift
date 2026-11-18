import Foundation
import CoreGraphics

/// The page's own scroll velocity (points per millisecond, offset-signed), from the offsets of successive frames: the
/// hand-off to a pinned tab reads it (`previous`, today's `previousVelocityM1`), replacing UIKit's private
/// `_verticalVelocity`. A frame at the same time as the last one is ignored.
public struct ProfileScrollVelocity {
    private var last: (offset: CGFloat, time: TimeInterval)?
    public private(set) var current: CGFloat = 0.0
    public private(set) var previous: CGFloat = 0.0

    public init() {
    }

    public mutating func note(offset: CGFloat, time: TimeInterval) {
        if let last = self.last {
            let milliseconds = (time - last.time) * 1000.0
            guard milliseconds > 0.0 else {
                return
            }
            self.previous = self.current
            self.current = (offset - last.offset) / CGFloat(milliseconds)
        }
        self.last = (offset, time)
    }

    public mutating func reset() {
        self.last = nil
        self.current = 0.0
        self.previous = 0.0
    }
}

/// The velocity a pinned tab off the scroll chain takes when the page's motion stops at the pin (points per
/// millisecond, as `_verticalVelocity` gave): the flight's exact speed where it meets the pin's stopping edge (`arrival`,
/// points per second: `ScrollFlight.stopArrival`), or the sampled frames' for a motion without one (`.stepped`).
public func profileTabHandOffVelocity(arrival: CGFloat?, sampled: CGFloat) -> CGFloat {
    if let arrival {
        return arrival / 1000.0
    }
    return sampled
}

/// VoiceOver's page step on the page (a `UIScrollView` did it): a page less 80 pt, toward the end when `scrollsDown`,
/// clamped to the page; nil when already at that end.
public func profileAccessibilityPageTarget(offset: CGFloat, scrollsDown: Bool, viewportHeight: CGFloat, maxOffset: CGFloat) -> CGFloat? {
    let maxOffset = max(0.0, maxOffset)
    let step = max(1.0, viewportHeight - 80.0)
    if scrollsDown {
        guard offset < maxOffset - 0.5 else {
            return nil
        }
        return min(offset + step, maxOffset)
    } else {
        guard offset > 0.5 else {
            return nil
        }
        return max(offset - step, 0.0)
    }
}

/// VoiceOver moved its focus to an element of the page at `elementMinY ... elementMaxY` (content coordinates): the offset
/// that brings it into the page's uncovered band (`topInset` below the viewport's top, `bottomInset` above its bottom),
/// moving as little as possible (an element taller than the band shows its top), clamped to the page; nil when it needs
/// no scroll. A `UIScrollView` did this for its descendants; the page is not one.
public func profileAccessibilityRevealOffset(elementMinY: CGFloat, elementMaxY: CGFloat, offset: CGFloat, viewportHeight: CGFloat, topInset: CGFloat, bottomInset: CGFloat, maxOffset: CGFloat) -> CGFloat? {
    let bandTop = offset + topInset
    let bandHeight = viewportHeight - topInset - bottomInset
    let bandBottom = bandTop + bandHeight
    let target: CGFloat
    if elementMinY < bandTop - 0.5 || elementMaxY - elementMinY > bandHeight {
        target = elementMinY - topInset
    } else if elementMaxY > bandBottom + 0.5 {
        target = elementMaxY - topInset - bandHeight
    } else {
        return nil
    }
    let clamped = min(max(target, 0.0), max(0.0, maxOffset))
    if abs(clamped - offset) < 0.5 {
        return nil
    }
    return clamped
}
