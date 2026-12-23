import Foundation
import QuartzCore

/// The layer whose local time a motion's timelines are on, held weakly: the content's, which a recording of the motion
/// does not own (a CoreList flight's is its scroll host's, `CoreVirtualListView.scrollGestureHostView`). nil is media
/// time, as in `CALayer.convertTime(_:from:)`.
///
/// A recording plays its keyframes on other layers than the content's, so it gives each the motion's begin time in that
/// layer's own time (`target.convertTime(time, from: clock)`): it differs from the content's under any superlayer's
/// `speed`, `timeOffset` or `beginTime`. Core Animation clamps a time before a layer's own start to 0, so tests take
/// real times (now), not small made-up ones.
public final class MotionClock {
    public weak var layer: CALayer?

    public init(layer: CALayer? = nil) {
        self.layer = layer
    }

    /// Now on this clock.
    public func now() -> CFTimeInterval {
        let time = CACurrentMediaTime()
        return self.layer?.convertTime(time, from: nil) ?? time
    }
}
