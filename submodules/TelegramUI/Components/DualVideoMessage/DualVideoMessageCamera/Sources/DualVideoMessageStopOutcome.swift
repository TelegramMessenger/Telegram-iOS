import Foundation

/// What a stopped take comes to on the recording screen.
public enum DualVideoMessageStopOutcome: Equatable {
    /// Its file, long enough to keep: the preview shows it.
    case kept
    /// Nothing worth keeping (let go before a message's second; a part recorded on, stopped at once): the screen goes
    /// back without a word.
    case discarded
    /// Long enough to keep, but its file could not be written (the writer failed while recording, as it was released,
    /// or as the file was finished): the screen goes back and the chat says the take was lost.
    case lost

    /// The shortest message: a take let go or stopped before it has this much goes back into the button.
    public static let minimumDuration = 1.0

    /// The shortest part recorded on after "continue recording" (the message has its second already): only a stop at
    /// once adds nothing.
    public static let minimumPartDuration = 0.3

    /// Whether a message this long is kept (at least `minimumDuration`): what a stop, a pause or a release go by.
    public static func isLongEnough(_ duration: Double) -> Bool {
        return duration >= self.minimumDuration
    }

    /// `fileWritten`: the stop gave a file; `duration`: how much the part recorded (its frames' span);
    /// `earlierPartKept`: it was recorded on, after "continue recording", from a part that is kept.
    public static func of(fileWritten: Bool, duration: Double, earlierPartKept: Bool) -> DualVideoMessageStopOutcome {
        let isLongEnough = earlierPartKept ? duration >= self.minimumPartDuration : self.isLongEnough(duration)
        guard isLongEnough else {
            return .discarded
        }
        return fileWritten ? .kept : .lost
    }
}
