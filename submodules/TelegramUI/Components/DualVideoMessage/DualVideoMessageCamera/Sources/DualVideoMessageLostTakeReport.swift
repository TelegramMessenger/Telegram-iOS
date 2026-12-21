import Foundation

/// What the chat is told when a take is lost, and whether it is told at all: once a take, and by the take's outcome.
/// (The decisions take no strings; the chat maps the kind to its text.)
public enum DualVideoMessageLostTakeReport: Equatable {
    /// Nothing of the message is kept: the video message could not be recorded.
    case lost
    /// An earlier part survives (the preview keeps it): only the new part could not be recorded.
    case partKept

    /// What to report for a failure now: nothing when this take already reported (`alreadyReported`).
    public static func report(alreadyReported: Bool, earlierPartKept: Bool) -> DualVideoMessageLostTakeReport? {
        guard !alreadyReported else {
            return nil
        }
        return earlierPartKept ? .partKept : .lost
    }

    /// What a stopped take reports: only a take that was long enough and whose file failed (`.lost`); a `.kept` or a
    /// `.discarded` one says nothing.
    public static func afterStop(outcome: DualVideoMessageStopOutcome, alreadyReported: Bool, earlierPartKept: Bool) -> DualVideoMessageLostTakeReport? {
        guard outcome == .lost else {
            return nil
        }
        return self.report(alreadyReported: alreadyReported, earlierPartKept: earlierPartKept)
    }

    /// What a failed join of a part recorded on reports: an earlier part is what stays, by the join's nature.
    public static func afterFailedJoin(alreadyReported: Bool) -> DualVideoMessageLostTakeReport? {
        return self.report(alreadyReported: alreadyReported, earlierPartKept: true)
    }
}

/// One take's reports: the first failure says so and later ones of the same take say nothing; a new take (the screen
/// appearing, recording on after a stop) starts again. The controller holds one and tells the host what it returns.
public struct DualVideoMessageLostTakeReporter {
    private var didReport = false

    public init() {
    }

    /// A new take begins: it may report again.
    public mutating func startTake() {
        self.didReport = false
    }

    /// The writer failed while it records.
    public mutating func writerFailed(earlierPartKept: Bool) -> DualVideoMessageLostTakeReport? {
        return self.note(DualVideoMessageLostTakeReport.report(alreadyReported: self.didReport, earlierPartKept: earlierPartKept))
    }

    /// The take stopped with this outcome.
    public mutating func stopped(outcome: DualVideoMessageStopOutcome, earlierPartKept: Bool) -> DualVideoMessageLostTakeReport? {
        return self.note(DualVideoMessageLostTakeReport.afterStop(outcome: outcome, alreadyReported: self.didReport, earlierPartKept: earlierPartKept))
    }

    /// The part recorded on could not be joined to the earlier one.
    public mutating func joinFailed() -> DualVideoMessageLostTakeReport? {
        return self.note(DualVideoMessageLostTakeReport.afterFailedJoin(alreadyReported: self.didReport))
    }

    private mutating func note(_ report: DualVideoMessageLostTakeReport?) -> DualVideoMessageLostTakeReport? {
        if report != nil {
            self.didReport = true
        }
        return report
    }
}
