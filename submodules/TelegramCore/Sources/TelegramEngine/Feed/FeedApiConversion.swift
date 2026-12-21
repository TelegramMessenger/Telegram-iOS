import Foundation
import Postbox
internal import TelegramApi

// What converts a feed Api type is behind TELEGRAM_NEWS_FEED_API, so the feed can be parked by turning the condition
// off; the parsed shapes and forYouBatchElements always compile.

#if TELEGRAM_NEWS_FEED_API
private func apiFeedPeer(_ peerId: PeerId) -> Api.Peer {
    switch peerId.namespace {
    case Namespaces.Peer.CloudUser:
        return .peerUser(.init(userId: peerId.id._internalGetInt64Value()))
    case Namespaces.Peer.CloudGroup:
        return .peerChat(.init(chatId: peerId.id._internalGetInt64Value()))
    default:
        return .peerChannel(.init(channelId: peerId.id._internalGetInt64Value()))
    }
}

extension EngineFeedPosition {
    init(apiPosition: Api.FeedPosition) {
        switch apiPosition {
        case let .feedPosition(data):
            self.init(date: data.date, peerId: data.peer.peerId, id: data.id)
        }
    }

    var apiPosition: Api.FeedPosition {
        return .feedPosition(.init(date: self.date, peer: apiFeedPeer(self.peerId), id: self.id))
    }
}
#endif

struct ParsedFeedPage {
    /// The whole saved settings, as every answer of layer 237 carries them.
    let settings: EngineFeedSettings
    let messages: [Api.Message]
    let chats: [Api.Chat]
    let users: [Api.User]
    let maxPosition: EngineFeedPosition?
    let minPosition: EngineFeedPosition?
    let readMaxPosition: EngineFeedPosition?
}

enum ParsedFeedMessages {
    case notModified(EngineFeedSettings)
    case page(ParsedFeedPage)
}

#if TELEGRAM_NEWS_FEED_API
func parseFeedMessages(_ result: Api.feed.FeedMessages) -> ParsedFeedMessages {
    switch result {
    case let .feedMessagesNotModified(data):
        return .notModified(EngineFeedSettings(apiSettings: data.settings))
    case let .feedMessages(data):
        return .page(ParsedFeedPage(
            settings: EngineFeedSettings(apiSettings: data.settings),
            messages: data.messages,
            chats: data.chats,
            users: data.users,
            maxPosition: data.maxPosition.flatMap(EngineFeedPosition.init(apiPosition:)),
            minPosition: data.minPosition.flatMap(EngineFeedPosition.init(apiPosition:)),
            readMaxPosition: data.readMaxPosition.flatMap(EngineFeedPosition.init(apiPosition:))
        ))
    }
}
#endif

enum ParsedForYouElement {
    case message(Api.Message)
    /// Messages the server hands out as one item: a whole album.
    case messageGroup([Api.Message])
    case interests
}

struct ParsedForYouFeed {
    let recommendationId: Int64?
    let elements: [ParsedForYouElement]
    let chats: [Api.Chat]
    let users: [Api.User]
}

#if TELEGRAM_NEWS_FEED_API
func parseForYouFeed(_ result: Api.feed.ForYouFeed) -> ParsedForYouFeed {
    switch result {
    case let .forYouFeed(data):
        // The server only sends item types that exist in the client's layer.
        let elements = data.items.map { item -> ParsedForYouElement in
            switch item {
            case let .feedItemMessage(itemData):
                return .message(itemData.message)
            case let .feedItemMessageGroup(itemData):
                return .messageGroup(itemData.messages)
            case .feedItemInterestCategories:
                return .interests
            }
        }
        return ParsedForYouFeed(recommendationId: data.recommendationId, elements: elements, chats: data.chats, users: data.users)
    }
}
#endif

/// The answer's posts numbered 1, 2, … in order: an album is one item, each of its messages with its rank; an interests
/// block takes none. The server's log of what it served counts the same way.
func forYouRecommendations(_ elements: [ParsedForYouElement], recommendationId: Int64?) -> [MessageId: EngineFeedRecommendation] {
    var rank: Int32 = 0
    var result: [MessageId: EngineFeedRecommendation] = [:]
    for element in elements {
        let messages: [Api.Message]
        switch element {
        case let .message(message):
            messages = [message]
        case let .messageGroup(group):
            messages = group
        case .interests:
            continue
        }
        rank += 1
        for message in messages {
            if let id = message.id(), result[id] == nil {
                result[id] = EngineFeedRecommendation(messageId: id, id: recommendationId, rank: rank)
            }
        }
    }
    return result
}

/// The batch in server order, as stored: a message that was not stored is left out, and a group keeps the
/// messages that were (none left drops it).
func forYouBatchElements(_ elements: [ParsedForYouElement], storedById: [MessageId: FeedPageMessage]) -> [ForYouBatchElement] {
    var batch: [ForYouBatchElement] = []
    for element in elements {
        switch element {
        case .interests:
            batch.append(.interests)
        case let .message(message):
            if let id = message.id(), let storedMessage = storedById[id] {
                batch.append(.message(storedMessage))
            }
        case let .messageGroup(messages):
            let storedMessages = messages.compactMap { message -> FeedPageMessage? in
                return message.id().flatMap { storedById[$0] }
            }
            if !storedMessages.isEmpty {
                batch.append(.group(storedMessages))
            }
        }
    }
    return batch
}

#if TELEGRAM_NEWS_FEED_API
/// nil for `interestCategoriesNotModified`.
func parseInterestCategories(_ result: Api.feed.InterestCategories) -> EngineInterestCategories? {
    switch result {
    case .interestCategoriesNotModified:
        return nil
    case let .interestCategories(data):
        let categories = data.categories.map { category -> EngineInterestCategory in
            switch category {
            case let .interestCategory(categoryData):
                return EngineInterestCategory(id: categoryData.id, title: categoryData.title, emoji: categoryData.emoji, emojiFileId: categoryData.emojiDocumentId)
            }
        }
        return EngineInterestCategories(categories: categories, selectedIds: data.selected)
    }
}
#endif
