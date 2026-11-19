import Foundation
import UIKit
import CoreList

/// Records a layer subtree's poses at the vertices of a motion (design section 9): after each vertex's pass,
/// `capture` reads `position`, `bounds`, `opacity`, `transform`, `hidden` and `cornerRadius` of every layer under the
/// root. `recording(on:)` builds animations only for the keys whose value changes, so a pass that moves a few layers
/// of a large tree costs little to install. A layer absent at some vertices (created or removed mid-recording) is
/// hidden there, with its nearest captured values for the other keys.
final class ChatListV2LayerRecorder {
    private struct Sample {
        var position: CGPoint
        var bounds: CGRect
        var opacity: Float
        var transform: CATransform3D
        var isHidden: Bool
        var cornerRadius: CGFloat

        init(_ layer: CALayer) {
            self.position = layer.position
            self.bounds = layer.bounds
            self.opacity = layer.opacity
            self.transform = layer.transform
            self.isHidden = layer.isHidden
            self.cornerRadius = layer.cornerRadius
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

    private let root: CALayer
    private let vertexCount: Int
    private let excludedSubtrees: Set<ObjectIdentifier>
    private var tracks: [ObjectIdentifier: Track] = [:]
    private var order: [ObjectIdentifier] = []

    init(root: CALayer, vertexCount: Int, excludedSubtrees: [CALayer] = []) {
        self.root = root
        self.vertexCount = vertexCount
        self.excludedSubtrees = Set(excludedSubtrees.map(ObjectIdentifier.init))
    }

    /// The subtree as it is now, at `vertex`.
    func capture(vertex: Int) {
        var stack: [CALayer] = [self.root]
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
            track.samples[vertex] = Sample(layer)
            if !self.excludedSubtrees.contains(id), let sublayers = layer.sublayers {
                stack.append(contentsOf: sublayers)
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
    func recording(on timeline: MotionTimeline) -> ChatListV2HeaderRecording {
        let duration = timeline.duration
        let keyTimes: [NSNumber] = duration > 0 ? timeline.vertices.map { NSNumber(value: $0.t / duration) } : []
        var entries: [ChatListV2HeaderRecording.Entry] = []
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
            let first = filled[0]
            for index in 1 ..< max(1, count) {
                let sample = filled[index]
                if !positionChanges && sample.position != first.position { positionChanges = true }
                if !boundsChanges && sample.bounds != first.bounds { boundsChanges = true }
                if !opacityChanges && sample.opacity != first.opacity { opacityChanges = true }
                if !transformChanges && !CATransform3DEqualToTransform(sample.transform, first.transform) { transformChanges = true }
                if !hiddenChanges && hidden[index] != hidden[0] { hiddenChanges = true }
                if !cornerChanges && sample.cornerRadius != first.cornerRadius { cornerChanges = true }
            }
            func add(_ keyPath: String, _ values: [Any]) {
                entries.append(ChatListV2HeaderRecording.Entry(layer: layer, keyPath: keyPath, values: values, discrete: keyPath == "hidden"))
            }
            if positionChanges { add("position", filled.map { NSValue(cgPoint: $0.position) }) }
            if boundsChanges { add("bounds", filled.map { NSValue(cgRect: $0.bounds) }) }
            if opacityChanges { add("opacity", filled.map { NSNumber(value: $0.opacity) }) }
            if transformChanges { add("transform", filled.map { NSValue(caTransform3D: $0.transform) }) }
            if hiddenChanges { add("hidden", hidden.map { NSNumber(value: $0) }) }
            if cornerChanges { add("cornerRadius", filled.map { NSNumber(value: Double($0.cornerRadius)) }) }
        }
        return ChatListV2HeaderRecording(timeline: timeline, keyTimes: keyTimes, entries: entries)
    }
}

/// A header recording ready to play: one keyframe animation per changing key, on the timeline's vertices and begin
/// time, every key's model parked at its final value when installed (`MotionRecording`'s contract, built without its
/// per-value bookkeeping, which cost as much as the passes it recorded).
final class ChatListV2HeaderRecording {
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

    func install() {
        let duration = self.timeline.duration
        let maxFps = Float(UIScreen.main.maximumFramesPerSecond)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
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
                animation.beginTime = self.timeline.beginTime
                if maxFps > 61.0, #available(iOS 15.0, *) {
                    animation.preferredFrameRateRange = CAFrameRateRange(minimum: 30.0, maximum: maxFps, preferred: maxFps)
                }
                layer.add(animation, forKey: key)
            } else {
                layer.removeAnimation(forKey: key)
            }
            layer.setValue(last, forKeyPath: entry.keyPath)
        }
        CATransaction.commit()
    }

    func remove() {
        for entry in self.entries {
            entry.layer?.removeAnimation(forKey: MotionFollowerSet.key(for: entry.keyPath))
        }
    }
}
