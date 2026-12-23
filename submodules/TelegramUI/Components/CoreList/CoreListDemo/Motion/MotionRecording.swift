import Foundation
import QuartzCore
import UIKit

/// A host's layer values recorded at every vertex of a motion timeline (a pass that computes its poses from the
/// timeline's state, run once per vertex), installed as one keyframe animation per key whose values change: `.linear`
/// on the timeline's own vertices and explicit begin time (`.discrete` for `hidden`), so the render server plays them in
/// phase with the content whatever the main thread does; every recorded key's model is parked at its final value. The
/// recorder form of `MotionFollowerSet`, for a host whose poses come from one pass rather than one function per key
/// (the profile page's header). Install once per timeline: a launch, a brake, a re-bake. The timeline's begin time is on
/// `clock`'s time, and each recorded layer gets it in its own (`MotionClock`).
public final class MotionRecording {
    private struct Key: Hashable {
        let layer: ObjectIdentifier
        let keyPath: String
    }

    private final class Track {
        weak var layer: CALayer?
        let keyPath: String
        var values: [MotionValue?]

        init(layer: CALayer, keyPath: String, count: Int) {
            self.layer = layer
            self.keyPath = keyPath
            self.values = Array(repeating: nil, count: count)
        }
    }

    public let timeline: MotionTimeline
    /// The layer whose local time `timeline` is on (nil: media time), held weakly.
    public private(set) weak var clock: CALayer?
    private var tracks: [Key: Track] = [:]
    private var order: [Key] = []

    public init(timeline: MotionTimeline, clock: CALayer?) {
        self.timeline = timeline
        self.clock = clock
    }

    /// The layer's value for `keyPath` at vertex `index`. A key is installed only if it is recorded at every vertex.
    public func record(_ layer: CALayer, keyPath: String, _ value: MotionValue, at index: Int) {
        precondition(index >= 0 && index < timeline.vertices.count)
        let key = Key(layer: ObjectIdentifier(layer), keyPath: keyPath)
        let track: Track
        if let existing = tracks[key], existing.layer === layer {
            track = existing
        } else {
            track = Track(layer: layer, keyPath: keyPath, count: timeline.vertices.count)
            if tracks[key] == nil {
                order.append(key)
            }
            tracks[key] = track
        }
        track.values[index] = value
    }

    /// One `.linear` keyframe animation per key whose values change across the vertices (`.discrete` for `hidden`), on
    /// the timeline's vertices and begin time, under `MotionFollowerSet.key(for:)`, replacing an earlier one; every key's
    /// model parked at its final value with actions disabled. A key that does not change only parks its model (and
    /// drops an earlier animation of its key); a key not recorded at every vertex is skipped.
    ///
    /// Each key keeps keyframes only where its value changes: a run of equal values keeps its two ends, on key times of
    /// its own, since the keyframes between them would play that value anyway (linear and discrete alike). A header
    /// settles past its fold and a card holds its colours outside the gradient's band, so most of a fling's keyframes
    /// were repeats, each boxed and then encoded at the commit (record only where the header changes, 2026-11-21).
    public func install() {
        let duration = timeline.duration
        let clock = self.clock
        // The begin time in each layer's own time, converted once per layer.
        var beginTimes: [ObjectIdentifier: CFTimeInterval] = [:]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for key in order {
            guard let track = tracks[key], let layer = track.layer else { continue }
            let values = track.values
            guard let lastValue = values.last, let last = lastValue, values.allSatisfy({ $0 != nil }) else { continue }
            let animationKey = MotionFollowerSet.key(for: track.keyPath)
            // Compared before boxing: most keys of a pass hold still over a motion, and boxing every vertex's value cost
            // as much as the pass that recorded them (plan 3's review I2). Only the two ends kept, and equal, is a key
            // that does not change.
            let kept = Self.changeVertices(values)
            if duration > 0, kept.count > 2 || !(values[0]!.sameValue(as: last)) {
                let animation = CAKeyframeAnimation(keyPath: track.keyPath)
                animation.calculationMode = track.keyPath == "hidden" ? .discrete : .linear
                animation.values = kept.map { values[$0]!.objectValue }
                animation.keyTimes = kept.map { NSNumber(value: timeline.vertices[$0].t / duration) }
                animation.duration = duration
                let beginTime: CFTimeInterval
                if let converted = beginTimes[key.layer] {
                    beginTime = converted
                } else {
                    beginTime = layer.convertTime(timeline.beginTime, from: clock)
                    beginTimes[key.layer] = beginTime
                }
                animation.beginTime = beginTime
                animation.preferHighRefreshRate()
                layer.add(animation, forKey: animationKey)
            } else {
                layer.removeAnimation(forKey: animationKey)
            }
            layer.setValue(last.objectValue, forKeyPath: track.keyPath)
        }
        CATransaction.commit()
    }

    /// Removes the animations under this recording's keys (models stay where `install` parked them).
    public func remove() {
        for key in order {
            guard let track = tracks[key] else { continue }
            track.layer?.removeAnimation(forKey: MotionFollowerSet.key(for: track.keyPath))
        }
    }

    /// For a brake: a recording on `truncated` (this timeline cut by `MotionTimeline.truncated(at:)`) holding this one's
    /// values for every vertex the two share; the caller records the vertices that differ (the stop).
    public func truncated(to truncated: MotionTimeline) -> MotionRecording {
        let cut = MotionRecording(timeline: truncated, clock: self.clock)
        let shared = zip(timeline.vertices, truncated.vertices).prefix { abs($0.t - $1.t) < 1e-9 && $0.channels == $1.channels }.count
        for key in order {
            guard let track = tracks[key], let layer = track.layer else { continue }
            for index in 0 ..< shared {
                if let value = track.values[index] {
                    cut.record(layer, keyPath: track.keyPath, value, at: index)
                }
            }
        }
        return cut
    }

    /// The vertices where a key's value changes: the first, the last, and the ends of every run of equal values. Each
    /// neighbouring pair is compared once. Every value is present (`install` checks).
    static func changeVertices(_ values: [MotionValue?]) -> [Int] {
        let count = values.count
        guard count > 2 else {
            return Array(values.indices)
        }
        var kept: [Int] = [0]
        var sameAsPrevious = values[1]!.sameValue(as: values[0]!)
        for index in 1 ..< count - 1 {
            let sameAsNext = values[index + 1]!.sameValue(as: values[index]!)
            if !sameAsPrevious || !sameAsNext {
                kept.append(index)
            }
            sameAsPrevious = sameAsNext
        }
        kept.append(count - 1)
        return kept
    }
}
