import Foundation
import SwiftSignalKit
import Postbox

/// The source channel post of a forward, when a broadcast channel's and not hidden (reads.md §6).
public func forwardedFeedPostId(_ forwardInfo: MessageForwardInfo?, getPeer: (PeerId) -> Peer?) -> MessageId? {
    guard let id = forwardInfo?.sourceMessageId,
          id.namespace == Namespaces.Message.Cloud,
          id.peerId.namespace == Namespaces.Peer.CloudChannel,
          let channel = (forwardInfo?.source ?? getPeer(id.peerId)) as? TelegramChannel,
          channel.id == id.peerId,
          case .broadcast = channel.info
    else {
        return nil
    }
    return id
}

/// Server time minus the device clock, in seconds: `event_time` is sent in server time, the device clock plus the
/// MTProto time offset (reads.md §5, events.md D14).
func feedTimeOffset(_ network: Network) -> Int32 {
    return Int32(clamping: Int64(network.globalTimeDifference.rounded()))
}

/// Whether this build talks the feed API (`TELEGRAM_NEWS_FEED_API`, defined in TelegramCore's `BUILD` and
/// `Package.swift`). When the condition is off nothing is sent, and the app hides News (`isNewsFeedEnabled`;
/// `submodules/TelegramApi/CLAUDE.md`, "Parking an API").
#if TELEGRAM_NEWS_FEED_API
public let newsFeedApiIsAvailable = true
#else
public let newsFeedApiIsAvailable = false
#endif

public extension TelegramEngine {
    final class Feed {
        private let account: Account

        init(account: Account) {
            self.account = account
        }

        public func resumeEventReporting() {
#if TELEGRAM_NEWS_FEED_API
            _ = self.account.feedEventReporter
#endif
        }

        /// `held`: a timed action (reads.md §5), kept in the outbox from the tap and sent when `releaseEvent` gives its
        /// duration at the return. Its id is returned. Killed before that, it is sent untimed at the next start; a hold
        /// ends at 1 h, sent with the duration so far. `eventTime` is by the device clock; it is sent in server time.
        @discardableResult
        public func reportEvent(peerId: PeerId, messageId: Int32, action: EngineFeedAction, surface: EngineFeedSurface, attribution: EngineFeedAttribution? = nil, durationMs: Int32? = nil, eventTime: Int32 = Int32(clamping: Int64(Date().timeIntervalSince1970)), held: Bool = false, via: EngineMessage.Id? = nil) -> Int64? {
#if TELEGRAM_NEWS_FEED_API
            let randomId = Int64.random(in: 1 ... Int64.max)
            if let event = PendingFeedEvent(peerId: peerId, messageId: messageId, action: action, surface: surface, attribution: attribution, durationMs: durationMs, eventTime: eventTime &+ feedTimeOffset(self.account.network), randomId: randomId, held: held, via: via) {
                self.account.feedEventReporter.enqueue(event)
                return randomId
            }
#endif
            return nil
        }

        /// A timed action, held from now (`EngineFeedTimedAction`).
        public func reportTimedEvent(peerId: PeerId, messageId: Int32, action: EngineFeedAction, surface: EngineFeedSurface, attribution: EngineFeedAttribution? = nil, eventTime: Int32 = Int32(clamping: Int64(Date().timeIntervalSince1970)), via: EngineMessage.Id? = nil) -> EngineFeedTimedAction? {
            return self.reportEvent(peerId: peerId, messageId: messageId, action: action, surface: surface, attribution: attribution, eventTime: eventTime, held: true, via: via).map { EngineFeedTimedAction(feed: self, id: $0) }
        }

        /// A held event is sent, with its duration (nil: untimed).
        public func releaseEvent(id: Int64, durationMs: Int32?) {
#if TELEGRAM_NEWS_FEED_API
            self.account.feedEventReporter.release(randomId: id, durationMs: durationMs)
#endif
        }

        /// A held event is dropped, never sent.
        public func dropEvent(id: Int64) {
#if TELEGRAM_NEWS_FEED_API
            self.account.feedEventReporter.drop(randomId: id)
#endif
        }

        /// An action on a forward outside channels (reads.md §6): under the source channel and post, with the place's
        /// surface; nothing for a chat's own message or a hidden source.
        public func reportForwardedPostEvent(messageId: MessageId, action: EngineFeedAction, surface: EngineFeedSurface) {
#if TELEGRAM_NEWS_FEED_API
            guard [.chat, .bot, .group, .discussion, .saved].contains(surface) else { return }
            _ = self.account.postbox.transaction { transaction -> MessageId? in
                return forwardedFeedPostId(transaction.getMessage(messageId)?.forwardInfo, getPeer: transaction.getPeer)
            }.startStandalone(next: { [weak self] id in
                if let id {
                    self?.reportEvent(peerId: id.peerId, messageId: id.id, action: action, surface: surface, via: messageId)
                }
            })
#endif
        }

        /// `requestsHeld`: no request leaves until the context's `releaseRequests()` (News loaded before it is shown).
        public func addedFeedContext(filterId: Int32, requestsHeld: Bool) -> AddedFeedContext {
            return AddedFeedContext(account: self.account, filterId: filterId, requestsHeld: requestsHeld)
        }

        /// `requestsHeld`: no request leaves until the context's `releaseRequests()` (News loaded before it is shown).
        public func forYouFeedContext(requestsHeld: Bool) -> ForYouFeedContext {
            return ForYouFeedContext(account: self.account, requestsHeld: requestsHeld)
        }

        /// A feed's sponsored posts. `requestsHeld`: nothing is published or requested until the context's
        /// `releaseRequests()` (News loaded before it is shown).
        public func sponsoredMessagesContext(feed: EngineFeedSponsoredMessagesFeed, requestsHeld: Bool) -> FeedSponsoredMessagesContext {
            return FeedSponsoredMessagesContext(account: self.account, feed: feed, requestsHeld: requestsHeld)
        }

        /// The stored interests and their changes; `refreshInterestCategories()` fetches them from the server.
        public func interestCategories() -> Signal<EngineInterestCategories?, NoError> {
            return _internal_feedInterestCategories(account: self.account)
        }

        public func refreshInterestCategories() -> Signal<Never, NoError> {
            return _internal_refreshFeedInterestCategories(account: self.account)
        }

        public func setInterestCategories(ids: [Int32]) -> Signal<Never, NoError> {
            return _internal_setFeedInterestCategories(account: self.account, ids: ids)
        }

        /// Server-side search over the For you feed (`feed.getForYou` with a query): one page of posts, nil on a
        /// network error.
        public func searchForYouPosts(query: String, limit: Int32) -> Signal<[EngineFeedEntry]?, NoError> {
            return _internal_searchForYouPosts(account: self.account, query: query, limit: limit)
        }

        /// `feed.likePost`. Completes when the server answered or the request failed.
        public func likePost(id: EngineMessage.Id) -> Signal<Never, NoError> {
            return _internal_voteFeedPost(account: self.account, id: id, like: true)
        }

        /// `feed.dislikePost`. Completes when the server answered or the request failed.
        public func dislikePost(id: EngineMessage.Id) -> Signal<Never, NoError> {
            return _internal_voteFeedPost(account: self.account, id: id, like: false)
        }
    }
}

/// A timed action (reads.md §5), held in the outbox from the tap. `cover` starts its measure: a screen over the place it
/// was taken in, the app in the background, its media playing in place. `uncover` (the place back) or `end` (the next
/// action, the place closing) sends it with the time since the tap. Never covered, it goes untimed, and so does one whose
/// first cover comes more than 2 s after the tap: that cover is not its own, and the reading before it is not its time.
public final class EngineFeedTimedAction {
    private let feed: TelegramEngine.Feed
    private let id: Int64
    private let start = ProcessInfo.processInfo.systemUptime
    private var covered = false
    private var ended = false

    init(feed: TelegramEngine.Feed, id: Int64) {
        self.feed = feed
        self.id = id
    }

    public func cover() {
        if !self.covered && ProcessInfo.processInfo.systemUptime - self.start > 2.0 {
            self.end()
        } else {
            self.covered = true
        }
    }

    public func uncover() {
        if self.covered {
            self.end()
        }
    }

    public func end() {
        guard !self.ended else {
            return
        }
        self.ended = true
        self.feed.releaseEvent(id: self.id, durationMs: self.covered ? Int32(clamping: Int64((ProcessInfo.processInfo.systemUptime - self.start) * 1000.0)) : nil)
    }

    /// The act did not happen (nothing opened): dropped from the outbox, never sent.
    public func drop() {
        guard !self.ended else {
            return
        }
        self.ended = true
        self.feed.dropEvent(id: self.id)
    }
}
