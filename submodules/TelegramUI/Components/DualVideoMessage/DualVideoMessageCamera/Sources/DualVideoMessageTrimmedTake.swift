import Foundation

/// What Send (or "continue recording") takes from a recording the user trimmed: the rule that a part cut away never
/// goes. The part kept is cut out into its own file; while that is under way the action waits for it; if it fails the
/// cut is tried once more, and if that fails too nothing goes — the screen stays in the preview and says so. The whole
/// recording goes only when it was not trimmed.
public enum DualVideoMessageTrimmedTake: Equatable {
    /// Not trimmed: the whole recording.
    case whole
    /// The part kept is cut out: its file.
    case trimmed
    /// The cut for this part is under way, or not started: start it if need be, and go on once it is done.
    case cutFirst
    /// The cut failed: cut again, then go on.
    case retryCut
    /// The cut failed again: nothing goes.
    case failed

    /// How many failed cuts of one part are tried again.
    public static let retries = 1

    /// `trimRange`: the part kept, nil when not trimmed. `cutRange`, `cutIsDone`, `cutSucceeded`: the last cut and how
    /// it ended. `failedCuts`: failed cuts of `trimRange` so far.
    public static func resolve(trimRange: ClosedRange<Double>?, cutRange: ClosedRange<Double>?, cutIsDone: Bool, cutSucceeded: Bool, failedCuts: Int) -> DualVideoMessageTrimmedTake {
        guard let trimRange else {
            return .whole
        }
        guard cutRange == trimRange, cutIsDone else {
            return .cutFirst
        }
        if cutSucceeded {
            return .trimmed
        }
        return failedCuts <= self.retries ? .retryCut : .failed
    }
}
