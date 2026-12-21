import Foundation
import Postbox
import SwiftSignalKit
import NetworkPrimitives
internal import TelegramApi

/// The feed whose ads `feed.getSponsoredMessages` gives: For you's with `for_you`, Added's without (layer 236).
public enum EngineFeedSponsoredMessagesFeed: UInt8 {
    case forYou = 0
    case added = 1
}

/// The last answer of a feed's ads, as stored (`feedSponsoredMessagesEntryId`), with the time it came.
struct CachedFeedSponsoredMessages: Codable, Equatable {
    var timestamp: Int32
    var firstAfterPosts: Int32?
    var postsBetween: Int32?
    var entries: [SponsoredMessageEntry]
}

/// An answer of `feed.getSponsoredMessages`: where its ads go, and the ads in order.
struct FeedSponsoredMessagesAnswer: Equatable {
    var firstAfterPosts: Int32?
    var postsBetween: Int32?
    var entries: [SponsoredMessageEntry]
}

#if TELEGRAM_NEWS_FEED_API
/// `feed.getSponsoredMessages` for `feed`; an error answers nil.
func requestFeedSponsoredMessages(feed: EngineFeedSponsoredMessagesFeed, request: (NewsRPC<Api.messages.SponsoredMessages>) -> Signal<Api.messages.SponsoredMessages, MTRpcError>) -> Signal<Api.messages.SponsoredMessages?, NoError> {
    var flags: Int32 = 0
    if feed == .forYou {
        flags |= 1 << 0
    }
    return request(Api.functions.feed.getSponsoredMessages(flags: flags))
    |> map(Optional.init)
    |> `catch` { _ -> Signal<Api.messages.SponsoredMessages?, NoError> in
        return .single(nil)
    }
}
#endif

/// A feed's ads from the server: the answer parsed, its peers stored. nil when the request failed (and always while the
/// feed API is parked).
private func fetchFeedSponsoredMessages(account: Account, feed: EngineFeedSponsoredMessagesFeed) -> Signal<FeedSponsoredMessagesAnswer?, NoError> {
    #if TELEGRAM_NEWS_FEED_API
    return requestFeedSponsoredMessages(feed: feed, request: { request in
        account.network.request(request)
    })
    |> mapToSignal { result -> Signal<FeedSponsoredMessagesAnswer?, NoError> in
        guard let result else {
            return .single(nil)
        }
        return account.postbox.transaction { transaction -> FeedSponsoredMessagesAnswer? in
            switch result {
            case let .sponsoredMessages(data):
                let parsedPeers = AccumulatedPeers(transaction: transaction, chats: data.chats, users: data.users)
                updatePeers(transaction: transaction, accountPeerId: account.peerId, peers: parsedPeers)
                return FeedSponsoredMessagesAnswer(firstAfterPosts: data.firstAfterPosts, postsBetween: data.postsBetween, entries: sponsoredMessageEntries(data.messages, mediaPeerId: feedSponsorPeerId))
            case .sponsoredMessagesEmpty:
                return FeedSponsoredMessagesAnswer(firstAfterPosts: nil, postsBetween: nil, entries: [])
            }
        }
    }
    #else
    return .single(nil)
    #endif
}

/// The context's work, on its queue. Every seam answers on that queue (the production ones are delivered there), so
/// the tests drive it synchronously.
final class FeedSponsoredMessagesContextImpl {
    /// A cached answer younger than this is published when the hold is released.
    static let cacheLifetime: Int32 = 5 * 60

    private let now: () -> Int32
    private let storeCache: (CachedFeedSponsoredMessages?) -> Void
    private let request: () -> Signal<FeedSponsoredMessagesAnswer?, NoError>
    /// News loaded before it is shown: nothing is published or requested until `releaseRequests()`.
    private let hold: FeedRequestHold

    private var cache: CachedFeedSponsoredMessages?
    private var isCacheLoaded = false
    private var hasPublished = false
    private var generation = 0
    private var entries: [SponsoredMessageEntry] = []
    private var firstAfterPosts: Int32?
    private var postsBetween: Int32?
    private var removedIds = Set<Data>()
    private var isRequesting = false

    private let statePromise = ValuePromise<FeedSponsoredMessagesContext.State>(ignoreRepeated: true)
    private let cacheDisposable = MetaDisposable()
    private let requestDisposable = MetaDisposable()

    var stateSignal: Signal<FeedSponsoredMessagesContext.State, NoError> {
        return self.statePromise.get()
    }

    init(queue: Queue, requestsHeld: Bool, now: @escaping () -> Int32, loadCache: @escaping () -> Signal<CachedFeedSponsoredMessages?, NoError>, storeCache: @escaping (CachedFeedSponsoredMessages?) -> Void, request: @escaping () -> Signal<FeedSponsoredMessagesAnswer?, NoError>) {
        self.now = now
        self.storeCache = storeCache
        self.request = request
        self.hold = FeedRequestHold(isHeld: requestsHeld)
        self.cacheDisposable.set(loadCache().start(next: { [weak self] cache in
            guard let self else {
                return
            }
            self.cache = cache
            self.isCacheLoaded = true
            self.publishCacheIfFresh()
        }))
        if !requestsHeld {
            self.publishCacheIfFresh()
            self.startRequest()
        }
    }

    deinit {
        self.cacheDisposable.dispose()
        self.requestDisposable.dispose()
    }

    /// Ends the hold: a fresh cache is published, then the first request goes out. Later calls do nothing.
    func releaseRequests() {
        guard self.hold.isHeld else {
            return
        }
        self.hold.release()
        self.publishCacheIfFresh()
        self.startRequest()
    }

    /// Asks for the feed's ads again; nothing while held or while a request is in flight.
    func refresh() {
        guard !self.hold.isHeld else {
            return
        }
        self.startRequest()
    }

    /// Reported or hidden: gone from the state, from the cache, and from later answers.
    func remove(opaqueId: Data) {
        guard self.removedIds.insert(opaqueId).inserted else {
            return
        }
        if self.entries.contains(where: { $0.opaqueId == opaqueId }) {
            self.entries.removeAll(where: { $0.opaqueId == opaqueId })
            self.pushState()
        }
        if var cache = self.cache, cache.entries.contains(where: { $0.opaqueId == opaqueId }) {
            cache.entries.removeAll(where: { $0.opaqueId == opaqueId })
            self.cache = cache
            self.storeCache(cache)
        }
    }

    /// Before any answer of its own, once released and loaded: a cache under `cacheLifetime` old.
    private func publishCacheIfFresh() {
        guard !self.hold.isHeld, self.isCacheLoaded, !self.hasPublished, let cache = self.cache, self.now() - cache.timestamp < FeedSponsoredMessagesContextImpl.cacheLifetime else {
            return
        }
        self.apply(firstAfterPosts: cache.firstAfterPosts, postsBetween: cache.postsBetween, entries: cache.entries)
    }

    private func startRequest() {
        guard !self.isRequesting else {
            return
        }
        self.isRequesting = true
        self.requestDisposable.set(self.request().start(next: { [weak self] answer in
            guard let self else {
                return
            }
            self.isRequesting = false
            guard let answer else {
                // Failed: no ads for this answer; the cache stays for the next open.
                self.apply(firstAfterPosts: nil, postsBetween: nil, entries: [])
                return
            }
            let entries = answer.entries.filter { !self.removedIds.contains($0.opaqueId) }
            let cache = CachedFeedSponsoredMessages(timestamp: self.now(), firstAfterPosts: answer.firstAfterPosts, postsBetween: answer.postsBetween, entries: entries)
            self.cache = cache
            self.storeCache(cache)
            self.apply(firstAfterPosts: answer.firstAfterPosts, postsBetween: answer.postsBetween, entries: entries)
        }))
    }

    private func apply(firstAfterPosts: Int32?, postsBetween: Int32?, entries: [SponsoredMessageEntry]) {
        self.hasPublished = true
        self.generation += 1
        self.firstAfterPosts = firstAfterPosts
        self.postsBetween = postsBetween
        self.entries = entries.filter { !self.removedIds.contains($0.opaqueId) }
        self.pushState()
    }

    private func pushState() {
        self.statePromise.set(FeedSponsoredMessagesContext.State(
            firstAfterPosts: self.firstAfterPosts,
            postsBetween: self.postsBetween,
            messages: self.entries.enumerated().map { index, entry in
                return EngineMessage(entry.toFeedMessage(index: index))
            },
            generation: self.generation
        ))
    }
}

/// A News feed's sponsored posts (`feed.getSponsoredMessages`, layer 236; the design of 2026-11-30). Held until News is
/// shown (`releaseRequests()`), which publishes the last answer if it is under 5 minutes old and asks the server;
/// `refresh()` asks again (one request at a time); `remove(opaqueId:)` drops a reported or hidden ad for good.
public final class FeedSponsoredMessagesContext {
    public struct State: Equatable {
        public var firstAfterPosts: Int32?
        public var postsBetween: Int32?
        /// Each with an `AdMessageAttribute`, as a post of its sponsor.
        public var messages: [EngineMessage]
        /// Rises with each answer published (the cache's or a request's).
        public var generation: Int
    }

    private let queue: Queue = .mainQueue()
    private let impl: QueueLocalObject<FeedSponsoredMessagesContextImpl>

    /// Nothing until the hold is released.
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

    init(account: Account, feed: EngineFeedSponsoredMessagesFeed, requestsHeld: Bool) {
        let queue = self.queue
        let entryId = feedSponsoredMessagesEntryId(feed)
        self.impl = QueueLocalObject(queue: queue, generate: {
            return FeedSponsoredMessagesContextImpl(
                queue: queue,
                requestsHeld: requestsHeld,
                now: {
                    return Int32(Date().timeIntervalSince1970)
                },
                loadCache: {
                    return account.postbox.transaction { transaction -> CachedFeedSponsoredMessages? in
                        return transaction.retrieveItemCacheEntry(id: entryId)?.get(CachedFeedSponsoredMessages.self)
                    }
                    |> deliverOn(queue)
                },
                storeCache: { cache in
                    let _ = account.postbox.transaction { transaction -> Void in
                        if let cache, let entry = CodableEntry(cache) {
                            transaction.putItemCacheEntry(id: entryId, entry: entry)
                        } else {
                            transaction.removeItemCacheEntry(id: entryId)
                        }
                    }.start()
                },
                request: {
                    return fetchFeedSponsoredMessages(account: account, feed: feed)
                    |> deliverOn(queue)
                }
            )
        })
    }

    /// Ends the hold `requestsHeld` began. Later calls do nothing.
    public func releaseRequests() {
        self.impl.with { impl in
            impl.releaseRequests()
        }
    }

    public func refresh() {
        self.impl.with { impl in
            impl.refresh()
        }
    }

    public func remove(opaqueId: Data) {
        self.impl.with { impl in
            impl.remove(opaqueId: opaqueId)
        }
    }
}
