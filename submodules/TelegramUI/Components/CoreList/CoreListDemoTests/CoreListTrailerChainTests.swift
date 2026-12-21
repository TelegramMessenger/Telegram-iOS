import XCTest
import UIKit
@testable import CoreListDemo

/// A virtualized `CoreVirtualListView` as the scroll chain's trailer (a profile tab under the page): deep in it the
/// list's top is unknown (row 0 is not loaded) and it re-bases its coordinates as rows load. The chain carries a drag
/// and a fling from deep across the list's top into the leader (Task 1's deep chain, end to end with the list).
final class CoreListTrailerChainTests: XCTestCase {
    private let viewport = CGSize(width: 390, height: 844)

    private func makeList(topIndex: Int) throws -> (list: CoreVirtualListView, engine: PhysicsScrollEngine) {
        let list = CoreVirtualListView(forEmbedding: CGRect(origin: .zero, size: self.viewport), deceleration: .keyframe)
        let items: [CoreListItem] = (0 ..< 200).map { _ in IdentifiableFixedHeightItem(id: UUID(), height: 60) }
        list.applyChanges(items: items, newSize: self.viewport, newInsets: .zero, transition: .immediate)
        list.applyChanges(scrollTo: CoreListScrollTarget(index: topIndex, pointOffset: 0), transition: .immediate)
        let engine = try XCTUnwrap(list.physicsScrollEngine)
        XCTAssertNil(list.loadedItemView(at: 0), "precondition: deep, the list's first row is not loaded")
        let row = try XCTUnwrap(list.loadedItemView(at: topIndex))
        XCTAssertEqual(list.presentedFrame(of: row).minY, 0, accuracy: 0.5, "precondition: the row at the top")
        return (list, engine)
    }

    private func makeLeader() -> PhysicsScrollEngine {
        let leader = PhysicsScrollEngine()
        leader.contentHost.bounds.size = self.viewport
        leader.decelerationMode = .keyframe
        leader.setEdges(min: 0, max: 551)
        leader.setEdgeBehavior(min: .bounce, max: .stop)
        leader.setOffset(551)
        return leader
    }

    private func pan(_ engine: PhysicsScrollEngine, _ state: UIGestureRecognizer.State, translation: CGFloat, velocity: CGFloat = 0) {
        engine.applyPanUpdate(state: state, translation: CGPoint(x: 0, y: translation), velocity: CGPoint(x: 0, y: velocity),
                              forced: false, isIndirect: false)
    }

    /// The loaded row nearest the viewport's middle, and its presented top.
    private func trackedRow(_ list: CoreVirtualListView) -> (index: Int, minY: CGFloat)? {
        var best: (index: Int, minY: CGFloat)?
        for (index, view) in list.loadedItemEntries {
            let minY = list.presentedFrame(of: view).minY
            if best == nil || abs(minY - self.viewport.height / 2) < abs(best!.minY - self.viewport.height / 2) {
                best = (index, minY)
            }
        }
        return best
    }

    private func firstRowTop(_ list: CoreVirtualListView) -> CGFloat? {
        return list.loadedItemView(at: 0).map { list.presentedFrame(of: $0).minY }
    }

    /// Whether the loaded rows cover the viewport (presented geometry: the engine's offset as of its last tick).
    private func rowsCoverTheViewport(_ list: CoreVirtualListView) -> Bool {
        var spans: [(CGFloat, CGFloat)] = []
        for (_, view) in list.loadedItemEntries {
            let frame = list.presentedFrame(of: view)
            spans.append((frame.minY, frame.maxY))
        }
        spans.sort { $0.0 < $1.0 }
        var covered: CGFloat = 0
        for (minY, maxY) in spans {
            if minY > covered + 0.5 {
                break
            }
            covered = max(covered, maxY)
        }
        let top = spans.first?.0 ?? .infinity
        return top <= 0.5 && covered >= self.viewport.height - 0.5
    }

    func testAListDraggedFromDeepCrossesIntoTheLeaderAsItsTopLoads() throws {
        let (list, trailer) = try self.makeList(topIndex: 100)
        let leader = self.makeLeader()
        let link = ScrollFlightLink(leader: leader, trailer: trailer)
        link.boundary = 551

        self.pan(leader, .began, translation: 0)
        var translation: CGFloat = 0
        while translation < 6400 {
            let tracked = try XCTUnwrap(self.trackedRow(list))
            let leaderBefore = leader.offset
            translation += 100
            self.pan(leader, .changed, translation: translation)
            let view = try XCTUnwrap(list.loadedItemView(at: tracked.index), "the tracked row left at \(translation)")
            let rowMoved = list.presentedFrame(of: view).minY - tracked.minY
            let leaderMoved = leaderBefore - leader.offset
            XCTAssertEqual(rowMoved + leaderMoved, 100, accuracy: 1, "a jump at \(translation): the row moved \(rowMoved), the leader \(leaderMoved)")
        }
        XCTAssertEqual(try XCTUnwrap(self.firstRowTop(list), "row 0 is loaded"), 0, accuracy: 0.5)
        XCTAssertEqual(leader.offset, 151, accuracy: 1)
        self.pan(leader, .cancelled, translation: translation)
        withExtendedLifetime(link) {}
    }

    func testAListFlungFromDeepCarriesIntoTheLeaderAsItsTopLoads() throws {
        let (list, trailer) = try self.makeList(topIndex: 30)
        let leader = self.makeLeader()
        let link = ScrollFlightLink(leader: leader, trailer: trailer)
        link.boundary = 551

        // 4000 pt/s projects about 2000 pt: past the list's top (1800 pt above) and into the leader.
        self.pan(leader, .began, translation: 0, velocity: 4000)
        self.pan(leader, .changed, translation: 40, velocity: 4000)
        self.pan(leader, .ended, translation: 40, velocity: 4000)
        XCTAssertTrue(trailer.isMoving, "the list flies")
        XCTAssertEqual(leader.offset, 551, accuracy: 1e-9, "the leader holds")

        let t0 = CACurrentMediaTime()
        var t = t0
        var ticks = 0
        while (trailer.isMoving || leader.isMoving) && ticks < 2400 {
            t += 1.0 / 120.0
            ticks += 1
            trailer.sampleTick(now: t)
            leader.sampleTick(now: t)
            XCTAssertTrue(self.rowsCoverTheViewport(list), "a gap at tick \(ticks)")
        }
        XCTAssertFalse(trailer.isMoving)
        XCTAssertFalse(leader.isMoving)
        XCTAssertEqual(try XCTUnwrap(self.firstRowTop(list), "row 0 is loaded"), 0, accuracy: 0.5)
        XCTAssertLessThan(leader.offset, 550, "the leader took the rest")
        withExtendedLifetime(link) {}
    }

    /// A pinned page over a short list (content that fits: one saved message): a drag up moves nothing for good, and the
    /// release leaves the page at the pin (the profile's Saved tab dropped the page to its top, Simulator B 2026-11-16).
    func testADragUpOnAShortListLeavesThePagePinned() throws {
        let list = CoreVirtualListView(forEmbedding: CGRect(origin: .zero, size: self.viewport), deceleration: .keyframe)
        let items: [CoreListItem] = (0 ..< 2).map { _ in IdentifiableFixedHeightItem(id: UUID(), height: 60) }
        list.applyChanges(items: items, newSize: self.viewport, newInsets: .zero, transition: .immediate)
        let trailer = try XCTUnwrap(list.physicsScrollEngine)
        let leader = self.makeLeader()
        let link = ScrollFlightLink(leader: leader, trailer: trailer)
        link.boundary = 551
        let rest = trailer.offset

        self.pan(leader, .began, translation: 0)
        self.pan(leader, .changed, translation: -150)
        self.pan(leader, .changed, translation: -300)
        XCTAssertEqual(leader.offset, 551, accuracy: 0.5, "the page holds at the pin during the drag")
        self.pan(leader, .ended, translation: -300, velocity: -400)

        let t0 = CACurrentMediaTime()
        var t = t0
        while (trailer.isMoving || leader.isMoving) && t < t0 + 10.0 {
            t += 1.0 / 120.0
            trailer.sampleTick(now: t)
            leader.sampleTick(now: t)
        }
        XCTAssertEqual(leader.offset, 551, accuracy: 0.5, "the page stays pinned")
        XCTAssertEqual(trailer.offset, rest, accuracy: 0.5, "the list is back at rest")
        withExtendedLifetime(link) {}
    }

    /// A list made before its size (a profile tab's, laid out after it is created) and pushed past its end through the
    /// chain: it rubber-bands over its viewport, as its own drag would. Its physics kept the zero size it was made at
    /// (a 1-point range), and a chained trailer never starts a drag of its own to rebuild it: the first push past the
    /// pin on a freshly opened Saved tab moved it about a point (Simulator B 2026-11-16).
    func testAChainedPushPastAListsEndRubberBandsOverItsViewport() throws {
        let list = CoreVirtualListView(forEmbedding: .zero, deceleration: .keyframe)
        list.frame = CGRect(origin: .zero, size: self.viewport)
        let items: [CoreListItem] = (0 ..< 2).map { _ in IdentifiableFixedHeightItem(id: UUID(), height: 60) }
        list.applyChanges(items: items, newSize: self.viewport, newInsets: .zero, transition: .immediate)
        list.layoutIfNeeded()
        let trailer = try XCTUnwrap(list.physicsScrollEngine)
        XCTAssertEqual(trailer.contentHost.bounds.height, self.viewport.height, accuracy: 0.5, "precondition: the list is sized")
        let leader = self.makeLeader()
        let link = ScrollFlightLink(leader: leader, trailer: trailer)
        link.boundary = 551
        let rest = trailer.offset

        self.pan(leader, .began, translation: 0)
        self.pan(leader, .changed, translation: -100)
        let expected = RubberBand.offset(rest + 100, min: rest, max: rest, range: self.viewport.height, c: RubberBand.touchCoefficient)
        XCTAssertGreaterThan(expected - rest, 40, "non-vacuity: a real band")
        XCTAssertEqual(trailer.offset, expected, accuracy: 1, "the list bands over its viewport")
        self.pan(leader, .cancelled, translation: -100)
        withExtendedLifetime(link) {}
    }
}
