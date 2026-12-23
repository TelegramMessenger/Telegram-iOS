import Foundation
import CoreGraphics

/// Trajectories for motion that is not a released deceleration (`ScrollMotion`), on the same 120 Hz grid and
/// sample convention as `Trajectory.build`: `t` seconds from launch, `velocity` pts/ms. `timeScale` stretches a
/// spring or a scroll for Slow Animations (decelerations ignore it, as CoreList's flights do).
extension Trajectory {
    static let motionStepMs: CGFloat = 1000.0 / 120.0

    /// A spring from `from` (velocity pts/ms) to `to`, sampled until it lands by `ProfileMotion`'s rule (within
    /// `landing`, 0.05 pt for an offset, and slower than 20 × `landing` per second), then one more sample exactly
    /// on `to`.
    static func spring(from: CGFloat, velocity: CGFloat, to target: CGFloat, spring: ScrollSpring,
                       stepMs: CGFloat = Trajectory.motionStepMs, timeScale: Double = 1.0,
                       landing: CGFloat = 0.05) -> Trajectory {
        let velocityPerSecond = velocity * 1000.0
        if abs(from - target) < landing, abs(velocityPerSecond) < landing * 20.0 {
            return Trajectory(samples: [Sample(t: 0, offset: target, velocity: 0)])
        }
        let step = Double(stepMs) / 1000.0
        let scale = Swift.max(timeScale, 1e-6)
        var samples: [Sample] = [Sample(t: 0, offset: from, velocity: velocity)]
        var k = 1
        while true {
            let springTime = Double(k) * step
            let state = spring.advance(value: from, velocity: velocityPerSecond, target: target, time: CGFloat(springTime))
            samples.append(Sample(t: springTime * scale, offset: state.value,
                                  velocity: state.velocity / 1000.0 / CGFloat(scale)))
            let landed = abs(state.value - target) < landing && abs(state.velocity) < landing * 20.0
            if landed || springTime >= 10.0 {
                samples.append(Sample(t: Double(k + 1) * step * scale, offset: target, velocity: 0))
                break
            }
            k += 1
        }
        return Trajectory(samples: samples)
    }

    /// A deceleration that keeps the release velocity `velocity` (pts/ms) and rests exactly on `to`: an
    /// exponential decay `v(t) = v·e^(λt)` with `λ = −(|v| − floor) / |D|` per ms, `D = to − from`, cut where the
    /// speed reaches UIKit's 0.01 pts/ms floor, which is where it has travelled exactly `D`. Valid when the target
    /// is ahead of the motion, the speed is over twice the floor and the per-ms rate `e^λ` is within
    /// [0.99, 0.9999] (UIKit's fast rate to an absurdly long glide); otherwise `fallback`.
    static func retargetedDeceleration(from: CGFloat, velocity: CGFloat, to target: CGFloat, fallback: ScrollSpring,
                                       stepMs: CGFloat = Trajectory.motionStepMs, timeScale: Double = 1.0) -> Trajectory {
        let floor = Deceleration.velocityFloor
        let distance = target - from
        let speed = abs(velocity)
        let lambda = distance == 0 ? 0 : -(speed - floor) / abs(distance)
        let rate = exp(lambda)
        guard velocity * distance > 0, speed > 2.0 * floor, rate >= 0.99, rate <= 0.9999 else {
            return Trajectory.spring(from: from, velocity: velocity, to: target, spring: fallback,
                                     stepMs: stepMs, timeScale: timeScale)
        }
        let endMs = log(floor / speed) / lambda
        var samples: [Sample] = [Sample(t: 0, offset: from, velocity: velocity)]
        var tMs = stepMs
        while tMs < endMs - 1e-6 {
            let e = exp(lambda * tMs)
            samples.append(Sample(t: TimeInterval(tMs) / 1000.0, offset: from + velocity * (e - 1.0) / lambda,
                                  velocity: velocity * e))
            tMs += stepMs
        }
        samples.append(Sample(t: TimeInterval(endMs) / 1000.0, offset: target,
                              velocity: velocity > 0 ? floor : -floor))
        return Trajectory(samples: samples)
    }

    /// UIKit's animated scroll (`setContentOffset(_:animated: true)`): 0.3 s on its `sin²` curve
    /// (`CoreListTransition.Animation.Curve.uiKitScroll`), velocity by central difference.
    static func scroll(from: CGFloat, to target: CGFloat, stepMs: CGFloat = Trajectory.motionStepMs,
                       timeScale: Double = 1.0) -> Trajectory {
        scroll(from: from, to: target, elapsed: 0, stepMs: stepMs, timeScale: timeScale)
    }

    /// The rest of an animated scroll that began `elapsed` seconds ago, from where the content is now (`from`) to
    /// `target`, on the SAME curve and clock: `x(s) = from + (target − from)·(p(s) − p(e))/(1 − p(e))` for the curve's
    /// progress `p` from `e = elapsed` to its end. With the original target and no shift that is exactly the original
    /// path's remainder (a re-plan does not restart the curve from rest); a moved target bends it without a jump.
    static func scroll(from: CGFloat, to target: CGFloat, elapsed: TimeInterval, stepMs: CGFloat = Trajectory.motionStepMs,
                       timeScale: Double = 1.0) -> Trajectory {
        let duration = 0.3 * Swift.max(timeScale, 1e-6)
        let curve = CoreListTransition.Animation.Curve.uiKitScroll
        func progress(_ s: Double) -> CGFloat { curve.solve(at: CGFloat(Swift.min(Swift.max(s / duration, 0.0), 1.0))) }
        let startProgress = progress(elapsed)
        if abs(target - from) < 1e-6 || elapsed >= duration || startProgress >= 1.0 - 1e-9 {
            return Trajectory(samples: [Sample(t: 0, offset: target, velocity: 0)])
        }
        let remaining = duration - elapsed
        let step = Double(stepMs) / 1000.0
        func offset(at t: Double) -> CGFloat {
            return from + (target - from) * (progress(elapsed + t) - startProgress) / (1.0 - startProgress)
        }
        func velocity(at t: Double) -> CGFloat {
            let h = 1e-4
            return (offset(at: t + h) - offset(at: t - h)) / CGFloat(2.0 * h * 1000.0)
        }
        var samples: [Sample] = [Sample(t: 0, offset: from, velocity: velocity(at: 0))]
        var t = step
        while t < remaining - 1e-9 {
            samples.append(Sample(t: t, offset: offset(at: t), velocity: velocity(at: t)))
            t += step
        }
        samples.append(Sample(t: remaining, offset: target, velocity: 0))
        return Trajectory(samples: samples)
    }
}

extension Trajectory {
    /// This path ended dead on a stopping edge it would cross once it is inside the edges (`nil`: that edge does not
    /// stop): a programmatic motion honours `ScrollEdgeBehavior.stop` as a deceleration does (the profile page's settle
    /// never passed its top or end). A path that starts outside the edges (a stretch's return) comes in freely.
    func stoppingAt(min lo: CGFloat?, max hi: CGFloat?) -> Trajectory {
        guard samples.count >= 2, lo != nil || hi != nil else {
            return self
        }
        func isInside(_ offset: CGFloat) -> Bool {
            return (lo.map { offset >= $0 - 1e-9 } ?? true) && (hi.map { offset <= $0 + 1e-9 } ?? true)
        }
        var out: [Sample] = []
        var entered = false
        for (index, sample) in samples.enumerated() {
            if entered, index > 0, !isInside(sample.offset) {
                let previous = samples[index - 1]
                let edge: CGFloat
                if let lo, sample.offset < lo {
                    edge = lo
                } else {
                    edge = hi!
                }
                let fraction = (edge - previous.offset) / (sample.offset - previous.offset)
                let t = previous.t + TimeInterval(fraction) * (sample.t - previous.t)
                let stop = Sample(t: t, offset: edge, velocity: 0)
                if let last = out.last, t - last.t <= 1e-12 {
                    out[out.count - 1] = stop
                } else {
                    out.append(stop)
                }
                return Trajectory(samples: out, multiplierResetTime: multiplierResetTime)
            }
            if isInside(sample.offset) {
                entered = true
            }
            out.append(sample)
        }
        return self
    }
}
