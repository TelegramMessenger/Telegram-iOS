import Foundation
import UIKit
import CoreList

/// Records layer subtrees' poses at the vertices of a motion (chat list v2 design section 9): after each vertex's pass,
/// `capture` reads `position`, `bounds`, `opacity`, `transform`, `hidden` and `cornerRadius` of every layer under the
/// roots, and on request the private `cornerRadii` and `contents`, and the layers' masks (`MotionBake.Captures`). `recording(on:)` builds animations only for the keys whose value changes, so a pass that moves a few layers
/// of a large tree costs little to install. A layer absent at some vertices (created or removed mid-recording) is
/// hidden there, with its nearest captured values for the other keys.
final class MotionBakeLayerRecorder {
    private struct Sample {
        var position: CGPoint
        var bounds: CGRect
        var opacity: Float
        var transform: CATransform3D
        var isHidden: Bool
        var cornerRadius: CGFloat
        /// Read only when captured: KVC boxing for every layer at every vertex is not free.
        var cornerRadii: NSValue?
        var contents: AnyObject?

        init(_ layer: CALayer, captures: MotionBake.Captures) {
            self.position = layer.position
            self.bounds = layer.bounds
            self.opacity = layer.opacity
            self.transform = layer.transform
            self.isHidden = layer.isHidden
            self.cornerRadius = layer.cornerRadius
            self.cornerRadii = captures.contains(.cornerRadii) ? layer.value(forKey: "cornerRadii") as? NSValue : nil
            self.contents = captures.contains(.contents) ? layer.contents as AnyObject? : nil
        }
    }

    private final class Track {
        let layer: CALayer
        var samples: [Sample?]

        init(layer: CALayer, count: Int) {
            self.layer = layer
            self.samples = Array(repeating: nil, count: count)
        }
    }

    private let roots: [CALayer]
    private let captures: MotionBake.Captures
    private let vertexCount: Int
    private let excludedSubtrees: Set<ObjectIdentifier>
    private var tracks: [ObjectIdentifier: Track] = [:]
    private var order: [ObjectIdentifier] = []

    init(roots: [CALayer], captures: MotionBake.Captures = [], vertexCount: Int, excludedSubtrees: [CALayer] = []) {
        self.roots = roots
        self.captures = captures
        self.vertexCount = vertexCount
        self.excludedSubtrees = Set(excludedSubtrees.map(ObjectIdentifier.init))
    }

    /// The subtree as it is now, at `vertex`.
    func capture(vertex: Int) {
        var stack: [CALayer] = self.roots
        while let layer = stack.popLast() {
            let id = ObjectIdentifier(layer)
            let track: Track
            if let current = self.tracks[id] {
                track = current
            } else {
                track = Track(layer: layer, count: self.vertexCount)
                self.tracks[id] = track
                self.order.append(id)
            }
            track.samples[vertex] = Sample(layer, captures: self.captures)
            if !self.excludedSubtrees.contains(id) {
                if let sublayers = layer.sublayers {
                    stack.append(contentsOf: sublayers)
                }
                if self.captures.contains(.masks), let mask = layer.mask {
                    stack.append(mask)
                }
            }
        }
    }

    /// `vertex` has the same pass input as `source`: the same poses.
    func copy(vertex: Int, from source: Int) {
        for id in self.order {
            if let track = self.tracks[id] {
                track.samples[vertex] = track.samples[source]
            }
        }
    }

    /// The recorded poses as keyframe animations on `timeline`'s vertices and begin time (`.linear`, `.discrete` for
    /// `hidden`), under `MotionFollowerSet.key(for:)`: only keys whose value changes, boxed once each.
    func recording(on timeline: MotionTimeline) -> MotionBakeRecording {
        let duration = timeline.duration
        let keyTimes: [NSNumber] = duration > 0 ? timeline.vertices.map { NSNumber(value: $0.t / duration) } : []
        var entries: [MotionBakeRecording.Entry] = []
        for id in self.order {
            guard let track = self.tracks[id], let firstPresent = track.samples.firstIndex(where: { $0 != nil }), let firstSample = track.samples[firstPresent] else {
                continue
            }
            let count = track.samples.count
            // Leading gaps take the first captured values, later gaps the last ones; absent means hidden.
            var filled = [Sample](repeating: firstSample, count: count)
            var hidden = [Bool](repeating: true, count: count)
            var nearest = firstSample
            for index in 0 ..< count {
                if let sample = track.samples[index] {
                    nearest = sample
                    filled[index] = sample
                    hidden[index] = sample.isHidden
                } else {
                    filled[index] = nearest
                }
            }
            let layer = track.layer
            var positionChanges = false, boundsChanges = false, opacityChanges = false, transformChanges = false, hiddenChanges = false, cornerChanges = false
            var radiiChanges = false, contentsChange = false
            let first = filled[0]
            for index in 1 ..< max(1, count) {
                let sample = filled[index]
                if !positionChanges && sample.position != first.position { positionChanges = true }
                if !boundsChanges && sample.bounds != first.bounds { boundsChanges = true }
                if !opacityChanges && sample.opacity != first.opacity { opacityChanges = true }
                if !transformChanges && !CATransform3DEqualToTransform(sample.transform, first.transform) { transformChanges = true }
                if !hiddenChanges && hidden[index] != hidden[0] { hiddenChanges = true }
                if !cornerChanges && sample.cornerRadius != first.cornerRadius { cornerChanges = true }
                if !radiiChanges, let radii = sample.cornerRadii, !radii.isEqual(first.cornerRadii) { radiiChanges = true }
                if !contentsChange && sample.contents !== first.contents { contentsChange = true }
            }
            func add(_ keyPath: String, _ values: [Any]) {
                entries.append(MotionBakeRecording.Entry(layer: layer, keyPath: keyPath, values: values, discrete: keyPath == "hidden" || keyPath == "contents"))
            }
            if positionChanges { add("position", filled.map { NSValue(cgPoint: $0.position) }) }
            if boundsChanges { add("bounds", filled.map { NSValue(cgRect: $0.bounds) }) }
            if opacityChanges { add("opacity", filled.map { NSNumber(value: $0.opacity) }) }
            if transformChanges { add("transform", filled.map { NSValue(caTransform3D: $0.transform) }) }
            if hiddenChanges { add("hidden", hidden.map { NSNumber(value: $0) }) }
            if cornerChanges { add("cornerRadius", filled.map { NSNumber(value: Double($0.cornerRadius)) }) }
            // A layer whose radii could not be read at a vertex keeps its model: no animation rather than a guessed value.
            if radiiChanges, filled.allSatisfy({ $0.cornerRadii != nil }) { add("cornerRadii", filled.map { $0.cornerRadii! }) }
            if contentsChange { add("contents", filled.map { $0.contents ?? NSNull() }) }
        }
        return MotionBakeRecording(timeline: timeline, keyTimes: keyTimes, entries: entries)
    }
}

/// A header recording ready to play: one keyframe animation per changing key, on the timeline's vertices and begin
/// time (in each layer's own time), every key's model parked at its final value when installed (`MotionRecording`'s
/// contract, built without its per-value bookkeeping, which cost as much as the passes it recorded).
final class MotionBakeRecording {
    struct Entry {
        weak var layer: CALayer?
        let keyPath: String
        let values: [Any]
        let discrete: Bool
    }

    let timeline: MotionTimeline
    private let keyTimes: [NSNumber]
    private let entries: [Entry]

    init(timeline: MotionTimeline, keyTimes: [NSNumber], entries: [Entry]) {
        self.timeline = timeline
        self.keyTimes = keyTimes
        self.entries = entries
    }

    /// `clock`: the layer whose local time the timeline's `beginTime` is in (nil: media time). Every recorded layer gets
    /// it in its own time, which differs from the clock's under any superlayer's `speed`, `timeOffset` or `beginTime`.
    func install(clock: CALayer?) {
        let duration = self.timeline.duration
        let maxFps = Float(UIScreen.main.maximumFramesPerSecond)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // A layer's entries are adjacent: its begin time is converted once.
        var converted: (layer: CALayer, beginTime: CFTimeInterval)?
        for entry in self.entries {
            guard let layer = entry.layer, let last = entry.values.last else {
                continue
            }
            let key = MotionFollowerSet.key(for: entry.keyPath)
            if duration > 0 {
                let animation = CAKeyframeAnimation(keyPath: entry.keyPath)
                animation.calculationMode = entry.discrete ? .discrete : .linear
                animation.values = entry.values
                animation.keyTimes = self.keyTimes
                animation.duration = duration
                if let converted, converted.layer === layer {
                    animation.beginTime = converted.beginTime
                } else {
                    let beginTime = layer.convertTime(self.timeline.beginTime, from: clock)
                    converted = (layer, beginTime)
                    animation.beginTime = beginTime
                }
                if maxFps > 61.0, #available(iOS 15.0, *) {
                    animation.preferredFrameRateRange = CAFrameRateRange(minimum: 30.0, maximum: maxFps, preferred: maxFps)
                }
                layer.add(animation, forKey: key)
            } else {
                layer.removeAnimation(forKey: key)
            }
            // A vertex with no contents parks no contents (NSNull only stands in for nil among the keyframe values).
            layer.setValue(last is NSNull ? nil : last, forKeyPath: entry.keyPath)
        }
        CATransaction.commit()
    }

    func remove() {
        for entry in self.entries {
            entry.layer?.removeAnimation(forKey: MotionFollowerSet.key(for: entry.keyPath))
        }
    }
}
