import Foundation
import Postbox

/// A post's place in a feed: `feedPosition(date, peer, id)` on the wire.
public struct EngineFeedPosition: Codable, Hashable, Comparable, CustomStringConvertible {
    public let date: Int32
    public let peerId: EnginePeer.Id
    public let id: Int32

    public init(date: Int32, peerId: EnginePeer.Id, id: Int32) {
        self.date = date
        self.peerId = peerId
        self.id = id
    }

    /// Chronological: `lhs < rhs` means `lhs` is older. Posts from the same second order by peer id, then
    /// message id (the field order of `feedPosition`).
    public static func <(lhs: EngineFeedPosition, rhs: EngineFeedPosition) -> Bool {
        if lhs.date != rhs.date {
            return lhs.date < rhs.date
        }
        if lhs.peerId != rhs.peerId {
            return lhs.peerId < rhs.peerId
        }
        return lhs.id < rhs.id
    }

    public var description: String {
        return "\(self.date):\(self.peerId):\(self.id)"
    }
}

public struct EngineFeedRecommendation: Codable, Hashable {
    public let messageId: EngineMessage.Id
    public let id: Int64?
    public let rank: Int32

    public init(messageId: EngineMessage.Id, id: Int64?, rank: Int32) {
        self.messageId = messageId
        self.id = id
        self.rank = rank
    }
}

public enum EngineFeedRecommendationRole: String, Codable {
    /// An action on a News post.
    case preview
    case opened
    case neighbour
    /// A News read: the layout the post is shown in, a compact card, a text cut before Show more, or the whole post.
    case card
    case cut
    case whole
}

public struct EngineFeedAttribution: Equatable {
    public let recommendation: EngineFeedRecommendation
    public let role: EngineFeedRecommendationRole

    public init(recommendation: EngineFeedRecommendation, role: EngineFeedRecommendationRole) {
        self.recommendation = recommendation
        self.role = role
    }
}

/// A recommended post's channel opened from News: until the user enters that channel some other way, opens another
/// recommendation, or comes back after more than `backgroundLimit` in the background, its reads carry the
/// recommendation, as `opened` for the post and `neighbour` for the channel's other posts.
public struct EngineFeedRecommendationVisit: Equatable {
    public static let backgroundLimit: Double = 5.0 * 60.0

    public let peerId: EnginePeer.Id
    /// The recommended post: an album's messages all count as the post.
    public let messageIds: [EngineMessage.Id]
    public let recommendation: EngineFeedRecommendation

    public init(peerId: EnginePeer.Id, messageIds: [EngineMessage.Id], recommendation: EngineFeedRecommendation) {
        self.peerId = peerId
        self.messageIds = messageIds
        self.recommendation = recommendation
    }

    /// A read's attribution: nil outside the visit's channel.
    public func attribution(for messageId: EngineMessage.Id) -> EngineFeedAttribution? {
        guard messageId.peerId == self.peerId else {
            return nil
        }
        return EngineFeedAttribution(recommendation: self.recommendation, role: self.messageIds.contains(messageId) ? .opened : .neighbour)
    }

    /// Whether the visit is still on after the app spent `duration` seconds in the background.
    public static func survivesBackground(duration: Double) -> Bool {
        return duration <= EngineFeedRecommendationVisit.backgroundLimit
    }
}

public enum EngineFeedSurface: String, Codable {
    case channel
    case discussion
    /// For you.
    case feed
    /// News' Added: the user's own channels, never `feed`.
    case added
    case channelRecommendation = "channel_rec"
    case search
    /// A forwarded channel post in a private chat, a bot's chat, a group (reads.md §6), sent under the source channel.
    case chat
    case bot
    case group
    case story
    case saved
    case chatList = "chat_list"
}

/// One feed row: a post, or an album as one entry. The messages live in Postbox; this holds references.
public struct EngineFeedEntry: Codable, Hashable {
    /// The position of the entry's newest message.
    public let position: EngineFeedPosition
    /// Ascending.
    public let messageIds: [EngineMessage.Id]
    public let groupingKey: Int64?
    public let recommendations: [EngineFeedRecommendation]?

    public init(position: EngineFeedPosition, messageIds: [EngineMessage.Id], groupingKey: Int64?, recommendations: [EngineFeedRecommendation]? = nil) {
        self.position = position
        self.messageIds = messageIds
        self.groupingKey = groupingKey
        self.recommendations = recommendations
    }

    public var peerId: EnginePeer.Id {
        return self.position.peerId
    }
}

public enum EngineForYouItem: Codable, Hashable {
    case post(EngineFeedEntry)
    /// Where the server placed the "What are you interested in?" block.
    case interests

    // Hand-written, flat: the synthesized Codable of an enum with associated values uses a nested keyed
    // container, which Postbox's Codable adapter (`CodableEntry`) does not support and traps on.
    private enum CodingKeys: String, CodingKey {
        case kind = "k"
        case entry = "e"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(Int32.self, forKey: .kind)
        switch kind {
        case 0:
            self = .post(try container.decode(EngineFeedEntry.self, forKey: .entry))
        case 1:
            self = .interests
        default:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: container, debugDescription: "Unknown EngineForYouItem kind \(kind)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .post(entry):
            try container.encode(0 as Int32, forKey: .kind)
            try container.encode(entry, forKey: .entry)
        case .interests:
            try container.encode(1 as Int32, forKey: .kind)
        }
    }
}

public struct EngineInterestCategory: Codable, Hashable {
    public let id: Int32
    public let title: String
    public let emoji: String?
    public let emojiFileId: Int64?

    public init(id: Int32, title: String, emoji: String?, emojiFileId: Int64?) {
        self.id = id
        self.title = title
        self.emoji = emoji
        self.emojiFileId = emojiFileId
    }
}

public struct EngineInterestCategories: Codable, Hashable {
    public var categories: [EngineInterestCategory]
    public var selectedIds: [Int32]

    public init(categories: [EngineInterestCategory], selectedIds: [Int32]) {
        self.categories = categories
        self.selectedIds = selectedIds
    }
}
