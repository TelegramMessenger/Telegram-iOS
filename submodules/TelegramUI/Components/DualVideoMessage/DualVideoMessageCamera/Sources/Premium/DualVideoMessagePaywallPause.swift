/// The recording under the paywall: when to pause it, and what closing the paywall does. It only decides; the controller
/// carries out what it returns.
struct DualVideoMessagePaywallPause {
    enum Action: Equatable {
        case pause
        case end(DualVideoMessageTakeEnd)
    }

    private enum State {
        /// Nothing to keep yet: it pauses as soon as there is.
        case waiting
        /// Nothing more will come before it could pause: the cameras or the writer are gone.
        case broken
        /// Paused, its part being finished (and joined to an earlier one).
        case finishing
        case finished(DualVideoMessageStopOutcome)
    }

    private let earlierPartKept: Bool
    private var state: State = .waiting
    private var isClosed = false
    private var hasEnded = false
    /// Gone on (`.keepRecording`), what took its cameras or its writer while the paywall was still going.
    private var failedWhileGoing: DualVideoMessageEndRequest?

    /// `earlierPartKept`: there is a part from before "continue recording".
    init(earlierPartKept: Bool) {
        self.earlierPartKept = earlierPartKept
    }

    /// Whether a tap on a lock opens the paywall: not over one, and not while the last one's pause is still finishing its
    /// file (gone before that, its end is still to come, and a second paywall's end would take the part from under it).
    static func offersPaywall(isPaywallUp: Bool, isPaused: Bool, isRecording: Bool) -> Bool {
        return !isPaywallUp && !isPaused && isRecording
    }


    /// `recorded`: seconds in all.
    mutating func opened(recorded: Double) -> Action? {
        return self.pauseIfPossible(recorded: recorded)
    }

    mutating func durationUpdated(_ recorded: Double) -> Action? {
        return self.pauseIfPossible(recorded: recorded)
    }

    private mutating func pauseIfPossible(recorded: Double) -> Action? {
        guard case .waiting = self.state, !self.isClosed, self.earlierPartKept || DualVideoMessageStopOutcome.isLongEnough(recorded) else {
            return nil
        }
        self.state = .finishing
        return .pause
    }

    mutating func pauseFinished(_ outcome: DualVideoMessageStopOutcome) -> Action? {
        guard case .finishing = self.state else {
            return nil
        }
        self.state = .finished(outcome)
        return self.isClosed ? self.end() : nil
    }

    /// The cameras were taken away. Paused, the part is in its file already.
    mutating func interrupted() {
        self.failed(.cameraInterrupted)
    }

    /// Only before the pause: after it nothing is being written.
    mutating func writerFailed() {
        self.failed(.writerFailed)
    }

    private mutating func failed(_ request: DualVideoMessageEndRequest) {
        guard case .waiting = self.state else {
            return
        }
        if self.hasEnded {
            // (Gone on: the paywall is still going, and it is to end once that has gone.)
            self.failedWhileGoing = self.failedWhileGoing ?? request
        } else {
            self.state = .broken
        }
    }

    /// The paywall has gone: what ends the recording now, if it went on (`.keepRecording`) and lost its cameras or its
    /// writer while the paywall was still going — refused then, as everything is but the closing (`DualVideoMessageEndRequest`).
    mutating func gone() -> DualVideoMessageEndRequest? {
        let request = self.failedWhileGoing
        self.failedWhileGoing = nil
        return request
    }

    /// The paywall starts to go. Nil while the part is being finished: `pauseFinished` gives the end then.
    mutating func closed() -> Action? {
        self.isClosed = true
        return self.end()
    }

    private mutating func end() -> Action? {
        guard !self.hasEnded else {
            return nil
        }
        let end: DualVideoMessageTakeEnd
        switch self.state {
        case .waiting:
            end = .keepRecording
        case .broken:
            end = self.earlierPartKept ? .preview : .back
        case .finishing:
            return nil
        case let .finished(outcome):
            end = DualVideoMessageTakeEnd.afterStop(outcome, earlierPartKept: self.earlierPartKept)
        }
        self.hasEnded = true
        return .end(end)
    }
}

/// When the paywall learns that the features are open: once, and not while the app's Premium screen is over it.
struct DualVideoMessageUnlockGate {
    enum Action: Equatable {
        case unlock(congratulating: Bool)
    }

    private var isPremiumScreenUp = false
    private var hasUnlocked = false
    private var pending: Action?

    /// False: the Premium screen is up already.
    mutating func subscribeTapped() -> Bool {
        guard !self.isPremiumScreenUp else {
            return false
        }
        self.isPremiumScreenUp = true
        return true
    }

    mutating func premiumScreenClosed() -> Action? {
        self.isPremiumScreenUp = false
        let action = self.pending
        self.pending = nil
        return action
    }

    mutating func featuresChanged(to features: DualVideoMessageFeatures) -> Action? {
        guard !self.hasUnlocked, features.locked.isEmpty else {
            return nil
        }
        self.hasUnlocked = true
        let action = Action.unlock(congratulating: features.isPremium)
        guard self.isPremiumScreenUp else {
            return action
        }
        self.pending = action
        return nil
    }
}
