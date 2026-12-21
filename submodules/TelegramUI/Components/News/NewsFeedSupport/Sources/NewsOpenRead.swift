import Foundation
import TelegramCore

/// The posts For you's first read of its stored feed shows before the rest: their messages are read first. The stored
/// feed holds 300 posts, whose 410 messages took 322 ms to read on the Mac simulator (2026-12-07) and longer on a
/// device as the app launches, and the page showed nothing meanwhile. 20 posts are more than a screen and the list's
/// preload in either display mode.
public let newsForYouStoredHeadPostCount = 20

/// The message ids of For you's first `postCount` posts, in list order.
public func newsForYouHeadMessageIds(_ items: [EngineForYouItem], postCount: Int) -> [EngineMessage.Id] {
    var ids: [EngineMessage.Id] = []
    var posts = 0
    for item in items {
        guard posts < postCount else {
            break
        }
        if case let .post(entry) = item {
            ids.append(contentsOf: entry.messageIds)
            posts += 1
        }
    }
    return ids
}

/// What For you's rows can show of a feed state with the messages read so far.
public enum NewsForYouResolution: Equatable {
    /// Every post's messages: the state shows whole.
    case full
    /// Only the top posts' (`newsForYouHeadMessageIds`), on the first read: they show, the rest follow.
    case head
    /// The messages of another state (a new batch arrives with the previous items' messages): not shown.
    case unresolved
}

/// `newsForYouIsResolved`, and the top posts alone while `acceptsHead` (the feed was never read whole: a later state
/// shows whole only, or its top would show without the posts on screen below it for a moment).
public func newsForYouResolution(items: [EngineForYouItem], loadedIds: [EngineMessage.Id], acceptsHead: Bool, headPostCount: Int) -> NewsForYouResolution {
    if newsForYouIsResolved(items: items, loadedIds: loadedIds) {
        return .full
    }
    if acceptsHead, !loadedIds.isEmpty, newsForYouHeadMessageIds(items, postCount: headPostCount) == loadedIds {
        return .head
    }
    return .unresolved
}

/// Whether a feed list shows its skeleton. It does while it loads, and while News is on screen before the page's stored
/// posts are first read (2026-12-07: the page was blank until then, for seconds on a device as the app launched). Off
/// screen it shows nothing until then, so stored posts read before News is shown appear as they are. One per list.
public struct NewsListSkeletonFloor {
    /// The page's first content was decided once. Only before that does the screen show the skeleton: Added's
    /// `hasDecidedFirstContent` is false again while a new window's messages load (a revalidation, a live post), and the
    /// list keeps what it shows then.
    public private(set) var hasDecidedFirstContent = false

    public init() {
    }

    public mutating func showsSkeleton(rowsAreLoading: Bool, hasDecidedFirstContent: Bool, isOnScreen: Bool) -> Bool {
        if hasDecidedFirstContent {
            self.hasDecidedFirstContent = true
        }
        return rowsAreLoading || (isOnScreen && !self.hasDecidedFirstContent)
    }
}
