import Foundation

/// For you's load-more asked for (its bottom edge, a Retry) while something holds it (`isHeld`: a dislike, a refresh):
/// remembered and shown as loading (`newsForYouListStatus`'s `awaitsLoadMore`), sent once nothing holds it. Before, a
/// Retry tap meanwhile showed nothing, offline for as long as the connection was gone (the reviews of 2026-12-17). No
/// timeout sends it under the hold: a load-more sent before a dislike's answer is cut with the tail, its batch lost, and
/// one asked of a refreshing feed is refused.
public struct NewsHeldLoadMore: Equatable {
    public private(set) var isAwaited = false

    public init() {
    }

    /// What holds the load-more: a dislike (`NewsPostVoteQueue.holdsLoadMore`), or a refresh in flight that no pull
    /// holds (Reload Feed's, out offline past its skeleton; the feed refuses a load-more while it refreshes). A pull's
    /// does not: its result may replace the feed once revealed, dropping a batch that landed before; a load-more asked
    /// meanwhile is refused as before.
    public static func isHeld(dislikeHolds: Bool, isRefreshing: Bool, isPulling: Bool) -> Bool {
        return dislikeHolds || (isRefreshing && !isPulling)
    }

    /// Whether the feed takes a load-more once nothing holds it: `ForYouFeedContext.loadMore()`'s own rule
    /// (`State.acceptsLoadMoreBesidesRefresh`, which leaves out the refresh that `isHeld` waits out), from its state as
    /// it is now (`ForYouFeedContext.currentState`), never a copy that may lag it. A pull's refresh holds nothing and
    /// the feed refuses a load-more while it refreshes: one asked then is not awaited (awaited, it showed as loading
    /// and vanished unsent when a dislike's hold ended first; the review of 2026-12-17). The bottom edge is asked again
    /// when the refresh ends.
    public static func feedAccepts(acceptsBesidesRefresh: Bool, isRefreshing: Bool, isPulling: Bool) -> Bool {
        return acceptsBesidesRefresh && !(isRefreshing && isPulling)
    }

    /// A load-more was asked for: whether it goes now. Held, it is remembered, unless the feed would refuse it anyway
    /// (`isAccepted` false, `feedAccepts`: exhausted, already loading, a pull's refresh out), whose loading row would
    /// never end.
    public mutating func ask(isHeld: Bool, isAccepted: Bool) -> Bool {
        if !isHeld {
            self.isAwaited = false
            return true
        }
        if isAccepted {
            self.isAwaited = true
        }
        return false
    }

    /// A state the binding took (its observer): whether it asks the hold again (`holdEnded`, on a later turn, by the
    /// feed's state as it is then). Only one not refreshing may end a refresh's hold; with nothing awaited there is
    /// nothing to ask.
    public func stateMayEndHold(isRefreshing: Bool) -> Bool {
        return self.isAwaited && !isRefreshing
    }

    /// The hold may have ended (a dislike's answer handled, a refresh ended): whether the remembered load-more goes now,
    /// once.
    public mutating func holdEnded(isHeld: Bool) -> Bool {
        guard self.isAwaited, !isHeld else {
            return false
        }
        self.isAwaited = false
        return true
    }

    /// The rows were taken (a replacement, a pull): the old feed's next batch is no longer asked for. Returns whether one
    /// was.
    public mutating func cancel() -> Bool {
        let wasAwaited = self.isAwaited
        self.isAwaited = false
        return wasAwaited
    }
}
