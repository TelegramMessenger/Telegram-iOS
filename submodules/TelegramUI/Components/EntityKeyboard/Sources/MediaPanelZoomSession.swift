import Foundation
import CoreGraphics
import GridPinchZoom

/// One pinch on a media panel grid: wraps `GridPinchState` over the ladder's column counts and decides whether the
/// pinch may begin at all. Pure value type; the caller drives the UI from the steps it returns.
struct MediaPanelZoomSession {
    enum Step: Equatable {
        case idle
        case drive(from: Int, to: Int, progress: CGFloat, overshoot: CGFloat)
    }

    struct End: Equatable {
        let landingColumns: Int
        let progressVelocity: CGFloat
    }

    private var state: GridPinchState

    /// The ladder's column counts that a grid can show: entries below 1 (a stock width of 1 yields a 0) are dropped.
    private static func usableColumns(_ ladder: MediaPanelZoomLadder) -> [Int] {
        return Array(Set(ladder.columns.filter { $0 >= 1 })).sorted()
    }

    static func canBegin(ladder: MediaPanelZoomLadder, restingColumns: Int, itemCount: Int, isSearch: Bool, isContentAnimating: Bool, isVoiceOverRunning: Bool) -> Bool {
        if isSearch || isContentAnimating || isVoiceOverRunning {
            return false
        }
        let columns = self.usableColumns(ladder)
        guard columns.count >= 2, let index = columns.firstIndex(of: restingColumns) else {
            return false
        }
        let neighbour = index + 1 < columns.count ? columns[index + 1] : columns[index - 1]
        return itemCount >= neighbour
    }

    init?(ladder: MediaPanelZoomLadder, restingColumns: Int, itemCount: Int, anchor: GridZoomAnchor, isSearch: Bool, isContentAnimating: Bool, isVoiceOverRunning: Bool) {
        guard MediaPanelZoomSession.canBegin(ladder: ladder, restingColumns: restingColumns, itemCount: itemCount, isSearch: isSearch, isContentAnimating: isContentAnimating, isVoiceOverRunning: isVoiceOverRunning) else {
            return nil
        }
        self.state = GridPinchState(startColumns: restingColumns, anchor: anchor, columns: MediaPanelZoomSession.usableColumns(ladder))
    }

    /// A pinch that catches a settling zoom (`GridZoomTransition.interrupt`): it starts between `startColumns` and
    /// `target` at `startProgress`, as `MediaGridView.beginPinch` does, without the begin checks.
    init(interrupting ladder: MediaPanelZoomLadder, startColumns: Int, toward target: Int, startProgress: CGFloat, anchor: GridZoomAnchor) {
        self.state = GridPinchState(startColumns: startColumns, anchor: anchor, toward: target, startProgress: startProgress, columns: MediaPanelZoomSession.usableColumns(ladder))
    }

    var targetColumns: Int {
        return self.state.current.to
    }

    /// The level pair and progress of the last `update` (from == to at the start level when idle).
    var current: (from: Int, to: Int, progress: CGFloat) {
        return self.state.current
    }

    /// The rubber band past the first or last level, also while `update` reports `.idle` at an end level.
    var overshoot: CGFloat {
        return self.state.overshoot
    }

    mutating func update(scale: CGFloat) -> Step {
        let (from, to, progress) = self.state.update(scale: scale)
        if from == to {
            return .idle
        }
        return .drive(from: from, to: to, progress: progress, overshoot: self.state.overshoot)
    }

    mutating func end(velocity: CGFloat) -> End {
        // Like MediaGridView's endPinch: settle takes the pinch's scale velocity (positive: toward fewer columns),
        // the animation takes the progress velocity.
        let progressVelocity = self.state.progressVelocity(scaleVelocity: velocity)
        return End(landingColumns: self.state.settle(velocity: velocity), progressVelocity: progressVelocity)
    }
}
