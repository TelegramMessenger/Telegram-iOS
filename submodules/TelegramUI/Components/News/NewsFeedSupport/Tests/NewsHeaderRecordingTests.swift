import XCTest
import CoreGraphics
@testable import NewsFeedSupport

/// The rules for recording News's header onto the feeds' flights (docs/superpowers/specs/2026-11-20-news-keyframe-
/// scrolling-design.md): where its pose bends, what input a flight records, who drives the feed and who writes the
/// header and the drop.
final class NewsHeaderRecordingTests: XCTestCase {
    func test_kinks() {
        XCTAssertEqual(newsHeaderRecordingKinks(blockHeight: 54.0), [0.0, 12.0, 54.0])
    }

    func test_kinks_blockShorterThanTheRamp() {
        XCTAssertEqual(newsHeaderRecordingKinks(blockHeight: 8.0), [0.0, 8.0, 12.0])
    }

    func test_kinks_blockAsLongAsTheRamp() {
        XCTAssertEqual(newsHeaderRecordingKinks(blockHeight: 12.0), [0.0, 12.0])
    }

    func test_poseInput() {
        XCTAssertEqual(newsHeaderPoseInput(listOffset: -20.0, blockHeight: 54.0), -20.0)
        XCTAssertEqual(newsHeaderPoseInput(listOffset: 30.0, blockHeight: 54.0), 30.0)
        XCTAssertEqual(newsHeaderPoseInput(listOffset: 500.0, blockHeight: 54.0), 54.0)
        XCTAssertEqual(newsHeaderPoseInput(listOffset: 5000.0, blockHeight: 54.0), 54.0)
        // The soft edge's ramp outlasts a short block.
        XCTAssertEqual(newsHeaderPoseInput(listOffset: 500.0, blockHeight: 8.0), 12.0)
    }

    func test_aFingerPullingPastTheTop_runsOnTheMainThread() {
        XCTAssertTrue(newsFeedScrollsOnMainThread(current: false, isDragging: true, pullDistance: 10.0, refreshIsIdle: true, refreshHold: 0.0, isMoving: false))
    }

    func test_aFlingsBounce_staysOnTheRenderServer() {
        XCTAssertFalse(newsFeedScrollsOnMainThread(current: false, isDragging: false, pullDistance: 30.0, refreshIsIdle: true, refreshHold: 0.0, isMoving: true))
    }

    func test_aPullsReleaseAndBounce_stayOnTheMainThread() {
        XCTAssertTrue(newsFeedScrollsOnMainThread(current: true, isDragging: false, pullDistance: 30.0, refreshIsIdle: true, refreshHold: 0.0, isMoving: true))
    }

    func test_theHoldAndARefreshInProgress_stayOnTheMainThread() {
        XCTAssertTrue(newsFeedScrollsOnMainThread(current: true, isDragging: false, pullDistance: 0.0, refreshIsIdle: true, refreshHold: 52.0, isMoving: false))
        XCTAssertTrue(newsFeedScrollsOnMainThread(current: true, isDragging: false, pullDistance: 0.0, refreshIsIdle: false, refreshHold: 0.0, isMoving: false))
    }

    func test_atRestIdleWithNoHold_returnsToTheRenderServer() {
        XCTAssertFalse(newsFeedScrollsOnMainThread(current: true, isDragging: false, pullDistance: 0.0, refreshIsIdle: true, refreshHold: 0.0, isMoving: false))
    }

    func test_aDraggingFingerWithoutAPull_changesNothing() {
        XCTAssertFalse(newsFeedScrollsOnMainThread(current: false, isDragging: true, pullDistance: 0.0, refreshIsIdle: true, refreshHold: 0.0, isMoving: false))
        XCTAssertTrue(newsFeedScrollsOnMainThread(current: true, isDragging: true, pullDistance: 0.0, refreshIsIdle: true, refreshHold: 0.0, isMoving: false))
    }

    func test_offsetReports_areIgnoredWhileARecordingOwnsTheHeader() {
        XCTAssertFalse(newsHeaderAppliesOffsetReport(isFlightRecorded: true))
        XCTAssertTrue(newsHeaderAppliesOffsetReport(isFlightRecorded: false))
    }

    func test_refreshPose_isNotWrittenOverARecordedIdleDrop() {
        XCTAssertFalse(newsRefreshPoseIsWritten(isFlightRecorded: true, refreshIsIdle: true))
        XCTAssertTrue(newsRefreshPoseIsWritten(isFlightRecorded: true, refreshIsIdle: false))
        XCTAssertTrue(newsRefreshPoseIsWritten(isFlightRecorded: false, refreshIsIdle: true))
    }

    func test_dropPoseInput_isTheOverscrollAlone() {
        XCTAssertEqual(newsRefreshDropPoseInput(listOffset: -30.0), -30.0)
        XCTAssertEqual(newsRefreshDropPoseInput(listOffset: 0.0), 0.0)
        XCTAssertEqual(newsRefreshDropPoseInput(listOffset: 40.0), 0.0)
        XCTAssertEqual(newsRefreshDropPoseInput(listOffset: 4000.0), 0.0)
    }

    /// The glass's effect is no layer property, so a recording cannot play it: written off at a recording's last vertex
    /// (a bounce ends with the drop gone) it would be off for the whole bounce.
    func test_dropGlass_staysOnWhileRecording() {
        XCTAssertTrue(newsRefreshDropGlassIsOn(poseIsVisible: false, isRecording: true))
        XCTAssertTrue(newsRefreshDropGlassIsOn(poseIsVisible: true, isRecording: true))
        XCTAssertTrue(newsRefreshDropGlassIsOn(poseIsVisible: true, isRecording: false))
        XCTAssertFalse(newsRefreshDropGlassIsOn(poseIsVisible: false, isRecording: false))
    }

    /// CoreList reports a flight's end (`didEndScrolling`, where News snaps) before it publishes the flight as gone: a
    /// snap started there is already flying and recorded, and the old flight's end must not settle its recording.
    func test_aFlightsEnd_settlesOnlyWithNoOtherFlightRunning() {
        XCTAssertTrue(newsHeaderSettlesAtFlightEnd(anotherFlightRunning: false))
        XCTAssertFalse(newsHeaderSettlesAtFlightEnd(anotherFlightRunning: true))
    }

    /// A refresh ends when its page is cleared: the feed's mode is decided again then.
    func test_refreshEndedPage() {
        XCTAssertEqual(newsRefreshEndedPage(before: 0, after: nil), 0)
        XCTAssertEqual(newsRefreshEndedPage(before: 1, after: nil), 1)
        XCTAssertNil(newsRefreshEndedPage(before: nil, after: nil))
        XCTAssertNil(newsRefreshEndedPage(before: 1, after: 1))
        XCTAssertNil(newsRefreshEndedPage(before: nil, after: 0))
    }

    /// A flight published deep in the feed (row 0 not loaded) is recorded on the first tick that finds row 0, once: a
    /// flight resting in the fold may not be published again after row 0 loads.
    func test_aDeepFlight_isRecordedOnTheFirstTickWithRowZero() {
        XCTAssertTrue(newsHeaderRecordsOnTick(isRecorded: false, triedWithFirstRow: false, firstRowLoaded: true))
        XCTAssertFalse(newsHeaderRecordsOnTick(isRecorded: false, triedWithFirstRow: false, firstRowLoaded: false))
        XCTAssertFalse(newsHeaderRecordsOnTick(isRecorded: false, triedWithFirstRow: true, firstRowLoaded: true), "a flight past the fold records nothing: tried once")
        XCTAssertFalse(newsHeaderRecordsOnTick(isRecorded: true, triedWithFirstRow: false, firstRowLoaded: true))
    }

    /// A trackpad's drag begins before it catches the flight (the engine's `.began`): the catch's brake is recorded and
    /// the flight's end settles it. A touch caught the flight at touch-down, before any drag.
    func test_aDragsBegin_endsTheRecordingOnlyWithNoFlightRunning() {
        XCTAssertTrue(newsHeaderRecordingEndsAtDragBegin(flightIsRunning: false))
        XCTAssertFalse(newsHeaderRecordingEndsAtDragBegin(flightIsRunning: true))
    }

    /// A recording asks for its layers once: a pill that appears or changes size mid-flight is recorded again.
    func test_aPillAppearingOrResizingMidFlight_isRecordedAgain() {
        XCTAssertTrue(newsHeaderRecordingTakesPillChange(isRecorded: true, pillIsNew: true, pillSizeChanged: false))
        XCTAssertTrue(newsHeaderRecordingTakesPillChange(isRecorded: true, pillIsNew: false, pillSizeChanged: true))
        XCTAssertFalse(newsHeaderRecordingTakesPillChange(isRecorded: true, pillIsNew: false, pillSizeChanged: false))
        XCTAssertFalse(newsHeaderRecordingTakesPillChange(isRecorded: false, pillIsNew: true, pillSizeChanged: true))
    }

    /// The floating avatars' display top is the header's bottom edge once folded, and wherever the header rides the top
    /// row, the first run's line (the content's top or the stick line, whichever is lower) is the same with either, for
    /// any top inset of the layout's own (the lists' inset is it plus the header's).
    func test_floatingDisplayTopMinimum_isTheFoldedHeadersBottom() {
        let geometry = NewsHeaderGeometry(topRow: CGRect(x: 0.0, y: 54.0, width: 402.0, height: 44.0), island: CGRect(x: 121.0, y: 54.0, width: 160.0, height: 44.0), searchNodeAtRest: CGRect(x: 0.0, y: 96.0, width: 402.0, height: 60.0), blockHeight: 54.0, edgeEffectHeight: 120.0, listTopInset: 152.0)
        let minimum = newsFloatingDisplayTopMinimum(geometry: geometry)
        XCTAssertEqual(minimum, newsHeaderBottom(geometry: geometry, blockOffset: newsHeaderBlockOffset(listOffset: 5000.0, blockHeight: geometry.blockHeight)))
        XCTAssertEqual(minimum, 98.0)
        for layoutTop: CGFloat in [0.0, 20.0] {
            for offset: CGFloat in [-30.0, 0.0, 20.0, 54.0, 80.0, 300.0] {
                let contentTop = layoutTop + geometry.listTopInset - offset
                let headerBottom = newsHeaderBottom(geometry: geometry, blockOffset: newsHeaderBlockOffset(listOffset: offset, blockHeight: geometry.blockHeight))
                XCTAssertEqual(max(minimum, contentTop), max(headerBottom, contentTop), "layout top \(layoutTop), offset \(offset)")
            }
        }
    }

    /// While a pass's viewport animation runs (an inset pass's correction), the list's presented offset is still its
    /// start, and the header, animating to the settled offset on the same spring, must be told that one.
    func test_aRunningViewportAnimation_reportsTheSettledOffset() {
        XCTAssertTrue(newsFeedReportsSettledOffset(viewportAnimationOffset: 143.0, isFlightActive: false, followsViewportAnimation: false))
        XCTAssertTrue(newsFeedReportsSettledOffset(viewportAnimationOffset: -20.0, isFlightActive: false, followsViewportAnimation: false))
        XCTAssertFalse(newsFeedReportsSettledOffset(viewportAnimationOffset: 0.2, isFlightActive: false, followsViewportAnimation: false))
        XCTAssertFalse(newsFeedReportsSettledOffset(viewportAnimationOffset: 0.0, isFlightActive: false, followsViewportAnimation: false))
        // A flight's motion is not in the viewport animation; its ticks are the recording's.
        XCTAssertFalse(newsFeedReportsSettledOffset(viewportAnimationOffset: 143.0, isFlightActive: true, followsViewportAnimation: false))
    }

    /// A scroll to the top (or to a row) is followed frame by frame: the header's search fold covers only the last
    /// `blockHeight` of the travel, and on the pass's own spring it opened over rows still on their way. Every report
    /// during it is where the rows are drawn, or the settled one would open the search for a frame.
    func test_aFollowedViewportAnimation_reportsThePresentedOffset() {
        XCTAssertFalse(newsFeedReportsSettledOffset(viewportAnimationOffset: 143.0, isFlightActive: false, followsViewportAnimation: true))
        XCTAssertFalse(newsFeedReportsSettledOffset(viewportAnimationOffset: -20.0, isFlightActive: false, followsViewportAnimation: true))
    }

    /// The check of where the list rests runs once the longest pending animation is over: an immediate pass (Added's
    /// read mark advancing at the scroll's start) does not bring a scroll's check forward to its first frame.
    func test_settledReportDeadline_keepsTheLongestPendingAnimation() {
        XCTAssertEqual(newsSettledReportDeadline(now: 10.0, transitionDuration: 0.5, pendingDeadline: nil), 10.55, accuracy: 1e-9)
        XCTAssertEqual(newsSettledReportDeadline(now: 10.0, transitionDuration: nil, pendingDeadline: nil), 10.0, accuracy: 1e-9)
        XCTAssertEqual(newsSettledReportDeadline(now: 10.003, transitionDuration: nil, pendingDeadline: 10.55), 10.55, accuracy: 1e-9)
        XCTAssertEqual(newsSettledReportDeadline(now: 10.2, transitionDuration: 0.5, pendingDeadline: 10.55), 10.75, accuracy: 1e-9)
        // A deadline already past is not waited for.
        XCTAssertEqual(newsSettledReportDeadline(now: 11.0, transitionDuration: nil, pendingDeadline: 10.55), 11.0, accuracy: 1e-9)
    }

    /// What a feed shows starts at the header's bottom edge, which rises as the search folds: a post whole under the
    /// folded header is whole on screen (read, and not counted by the pill), though its top is above the resting inset.
    func test_viewport_startsAtTheFoldedHeadersBottom() {
        let size = CGSize(width: 402.0, height: 874.0)
        let folded = newsFeedViewport(size: size, topInset: 152.0, bottomInset: 80.0, headerBottom: 102.0)
        XCTAssertEqual(folded, CGRect(x: 0.0, y: 102.0, width: 402.0, height: 692.0))
        let resting = newsFeedViewport(size: size, topInset: 152.0, bottomInset: 80.0, headerBottom: 152.0)
        XCTAssertEqual(resting, CGRect(x: 0.0, y: 152.0, width: 402.0, height: 642.0))
        // Pulled past the top, the search rides down with the rows: nothing more is covered.
        let pulled = newsFeedViewport(size: size, topInset: 152.0, bottomInset: 80.0, headerBottom: 190.0)
        XCTAssertEqual(pulled, resting)
        XCTAssertEqual(newsFeedViewport(size: size, topInset: 152.0, bottomInset: 80.0, headerBottom: nil), resting)
    }

    /// The drop's glass stays on through a recorded flight that bounces at the top; hidden, it sits inside the island,
    /// whose glass covers it, not on the island's edge, where its rim showed as a line for the whole flight.
    func test_aHiddenDrop_sitsInsideTheIsland() {
        let island = CGSize(width: 228.0, height: 40.0)
        let hidden = newsRefreshDropFrame(pose: NewsRefreshDropPose(), islandSize: island)
        XCTAssertTrue(CGRect(origin: CGPoint(), size: island).insetBy(dx: 2.0, dy: 2.0).contains(hidden), "\(hidden)")
        XCTAssertEqual(hidden.width, 0.01, accuracy: 1e-9)
        var visible = NewsRefreshDropPose()
        visible.isVisible = true
        visible.diameter = 30.0
        visible.top = -12.0
        XCTAssertEqual(newsRefreshDropFrame(pose: visible, islandSize: island), CGRect(x: 99.0, y: 28.0, width: 30.0, height: 30.0))
    }

    /// A fling's bounce grows the drop as a function of the gap alone: the pose is the idle model's at any time.
    func test_idleDropPose_isTheModelsIdlePose() {
        let model = NewsRefreshModel()
        for canPull in [true, false] {
            for gap in [0.0, 0.4, 10.0, 40.0, 56.0, 80.0] as [CGFloat] {
                let input = NewsRefreshInput(gap: gap, isDragging: false, atEdge: false, canPull: canPull, islandFrame: CGRect(x: 120.0, y: 60.0, width: 160.0, height: 44.0), restingSearchFieldTop: 116.0, firstPostTop: 160.0)
                let pose = NewsRefreshModel.idleDropPose(gap: gap, canPull: canPull)
                XCTAssertEqual(pose, model.dropPose(now: 1.0, input: input), "gap \(gap), canPull \(canPull)")
                XCTAssertEqual(pose, model.dropPose(now: 99.0, input: input), "gap \(gap), canPull \(canPull)")
            }
        }
        XCTAssertTrue(NewsRefreshModel.idleDropPose(gap: 40.0, canPull: true).isVisible, "non-vacuity: a visible pose")
    }

    // A scroll to the top is followed until the rows as drawn have landed, which is after the pass's model has: Core
    // Animation starts the pass's animations at its commit, after the pass's synchronous loads (2026-12-04).
    func testAScrollPassIsFollowedUntilTheDrawnRowsLand() {
        // The model is still travelling.
        XCTAssertFalse(newsViewportFollowIsOver(modelOffset: 120.0, drawnDistanceToRest: -300.0, now: 1.0, deadline: 2.0))
        // The model has landed, the rows are still on their way.
        XCTAssertFalse(newsViewportFollowIsOver(modelOffset: 0.0, drawnDistanceToRest: -3.0, now: 1.0, deadline: 2.0))
        // Both have landed.
        XCTAssertTrue(newsViewportFollowIsOver(modelOffset: 0.0, drawnDistanceToRest: -0.3, now: 1.0, deadline: 2.0))
        // Row 0 is not loaded: the model decides.
        XCTAssertTrue(newsViewportFollowIsOver(modelOffset: 0.0, drawnDistanceToRest: nil, now: 1.0, deadline: 2.0))
        // The deadline ends it whatever is left.
        XCTAssertTrue(newsViewportFollowIsOver(modelOffset: 50.0, drawnDistanceToRest: -100.0, now: 2.1, deadline: 2.0))
    }
}
