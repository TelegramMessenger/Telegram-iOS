import Foundation

/// When something that follows the rows frame by frame (the header's pinned tint) keeps running: while the list moves,
/// and until the end of the latest animated pass reported.
public struct ChatListV2LiveTracking: Equatable {
    public private(set) var deadline: Double = -Double.infinity

    public init() {
    }

    /// An animated pass that ends at `time` (a shorter one reported meanwhile keeps the later end).
    public mutating func extend(until time: Double) {
        self.deadline = max(self.deadline, time)
    }

    public func continues(at time: Double, isMoving: Bool) -> Bool {
        return isMoving || time <= self.deadline
    }
}

/// What a list's offset report does with the header's pinned tint, so that one writer sets it per frame.
public enum ChatListV2PinnedTintAction: Equatable {
    /// Set it from where CoreList presents the rows (a drag's frame, a rest).
    case setNow
    /// An animated pass: the per-frame link follows the rows for its duration, from where they are drawn.
    case trackPass(duration: Double)
    /// A drag took over from a tracked pass: stop the link, which would read the frame before, and set it now.
    case stopLinkAndSetNow
    /// An immediate report while a pass is tracked (a data pass): the link's next frame sets it; CoreList's frames lack the
    /// rows' own slides and would flicker it.
    case leaveToLink
}

/// `passDuration`: the report's animation, nil for an immediate one. Flights are not reports (the flight owns the header
/// and sets the tint from its own sampling ticks).
public func chatListV2PinnedTintAction(passDuration: Double?, isTracking: Bool, linkRunning: Bool) -> ChatListV2PinnedTintAction {
    if let passDuration {
        return .trackPass(duration: passDuration)
    }
    if isTracking {
        return linkRunning ? .stopLinkAndSetNow : .setNow
    }
    return linkRunning ? .leaveToLink : .setNow
}
