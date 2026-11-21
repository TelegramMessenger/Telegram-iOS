import XCTest
import CoreGraphics
@testable import CoreList

/// When a card's colours are sampled again from the page's gradient (`resampleCardBackgrounds`): the colours depend on a
/// card's top on screen only above the gradient's edge, so a card that stays below it is skipped. A bake parks every
/// card it records at its motion's destination colours, so a recorded card is forgotten: a catch that leaves it below the
/// edge must sample it again (plan 3's final review, Important 3).
final class ProfileCardResampleCacheTests: XCTestCase {
    private let card = ObjectIdentifier(NSObject.self)

    func testACardThatStaysBelowTheEdgeIsSkipped() {
        var cache = ProfileCardResampleCache(edgeY: 437.0)
        XCTAssertTrue(cache.needsResample(self.card, minY: 600.0, force: false))
        XCTAssertFalse(cache.needsResample(self.card, minY: 500.0, force: false))
        XCTAssertTrue(cache.needsResample(self.card, minY: 400.0, force: false), "above the edge")
        XCTAssertFalse(cache.needsResample(self.card, minY: 400.0, force: false), "unchanged")
        XCTAssertTrue(cache.needsResample(self.card, minY: 400.0, force: true))
    }

    func testARecordedCardIsSampledAgain() {
        var cache = ProfileCardResampleCache(edgeY: 437.0)
        XCTAssertTrue(cache.needsResample(self.card, minY: 600.0, force: false))
        cache.forget(self.card)
        XCTAssertTrue(cache.needsResample(self.card, minY: 500.0, force: false), "its model holds the bake's destination colours")
    }

    // MARK: - A recording leaves out a card it cannot change (the cost of a fling's header, 2026-11-21)

    /// A fling's timeline: the offsets at 1/120 s, the photo's expansion beside them.
    private func timeline(_ offsets: [CGFloat], expand: CGFloat = 0.0) -> MotionTimeline {
        MotionTimeline(beginTime: 10.0, vertices: offsets.enumerated().map { MotionTimeline.Vertex(t: Double($0) / 120.0, channels: [$1, expand]) })
    }

    func testTheBoundIsTheFarthestOffsetOfAMotionThatLeavesThePhotoClosed() {
        XCTAssertEqual(ProfileCardResampleCache.recordingScrollBound(self.timeline([0, 400, 1000, 900])), 1000)
        XCTAssertNil(ProfileCardResampleCache.recordingScrollBound(self.timeline([0, 400], expand: 0.3)), "the photo's shift moves the cards")
        XCTAssertNil(ProfileCardResampleCache.recordingScrollBound(MotionTimeline(beginTime: 0, vertices: [.init(t: 0, channels: [5])])), "no expansion channel")
    }

    func testARecordingSkipsACardBelowTheEdgeAtEveryVertexThatShowsTheBelowEdgeColours() {
        var cache = ProfileCardResampleCache(edgeY: 437.0)
        let _ = cache.needsResample(self.card, minY: 600.0, force: false)
        XCTAssertTrue(cache.skipsRecording(self.card, contentMinY: 1600.0, scrollBound: 1000.0), "its top stays at 600 or lower")
    }

    func testARecordingKeepsACardThatReachesTheEdge() {
        var cache = ProfileCardResampleCache(edgeY: 437.0)
        let _ = cache.needsResample(self.card, minY: 600.0, force: false)
        XCTAssertFalse(cache.skipsRecording(self.card, contentMinY: 1300.0, scrollBound: 1000.0), "its top reaches 300")
        XCTAssertFalse(cache.skipsRecording(self.card, contentMinY: 1600.0, scrollBound: nil), "the photo moves")
    }

    func testARecordingKeepsACardNotShowingTheBelowEdgeColours() {
        var cache = ProfileCardResampleCache(edgeY: 437.0)
        XCTAssertFalse(cache.skipsRecording(self.card, contentMinY: 1600.0, scrollBound: 1000.0), "never sampled")
        let _ = cache.needsResample(self.card, minY: 400.0, force: false)
        XCTAssertFalse(cache.skipsRecording(self.card, contentMinY: 1600.0, scrollBound: 1000.0), "sampled above the edge")
        let _ = cache.needsResample(self.card, minY: 600.0, force: false)
        cache.forget(self.card)
        XCTAssertFalse(cache.skipsRecording(self.card, contentMinY: 1600.0, scrollBound: 1000.0), "a bake parked other colours")
    }

    func testForgetAllSamplesEveryCardAgainAndSkipsNone() {
        // The pass's inputs changed (a layout, the colours' function): no card shows what it would be sampled to.
        var cache = ProfileCardResampleCache(edgeY: 437.0)
        let _ = cache.needsResample(self.card, minY: 600.0, force: false)
        cache.forgetAll()
        XCTAssertFalse(cache.skipsRecording(self.card, contentMinY: 1600.0, scrollBound: 1000.0))
        XCTAssertTrue(cache.needsResample(self.card, minY: 600.0, force: false))
    }

    func testAPartSampledWithItsCardIsKnownAtItsOwnPlace() {
        // Settings' section stack is sampled whole; each section's colours are those of its own top.
        var cache = ProfileCardResampleCache(edgeY: 437.0)
        let low = ObjectIdentifier(NSString.self)
        let high = ObjectIdentifier(NSArray.self)
        cache.noteSampled(low, minY: 900.0)
        cache.noteSampled(high, minY: 300.0)
        XCTAssertTrue(cache.skipsRecording(low, contentMinY: 1900.0, scrollBound: 1000.0))
        XCTAssertFalse(cache.skipsRecording(high, contentMinY: 2000.0, scrollBound: 1000.0), "its colours are the band's")
    }
}
