import Foundation
import CoreGraphics

/// Where the header's pose bends as a function of the list's offset, the kinks of its recording onto a flight (a flight
/// gets a vertex at each, so the linear keyframes stay exact): 0, below which an overscroll lifts the field; the soft
/// edge's ramp (`newsHeaderSoftEdgeAlpha`); the end of the search block's fold. Sorted, distinct.
public func newsHeaderRecordingKinks(blockHeight: CGFloat) -> [CGFloat] {
    return Array(Set([0.0, NewsHeaderMetrics.softEdgeRamp, blockHeight])).sorted()
}

/// The header's pose input for a list offset: the offset up to the last kink and held there past it, so a flight whose
/// whole path lies past it (almost every fling deep in a feed) records nothing.
public func newsHeaderPoseInput(listOffset: CGFloat, blockHeight: CGFloat) -> CGFloat {
    return min(listOffset, max(blockHeight, NewsHeaderMetrics.softEdgeRamp))
}

/// Whether a feed runs its motion on the main thread (`.stepped`) instead of as render-server flights: from a finger
/// pulling past the top, through the release, its bounce, the hold and the refresh (`NewsRefreshModel` is stepped from
/// the offset every frame and begins the refresh), until the list rests with the refresh idle and no hold. A fling's
/// bounce at the top stays on the render server: its drop is recorded (`NewsRefreshModel.idleDropPose`).
public func newsFeedScrollsOnMainThread(current: Bool, isDragging: Bool, pullDistance: CGFloat, refreshIsIdle: Bool, refreshHold: CGFloat, isMoving: Bool) -> Bool {
    if isDragging && pullDistance > 0.0 {
        return true
    }
    guard current else {
        return false
    }
    return isDragging || isMoving || !refreshIsIdle || refreshHold > 0.0
}

/// Whether an offset report applies the header: not while a recorded flight owns it.
public func newsHeaderAppliesOffsetReport(isFlightRecorded: Bool) -> Bool {
    return !isFlightRecorded
}

/// Whether the refresh controller's pose is written to the drop: not over a recorded flight's idle drop (a fling's
/// bounce); a running refresh always writes its own.
public func newsRefreshPoseIsWritten(isFlightRecorded: Bool, refreshIsIdle: Bool) -> Bool {
    return !(isFlightRecorded && refreshIsIdle)
}

/// The refresh drop's pose input for a list offset: the overscroll past the top, held at 0 below it, so a flight that
/// never passes the top records no drop (`NewsRefreshModel.idleDropPose` reads the gap alone).
public func newsRefreshDropPoseInput(listOffset: CGFloat) -> CGFloat {
    return min(listOffset, 0.0)
}

/// Whether the drop's glass is on: while its pose shows, and at every vertex of a recording. The glass's effect is no
/// layer property, so a recording cannot play it, and a bounce ends with the drop gone: written off at the last vertex,
/// it would be off for the whole bounce. The recording's end turns it off (its pass applies the pose as it is).
public func newsRefreshDropGlassIsOn(poseIsVisible: Bool, isRecording: Bool) -> Bool {
    return poseIsVisible || isRecording
}

/// Whether a flight's end settles the header's recording. CoreList reports the end (`didEndScrolling`, where News
/// snaps a half-folded search) before it publishes the flight as gone, so a snap started there is already flying and
/// recorded when the old flight's end arrives: settling then would remove the snap's recording.
public func newsHeaderSettlesAtFlightEnd(anotherFlightRunning: Bool) -> Bool {
    return !anotherFlightRunning
}

/// The page whose refresh ended between two states of the refresh controller's page (nil while idle): the feed's
/// mode is decided again then (`newsFeedScrollsOnMainThread`), or a feed resting after a refresh stays `.stepped`.
public func newsRefreshEndedPage(before: Int?, after: Int?) -> Int? {
    guard let before, after == nil else {
        return nil
    }
    return before
}

/// Whether a flight tick records the header: a flight published before row 0 loaded (a fling from deep in the feed
/// toward the top) is offered to the recording once a tick finds row 0, once per flight. CoreList publishes a flight
/// again on a re-bake, a splice or a coordinate shift, but one resting in the fold may get none after row 0 loads.
public func newsHeaderRecordsOnTick(isRecorded: Bool, triedWithFirstRow: Bool, firstRowLoaded: Bool) -> Bool {
    return !isRecorded && !triedWithFirstRow && firstRowLoaded
}

/// Whether a drag's beginning ends the header's recording. A touch catches a flight at touch-down, before any drag;
/// a trackpad's drag begins before it catches the flight (the engine's `.began`), whose brake is recorded and whose end
/// settles the recording.
public func newsHeaderRecordingEndsAtDragBegin(flightIsRunning: Bool) -> Bool {
    return !flightIsRunning
}

/// Whether a pill's change records the header again: a recording asks for its layers once, so a pill that appears, or
/// changes size (and so recentres), mid-flight is recorded with the rest.
public func newsHeaderRecordingTakesPillChange(isRecorded: Bool, pillIsNew: Bool, pillSizeChanged: Bool) -> Bool {
    return isRecorded && (pillIsNew || pillSizeChanged)
}

/// Whether a report of the list's offset tells the settled offset rather than the presented one: while a pass's viewport
/// animation runs (an inset pass's correction), the presented offset is still where it began, and the header, animating
/// to the settled offset on the pass's own spring, would be folded back to it. A flight's motion is not in the viewport
/// animation (its ticks drive the recording). A scroll the list follows frame by frame (`followsViewportAnimation`: to
/// the top, to a row) reports where the rows are drawn: the header's fold covers only the last `blockHeight` of the
/// travel, and on its own spring the search opened over rows still on their way.
public func newsFeedReportsSettledOffset(viewportAnimationOffset: CGFloat, isFlightActive: Bool, followsViewportAnimation: Bool) -> Bool {
    return !isFlightActive && !followsViewportAnimation && abs(viewportAnimationOffset) > 0.5
}

/// Whether the list stops following a scroll pass's travel (`NewsFeedListView.followViewportAnimation`): once the pass's
/// animation model has landed and the rows as drawn have too (`drawnDistanceToRest`, nil when row 0 is not loaded), or at
/// the deadline. The rows land later than the model: Core Animation starts a pass's animations at its commit, after the
/// pass's own work (loading expanded rows synchronously took 52 ms on the simulator, 2026-12-04), while the model counts
/// from the pass's submission.
public func newsViewportFollowIsOver(modelOffset: CGFloat, drawnDistanceToRest: CGFloat?, now: Double, deadline: Double) -> Bool {
    if now > deadline {
        return true
    }
    guard modelOffset == 0.0 else {
        return false
    }
    guard let drawnDistanceToRest else {
        return true
    }
    return abs(drawnDistanceToRest) <= 0.5
}

/// When the check of where the list rests runs (`NewsFeedListView.reportOffsetOnceSettled`): after this pass's
/// animation (its duration and a frame's grace) and never before one still pending. An immediate pass during a
/// scroll's travel (Added's read mark advancing as the scroll starts) would otherwise run the check at the travel's
/// first frame and drop the scroll's own.
public func newsSettledReportDeadline(now: Double, transitionDuration: Double?, pendingDeadline: Double?) -> Double {
    let own = now + (transitionDuration.map { $0 + 0.05 } ?? 0.0)
    guard let pendingDeadline else {
        return own
    }
    return max(own, pendingDeadline)
}
