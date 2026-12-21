import Foundation
import Postbox
import SwiftSignalKit
import NetworkPrimitives
internal import TelegramApi

func _internal_refreshFeedInterestCategories(account: Account) -> Signal<Never, NoError> {
#if TELEGRAM_NEWS_FEED_API
    return account.network.request(Api.functions.feed.getInterestCategories(hash: 0))
    |> map(Optional.init)
    |> `catch` { _ -> Signal<Api.feed.InterestCategories?, NoError> in
        return .single(nil)
    }
    |> mapToSignal { result -> Signal<Never, NoError> in
        guard let result, let categories = parseInterestCategories(result) else {
            Logger.shared.log("ForYouFeed", "getInterestCategories: \(result == nil ? "failed" : "not modified")")
            return .complete()
        }
        Logger.shared.log("ForYouFeed", "getInterestCategories: \(categories.categories.count) categories, selected \(categories.selectedIds)")
        return account.postbox.transaction { transaction -> Void in
            if let entry = CodableEntry(categories) {
                transaction.putItemCacheEntry(id: feedInterestCategoriesEntryId(), entry: entry)
            }
        }
        |> ignoreValues
    }
#else
    // Parked (TELEGRAM_NEWS_FEED_API off): nothing to refresh.
    return .complete()
#endif
}

/// The cached categories (nil before the first fetch) and their changes, read from the device only:
/// `_internal_refreshFeedInterestCategories` fetches them.
func _internal_feedInterestCategories(account: Account) -> Signal<EngineInterestCategories?, NoError> {
    let key = PostboxViewKey.cachedItem(feedInterestCategoriesEntryId())
    return account.postbox.combinedView(keys: [key])
    |> map { views -> EngineInterestCategories? in
        return (views.views[key] as? CachedItemView)?.value?.get(EngineInterestCategories.self)
    }
    |> distinctUntilChanged
}

/// Replaces the selection: optimistically in the cache, then on the server; reverts on failure, and fails then (the cache
/// is back to the server's by the time it does).
func _internal_setFeedInterestCategories(account: Account, ids: [Int32]) -> Signal<Never, EngineFeedSettingsError> {
#if TELEGRAM_NEWS_FEED_API
    let entryId = feedInterestCategoriesEntryId()
    return account.postbox.transaction { transaction -> [Int32]? in
        guard var current = transaction.retrieveItemCacheEntry(id: entryId)?.get(EngineInterestCategories.self) else {
            return nil
        }
        let previous = current.selectedIds
        current.selectedIds = ids
        if let entry = CodableEntry(current) {
            transaction.putItemCacheEntry(id: entryId, entry: entry)
        }
        return previous
    }
    |> castError(EngineFeedSettingsError.self)
    |> mapToSignal { previous -> Signal<Never, EngineFeedSettingsError> in
        return account.network.request(Api.functions.feed.setInterestCategories(categoryIds: ids))
        |> ignoreValues
        |> `catch` { error -> Signal<Never, EngineFeedSettingsError> in
            let restore: Signal<Never, NoError>
            if error.errorDescription == "CATEGORY_ID_INVALID" {
                restore = _internal_refreshFeedInterestCategories(account: account)
            } else if let previous {
                restore = account.postbox.transaction { transaction -> Void in
                    guard var current = transaction.retrieveItemCacheEntry(id: entryId)?.get(EngineInterestCategories.self), current.selectedIds == ids else {
                        return
                    }
                    current.selectedIds = previous
                    if let entry = CodableEntry(current) {
                        transaction.putItemCacheEntry(id: entryId, entry: entry)
                    }
                }
                |> ignoreValues
            } else {
                restore = .complete()
            }
            return restore
            |> castError(EngineFeedSettingsError.self)
            |> then(Signal<Never, EngineFeedSettingsError>.fail(.generic))
        }
    }
#else
    // Parked (TELEGRAM_NEWS_FEED_API off): the selection is not changed.
    return .complete()
#endif
}
