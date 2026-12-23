import Foundation
import UIKit

/// The fraction of its duration at which an animation that `CALayer.animate(..., timingFunction:duration:)` builds first
/// covers `progress` of the way from its start value to its end value.
///
/// It reads the curve off the animation `makeAnimation` returns for these arguments, so it follows every special case
/// there: `kCAMediaTimingFunctionSpring` is a bezier at most durations but a `CASpringAnimation` at others, and an
/// unknown name runs as ease-in-ease-out. A spring that overshoots answers its first crossing.
public func layerAnimationTimeFraction(reachingProgress progress: CGFloat, timingFunction: String, duration: Double) -> Double {
    let animation = CALayer().makeAnimation(from: 0.0 as NSNumber, to: 1.0 as NSNumber, keyPath: "opacity", timingFunction: timingFunction, duration: duration)

    let value: (CGFloat) -> CGFloat
    if let animation = animation as? CASpringAnimation {
        // A spring runs its own settling duration, time-scaled onto `duration`: the same fraction of either.
        value = { t in
            return springAnimationValueAt(animation, t)
        }
    } else if let timingFunction = (animation as? CABasicAnimation)?.timingFunction {
        var c1: [Float] = [0.0, 0.0]
        var c2: [Float] = [0.0, 0.0]
        timingFunction.getControlPoint(at: 1, values: &c1)
        timingFunction.getControlPoint(at: 2, values: &c2)
        value = { t in
            return bezierPoint(CGFloat(c1[0]), CGFloat(c1[1]), CGFloat(c2[0]), CGFloat(c2[1]), t)
        }
    } else {
        value = { t in
            return t
        }
    }

    // The first sample at or past `progress`, then halve the step that crossed it.
    let steps = 100
    var lower: CGFloat = 0.0
    var upper: CGFloat = 1.0
    for i in 1 ... steps {
        let t = CGFloat(i) / CGFloat(steps)
        if value(t) >= progress {
            upper = t
            break
        }
        lower = t
    }
    for _ in 0 ..< 16 {
        let t = (lower + upper) * 0.5
        if value(t) >= progress {
            upper = t
        } else {
            lower = t
        }
    }
    return Double(upper)
}
