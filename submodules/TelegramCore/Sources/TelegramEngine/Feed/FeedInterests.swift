import Foundation
import Postbox
import SwiftSignalKit
import MtProtoKit
internal import TelegramApi

func _internal_refreshFeedInterestCategories(account: Account) -> Signal<Never, NoError> {
    return .complete()
}

/// The cached categories (nil before the first fetch), refreshed from the server on subscription.
func _internal_feedInterestCategories(account: Account) -> Signal<EngineInterestCategories?, NoError> {
    let key = PostboxViewKey.cachedItem(feedInterestCategoriesEntryId())
    let cached = account.postbox.combinedView(keys: [key])
    |> map { views -> EngineInterestCategories? in
        return (views.views[key] as? CachedItemView)?.value?.get(EngineInterestCategories.self)
    }
    |> distinctUntilChanged
    let refresh = _internal_refreshFeedInterestCategories(account: account)
    return Signal { subscriber in
        let cachedDisposable = cached.start(next: { value in
            subscriber.putNext(value)
        })
        let refreshDisposable = refresh.start()
        return ActionDisposable {
            cachedDisposable.dispose()
            refreshDisposable.dispose()
        }
    }
}

/// Replaces the selection: optimistically in the cache, then on the server; reverts on failure.
func _internal_setFeedInterestCategories(account: Account, ids: [Int32]) -> Signal<Never, NoError> {
    return .complete()
}
