import XCTest
import CoreGraphics
import ProfileModel
@testable import ProfileMotion

/// The gifts' orbit simulated ahead on a motion's vertices (`ProfileGiftOrbitBake`, 2026-11-18): the same orbit and the
/// same placement the live orbit runs, kept vertex by vertex, so the render server can play the drops' motion and the live
/// orbit can take over from any time of it.
final class ProfileGiftOrbitBakeTests: XCTestCase {
    private let center = CGPoint(x: 201.0, y: 136.0)

    /// Inputs that move the drops: the suck-in a third of the way, the pull a little.
    private func inputsAt(reduceMotion: Bool = false) -> ProfileGiftBakeInputs {
        return ProfileGiftBakeInputs(
            placement: ProfileGiftPlacementInputs(
                center: self.center,
                suckCenter: CGPoint(x: 201.0, y: 60.0),
                stretch: 30.0,
                expand: 0.0,
                expandIsRising: false,
                gates: ProfileGiftOrbitsGates(shown: 1.0, scatterTarget: 0.0, suck: 0.4, isInteractive: false, isGone: false),
                shownFade: 1.0,
                reduceMotion: reduceMotion
            ),
            avatarRadius: 60.0,
            bounds: CGRect(x: 0.0, y: 0.0, width: 402.0, height: 874.0)
        )
    }

    private func makeOrbit(ids: [String], angles: [String: Double] = [:], reduceMotion: Bool = false) -> ProfileOrbit {
        let orbit = ProfileOrbit(ids: ids)
        orbit.center = self.center
        orbit.reduceMotion = reduceMotion
        orbit.cruise = reduceMotion ? 0.0 : 0.35
        if !angles.isEmpty {
            orbit.setAngles(angles)
        }
        return orbit
    }

    private func bakeOf(ids: [String] = ["a", "b", "c", "d"], angles: [String: Double] = [:], times: [Double]) -> ProfileGiftOrbitBake {
        let orbit = self.makeOrbit(ids: ids, angles: angles)
        let bake = ProfileGiftOrbitBake(orbit: orbit.snapshot(), flights: [:], orbitTime: 0.0, pulse: .silence)
        for t in times {
            bake.append(t: t, inputs: self.inputsAt())
        }
        return bake
    }

    /// The live orbit's frames at `times` (the bake's vertices, one step each, `dt` their differences, so the steps are
    /// the bake's exactly): a first frame without a step, then a step to each later time, each placing the drops.
    private func live(orbit: ProfileOrbit, times: [Double], inputs: ProfileGiftBakeInputs) -> [ProfileGiftBakeDrop] {
        var flights: [String: ProfileGiftFlight] = [:]
        let drops = self.place(orbit.step(dt: 0.0, now: 0.0, pulse: .silence), flights: &flights, dt: 0.0, inputs: inputs)
        return self.liveFrom(orbit: orbit, flights: flights, times: times, inputs: inputs, startTime: 0.0) ?? drops
    }

    /// From the state at `times[0]`, a step to each later time; nil when there is none.
    private func liveFrom(orbit: ProfileOrbit, flights start: [String: ProfileGiftFlight], times: [Double], inputs: ProfileGiftBakeInputs, startTime: Double) -> [ProfileGiftBakeDrop]? {
        var flights = start
        var time = startTime
        var drops: [ProfileGiftBakeDrop]?
        for (previous, t) in zip(times, times.dropFirst()) {
            let dt = t - previous
            time += dt
            drops = self.place(orbit.step(dt: dt, now: time, pulse: .silence), flights: &flights, dt: dt, inputs: inputs)
        }
        return drops
    }

    private func place(_ moments: [ProfileOrbitMoment], flights: inout [String: ProfileGiftFlight], dt: Double, inputs: ProfileGiftBakeInputs) -> [ProfileGiftBakeDrop] {
        return moments.map { moment in
            let placed = profileGiftDropPlacement(moment: moment, flight: flights[moment.id], inputs: inputs.placement, dt: dt, isClockRunning: true)
            flights[moment.id] = placed.flight
            return ProfileGiftBakeDrop(moment: moment, placement: placed.placement)
        }
    }

    private func drop(_ id: String, in drops: [ProfileGiftBakeDrop]) -> ProfileGiftBakeDrop? {
        return drops.first(where: { $0.moment.id == id })
    }

    func test_aBakeMatchesLiveSteppingWithTheSameSteps() {
        for reduceMotion in [false, true] {
            let orbit = self.makeOrbit(ids: ["a", "b", "c", "d"], reduceMotion: reduceMotion)
            let bake = ProfileGiftOrbitBake(orbit: orbit.snapshot(), flights: [:], orbitTime: 0.0, pulse: .silence)
            let times = (0 ... 120).map { Double($0) / 120.0 }
            for t in times {
                bake.append(t: t, inputs: self.inputsAt(reduceMotion: reduceMotion))
            }
            let expected = self.live(orbit: orbit, times: times, inputs: self.inputsAt(reduceMotion: reduceMotion))
            XCTAssertEqual(bake.vertices.last?.drops, expected, "reduceMotion \(reduceMotion)")
        }
    }

    func test_substepsMakeTheResultIndependentOfTheSpacing() {
        let fine = self.bakeOf(times: stride(from: 0.0, through: 0.5, by: 1.0 / 120.0).map { $0 })
        let coarse = self.bakeOf(times: [0.0, 0.1, 0.2, 0.3, 0.4, 0.5])
        guard let fineLast = fine.vertices.last, let coarseLast = coarse.vertices.last else {
            return XCTFail("no vertices")
        }
        XCTAssertEqual(fineLast.drops.count, coarseLast.drops.count)
        for a in fineLast.drops {
            guard let b = self.drop(a.moment.id, in: coarseLast.drops) else {
                return XCTFail("drop \(a.moment.id) missing")
            }
            XCTAssertEqual(a.placement.position.x, b.placement.position.x, accuracy: 0.01)
            XCTAssertEqual(a.placement.position.y, b.placement.position.y, accuracy: 0.01)
        }
    }

    func test_aTruncatedBakeGoesOnAsAFreshBakeOfTheBrakedVertices() {
        let times = (0 ... 60).map { Double($0) / 120.0 }
        let braked = Array(times.prefix(31)) + [0.26, 0.27]
        let running = self.bakeOf(times: times)
        running.truncate(to: 31)
        for t in [0.26, 0.27] {
            running.append(t: t, inputs: self.inputsAt())
        }
        XCTAssertEqual(running.vertices.map(\.drops), self.bakeOf(times: braked).vertices.map(\.drops))
    }

    func test_theStateAtAVertexGoesOnAsTheBake() {
        let bake = self.bakeOf(times: (0 ... 60).map { Double($0) / 120.0 })
        let state = bake.state(at: bake.vertices[20].t)
        let orbit = ProfileOrbit(ids: [])
        orbit.restore(state.orbit)
        XCTAssertEqual(self.liveFrom(orbit: orbit, flights: state.flights, times: bake.vertices[20 ... 60].map(\.t), inputs: self.inputsAt(), startTime: state.orbitTime), bake.vertices[60].drops)
    }

    func test_dropsBetweenVerticesAreInterpolated() {
        let bake = self.bakeOf(times: [0.0, 0.1])
        let mid = bake.drops(at: 0.05)
        XCTAssertFalse(mid.isEmpty)
        for drop in mid {
            guard let a = self.drop(drop.moment.id, in: bake.vertices[0].drops), let b = self.drop(drop.moment.id, in: bake.vertices[1].drops) else {
                return XCTFail("drop \(drop.moment.id) missing")
            }
            XCTAssertEqual(drop.placement.position.x, (a.placement.position.x + b.placement.position.x) * 0.5, accuracy: 1e-6)
            XCTAssertEqual(drop.placement.radius, (a.placement.radius + b.placement.radius) * 0.5, accuracy: 1e-6)
        }
        XCTAssertEqual(bake.drops(at: 5.0), bake.vertices[1].drops)
        XCTAssertEqual(bake.drops(at: -1.0), bake.vertices[0].drops)
    }

    func test_resimulatingFromATimeWithNewIdsKeepsEverythingBeforeIt() {
        let times = (0 ... 60).map { Double($0) / 120.0 }
        let bake = self.bakeOf(ids: ["a", "b", "c"], times: times)
        let before = bake.vertices.prefix(31).map(\.drops)
        bake.resimulate(from: 0.25, ids: ["a", "b", "c", "d"])
        XCTAssertEqual(Array(bake.vertices.prefix(31).map(\.drops)), Array(before))
        XCTAssertTrue(bake.vertices.last?.drops.contains(where: { $0.moment.id == "d" }) ?? false)
        XCTAssertEqual(bake.vertices.last?.t ?? 0.0, 0.5, accuracy: 1e-9)
    }

    /// Gifts changed during a page motion, then the motion recorded again from its start (a layout): the new bake, made
    /// with the first one's id changes, applies them where the first did (the final review's I1, 2026-11-19).
    func test_aBakeCarryingItsIdsChangesMatchesTheResimulatedOne() {
        let times = (0 ... 60).map { Double($0) / 120.0 }
        let first = self.bakeOf(ids: ["a", "b", "c"], times: times)
        first.resimulate(from: 0.25, ids: ["a", "b", "c", "d"])
        XCTAssertEqual(first.idsChanges, [ProfileGiftIdsChange(t: 0.25, ids: ["a", "b", "c", "d"])])
        let second = ProfileGiftOrbitBake(orbit: self.makeOrbit(ids: ["a", "b", "c"]).snapshot(), flights: [:], orbitTime: 0.0, pulse: .silence, idsChanges: first.idsChanges)
        for t in times {
            second.append(t: t, inputs: self.inputsAt())
        }
        XCTAssertEqual(second.vertices.map(\.drops), first.vertices.map(\.drops))
    }

    /// A brake cut the bake before the gifts' change: the vertices recorded after the cut apply it again.
    func test_aTruncatedBakeAppliesALaterIdsChangeAgain() {
        let times = (0 ... 60).map { Double($0) / 120.0 }
        let bake = self.bakeOf(ids: ["a", "b", "c"], times: times)
        bake.resimulate(from: 0.4, ids: ["a", "b", "c", "d"])
        bake.truncate(to: 31)
        for t in times.dropFirst(31) {
            bake.append(t: t, inputs: self.inputsAt())
        }
        XCTAssertTrue(bake.vertices.last?.drops.contains(where: { $0.moment.id == "d" }) ?? false)
        XCTAssertEqual(bake.idsChanges.count, 1)
    }

    /// A motion recorded again from a later begin takes the changes after it, on its own clock.
    func test_idsChangesAfterATimeAreOnTheLaterBakesClock() {
        let bake = self.bakeOf(ids: ["a", "b", "c"], times: (0 ... 60).map { Double($0) / 120.0 })
        bake.resimulate(from: 0.4, ids: ["a", "b"])
        let carried = bake.idsChanges(after: 0.1)
        XCTAssertEqual(carried.count, 1)
        XCTAssertEqual(carried.first?.t ?? 0.0, 0.3, accuracy: 1e-9)
        XCTAssertEqual(carried.first?.ids, ["a", "b"])
        XCTAssertTrue(bake.idsChanges(after: 0.45).isEmpty)
    }

    /// One drop placed just before its crossing to the near half: its side changes once inside the bake.
    func test_arrangementChangesListEveryContainerAndOrderChange() {
        let bake = self.bakeOf(ids: ["a"], angles: ["a": -0.05], times: (0 ... 120).map { Double($0) / 120.0 })
        XCTAssertEqual(bake.arrangementChanges().count, 1)
    }

    /// The drops' keyframes are about 20 Hz (the user, 2026-11-18): every vertex at least 50 ms after the last kept, the
    /// first and the last always.
    func test_keyframesAreTakenAboutEvery50ms() {
        let bake = self.bakeOf(times: (0 ... 60).map { Double($0) / 120.0 })
        XCTAssertEqual(bake.keyframeIndices(spacing: ProfileGiftOrbitBake.keyframeSpacing), Array(stride(from: 0, through: 60, by: 6)))
        let uneven = self.bakeOf(times: [0.0, 0.01, 0.07, 0.08, 0.09])
        XCTAssertEqual(uneven.keyframeIndices(spacing: 0.05), [0, 2, 4])
    }

    /// The surface's lookup follows the keyframes: between two kept vertices it is linear, as the render server's is.
    func test_dropsAmongKeyframesInterpolateOnlyBetweenThem() {
        let bake = self.bakeOf(times: (0 ... 12).map { Double($0) / 120.0 })
        let mid = bake.drops(at: 0.025, among: [0, 6, 12])
        XCTAssertFalse(mid.isEmpty)
        for drop in mid {
            guard let a = self.drop(drop.moment.id, in: bake.vertices[0].drops), let b = self.drop(drop.moment.id, in: bake.vertices[6].drops) else {
                return XCTFail("drop \(drop.moment.id) missing")
            }
            XCTAssertEqual(drop.placement.position.x, (a.placement.position.x + b.placement.position.x) * 0.5, accuracy: 1e-6)
            XCTAssertEqual(drop.placement.position.y, (a.placement.position.y + b.placement.position.y) * 0.5, accuracy: 1e-6)
        }
    }
}
