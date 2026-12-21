import Foundation

/// What opening For you shows (the server team, 2026-12-16), by how long ago it was last shown
/// (`ForYouFeedContext.State.lastShownTime`): News appearing on it, the app coming back with it on screen, its tab
/// selected.
public enum NewsForYouOpening: Equatable {
    /// The stored feed is not read yet: decide again with its state, before its rows show.
    case wait
    /// The feed has no posts: its own first load is under way.
    case firstLoad
    /// As it was, nothing asked: away less than `keepInterval`, or a pull, a reload or a replacement already under way.
    case keep
    /// The stored feed, with the New posts pill offering a fresh one from its first frame (the request waits for the
    /// tap: a batch is never handed out twice, so none is fetched that nobody asked for).
    case offerFresh
    /// No frame of the stored feed: the skeleton, and a fresh feed in its place (`ForYouFeedContext.refreshReplacing`).
    case replace

    /// Ten minutes. A debug build launched with `TG_FOR_YOU_KEEP_SECONDS=<n>` takes n, so the tiers can be recorded.
    public static let keepInterval: Double = newsForYouOpeningInterval(name: "TG_FOR_YOU_KEEP_SECONDS", defaultValue: 10.0 * 60.0)
    /// An hour. A debug build launched with `TG_FOR_YOU_REPLACE_SECONDS=<n>` takes n.
    public static let replaceInterval: Double = newsForYouOpeningInterval(name: "TG_FOR_YOU_REPLACE_SECONDS", defaultValue: 60.0 * 60.0)
}

/// What keeps an open as it was: something holding the rows on screen, whose result decides the feed. A pull
/// (`isPulling`) and the snapshot it holds the rows with, Reload Feed's skeleton (`reloadShowsSkeleton`) and a fresh feed
/// (`isReplacing`). A refresh nothing waits for any more (Reload Feed's, still out offline after its skeleton gave the
/// rows back) is not: it kept every open as it was for as long as it was out (the review of 2026-12-16). A fresh feed
/// asked for meanwhile takes that refresh as its own (`ForYouFeedContext.refreshReplacing`).
public func newsForYouOpeningIsBusy(isPulling: Bool, holdsPullSnapshot: Bool, reloadShowsSkeleton: Bool, isReplacing: Bool) -> Bool {
    return isPulling || holdsPullSnapshot || reloadShowsSkeleton || isReplacing
}

private func newsForYouOpeningInterval(name: String, defaultValue: Double) -> Double {
    #if DEBUG
    if let value = ProcessInfo.processInfo.environment[name].flatMap({ Double($0) }), value >= 0.0 {
        return value
    }
    #endif
    return defaultValue
}

/// `lastShownTime`: when For you last stopped being shown, wall-clock seconds since 1970 as `now`; nil when never noted
/// (the first open after the update that began noting it) and a time ahead of `now` (a clock set back) count as long
/// ago. `isRefreshBusy`: a pull, a reload or a replacement holds the rows (`newsForYouOpeningIsBusy`). `isShown`: For you
/// is on screen as it opens (its tab tapped again), so no time away has passed whatever the last stop says (the review
/// of 2026-12-16). `mayReplace`: false for an open that may only offer, coming back to News from a screen pushed over
/// it, whose pop already shows the stored feed.
public func newsForYouOpening(didLoadSnapshot: Bool, hasPosts: Bool, isRefreshBusy: Bool, isShown: Bool, lastShownTime: Double?, now: Double, mayReplace: Bool, keepInterval: Double = NewsForYouOpening.keepInterval, replaceInterval: Double = NewsForYouOpening.replaceInterval) -> NewsForYouOpening {
    guard didLoadSnapshot else {
        return .wait
    }
    guard hasPosts else {
        return .firstLoad
    }
    if isRefreshBusy || isShown {
        return .keep
    }
    if let lastShownTime, now >= lastShownTime {
        let away = now - lastShownTime
        if away < keepInterval {
            return .keep
        }
        if away < replaceInterval {
            return .offerFresh
        }
    }
    return mayReplace ? .replace : .offerFresh
}
