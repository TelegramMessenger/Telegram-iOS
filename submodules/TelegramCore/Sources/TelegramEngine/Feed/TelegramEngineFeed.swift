import Foundation
import SwiftSignalKit
import Postbox

func forwardedFeedPostId(_ forwardInfo: MessageForwardInfo?, getPeer: (PeerId) -> Peer?) -> MessageId? {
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

        public func reportEvent(peerId: PeerId, messageId: Int32, action: EngineFeedAction, surface: EngineFeedSurface, attribution: EngineFeedAttribution? = nil, durationMs: Int32? = nil, eventTime: Int32 = Int32(clamping: Int64(Date().timeIntervalSince1970))) {
#if TELEGRAM_NEWS_FEED_API
            let randomId = Int64.random(in: 1 ... Int64.max)
            if let event = PendingFeedEvent(peerId: peerId, messageId: messageId, action: action, surface: surface, attribution: attribution, durationMs: durationMs, eventTime: eventTime, randomId: randomId) {
                self.account.feedEventReporter.enqueue(event)
            }
#endif
        }

        public func reportForwardedPostEvent(messageId: MessageId, action: EngineFeedAction, surface: EngineFeedSurface) {
#if TELEGRAM_NEWS_FEED_API
            guard surface == .chat || surface == .saved else { return }
            _ = self.account.postbox.transaction { transaction -> MessageId? in
                return forwardedFeedPostId(transaction.getMessage(messageId)?.forwardInfo, getPeer: transaction.getPeer)
            }.startStandalone(next: { [weak self] id in
                if let id {
                    self?.reportEvent(peerId: id.peerId, messageId: id.id, action: action, surface: surface)
                }
            })
#endif
        }

        public func addedFeedContext(filterId: Int32, source: AddedFeedSource) -> AddedFeedContext {
            return AddedFeedContext(account: self.account, filterId: filterId, source: source)
        }

        public func forYouFeedContext() -> ForYouFeedContext {
            return ForYouFeedContext(account: self.account)
        }

        public func interestCategories() -> Signal<EngineInterestCategories?, NoError> {
            return _internal_feedInterestCategories(account: self.account)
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
