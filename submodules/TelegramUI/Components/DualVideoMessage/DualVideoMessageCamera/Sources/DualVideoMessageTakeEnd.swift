/// Where a recording that has ended goes.
public enum DualVideoMessageTakeEnd: Equatable {
    /// Into the chat, with no preview.
    case send
    case preview
    /// Into the chat's button; nothing is kept.
    case back
    /// The paywall closed before its pause took: recording never stopped.
    case keepRecording

    /// The finger was lifted off a recording it still held.
    public static func afterRelease(_ outcome: DualVideoMessageStopOutcome) -> DualVideoMessageTakeEnd {
        switch outcome {
        case .kept:
            return .send
        case .discarded, .lost:
            return .back
        }
    }

    /// A stop. `earlierPartKept`: there is a part from before "continue recording", which stays whatever this one came to.
    public static func afterStop(_ outcome: DualVideoMessageStopOutcome, earlierPartKept: Bool) -> DualVideoMessageTakeEnd {
        switch outcome {
        case .kept:
            return .preview
        case .discarded, .lost:
            return earlierPartKept ? .preview : .back
        }
    }
}

/// What asks a recording to end.
public enum DualVideoMessageEndRequest: CaseIterable {
    /// The finger was lifted off a recording it held (or the chat ended that one).
    case fingerLifted
    /// The finger slid it away.
    case heldCancelled
    case stopTapped
    case cancelTapped
    /// The longest a message may be.
    case timeLimit
    case cameraInterrupted
    case writerFailed
    case paywallClosed

    /// Whether a recording ends for it. Under the paywall only closing that ends one: everything else there comes from a
    /// touch meant for the paywall, or waits until it has gone. The first two need the finger to hold it still.
    public func isTaken(isHeld: Bool, isPaywallUp: Bool) -> Bool {
        if isPaywallUp {
            return self == .paywallClosed
        }
        switch self {
        case .fingerLifted, .heldCancelled:
            return isHeld
        case .stopTapped, .cancelTapped, .timeLimit, .cameraInterrupted, .writerFailed, .paywallClosed:
            return true
        }
    }
}
