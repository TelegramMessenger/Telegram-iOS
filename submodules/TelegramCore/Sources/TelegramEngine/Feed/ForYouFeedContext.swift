import Foundation
import Postbox
import SwiftSignalKit
import NetworkPrimitives
internal import TelegramApi

private let forYouSnapshotLimit = 300

#if TELEGRAM_NEWS_FEED_API
/// `refresh` marks a batch the user asked for anew (`ForYouFeedContext.refresh()`), not the next one of a load-more.
func requestForYouBatch(
    query: String?,
    limit: Int32,
    refresh: Bool,
    request: (NewsRPC<Api.feed.ForYouFeed>) -> Signal<Api.feed.ForYouFeed, MTRpcError>,
    store: @escaping (ParsedForYouFeed) -> Signal<[FeedPageMessage], NoError>,
    onError: @escaping (MTRpcError) -> Void
) -> Signal<[EngineForYouItem]?, NoError> {
    var flags: Int32 = 0
    if query != nil {
        flags |= 1 << 0
    }
    if refresh {
        flags |= 1 << 1
    }
    return request(Api.functions.feed.getForYou(flags: flags, query: query, limit: limit))
    |> map(Optional.init)
    |> `catch` { error -> Signal<Api.feed.ForYouFeed?, NoError> in
        onError(error)
        return .single(nil)
    }
    |> mapToSignal { result -> Signal<[EngineForYouItem]?, NoError> in
        guard let result else {
            return .single(nil)
        }
        let parsed = parseForYouFeed(result)
        return store(parsed)
        |> map { stored -> [EngineForYouItem]? in
            var storedById: [MessageId: FeedPageMessage] = [:]
            for message in stored {
                storedById[message.id] = message
            }
            return forYouItems(
                from: forYouBatchElements(parsed.elements, storedById: storedById),
                recommendations: forYouRecommendations(parsed.elements, recommendationId: parsed.recommendationId)
            )
        }
    }
}
#endif

/// One `feed.getForYou` batch, stored and turned into items in server order. nil on a network error. With a
/// `query` the batch is the server's search results instead of the feed's next batch; `refresh` is set for a
/// `refresh()`'s batch only.
private func fetchForYouBatch(account: Account, query: String?, limit: Int32, refresh: Bool) -> Signal<[EngineForYouItem]?, NoError> {
#if TELEGRAM_NEWS_FEED_API
    let requestDescription = "getForYou(\(query == nil ? "" : "query, ")\(refresh ? "refresh, " : "")limit: \(limit))"
    return requestForYouBatch(query: query, limit: limit, refresh: refresh, request: { request in
        account.network.request(request)
    }, store: { parsed in
        return account.postbox.transaction { transaction -> [FeedPageMessage] in
            let apiMessages = parsed.elements.flatMap { element -> [Api.Message] in
                switch element {
                case let .message(message):
                    return [message]
                case let .messageGroup(messages):
                    return messages
                case .interests:
                    return []
                }
            }
            let stored = storeFeedMessages(transaction: transaction, accountPeerId: account.peerId, messages: apiMessages, chats: parsed.chats, users: parsed.users)
            Logger.shared.log("ForYouFeed", "\(requestDescription): \(parsed.elements.count) items (\(apiMessages.count) messages), \(parsed.chats.count) chats, \(parsed.users.count) users; stored \(stored.count); recommendation \(parsed.recommendationId.flatMap { "\($0)" } ?? "none")")
            return stored
        }
    }, onError: { error in
        Logger.shared.log("ForYouFeed", "\(requestDescription): \(error.errorDescription ?? "error")")
    })
#else
    // Parked (TELEGRAM_NEWS_FEED_API off): an empty batch, nothing sent.
    return .single([])
#endif
}

/// The posts `feed.getForYou` finds for `query`, in server order. nil on a network error. They are stored as the
/// feed's are, so their rows resolve the same way; the For you feed's own list is untouched.
func _internal_searchForYouPosts(account: Account, query: String, limit: Int32) -> Signal<[EngineFeedEntry]?, NoError> {
    return fetchForYouBatch(account: account, query: query, limit: limit, refresh: false)
    |> map { items -> [EngineFeedEntry]? in
        return items?.compactMap { item -> EngineFeedEntry? in
            if case let .post(entry) = item {
                return entry
            }
            return nil
        }
    }
}

private final class ForYouFeedContextImpl {
    private let queue: Queue
    private let account: Account

    private var state = ForYouFeedContext.State(items: [], isLoadingMore: false, isRefreshing: false, isExhausted: false, hasError: false, didLoadSnapshot: false, lastShownTime: nil)
    private let statePromise = Promise<ForYouFeedContext.State>()

    /// The messages a replacement by the last refresh keeps (`ForYouRefreshMerge.keptIds`), until
    /// `replaceWithLastRefresh(shownMessageIds:)` or the next refresh.
    private var refreshKeptIds: Set<MessageId>?
    /// The refresh in flight, or kept with the hold, replaces the feed with its batch (`refreshReplacing(completion:)`):
    /// told how it ended.
    private let replacementAsk: ForYouReplacementAsk
    /// Posts disliked here (`setPostDisliked`, by any of their messages): the list keeps them for their "Post hidden"
    /// panels, the stored feed leaves them out.
    private var dislikedMessageIds = Set<MessageId>()
    /// Channels hidden here (`setChannelPostsHidden`): the screen hides their posts, the stored feed leaves them out.
    private var hiddenChannelPeerIds = Set<PeerId>()

    private let cacheDisposable = MetaDisposable()
    private let loadMoreDisposable = MetaDisposable()
    private let refreshDisposable = MetaDisposable()
    /// News loaded before it is shown: no request leaves until `releaseRequests()`.
    private let hold: FeedRequestHold

    var stateSignal: Signal<ForYouFeedContext.State, NoError> {
        return self.statePromise.get()
    }

    init(queue: Queue, account: Account, requestsHeld: Bool) {
        self.queue = queue
        self.account = account
        self.hold = FeedRequestHold(isHeld: requestsHeld)
        self.replacementAsk = ForYouReplacementAsk(hold: self.hold)
        self.pushState()

        let entryId = forYouFeedCacheEntryId()
        let shownEntryId = forYouShownCacheEntryId()
        self.cacheDisposable.set((account.postbox.transaction { transaction -> (CachedForYouFeed?, CachedForYouShown?) in
            return (transaction.retrieveItemCacheEntry(id: entryId)?.get(CachedForYouFeed.self), transaction.retrieveItemCacheEntry(id: shownEntryId)?.get(CachedForYouShown.self))
        }
        |> deliverOn(queue)).start(next: { [weak self] cached, shown in
            guard let self else {
                return
            }
            self.state.items = cached?.items ?? []
            // With the stored feed: the first open decides by both.
            self.state.lastShownTime = shown?.time
            self.state.didLoadSnapshot = true
            self.pushState()
            if self.state.items.isEmpty {
                self.loadMore()
            }
        }))
    }

    deinit {
        self.cacheDisposable.dispose()
        self.loadMoreDisposable.dispose()
        self.refreshDisposable.dispose()
    }

    private func pushState() {
        self.statePromise.set(.single(self.state))
    }

    var currentState: ForYouFeedContext.State {
        return self.state
    }

    func loadMore() {
        if self.hold.keepIfHeld({ [weak self] in self?.loadMore() }) {
            return
        }
        guard self.state.acceptsLoadMoreBesidesRefresh, !self.state.isRefreshing else {
            return
        }
        self.state.isLoadingMore = true
        self.state.hasError = false
        self.pushState()
        self.loadMoreDisposable.set((fetchForYouBatch(account: self.account, query: nil, limit: forYouBatchLimit(for: self.state.items), refresh: false)
        |> deliverOn(self.queue)).start(next: { [weak self] batch in
            guard let self else {
                return
            }
            self.state.isLoadingMore = false
            guard let batch else {
                self.state.hasError = true
                self.pushState()
                return
            }
            let updated = appendingForYouBatch(self.state.items, batch)
            if forYouPostCount(updated) == forYouPostCount(self.state.items) {
                self.state.isExhausted = true
            }
            self.state.items = updated
            self.pushState()
            self.persist()
        }))
    }

    func refresh() {
        if self.hold.keepIfHeld({ [weak self] in self?.refresh() }) {
            return
        }
        guard self.state.didLoadSnapshot, !self.state.isRefreshing else {
            return
        }
        // A load-more in flight is left to land and append: the server never returns a batch again, so
        // cancelling it would lose those posts. Only new load-mores wait for the refresh.
        self.state.isRefreshing = true
        self.state.hasError = false
        self.refreshKeptIds = nil
        self.pushState()
        self.refreshDisposable.set((fetchForYouBatch(account: self.account, query: nil, limit: forYouRefreshBatchLimit, refresh: true)
        |> deliverOn(self.queue)).start(next: { [weak self] batch in
            guard let self else {
                return
            }
            self.state.isRefreshing = false
            if let completion = self.replacementAsk.take() {
                if let batch, let replacement = forYouReplacementItems(batch: batch) {
                    Logger.shared.log("ForYouFeed", "replaced by a fresh feed: \(forYouPostCount(self.state.items)) posts -> \(forYouPostCount(replacement))")
                    // A load-more asked of the old feed would append its continuation to the new one.
                    self.loadMoreDisposable.set(nil)
                    self.state.isLoadingMore = false
                    self.state.items = replacement
                    self.refreshKeptIds = nil
                    self.state.isExhausted = false
                    // Told before the state goes out: the screen's skeleton then ends at the first state it takes with
                    // the new posts, whichever states it saw before (the review of 2026-12-16).
                    completion(.replaced)
                    self.pushState()
                    self.persist()
                    return
                }
                Logger.shared.log("ForYouFeed", "not replaced by a fresh feed: \(batch == nil ? "the request failed" : "the batch has no posts")")
                defer {
                    completion(.kept)
                }
                guard let batch else {
                    self.pushState()
                    return
                }
                // A batch without posts goes in as any refresh's (its interests block).
                let merge = mergingForYouRefresh(self.state.items, batch)
                self.state.items = merge.items
                self.state.isExhausted = false
                self.pushState()
                self.persist()
                return
            }
            guard let batch else {
                self.pushState()
                return
            }
            let merge = mergingForYouRefresh(self.state.items, batch)
            self.state.items = merge.items
            self.refreshKeptIds = merge.keptIds
            self.state.isExhausted = false
            self.pushState()
            self.persist()
        }))
    }

    func refreshReplacing(completion: @escaping (ForYouFeedContext.ReplacementResult) -> Void) {
        // Stored before the hold keeps the start, so a cancel before the requests go answers it, and the kept start then
        // sends nothing. Asked again before the first answer, one refresh serves both: the earlier caller learns `.kept`.
        self.replacementAsk.ask(completion, start: { [weak self] in
            self?.startReplacingRefresh()
        })
    }

    private func startReplacingRefresh() {
        guard self.state.didLoadSnapshot else {
            self.replacementAsk.answer(.kept)
            return
        }
        // A refresh in flight becomes the replacing one: the server never hands its batch out again.
        if !self.state.isRefreshing {
            self.refresh()
        }
    }

    func cancelReplacingRefresh() {
        guard let cancelled = self.replacementAsk.cancel() else {
            return
        }
        Logger.shared.log("ForYouFeed", "fresh feed cancelled before its \(cancelled.isSent ? "answer" : "request")")
        if cancelled.isSent {
            // Disposed, its batch never lands: it would replace the rows under someone reading them.
            self.refreshDisposable.set(nil)
            self.state.isRefreshing = false
            self.pushState()
        }
        cancelled.completion(.kept)
    }

    func setPostDisliked(messageId: MessageId, disliked: Bool) {
        if disliked {
            self.dislikedMessageIds.insert(messageId)
        } else if self.dislikedMessageIds.remove(messageId) == nil {
            // A like of a post never disliked here (Interesting): nothing to store.
            return
        }
        // Stored now: nothing else may change the feed before the app is closed. Never before the stored feed is read,
        // which this would overwrite.
        if self.state.didLoadSnapshot {
            self.persist()
        }
    }

    func setChannelPostsHidden(peerId: PeerId, hidden: Bool) {
        if hidden {
            self.hiddenChannelPeerIds.insert(peerId)
        } else if self.hiddenChannelPeerIds.remove(peerId) == nil {
            return
        }
        // As a dislike's: stored now, never before the stored feed is read.
        if self.state.didLoadSnapshot {
            self.persist()
        }
    }

    func dropUnseenTail(shownMessageIds: Set<MessageId>, interestsShown: Bool, restartsLoadMore: Bool) -> Bool {
        guard self.state.didLoadSnapshot else {
            return false
        }
        let outcome = forYouDislikeOutcome(self.state.items, shownMessageIds: shownMessageIds, interestsShown: interestsShown, isLoadingMore: self.state.isLoadingMore, restartsLoadMore: restartsLoadMore)
        guard outcome.changes else {
            return false
        }
        if let items = outcome.items {
            Logger.shared.log("ForYouFeed", "dropped the unseen tail after a dislike: \(forYouPostCount(self.state.items)) posts -> \(forYouPostCount(items))")
            self.state.items = items
            self.state.isExhausted = false
            self.state.hasError = false
        }
        if outcome.cancelsLoadMore {
            // Sent before the dislike: its batch would not follow it.
            Logger.shared.log("ForYouFeed", "cancelled a load-more sent before a dislike\(outcome.restartsLoadMore ? ", asked again" : "")")
            self.loadMoreDisposable.set(nil)
            self.state.isLoadingMore = false
        }
        if outcome.restartsLoadMore {
            // Pushes the state with the load-more running again: the list's loading row never leaves.
            self.loadMore()
        }
        if !self.state.isLoadingMore {
            self.pushState()
        }
        if outcome.items != nil {
            self.persist()
        }
        return true
    }

    func noteShown(at time: Double) {
        // Read only by the next open, which takes the state as it is then: nothing to push.
        self.state.lastShownTime = time
        let entryId = forYouShownCacheEntryId()
        let _ = self.account.postbox.transaction({ transaction -> Void in
            if let entry = CodableEntry(CachedForYouShown(time: time)) {
                transaction.putItemCacheEntry(id: entryId, entry: entry)
            }
        }).start()
    }

    func replaceWithLastRefresh(shownMessageIds: Set<MessageId>) {
        guard let keptIds = self.refreshKeptIds else {
            return
        }
        self.refreshKeptIds = nil
        if !forYouReplacementOnlyDropsBelowScreen(self.state.items, keptIds: keptIds, shownMessageIds: shownMessageIds) {
            Logger.shared.log("ForYouFeed", "not replaced by the last refresh: it would drop a post on screen or above it")
            return
        }
        let replacement = forYouItemsReplacedByRefresh(self.state.items, keptIds: keptIds)
        Logger.shared.log("ForYouFeed", "replaced by the last refresh: \(forYouPostCount(self.state.items)) posts -> \(forYouPostCount(replacement))")
        // A load-more in flight lands below these, as on any feed.
        self.state.items = replacement
        self.state.isExhausted = false
        self.pushState()
        self.persist()
    }

    func releaseRequests() {
        self.hold.release()
    }

    private func persist() {
        let cached = CachedForYouFeed(items: forYouSnapshotItems(self.state.items, droppingMessageIds: self.dislikedMessageIds, droppingPeerIds: self.hiddenChannelPeerIds, maxItems: forYouSnapshotLimit))
        let entryId = forYouFeedCacheEntryId()
        let _ = self.account.postbox.transaction({ transaction -> Void in
            if let entry = CodableEntry(cached) {
                transaction.putItemCacheEntry(id: entryId, entry: entry)
            }
        }).start()
    }
}

/// The For you feed (`feed.getForYou`). Every batch the server hands out is never returned again, so the
/// list is kept and persisted; new batches come only from `loadMore()` and `refresh()`. Only a pull to refresh's result
/// drops posts, once shown (`replaceWithLastRefresh(shownMessageIds:)`).
public final class ForYouFeedContext {
    public struct State: Equatable {
        public var items: [EngineForYouItem]
        public var isLoadingMore: Bool
        public var isRefreshing: Bool
        /// The last batch added no posts; cleared by `refresh()`.
        public var isExhausted: Bool
        public var hasError: Bool
        public var didLoadSnapshot: Bool
        /// When For you last stopped being shown (`noteShown(at:)`), in wall-clock seconds since 1970, read with the
        /// stored feed; nil when never noted.
        public var lastShownTime: Double?

        /// Whether `loadMore()` takes a load-more, a refresh in flight aside: the stored feed read, no load-more in
        /// flight, the feed not exhausted. `loadMore()` also refuses one while `isRefreshing`, and keeps one asked while
        /// its requests are held (until News is first shown) for then; a caller that waits a refresh out reads this
        /// (News's held load-more). Neither "more exists" (it is false while a load-more is out) nor "`loadMore()`
        /// sends now".
        public var acceptsLoadMoreBesidesRefresh: Bool {
            return self.didLoadSnapshot && !self.isLoadingMore && !self.isExhausted
        }
    }

    /// How a replacing refresh (`refreshReplacing(completion:)`) ended.
    public enum ReplacementResult: Equatable {
        /// The feed is the batch alone now, stored so too.
        case replaced
        /// The feed is as it was: the request failed or was cancelled, or its batch had no posts.
        case kept
    }

    private let queue: Queue = .mainQueue()
    private let impl: QueueLocalObject<ForYouFeedContextImpl>

    /// The state as it is now. The state signal's subscribers may hold an older one (News's binding takes no state before
    /// its messages are read); a decision about what the context would do now reads this.
    public var currentState: State {
        return self.impl.syncWith { impl in
            return impl.currentState
        }
    }

    public var state: Signal<State, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.stateSignal.start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return disposable
        }
    }

    /// `requestsHeld`: the context reads what is stored but sends no request until `releaseRequests()` (News loaded
    /// before it is shown); what it is asked for meanwhile runs then, in order.
    init(account: Account, requestsHeld: Bool) {
        let queue = self.queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return ForYouFeedContextImpl(queue: queue, account: account, requestsHeld: requestsHeld)
        })
    }

    /// Ends the hold `requestsHeld` began. Later calls do nothing.
    public func releaseRequests() {
        self.impl.with { impl in
            impl.releaseRequests()
        }
    }

    public func loadMore() {
        self.impl.with { impl in
            impl.loadMore()
        }
    }

    public func refresh() {
        self.impl.with { impl in
            impl.refresh()
        }
    }

    /// A refresh whose batch becomes the whole feed, the old posts dropped from the list and the stored feed: For you's New
    /// posts pill, and an open long after the last (the server team, 2026-12-16). A refresh in flight becomes it.
    /// `completion` runs once, on the main queue: `.replaced`, or `.kept` when the request failed or was cancelled
    /// (`cancelReplacingRefresh()`) or the batch had no posts.
    public func refreshReplacing(completion: @escaping (ReplacementResult) -> Void) {
        self.impl.with { impl in
            impl.refreshReplacing(completion: completion)
        }
    }

    /// Ends a replacing refresh not answered yet: its request is dropped, so a late batch never lands, and it ends
    /// `.kept`. Offline a request waits for the connection rather than failing; the screen gives up on it.
    public func cancelReplacingRefresh() {
        self.impl.with { impl in
            impl.cancelReplacingRefresh()
        }
    }

    /// After a dislike's answer: the posts after the last row the list draws (a post with a message in `shownMessageIds`,
    /// or the interests block when `interestsShown`) go, from the list and the stored feed, and a load-more in flight is
    /// cancelled, so the next one follows the dislike (the server team, 2026-12-16); with `restartsLoadMore` (no other
    /// dislike to come) it goes again at once. Nothing changes when no post is drawn. Returns whether the state changed
    /// (the screen then asks its bottom edge again once it lands). The state is pushed before this returns.
    public func dropUnseenTail(shownMessageIds: Set<EngineMessage.Id>, interestsShown: Bool, restartsLoadMore: Bool) -> Bool {
        return self.impl.syncWith { impl in
            return impl.dropUnseenTail(shownMessageIds: shownMessageIds, interestsShown: interestsShown, restartsLoadMore: restartsLoadMore)
        }
    }

    /// A post was disliked here ("Not interested"), or its dislike taken back (its panel's Undo, once the server took
    /// the like): the stored feed leaves it out from now on, or keeps it again, so a relaunch, which shows no "Post hidden"
    /// panel, does not bring a disliked post back (the review of 2026-12-17). The list keeps it either way, for its panel.
    /// `messageId`: any of the post's messages. Stored at once; taking back a mark that was never set does nothing.
    public func setPostDisliked(messageId: EngineMessage.Id, disliked: Bool) {
        self.impl.with { impl in
            impl.setPostDisliked(messageId: messageId, disliked: disliked)
        }
    }

    /// "Don't show posts from ‹channel›" was chosen (`hidden`), or the server refused it or took the channel's Unhide (not;
    /// the caller decides when): the stored feed leaves the channel's posts out from now on, or keeps them again, so a
    /// relaunch does not bring back the posts the screen hid (the review of 2026-12-17). The list keeps them; the screen
    /// hides them. Stored at once.
    public func setChannelPostsHidden(peerId: EnginePeer.Id, hidden: Bool) {
        self.impl.with { impl in
            impl.setChannelPostsHidden(peerId: peerId, hidden: hidden)
        }
    }

    /// For you stopped being shown at `time` (wall-clock seconds since 1970): stored, for the next open's decision.
    public func noteShown(at time: Double) {
        self.impl.with { impl in
            impl.noteShown(at: time)
        }
    }

    /// The feed becomes what the last refresh brought (its posts, new or already in the feed, where the list has them),
    /// the other posts dropped from the list and from the stored feed, when that refresh brought at least
    /// `forYouReplacingRefreshMinimumPosts` new posts and every post dropped comes after the last post with a message in
    /// `shownMessageIds` (the posts drawn on screen; `forYouReplacementOnlyDropsBelowScreen`); nothing otherwise, nor
    /// once another refresh has begun. Only rows below the screen go, so nothing on it moves. A pull to refresh's result,
    /// once shown (News). Asked once per refresh: a refusal forgets the replacement.
    public func replaceWithLastRefresh(shownMessageIds: Set<EngineMessage.Id>) {
        self.impl.with { impl in
            impl.replaceWithLastRefresh(shownMessageIds: shownMessageIds)
        }
    }
}
