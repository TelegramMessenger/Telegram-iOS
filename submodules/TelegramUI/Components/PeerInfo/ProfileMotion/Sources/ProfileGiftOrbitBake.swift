import Foundation
import CoreGraphics

/// What the gifts' baked motion places its drops with at a vertex: the placement's inputs (the orbits' centre is
/// `placement.center`), the avatar's radius and where a held drop may go.
public struct ProfileGiftBakeInputs: Equatable {
    public var placement: ProfileGiftPlacementInputs
    public var avatarRadius: CGFloat
    public var bounds: CGRect

    public init(placement: ProfileGiftPlacementInputs, avatarRadius: CGFloat, bounds: CGRect) {
        self.placement = placement
        self.avatarRadius = avatarRadius
        self.bounds = bounds
    }
}

/// A drop at a vertex: the orbit's moment and where it is drawn.
public struct ProfileGiftBakeDrop: Equatable {
    public var moment: ProfileOrbitMoment
    public var placement: ProfileGiftDropPlacement

    public init(moment: ProfileOrbitMoment, placement: ProfileGiftDropPlacement) {
        self.moment = moment
        self.placement = placement
    }
}

/// The gifts becoming `ids` at `t`, seconds from a bake's start (gifts arriving or leaving during the motion).
public struct ProfileGiftIdsChange: Equatable {
    public let t: Double
    public let ids: [String]

    public init(t: Double, ids: [String]) {
        self.t = t
        self.ids = ids
    }
}

/// A vertex of the bake: its time from the bake's start and its drops in depth order, with what the simulation needs to go
/// on from it.
public struct ProfileGiftBakeVertex {
    public let t: Double
    public let drops: [ProfileGiftBakeDrop]
    let orbit: ProfileOrbitState
    let flights: [String: ProfileGiftFlight]
    let orbitTime: Double
    public let inputs: ProfileGiftBakeInputs
    /// The gifts set from this vertex on (`resimulate`): applied before stepping past it.
    let idsAfter: [String]?
}

/// The gifts' orbit simulated ahead on a motion's vertices (ProfileScreen/CLAUDE.md, "The gifts' baked motion"): the
/// orbit (`ProfileOrbit`) and the drops' placement (`profileGiftDropPlacement`), the live orbit's own math, stepped in
/// substeps of at most `maxStep` from vertex to vertex with each vertex's inputs, the music without its beats. Every
/// vertex keeps the orbit's state, so the bake can be cut (a brake), simulated again from a time (gifts arriving or
/// leaving) and handed to the live orbit at any time.
public final class ProfileGiftOrbitBake {
    /// The longest step: the live orbit's at 120 Hz.
    public static let maxStep: Double = 1.0 / 120.0
    /// The drops' keyframes' spacing (the user, 2026-11-18: about 20 Hz, linear between them).
    public static let keyframeSpacing: Double = 0.05

    private let orbit = ProfileOrbit(ids: [])
    private let pulse: ProfileOrbitPulse
    private let startOrbit: ProfileOrbitState
    private let startFlights: [String: ProfileGiftFlight]
    private let startTime: Double

    public private(set) var vertices: [ProfileGiftBakeVertex] = []
    /// Every change of the gifts this bake applies, in time order: the ones it was made with and `resimulate`'s. Kept
    /// through a truncate, so vertices recorded again apply them again.
    public private(set) var idsChanges: [ProfileGiftIdsChange]

    /// A bake from the orbit's `orbit` state, its drops' `flights` and its clock `orbitTime` (the orbit's `now`), at bake
    /// time 0, stepping with `pulse` without its beats. `idsChanges`: the gifts' changes carried from an earlier bake of the
    /// same motion (a re-record), on this bake's clock.
    public init(orbit: ProfileOrbitState, flights: [String: ProfileGiftFlight], orbitTime: Double, pulse: ProfileOrbitPulse, idsChanges: [ProfileGiftIdsChange] = []) {
        self.startOrbit = orbit
        self.startFlights = flights
        self.startTime = orbitTime
        self.pulse = pulse.withoutBeats
        self.idsChanges = idsChanges.sorted(by: { $0.t < $1.t })
    }

    /// The changes later than `t`, on the clock of a bake that begins `t` into this one.
    public func idsChanges(after t: Double) -> [ProfileGiftIdsChange] {
        return self.idsChanges.filter({ $0.t > t }).map({ ProfileGiftIdsChange(t: $0.t - t, ids: $0.ids) })
    }

    /// The next vertex, `t` seconds from the bake's start, placed with `inputs`: stepped from the last vertex by
    /// `t − last.t` in equal substeps of at most `maxStep` (the first vertex takes no step).
    ///
    /// A change of the gifts (`idsChanges`) applies from the last vertex at or before its time, as `resimulate` applies
    /// it: so a bake made with an earlier one's changes, or recorded again after a truncate, keeps them.
    public func append(t: Double, inputs: ProfileGiftBakeInputs) {
        guard var last = self.vertices.last else {
            self.orbit.restore(self.startOrbit)
            if let change = self.idsChanges.last(where: { $0.t <= t }) {
                self.orbit.setIds(change.ids)
            }
            var flights = self.startFlights
            self.apply(inputs)
            let drops = self.place(self.orbit.step(dt: 0.0, now: self.startTime, pulse: self.pulse), flights: &flights, dt: 0.0, inputs: inputs)
            self.vertices.append(ProfileGiftBakeVertex(t: t, drops: drops, orbit: self.orbit.snapshot(), flights: flights, orbitTime: self.startTime, inputs: inputs, idsAfter: nil))
            return
        }
        if let change = self.idsChanges.last(where: { last.t <= $0.t && $0.t < t }), last.idsAfter != change.ids {
            last = ProfileGiftBakeVertex(t: last.t, drops: last.drops, orbit: last.orbit, flights: last.flights, orbitTime: last.orbitTime, inputs: last.inputs, idsAfter: change.ids)
            self.vertices[self.vertices.count - 1] = last
        }
        let stepped = self.simulate(from: last, by: t - last.t, inputs: inputs)
        self.vertices.append(ProfileGiftBakeVertex(t: t, drops: stepped.drops ?? last.drops, orbit: stepped.orbit, flights: stepped.flights, orbitTime: stepped.orbitTime, inputs: inputs, idsAfter: nil))
    }

    /// Keeps the first `count` vertices (a brake's shared ones); later appends go on from the last kept. The gifts'
    /// changes are kept, so the appends apply the ones past the cut again.
    public func truncate(to count: Int) {
        self.vertices = Array(self.vertices.prefix(max(0, count)))
    }

    /// The drops at `t`, linear between the vertices around it in position, radius, alpha, scatter and suck-in, the rest
    /// from the earlier one; the first vertex's before the start, the last one's past the end.
    public func drops(at t: Double) -> [ProfileGiftBakeDrop] {
        return self.drops(at: t, among: Array(self.vertices.indices))
    }

    /// The drops at `t` between the vertices at `indices` only (ascending): the keyframes' interpolation.
    public func drops(at t: Double, among indices: [Int]) -> [ProfileGiftBakeDrop] {
        let kept = indices.filter { $0 >= 0 && $0 < self.vertices.count }
        guard let firstIndex = kept.first, let lastIndex = kept.last else {
            return []
        }
        if t <= self.vertices[firstIndex].t {
            return self.vertices[firstIndex].drops
        }
        if t >= self.vertices[lastIndex].t {
            return self.vertices[lastIndex].drops
        }
        var lower = firstIndex
        var upper = lastIndex
        for index in kept {
            if self.vertices[index].t <= t {
                lower = index
            } else {
                upper = index
                break
            }
        }
        let a = self.vertices[lower]
        let b = self.vertices[upper]
        let span = b.t - a.t
        let f = span > 0.0 ? CGFloat((t - a.t) / span) : 0.0
        let later = Dictionary(b.drops.map { ($0.moment.id, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        return a.drops.map { drop in
            guard let next = later[drop.moment.id] else {
                return drop
            }
            var result = drop
            result.placement.position = CGPoint(x: drop.placement.position.x + (next.placement.position.x - drop.placement.position.x) * f, y: drop.placement.position.y + (next.placement.position.y - drop.placement.position.y) * f)
            result.placement.radius = drop.placement.radius + (next.placement.radius - drop.placement.radius) * f
            result.placement.alpha = drop.placement.alpha + (next.placement.alpha - drop.placement.alpha) * f
            result.placement.out = drop.placement.out + (next.placement.out - drop.placement.out) * f
            result.placement.sucked = drop.placement.sucked + (next.placement.sucked - drop.placement.sucked) * f
            return result
        }
    }

    /// The orbit's state, its drops' flights and its clock at `t`: the last vertex at or before `t` (the first before the
    /// start), stepped on to `t` with the next vertex's inputs (its own past the end).
    public func state(at t: Double) -> (orbit: ProfileOrbitState, flights: [String: ProfileGiftFlight], orbitTime: Double) {
        guard let index = self.vertices.lastIndex(where: { $0.t <= t }) ?? (self.vertices.isEmpty ? nil : 0) else {
            return (self.startOrbit, self.startFlights, self.startTime)
        }
        let vertex = self.vertices[index]
        let inputs = index + 1 < self.vertices.count ? self.vertices[index + 1].inputs : vertex.inputs
        let stepped = self.simulate(from: vertex, by: max(0.0, t - vertex.t), inputs: inputs)
        return (stepped.orbit, stepped.flights, stepped.orbitTime)
    }

    /// The gifts become `ids` at `t`: the vertices at or before `t` are kept (one at `t` added from the state there when
    /// none is), and every later vertex is stepped again at its time with its inputs, the new set applied past `t`.
    public func resimulate(from t: Double, ids: [String]) {
        self.idsChanges.removeAll(where: { $0.t >= t })
        self.idsChanges.append(ProfileGiftIdsChange(t: t, ids: ids))
        let later = self.vertices.filter { $0.t > t }
        var kept = self.vertices.filter { $0.t <= t }
        if let last = kept.last {
            if last.t < t {
                let inputs = later.first?.inputs ?? last.inputs
                let stepped = self.simulate(from: last, by: t - last.t, inputs: inputs)
                kept.append(ProfileGiftBakeVertex(t: t, drops: self.drops(at: t), orbit: stepped.orbit, flights: stepped.flights, orbitTime: stepped.orbitTime, inputs: inputs, idsAfter: ids))
            } else {
                kept[kept.count - 1] = ProfileGiftBakeVertex(t: last.t, drops: last.drops, orbit: last.orbit, flights: last.flights, orbitTime: last.orbitTime, inputs: last.inputs, idsAfter: ids)
            }
        }
        self.vertices = kept
        for vertex in later {
            self.append(t: vertex.t, inputs: vertex.inputs)
        }
    }

    /// The times of the vertices whose drops in front of the avatar, or the depth order on either side, differ from the
    /// vertex before: where the drops' containers must be arranged again.
    public func arrangementChanges() -> [Double] {
        func arrangement(_ vertex: ProfileGiftBakeVertex) -> (front: [String], back: [String]) {
            let visible = vertex.drops.filter { $0.placement.alpha > 0.0 }
            return (visible.filter { $0.placement.isFront }.map(\.moment.id), visible.filter { !$0.placement.isFront }.map(\.moment.id))
        }
        var times: [Double] = []
        for index in self.vertices.indices.dropFirst() {
            let previous = arrangement(self.vertices[index - 1])
            let current = arrangement(self.vertices[index])
            if previous.front != current.front || previous.back != current.back {
                times.append(self.vertices[index].t)
            }
        }
        return times
    }

    /// The vertices the drops' keyframes are recorded on: the first, every one at least `spacing` after the last kept,
    /// and the last.
    public func keyframeIndices(spacing: Double) -> [Int] {
        guard !self.vertices.isEmpty else {
            return []
        }
        var indices = [0]
        var lastKept = self.vertices[0].t
        for index in self.vertices.indices.dropFirst() where self.vertices[index].t >= lastKept + spacing - 1e-9 {
            indices.append(index)
            lastKept = self.vertices[index].t
        }
        if let last = indices.last, last != self.vertices.count - 1 {
            indices.append(self.vertices.count - 1)
        }
        return indices
    }

    // MARK: - The steps

    private func apply(_ inputs: ProfileGiftBakeInputs) {
        self.orbit.center = inputs.placement.center
        self.orbit.avatarRadius = inputs.avatarRadius
        self.orbit.bounds = inputs.bounds
    }

    private func place(_ moments: [ProfileOrbitMoment], flights: inout [String: ProfileGiftFlight], dt: Double, inputs: ProfileGiftBakeInputs) -> [ProfileGiftBakeDrop] {
        return moments.map { moment in
            let placed = profileGiftDropPlacement(moment: moment, flight: flights[moment.id], inputs: inputs.placement, dt: dt, isClockRunning: true)
            flights[moment.id] = placed.flight
            return ProfileGiftBakeDrop(moment: moment, placement: placed.placement)
        }
    }

    /// `vertex` stepped on by `duration` with `inputs`, in equal substeps of at most `maxStep`; no drops when it took no
    /// step.
    private func simulate(from vertex: ProfileGiftBakeVertex, by duration: Double, inputs: ProfileGiftBakeInputs) -> (orbit: ProfileOrbitState, flights: [String: ProfileGiftFlight], orbitTime: Double, drops: [ProfileGiftBakeDrop]?) {
        self.orbit.restore(vertex.orbit)
        if let ids = vertex.idsAfter {
            self.orbit.setIds(ids)
        }
        var flights = vertex.flights
        var time = vertex.orbitTime
        let count = duration > 0.0 ? max(1, Int((duration / ProfileGiftOrbitBake.maxStep - 1e-6).rounded(.up))) : 0
        guard count > 0 else {
            return (self.orbit.snapshot(), flights, time, nil)
        }
        let dt = duration / Double(count)
        self.apply(inputs)
        var drops: [ProfileGiftBakeDrop] = []
        for _ in 0 ..< count {
            time += dt
            drops = self.place(self.orbit.step(dt: dt, now: time, pulse: self.pulse), flights: &flights, dt: dt, inputs: inputs)
        }
        return (self.orbit.snapshot(), flights, time, drops)
    }
}
