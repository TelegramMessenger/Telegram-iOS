import Foundation
import QuartzCore
import UIKit

/// A value a follower gives a layer property.
public enum MotionValue {
    case scalar(CGFloat)
    case point(CGPoint)
    case size(CGSize)
    case rect(CGRect)
    case transform(CATransform3D)
    case path(CGPath)
    case color(CGColor)
    case colors([CGColor])

    /// The same value, compared without boxing (as `objectValue`s compare with `isEqual`).
    func sameValue(as other: MotionValue) -> Bool {
        switch (self, other) {
        case let (.scalar(a), .scalar(b)): return a == b
        case let (.point(a), .point(b)): return a == b
        case let (.size(a), .size(b)): return a == b
        case let (.rect(a), .rect(b)): return a == b
        case let (.transform(a), .transform(b)): return CATransform3DEqualToTransform(a, b)
        case let (.path(a), .path(b)): return a == b
        case let (.color(a), .color(b)): return a == b
        case let (.colors(a), .colors(b)): return a == b
        default: return false
        }
    }

    /// What Core Animation takes for the key path, in keyframe `values` and through `setValue(_:forKeyPath:)`.
    var objectValue: Any {
        switch self {
        case let .scalar(value): return NSNumber(value: Double(value))
        case let .point(value): return NSValue(cgPoint: value)
        case let .size(value): return NSValue(cgSize: value)
        case let .rect(value): return NSValue(cgRect: value)
        case let .transform(value): return NSValue(caTransform3D: value)
        case let .path(value): return value
        case let .color(value): return value
        case let .colors(value): return value
        }
    }
}

/// Layer properties that are functions of a motion timeline's state ("followers"). `install` bakes each into one
/// `.linear` `CAKeyframeAnimation` on the timeline's own vertices and explicit begin time, so the render server
/// plays it in phase with the content whatever the main thread does; the layer's model is parked at the function of
/// the final state (as a flight parks the content at its rest). Install once per timeline (a launch, a brake, a
/// splice), never per frame. `apply(state:)` is the per-frame form (a drag, `.stepped` mode).
///
/// Models are written with implicit actions disabled (followers are usually standalone layers, whose property
/// writes would otherwise animate).
public final class MotionFollowerSet {
    private struct Follower {
        weak var layer: CALayer?
        let keyPath: String
        let value: ([CGFloat]) -> MotionValue
    }

    private var followers: [Follower] = []

    public init() {}

    /// The animation key a follower of `keyPath` installs under.
    public static func key(for keyPath: String) -> String { "coreListMotion." + keyPath }

    public func follow(_ layer: CALayer, keyPath: String, _ value: @escaping (_ state: [CGFloat]) -> MotionValue) {
        followers.append(Follower(layer: layer, keyPath: keyPath, value: value))
    }

    /// `clock`: the layer whose local time `timeline` is on (nil: media time); each follower's layer gets the begin
    /// time in its own (`MotionClock`).
    public func install(_ timeline: MotionTimeline, clock: CALayer?) {
        guard timeline.duration > 0 else {
            apply(state: timeline.finalState)
            return
        }
        let keyTimes = timeline.vertices.map { NSNumber(value: $0.t / timeline.duration) }
        Self.withoutActions {
            for follower in followers {
                guard let layer = follower.layer else { continue }
                let animation = CAKeyframeAnimation(keyPath: follower.keyPath)
                animation.calculationMode = .linear
                animation.values = timeline.vertices.map { follower.value($0.channels).objectValue }
                animation.keyTimes = keyTimes
                animation.duration = timeline.duration
                animation.beginTime = layer.convertTime(timeline.beginTime, from: clock)
                animation.preferHighRefreshRate()
                layer.setValue(follower.value(timeline.finalState).objectValue, forKeyPath: follower.keyPath)
                layer.add(animation, forKey: Self.key(for: follower.keyPath))
            }
        }
    }

    public func apply(state: [CGFloat]) {
        Self.withoutActions {
            for follower in followers {
                guard let layer = follower.layer else { continue }
                layer.removeAnimation(forKey: Self.key(for: follower.keyPath))
                layer.setValue(follower.value(state).objectValue, forKeyPath: follower.keyPath)
            }
        }
    }

    public func removeAll() {
        for follower in followers {
            follower.layer?.removeAnimation(forKey: Self.key(for: follower.keyPath))
        }
        followers.removeAll()
    }

    private static func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}
