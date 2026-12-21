import Foundation

/// What the For you list shows besides its posts and the interests block. Decided by posts alone: the
/// interests block is always there, so an empty feed shows it with the empty state under it.
public enum NewsForYouListStatus: Equatable {
    /// The cached feed is not read yet: no rows, and no placeholders off screen, so cached posts read before News is
    /// shown appear without an animation (the placeholders' fade and the rows' cascade are for a load from the network).
    /// On screen the list shows its skeleton meanwhile (`NewsListSkeletonFloor`).
    case awaitingSnapshot
    /// Nothing to show yet: shimmering placeholder rows.
    case placeholders
    /// The first batch failed: an error row with Retry.
    case error
    /// The server had nothing for this user: an empty-state row with Refresh.
    case empty
    /// A placeholder row under the posts while the next batch loads.
    case loadingMore
    /// The next batch failed: a Retry row under the posts.
    case loadMoreFailed
    case none
}

/// `awaitsLoadMore`: a load-more a dislike or a refresh (not a pull's) holds (`NewsHeldLoadMore`), shown as the
/// load-more it will be, which clears the error as it starts.
public func newsForYouListStatus(hasPosts: Bool, didLoadSnapshot: Bool, isLoadingMore: Bool, awaitsLoadMore: Bool, isExhausted: Bool, hasError: Bool) -> NewsForYouListStatus {
    let isLoadingMore = isLoadingMore || awaitsLoadMore
    let hasError = hasError && !awaitsLoadMore
    guard didLoadSnapshot else {
        return .awaitingSnapshot
    }
    if !hasPosts {
        if hasError {
            return .error
        }
        if isExhausted && !isLoadingMore {
            return .empty
        }
        return .placeholders
    }
    if isLoadingMore {
        return .loadingMore
    }
    if hasError {
        return .loadMoreFailed
    }
    return .none
}
