import Foundation
import QuartzCore
import UIKit

/// One or more motion channels on one layer-local clock: the vertices a flight (or a spring) plays, with each
/// channel's value at every vertex. Followers (`MotionFollowerSet`) are baked from it, so they play in phase with
/// the content: on the content's own vertices and begin time, never resampled per frame.
///
/// Times are layer-local seconds (the clock `PhysicsScrollEngine` flights use); `Vertex.t` is seconds after
/// `beginTime`, strictly increasing from 0. Between vertices a state is interpolated linearly, as a `.linear`
/// keyframe animation renders it.
public struct MotionTimeline {
    public struct Vertex {
        public let t: TimeInterval
        public let channels: [CGFloat]

        public init(t: TimeInterval, channels: [CGFloat]) {
            self.t = t
            self.channels = channels
        }
    }

    public let beginTime: CFTimeInterval
    public let vertices: [Vertex]

    public init(beginTime: CFTimeInterval, vertices: [Vertex]) {
        precondition(!vertices.isEmpty, "a timeline has at least one vertex")
        self.beginTime = beginTime
        self.vertices = vertices
    }

    public var duration: TimeInterval { vertices.last!.t }
    public var finalState: [CGFloat] { vertices.last!.channels }

    /// The channels at layer-local `time`: the first vertex before `beginTime`, the last after the end, linear
    /// between.
    public func state(at time: CFTimeInterval) -> [CGFloat] {
        let t = time - beginTime
        if t <= vertices[0].t { return vertices[0].channels }
        if t >= duration { return finalState }
        var lo = 0
        var hi = vertices.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if vertices[mid].t <= t { lo = mid } else { hi = mid }
        }
        let a = vertices[lo], b = vertices[hi]
        let span = b.t - a.t
        guard span > 0 else { return b.channels }
        let f = CGFloat((t - a.t) / span)
        return zip(a.channels, b.channels).map { $0 + ($1 - $0) * f }
    }

    /// This timeline up to layer-local `time`, resting there: every vertex before it verbatim, then the state AT it.
    /// Played on the same `beginTime`, it shows exactly what the full one shows until `time` (a brake).
    public func truncated(at time: CFTimeInterval) -> MotionTimeline {
        let t = time - beginTime
        if t <= vertices[0].t { return MotionTimeline(beginTime: beginTime, vertices: [vertices[0]]) }
        if t >= duration { return self }
        var out = vertices.filter { $0.t < t - 1e-9 }
        out.append(Vertex(t: t, channels: state(at: time)))
        return MotionTimeline(beginTime: beginTime, vertices: out)
    }

    /// A single channel springing from `from` (velocity in units per second) to `to`, from `beginTime`, landing
    /// when within `landing` and slower than `20 × landing` per second (`ProfileMotion`'s rule: 0.05 pt for an
    /// offset, 0.0005 for a 0…1 fraction). Follows Slow Animations, as springs played by the engine do.
    public static func spring(from: CGFloat, velocity: CGFloat, to: CGFloat, spring: ScrollSpring,
                              beginTime: CFTimeInterval, landing: CGFloat = 0.05) -> MotionTimeline {
        let path = Trajectory.spring(from: from, velocity: velocity / 1000.0, to: to, spring: spring,
                                     timeScale: UIView.animationDurationFactor, landing: landing)
        return MotionTimeline(beginTime: beginTime, vertices: path.samples.map { Vertex(t: $0.t, channels: [$0.offset]) })
    }

    /// A single channel holding `value`.
    public static func constant(_ value: CGFloat, beginTime: CFTimeInterval) -> MotionTimeline {
        MotionTimeline(beginTime: beginTime, vertices: [Vertex(t: 0, channels: [value])])
    }

    /// The timelines' channels side by side, in order, on the union of their vertices' absolute times: each
    /// channel exact at its own vertices, a timeline that has ended holding its final state and one not yet begun
    /// its first. Begins at the earliest begin time.
    public static func combine(_ timelines: [MotionTimeline]) -> MotionTimeline {
        precondition(!timelines.isEmpty)
        let begin = timelines.map(\.beginTime).min()!
        var times: [CFTimeInterval] = timelines.flatMap { timeline in timeline.vertices.map { timeline.beginTime + $0.t } }
        times.sort()
        var unique: [CFTimeInterval] = []
        for time in times where unique.last.map({ time - $0 > 1e-9 }) ?? true {
            unique.append(time)
        }
        let vertices = unique.map { time in
            Vertex(t: time - begin, channels: timelines.flatMap { $0.state(at: time) })
        }
        return MotionTimeline(beginTime: begin, vertices: vertices)
    }
}

extension ScrollFlight {
    /// The flight as a one-channel timeline (the offset in CURRENT coordinates, `coordinateShift` included), on its
    /// own vertices and begin time.
    public var timeline: MotionTimeline {
        MotionTimeline(beginTime: beginTime, vertices: trajectory.samples.map {
            MotionTimeline.Vertex(t: $0.t, channels: [$0.offset + coordinateShift])
        })
    }
}
