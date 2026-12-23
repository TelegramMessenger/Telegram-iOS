import Foundation
import CoreGraphics
import QuartzCore

/// One deceleration over two engines. The leader's content hands over to the trailer's at the leader offset
/// `boundary` (the profile page's tabs' pin): a leader deceleration moving toward the boundary, while the trailer
/// rests at its min edge, is baked ONCE in the combined coordinate `X = leader + (trailer − trailerMin)` (the
/// leader's min edge, max edge `boundary + (trailerMax − trailerMin)` with the trailer's max behaviour). The leader
/// plays `min(X, boundary)` and the trailer `trailerMin + max(0, X − boundary)`, each as its own flight on the same
/// begin time, the crossing a vertex of both; the leader's flight ends at the crossing (its `stopArrival`). A touch
/// on either brakes both; an edge change on either before the crossing re-bakes both. Without a link, or when its
/// conditions fail, both engines behave as unlinked engines.
///
/// With `sharesDrag` (the scroll chain) the leader's pan drives both, and a chained release crossing the boundary once is
/// split: a free deceleration from the leader's range into the trailer (`split`), any motion from the trailer's content
/// back into the leader's range (`splitBack`); the engine that moves first ends its half at the
/// crossing, so a halt after it is each engine's own; before it, a halt of the first mover also stops the waiting one
/// and an edge change re-bakes a free deceleration as one path. A path crossing more than once (a spring around the
/// boundary) is one coupled motion (`mapped`): a halt of either stops both, an edge change dissolves it.
///
/// The host keeps the link; the engines refer to it weakly (dropping it unlinks them). One link per engine.
public final class ScrollFlightLink {
    public private(set) weak var leader: PhysicsScrollEngine?
    public private(set) weak var trailer: PhysicsScrollEngine?
    /// The leader offset where its content hands over; nil: unlinked.
    public var boundary: CGFloat? {
        didSet {
            if oldValue != self.boundary {
                // A chained drag in progress takes the moved boundary as its ceiling (plan 4's review I2).
                self.leader?.chainBoundaryChanged(to: self.boundary)
            }
        }
    }

    /// The scroll chain (plan 4): the leader's pan drives both engines over one combined offset
    /// `X = leader + (trailer − trailerMin)`, and the trailer's own pan is off while linked (its host's `isScrollEnabled`
    /// becomes a wish the chain reads). Off: the flights only, each engine dragged by its own pan.
    public var sharesDrag: Bool = true {
        didSet {
            if oldValue != self.sharesDrag {
                self.leader?.endChainDrag()
                self.trailer?.updateChainedPan()
            }
        }
    }

    public init(leader: PhysicsScrollEngine, trailer: PhysicsScrollEngine) {
        precondition(leader !== trailer)
        self.leader = leader
        self.trailer = trailer
        leader.leaderLink = self
        trailer.trailerLink = self
        trailer.updateChainedPan()
    }

    public func invalidate() {
        let trailer = self.trailer
        // A chained drag in progress ends first, at rest, both hosts told.
        self.leader?.endChainDrag()
        if self.leader?.leaderLink === self { self.leader?.leaderLink = nil }
        if self.trailer?.trailerLink === self { self.trailer?.trailerLink = nil }
        self.leader = nil
        self.trailer = nil
        trailer?.updateChainedPan()
    }

    deinit {
        invalidate()
    }

    /// The two halves of a combined path, and the crossing (seconds from its launch); nil if it never passes the
    /// boundary. The crossing is inserted as a vertex of both, at the time the combined path's segment reaches the
    /// boundary (linear, as the keyframes interpolate), so the sum of the halves is the combined path and its
    /// velocity is continuous across the hand-off. `vScale` is the leader's repeated-flick multiplier, for the
    /// leader's `stopArrival` (the on-screen speed at the crossing).
    /// A scroll chain's motion (plan 4): the leader's and the trailer's paths of one combined path `X`, in any direction
    /// and with any number of crossings: the leader `min(X, boundary)`, the trailer `trailerMin + max(0, X − boundary)`,
    /// each crossing a vertex of both (linear, as the keyframes interpolate), so neither leaves the boundary while the
    /// other is away from it.
    static func mapped(_ combined: Trajectory, boundary: CGFloat, trailerMin: CGFloat) -> (leader: Trajectory, trailer: Trajectory) {
        var samples: [Trajectory.Sample] = []
        for sample in combined.samples {
            if let previous = samples.last, (previous.offset - boundary) * (sample.offset - boundary) < 0.0 {
                let fraction = (boundary - previous.offset) / (sample.offset - previous.offset)
                let t = previous.t + TimeInterval(fraction) * (sample.t - previous.t)
                let velocity = previous.velocity + (sample.velocity - previous.velocity) * fraction
                samples.append(Trajectory.Sample(t: t, offset: boundary, velocity: velocity))
            }
            samples.append(sample)
        }
        let leader = samples.map { sample in
            Trajectory.Sample(t: sample.t, offset: Swift.min(sample.offset, boundary), velocity: sample.offset < boundary ? sample.velocity : 0.0)
        }
        let trailer = samples.map { sample in
            Trajectory.Sample(t: sample.t, offset: trailerMin + Swift.max(0.0, sample.offset - boundary), velocity: sample.offset > boundary ? sample.velocity : 0.0)
        }
        return (Trajectory(samples: leader), Trajectory(samples: trailer, multiplierResetTime: combined.multiplierResetTime))
    }

    /// The halves of a combined path that starts past the boundary and comes back into the leader's range once (a
    /// scroll chain's fling from the trailer's content back into the leader, plan 4's review I4): the trailer plays down
    /// to its min and ends at the crossing; the leader waits at the boundary until then and plays the rest. Nil unless
    /// the path starts past the boundary and crosses it exactly once.
    static func splitBack(_ combined: Trajectory, boundary: CGFloat,
                          trailerMin: CGFloat) -> (leader: Trajectory, trailer: Trajectory, crossing: TimeInterval)? {
        let samples = combined.samples
        guard let first = samples.first, first.offset > boundary + 1e-9,
              let index = samples.firstIndex(where: { $0.offset < boundary - 1e-9 }), index > 0,
              !samples[index...].contains(where: { $0.offset > boundary + 1e-9 }) else {
            return nil
        }
        let a = samples[index - 1], b = samples[index]
        let fraction = (boundary - a.offset) / (b.offset - a.offset)
        let crossing = a.t + TimeInterval(fraction) * (b.t - a.t)
        let crossingVelocity = a.velocity + (b.velocity - a.velocity) * fraction

        var trailerSamples = samples[0..<index].map {
            Trajectory.Sample(t: $0.t, offset: trailerMin + Swift.max(0.0, $0.offset - boundary), velocity: $0.velocity)
        }
        let crossingSample = Trajectory.Sample(t: crossing, offset: trailerMin, velocity: crossingVelocity)
        if crossing - trailerSamples[trailerSamples.count - 1].t > 1e-12 {
            trailerSamples.append(crossingSample)
        } else {
            trailerSamples[trailerSamples.count - 1] = crossingSample
        }
        var leaderSamples: [Trajectory.Sample] = [Trajectory.Sample(t: 0, offset: boundary, velocity: crossing > 1e-12 ? 0 : crossingVelocity)]
        if crossing > 1e-12 {
            leaderSamples.append(Trajectory.Sample(t: crossing, offset: boundary, velocity: crossingVelocity))
        }
        for sample in samples[index...] where sample.t > crossing + 1e-12 {
            leaderSamples.append(sample)
        }
        let leader = Trajectory(samples: leaderSamples, multiplierResetTime: combined.multiplierResetTime,
                                stopArrival: combined.stopArrival.map { (t: $0.t, velocity: $0.velocity) })
        return (leader, Trajectory(samples: trailerSamples), crossing)
    }

    static func split(_ combined: Trajectory, boundary: CGFloat, trailerMin: CGFloat,
                      vScale: CGFloat) -> (leader: Trajectory, trailer: Trajectory, crossing: TimeInterval)? {
        let samples = combined.samples
        guard let index = samples.firstIndex(where: { $0.offset > boundary + 1e-9 }), index > 0 else { return nil }
        let a = samples[index - 1], b = samples[index]
        let fraction = (boundary - a.offset) / (b.offset - a.offset)
        let crossing = a.t + TimeInterval(fraction) * (b.t - a.t)
        let crossingVelocity = a.velocity + (b.velocity - a.velocity) * fraction

        var leaderSamples = Array(samples[0..<index])
        if crossing - leaderSamples.last!.t > 1e-12 {
            leaderSamples.append(Trajectory.Sample(t: crossing, offset: boundary, velocity: crossingVelocity))
        } else {
            leaderSamples[leaderSamples.count - 1] = Trajectory.Sample(t: crossing, offset: boundary, velocity: crossingVelocity)
        }
        let leader = Trajectory(samples: leaderSamples,
                                stopArrival: (crossing, crossingVelocity * vScale))

        var trailerSamples: [Trajectory.Sample] = [Trajectory.Sample(t: 0, offset: trailerMin, velocity: crossing > 1e-12 ? 0 : crossingVelocity)]
        if crossing > 1e-12 {
            trailerSamples.append(Trajectory.Sample(t: crossing, offset: trailerMin, velocity: crossingVelocity))
        }
        for sample in samples[index...] where sample.t > crossing + 1e-12 {
            trailerSamples.append(Trajectory.Sample(t: sample.t, offset: trailerMin + sample.offset - boundary,
                                                    velocity: sample.velocity))
        }
        let trailerStop = combined.stopArrival.map { (t: $0.t, velocity: $0.velocity) }
        let trailer = Trajectory(samples: trailerSamples, multiplierResetTime: combined.multiplierResetTime,
                                 stopArrival: trailerStop)
        return (leader, trailer, crossing)
    }
}

/// A linked flight in progress, shared by both engines while it runs (both refer to it strongly; it refers to them
/// weakly). Dissolved by a catch, a programmatic halt or the trailer's end.
final class LinkedFlightPair {
    weak var leader: PhysicsScrollEngine?
    weak var trailer: PhysicsScrollEngine?
    let boundary: CGFloat
    let trailerMin: CGFloat
    /// The hand-off, in the leader's layer-local time.
    var crossingTime: CFTimeInterval
    /// A scroll chain's motion that crosses the boundary more than once (`ScrollFlightLink.mapped`, a spring around it):
    /// one motion over both; a halt of either stops both, and an edge change dissolves it (each half finishes on its
    /// own). A single crossing is a split instead (`split`, or `splitBack` with `trailerLeads`).
    var isChained = false
    /// The trailer moves first (a chain's fling from its content back into the leader, `splitBack`): before the
    /// crossing a halt of the trailer stops the waiting leader, and an edge change re-bakes both (a free deceleration)
    /// or leaves the leader at the boundary.
    var trailerLeads = false
    /// The pair's path is a free deceleration (its joint re-bake is the core's).
    var isFreeDeceleration = true

    init(leader: PhysicsScrollEngine, trailer: PhysicsScrollEngine, boundary: CGFloat, trailerMin: CGFloat,
         crossingTime: CFTimeInterval) {
        self.leader = leader
        self.trailer = trailer
        self.boundary = boundary
        self.trailerMin = trailerMin
        self.crossingTime = crossingTime
    }

    func other(than engine: PhysicsScrollEngine) -> PhysicsScrollEngine? {
        engine === leader ? trailer : leader
    }

    func dissolve() {
        if leader?.linkedPair === self { leader?.linkedPair = nil }
        if trailer?.linkedPair === self { trailer?.linkedPair = nil }
    }
}
