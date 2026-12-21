import XCTest
import UIKit
@testable import CoreListDemo

/// The scroll chain at any depth of its trailer (project 3 of Profile v2, the user's choice): a virtualized trailer knows
/// its top edge only while its first row is loaded. A drag or a fling deep in it moves the trailer alone until its top
/// is known, then carries on into the leader in the same motion; a coordinate re-base of the trailer is not motion.
final class ScrollChainDeepTests: XCTestCase {
    private func makeEngine(min: CGFloat?, max: CGFloat?, maxBehavior: ScrollEdgeBehavior = .bounce) -> PhysicsScrollEngine {
        let engine = PhysicsScrollEngine()
        engine.contentHost.bounds.size = CGSize(width: 390, height: 844)
        engine.decelerationMode = .keyframe
        engine.setEdges(min: min, max: max)
        engine.setEdgeBehavior(min: .bounce, max: maxBehavior)
        return engine
    }

    /// A leader pinned at 551 over a trailer at `trailerOffset` whose edges are `trailerMin`/`trailerMax` (nil: not known).
    private func makeChain(trailerOffset: CGFloat, trailerMin: CGFloat?, trailerMax: CGFloat? = nil, leaderOffset: CGFloat = 551) -> (leader: PhysicsScrollEngine, trailer: PhysicsScrollEngine, link: ScrollFlightLink) {
        let leader = self.makeEngine(min: 0, max: 551, maxBehavior: .stop)
        let trailer = self.makeEngine(min: trailerMin, max: trailerMax)
        trailer.setOffset(trailerOffset)
        leader.setOffset(leaderOffset)
        let link = ScrollFlightLink(leader: leader, trailer: trailer)
        link.boundary = 551
        return (leader, trailer, link)
    }

    private func drag(_ engine: PhysicsScrollEngine, _ state: UIGestureRecognizer.State, translation: CGFloat, velocity: CGFloat = 0) {
        engine.applyPanUpdate(state: state, translation: CGPoint(x: 0, y: translation), velocity: CGPoint(x: 0, y: velocity),
                              forced: false, isIndirect: false)
    }

    /// A fling by the leader's pan; `velocity` finger-signed (positive: the finger moves down, the offsets fall).
    private func fling(_ engine: PhysicsScrollEngine, velocity: CGFloat) {
        let step: CGFloat = velocity > 0 ? 40 : -40
        self.drag(engine, .began, translation: 0, velocity: velocity)
        self.drag(engine, .changed, translation: step, velocity: velocity)
        self.drag(engine, .ended, translation: step, velocity: velocity)
    }

    private func tick(_ engines: [PhysicsScrollEngine], at now: CFTimeInterval) {
        for engine in engines {
            engine.sampleTick(now: now)
        }
    }

    func testADragStartingDeepMovesTheTrailerAlone() {
        let (leader, trailer, link) = self.makeChain(trailerOffset: 5000, trailerMin: nil)
        self.drag(leader, .began, translation: 0)
        self.drag(leader, .changed, translation: -200)
        XCTAssertEqual(trailer.offset, 5200, accuracy: 0.5)
        XCTAssertEqual(leader.offset, 551, accuracy: 1e-9)
        self.drag(leader, .changed, translation: 400)
        XCTAssertEqual(trailer.offset, 4600, accuracy: 0.5)
        XCTAssertEqual(leader.offset, 551, accuracy: 1e-9)
        XCTAssertNotNil(leader.proposedDragOffset)
        XCTAssertFalse(trailer.panGestureRecognizer.isEnabled, "the trailer's pan is the chain's")
        self.drag(leader, .cancelled, translation: 400)
        withExtendedLifetime(link) {}
    }

    func testADragCrossesTheTrailersTopOnceItIsKnown() {
        let (leader, trailer, link) = self.makeChain(trailerOffset: 300, trailerMin: nil)
        self.drag(leader, .began, translation: 0)
        self.drag(leader, .changed, translation: 100)
        XCTAssertEqual(trailer.offset, 200, accuracy: 0.5)
        trailer.setEdges(min: 0, max: nil)
        self.drag(leader, .changed, translation: 350)
        XCTAssertEqual(trailer.offset, 0, accuracy: 0.5)
        XCTAssertEqual(leader.offset, 501, accuracy: 0.5)
        self.drag(leader, .changed, translation: 250)
        XCTAssertEqual(leader.offset, 551, accuracy: 0.5)
        XCTAssertEqual(trailer.offset, 50, accuracy: 0.5)
        self.drag(leader, .cancelled, translation: 250)
        withExtendedLifetime(link) {}
    }

    /// A virtualized list re-bases its coordinates while neither end is loaded: offset and content move together.
    func testARebaseDuringAChainedDragIsNotMotion() {
        let (leader, trailer, link) = self.makeChain(trailerOffset: 5000, trailerMin: nil)
        self.drag(leader, .began, translation: 0)
        self.drag(leader, .changed, translation: -100)
        XCTAssertEqual(trailer.offset, 5100, accuracy: 0.5)
        trailer.applyShift(-4000)
        XCTAssertEqual(trailer.offset, 1100, accuracy: 0.5)
        self.drag(leader, .changed, translation: -150)
        XCTAssertEqual(trailer.offset, 1150, accuracy: 0.5)
        XCTAssertEqual(leader.offset, 551, accuracy: 1e-9)
        self.drag(leader, .cancelled, translation: -150)
        withExtendedLifetime(link) {}
    }

    /// A re-base with the top known re-declares the top in the new coordinates: still no motion.
    func testARebaseWithAKnownTopMovesItsTopWithIt() {
        let (leader, trailer, link) = self.makeChain(trailerOffset: 300, trailerMin: 0)
        self.drag(leader, .began, translation: 0)
        trailer.applyShift(1000)
        trailer.setEdges(min: 1000, max: nil)
        XCTAssertEqual(trailer.offset, 1300, accuracy: 0.5)
        self.drag(leader, .changed, translation: 400)
        XCTAssertEqual(trailer.offset, 1000, accuracy: 0.5)
        XCTAssertEqual(leader.offset, 451, accuracy: 0.5)
        self.drag(leader, .cancelled, translation: 400)
        withExtendedLifetime(link) {}
    }

    func testAReleaseFromDeepFliesTheTrailerAlone() {
        let (leader, trailer, link) = self.makeChain(trailerOffset: 5000, trailerMin: nil)
        self.fling(leader, velocity: 3000)
        XCTAssertTrue(trailer.isMoving, "the trailer flies")
        XCTAssertFalse(leader.isMoving)
        XCTAssertEqual(leader.offset, 551, accuracy: 1e-9)
        trailer.haltMotionInPlace()
        withExtendedLifetime(link) {}
    }

    /// A touch that stops a chained trailer flying alone is the trailer's rows' catch too: its rows read the trailer's
    /// `lastTouchCaughtMovingContent` (a list's selection), and the trailer's own pan, off while chained, never sees the
    /// touch. Read unwritten, a tap stopping a flinging Groups list also opened the group under the finger (final
    /// review C1, 2026-11-17).
    func testATouchStoppingAChainedTrailerIsTheTrailersCatch() {
        let (leader, trailer, link) = self.makeChain(trailerOffset: 5000, trailerMin: nil)
        self.fling(leader, velocity: 3000)
        XCTAssertTrue(trailer.isMoving, "non-vacuity: the trailer flies")
        XCTAssertFalse(leader.isMoving, "non-vacuity: alone")
        leader.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertTrue(leader.lastTouchCaughtMovingContent)
        XCTAssertTrue(trailer.lastTouchCaughtMovingContent, "the trailer's rows see the catch")
        XCTAssertFalse(trailer.isMoving, "and the touch stopped it")
        withExtendedLifetime(link) {}
    }

    /// A catch the trailer's own pan recorded before it was chained does not outlive the next touch on the chain.
    func testATouchOnAChainedTrailerAtRestClearsAnEarlierCatch() {
        let leader = self.makeEngine(min: 0, max: 551, maxBehavior: .stop)
        let trailer = self.makeEngine(min: nil, max: nil)
        trailer.setOffset(5000)
        leader.setOffset(551)
        self.fling(trailer, velocity: 3000)
        XCTAssertTrue(trailer.isMoving, "non-vacuity: the trailer flies on its own pan")
        trailer.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertTrue(trailer.lastTouchCaughtMovingContent, "precondition: its own catch")
        let link = ScrollFlightLink(leader: leader, trailer: trailer)
        link.boundary = 551
        XCTAssertTrue(trailer.isChainedTrailer, "precondition: chained")
        leader.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertFalse(trailer.lastTouchCaughtMovingContent, "a touch on content at rest catches nothing")
        withExtendedLifetime(link) {}
    }

    /// A trailer whose declared top is not its content's (a chat's loaded history with newer messages still to load:
    /// `chainTopIsFinal` false) is not the chain's top: a drag at it rubber-bands the trailer while the page holds at
    /// the pin (final review I2, 2026-11-17).
    func testAProvisionalTopIsNotCrossedByADrag() {
        let (leader, trailer, link) = self.makeChain(trailerOffset: 300, trailerMin: 0)
        trailer.chainTopIsFinal = false
        self.drag(leader, .began, translation: 0)
        self.drag(leader, .changed, translation: 400)
        XCTAssertEqual(leader.offset, 551, accuracy: 0.5, "the page holds at the pin")
        XCTAssertLessThan(trailer.offset, -0.5, "the trailer rubber-bands past its loaded top")
        XCTAssertGreaterThan(trailer.offset, -100, "banded, not moved one to one")
        self.drag(leader, .cancelled, translation: 400)
        withExtendedLifetime(link) {}
    }

    /// A fling toward a provisional top stays in the trailer: it bounces on its loaded top, the page stays pinned.
    func testAFlightTowardAProvisionalTopStaysInTheTrailer() {
        let (leader, trailer, link) = self.makeChain(trailerOffset: 600, trailerMin: 0)
        trailer.chainTopIsFinal = false
        self.fling(leader, velocity: 3000)
        XCTAssertTrue(trailer.isMoving, "non-vacuity: the trailer flies")
        let t0 = CACurrentMediaTime()
        self.tick([trailer, leader], at: t0 + 20.0)
        XCTAssertEqual(leader.offset, 551, accuracy: 1e-9)
        XCTAssertEqual(trailer.offset, 0, accuracy: 0.5, "it rests on its loaded top")
        withExtendedLifetime(link) {}
    }

    /// Once the top is final (the newest messages loaded), the same drag goes on across it into the page.
    func testATopBecomingFinalMidDragIsCrossed() {
        let (leader, trailer, link) = self.makeChain(trailerOffset: 300, trailerMin: 0)
        trailer.chainTopIsFinal = false
        self.drag(leader, .began, translation: 0)
        self.drag(leader, .changed, translation: 100)
        XCTAssertEqual(trailer.offset, 200, accuracy: 0.5)
        trailer.chainTopIsFinal = true
        self.drag(leader, .changed, translation: 350)
        XCTAssertEqual(trailer.offset, 0, accuracy: 0.5)
        XCTAssertEqual(leader.offset, 501, accuracy: 0.5)
        self.drag(leader, .cancelled, translation: 350)
        withExtendedLifetime(link) {}
    }

    func testATopArrivingOnAFlightsPathCarriesItIntoTheLeader() {
        let (leader, trailer, link) = self.makeChain(trailerOffset: 600, trailerMin: nil)
        self.fling(leader, velocity: 3000)
        XCTAssertTrue(trailer.isMoving, "non-vacuity: the trailer flies")
        XCTAssertFalse(leader.isMoving, "non-vacuity: alone")
        let t0 = CACurrentMediaTime()
        trailer.setEdges(min: 0, max: nil)
        XCTAssertTrue(leader.isMoving, "the flight goes on into the leader")
        self.tick([trailer, leader], at: t0 + 3.0)
        XCTAssertEqual(trailer.offset, 0, accuracy: 0.5, "the trailer's part ends on its top")
        XCTAssertLessThan(leader.offset, 550, "the leader takes the rest")
        self.tick([trailer, leader], at: t0 + 20.0)
        XCTAssertFalse(trailer.isMoving)
        XCTAssertFalse(leader.isMoving)
        withExtendedLifetime(link) {}
    }

    func testATopArrivingOffTheFlightsPathChangesNothing() {
        let (leader, trailer, link) = self.makeChain(trailerOffset: 3000, trailerMin: nil)
        self.fling(leader, velocity: 600)
        XCTAssertTrue(trailer.isMoving, "non-vacuity: the trailer flies")
        let t0 = CACurrentMediaTime()
        self.tick([trailer], at: t0 + 0.05)
        let before = trailer.presentedOffset
        trailer.setEdges(min: 0, max: nil)
        XCTAssertFalse(leader.isMoving)
        self.tick([trailer, leader], at: t0 + 20.0)
        XCTAssertGreaterThan(trailer.offset, 1000, "it rests in the trailer, short of its top")
        XCTAssertLessThan(trailer.offset, before, "and went on toward it")
        XCTAssertEqual(leader.offset, 551, accuracy: 1e-9)
        withExtendedLifetime(link) {}
    }

    /// Older history arriving at a chat's far end during a chained flight (Review Focus 2): the pair goes on.
    func testTheFarEdgeArrivingDuringALinkedFlightKeepsItGoing() {
        let (leader, trailer, link) = self.makeChain(trailerOffset: 0, trailerMin: 0, trailerMax: nil, leaderOffset: 300)
        self.fling(leader, velocity: -3000)
        XCTAssertTrue(leader.isMoving, "non-vacuity: a linked flight")
        let t0 = CACurrentMediaTime()
        trailer.setEdges(min: 0, max: 3000)
        self.tick([trailer, leader], at: t0 + 0.01)
        XCTAssertTrue(leader.isMoving || trailer.isMoving, "the pair goes on")
        trailer.setEdges(min: 0, max: 400)
        self.tick([trailer, leader], at: t0 + 0.02)
        self.tick([trailer, leader], at: t0 + 20.0)
        XCTAssertFalse(trailer.isMoving)
        XCTAssertFalse(leader.isMoving)
        XCTAssertEqual(trailer.offset, 400, accuracy: 0.5, "it rests on the far edge that arrived")
        XCTAssertEqual(leader.offset, 551, accuracy: 0.5)
        withExtendedLifetime(link) {}
    }

    /// A list's top withdrawn mid-drag (row 0 unloaded as the drag scrolls deeper) comes with a coordinate re-base: the
    /// chain treats it as an unknown top, so the trailer takes the drag until its top is declared again. Keeping the last
    /// top (old coordinates) handed the drag to the leader with the list hundreds of points from its top, and the
    /// profile's lock then animated the list back (Groups, Simulator B 2026-11-16).
    func testATopWithdrawnMidDragBecomesUnknownUntilDeclaredAgain() {
        let (leader, trailer, link) = self.makeChain(trailerOffset: 300, trailerMin: 0)
        self.drag(leader, .began, translation: 0)
        self.drag(leader, .changed, translation: -400)
        XCTAssertEqual(trailer.offset, 700, accuracy: 0.5, "precondition: the trailer takes the drag up")
        // Deeper: row 0 unloads, the list re-bases its coordinates by -500 and withdraws its top.
        trailer.applyShift(-500)
        trailer.setEdges(min: nil, max: nil)
        XCTAssertEqual(trailer.offset, 200, accuracy: 0.5, "precondition: a re-base, no motion")
        // Back down 300: the list's top (now at -500) is still 700 above; the trailer takes it all.
        self.drag(leader, .changed, translation: -100)
        XCTAssertEqual(trailer.offset, -100, accuracy: 0.5)
        XCTAssertEqual(leader.offset, 551, accuracy: 0.5, "the leader holds at the pin while the list is off its top")
        // Row 0 loads again: its top is declared, and the drag crosses it into the leader.
        trailer.setEdges(min: -500, max: nil)
        self.drag(leader, .changed, translation: 350)
        XCTAssertEqual(trailer.offset, -500, accuracy: 0.5, "the list at its top")
        XCTAssertEqual(leader.offset, 501, accuracy: 0.5, "the rest moves the leader")
        self.drag(leader, .cancelled, translation: 350)
        withExtendedLifetime(link) {}
    }
}
