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
        XCTAssertFalse(newsHeaderAppliesOffsetReport(isFlightRecorded: true, isPagerSwiping: false))
        XCTAssertTrue(newsHeaderAppliesOffsetReport(isFlightRecorded: true, isPagerSwiping: true))
        XCTAssertTrue(newsHeaderAppliesOffsetReport(isFlightRecorded: false, isPagerSwiping: false))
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

    /// The pager swipes from its `.began`, before its fraction moves, until it rests again.
    func test_pagerIsSwiping_fromItsBeganUntilItRests() {
        XCTAssertTrue(newsPagerIsSwiping(isDragging: true, fraction: 0.0))
        XCTAssertTrue(newsPagerIsSwiping(isDragging: false, fraction: 0.3))
        XCTAssertTrue(newsPagerIsSwiping(isDragging: true, fraction: -0.3))
        XCTAssertFalse(newsPagerIsSwiping(isDragging: false, fraction: 0.0))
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
}
