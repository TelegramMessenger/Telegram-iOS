import Foundation
import CoreGraphics

/// A damped spring, as SwiftUI and Display's `NavigationTransitionSpring` describe it: `response` seconds per
/// (undamped) period and a damping ratio (1 = critically damped, no overshoot).
public struct ScrollSpring: Equatable {
    public let response: TimeInterval
    public let dampingRatio: CGFloat

    public init(response: TimeInterval, dampingRatio: CGFloat) {
        self.response = response
        self.dampingRatio = dampingRatio
    }

    /// SwiftUI's `Spring(duration:bounce:)`, exactly as `Display/Source/NavigationTransitionSpring.swift`
    /// `init(duration:bounce:)` maps it: response = duration, dampingRatio = 1 − bounce for a bounce in 0...1
    /// (exactly 1 for 0), 1 / (1 + bounce) below 0. `ProfileMotion`'s `smooth(d)` is `(d, 0)`, `spring(d, b)` is `(d, b)`.
    public init(duration: TimeInterval, bounce: CGFloat) {
        self.response = duration
        if bounce >= 0.0 {
            self.dampingRatio = bounce == 0.0 ? 1.0 : 1.0 - bounce
        } else {
            self.dampingRatio = 1.0 / (1.0 + bounce)
        }
    }

    /// The state `time` seconds later moving toward `target` (velocity in units per second): the damped
    /// oscillator's exact solution, the same closed form as `NavigationTransitionSpring.advance`.
    func advance(value: CGFloat, velocity: CGFloat, target: CGFloat, time: CGFloat) -> (value: CGFloat, velocity: CGFloat) {
        let omega = 2.0 * CGFloat.pi / CGFloat(self.response)
        let x0 = value - target
        if self.dampingRatio < 1.0 {
            let zeta = self.dampingRatio
            let omegaD = omega * (1.0 - zeta * zeta).squareRoot()
            let decay = exp(-zeta * omega * time)
            let a = x0
            let b = (velocity + zeta * omega * x0) / omegaD
            let cosine = cos(omegaD * time)
            let sine = sin(omegaD * time)
            let x = decay * (a * cosine + b * sine)
            let v = decay * ((b * omegaD - zeta * omega * a) * cosine - (a * omegaD + zeta * omega * b) * sine)
            return (target + x, v)
        } else {
            let decay = exp(-omega * time)
            let a = x0
            let b = velocity + omega * x0
            return (target + (a + b * time) * decay, (b - omega * (a + b * time)) * decay)
        }
    }
}

/// Motion an engine plays without a drag (`PhysicsScrollEngine.play`). Velocities are points per second in the
/// offset coordinate (positive: the offset grows), as on screen.
public enum ScrollMotion {
    /// A free deceleration from this velocity, UIKit's physics, as a release at that velocity.
    case deceleration(velocity: CGFloat)
    /// A deceleration from this velocity that comes to rest exactly on `target`, continuous in position and
    /// velocity (UIKit's retarget is not: it changes the velocity at the lift). `fallback` plays instead when the
    /// target is behind the motion or out of a deceleration's reach.
    case decelerationTo(target: CGFloat, velocity: CGFloat, fallback: ScrollSpring)
    /// A spring to `target` from this velocity.
    case spring(target: CGFloat, spring: ScrollSpring, velocity: CGFloat)
    /// UIKit's `setContentOffset(_:animated: true)`: 0.3 s on `CoreListTransition.Animation.Curve.uiKitScroll`.
    case scroll(target: CGFloat)
}

/// How a drag maps to the offset when the host owns it (`PhysicsScrollEngine.dragMapping`), in place of UIKit's
/// rubber band. `map` takes the unbanded proposed offset (`dragStart − translation`, offset coordinate) and returns
/// the offset to show; `inverse` takes a shown offset back to a proposed one (a drag beginning on content that is
/// displaced, or re-anchoring mid-drag).
public struct ScrollDragMapping {
    public let map: (CGFloat) -> CGFloat
    public let inverse: (CGFloat) -> CGFloat

    public init(map: @escaping (CGFloat) -> CGFloat, inverse: @escaping (CGFloat) -> CGFloat) {
        self.map = map
        self.inverse = inverse
    }
}

/// What a release does, when the host decides (`PhysicsScrollEngine.releaseDecision`).
public enum ScrollRelease {
    /// The engine's own release: UIKit's deceleration, or a settle.
    case automatic
    /// Comes to rest where it is; content released past an edge still springs back to it.
    case stop
    /// The engine plays nothing and leaves the offset where the finger left it (even past an edge): the host moves
    /// it, or something else, itself.
    case hostOwned
    /// Plays this motion (`PhysicsScrollEngine.play`) from the release.
    case motion(ScrollMotion)
}

/// The release a host decides on (`PhysicsScrollEngine.releaseDecision`).
public struct ScrollReleaseState {
    /// Where the finger left the content.
    public let offset: CGFloat
    /// Points per second, offset-signed, as shown (the release low-pass and the repeated-flick multiplier applied);
    /// 0 when the release is too slow to decelerate (or the host's `shouldStopScrollingOnRelease` stopped it).
    public let velocity: CGFloat
    /// Where `.automatic` would come to rest (edges, bounces and stops included).
    public let projectedRest: CGFloat
    /// The pan recognizer's own velocity at the release, points per second, offset-signed: before the release
    /// low-pass, the multiplier and the mapping's slope (a host's fling rule that measures the finger, not the content).
    public let dragVelocity: CGFloat

    public init(offset: CGFloat, velocity: CGFloat, projectedRest: CGFloat, dragVelocity: CGFloat = 0) {
        self.offset = offset
        self.velocity = velocity
        self.projectedRest = projectedRest
        self.dragVelocity = dragVelocity
    }
}
