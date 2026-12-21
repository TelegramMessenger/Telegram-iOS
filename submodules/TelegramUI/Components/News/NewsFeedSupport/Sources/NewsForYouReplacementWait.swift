import Foundation
import TelegramCore

/// How long For you's fresh feed is waited for (`NewsForYouFeedBinding`; the review of 2026-12-16): the skeleton stands
/// until the batch comes, while the connection is up, up to `limit`; without a connection for `disconnectedLimit` the
/// request is cancelled and the feed stays, with the New posts pill. A wait cut at 5 s whatever the connection dropped
/// the answers of slow but working links, and every pill tap took another batch the server never hands out again.
public enum NewsForYouReplacementWait: Equatable {
    /// Cancel the request (`ForYouFeedContext.cancelReplacingRefresh`): the feed stays.
    case giveUp
    /// Decide again this many seconds from now, or sooner when the connection changes.
    case checkAgain(after: Double)

    /// Reload Feed's wait (`NewsReloadTracker.timeout`), without a break in the disconnection.
    public static let disconnectedLimit: Double = 5.0
    /// A request a working connection never answers does not hold the skeleton for good.
    public static let limit: Double = 30.0
}

/// Times in seconds on one monotonic clock. `disconnectedSince`: when the connection went down, nil while it is up
/// (`newsConnectionIsUp`); a disconnection older than the request counts from the request.
public func newsForYouReplacementWait(requestTime: Double, disconnectedSince: Double?, now: Double) -> NewsForYouReplacementWait {
    let elapsed = now - requestTime
    if elapsed >= NewsForYouReplacementWait.limit {
        return .giveUp
    }
    var next = NewsForYouReplacementWait.limit - elapsed
    if let disconnectedSince {
        let disconnected = now - max(disconnectedSince, requestTime)
        if disconnected >= NewsForYouReplacementWait.disconnectedLimit {
            return .giveUp
        }
        next = min(next, NewsForYouReplacementWait.disconnectedLimit - disconnected)
    }
    return .checkAgain(after: next)
}

/// What a fresh feed's request is waited by (`NewsForYouFeedBinding`): when it was sent and when the connection went down,
/// on one monotonic clock, fed from the connection's status. The binding asks `decision(now:)` when the request is sent,
/// at the time each decision names and at every change of the status; the timer and the status's subscription stay its own.
public struct NewsForYouReplacementWaitState: Equatable {
    private var requestTime: Double?
    private var disconnectedSince: Double?

    public init() {
    }

    /// The connection's status changed (`newsConnectionIsUp`). A status that stays down keeps when it went down.
    public mutating func connectionChanged(isUp: Bool, now: Double) {
        if isUp {
            self.disconnectedSince = nil
        } else if self.disconnectedSince == nil {
            self.disconnectedSince = now
        }
    }

    /// For the log: the connection is up.
    public var isConnected: Bool {
        return self.disconnectedSince == nil
    }

    public mutating func requestSent(now: Double) {
        self.requestTime = now
    }

    /// The request was answered or cancelled: nothing is waited for.
    public mutating func requestEnded() {
        self.requestTime = nil
    }

    /// nil while no request is out.
    public func decision(now: Double) -> NewsForYouReplacementWait? {
        guard let requestTime = self.requestTime else {
            return nil
        }
        return newsForYouReplacementWait(requestTime: requestTime, disconnectedSince: self.disconnectedSince, now: now)
    }
}

/// The connection takes requests: online, or updating (a launch's sync runs over the same connection).
public func newsConnectionIsUp(_ status: ConnectionStatus) -> Bool {
    switch status {
    case .online, .updating:
        return true
    case .connecting, .waitingForNetwork:
        return false
    }
}
