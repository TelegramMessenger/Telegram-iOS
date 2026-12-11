import Foundation

public enum XMediaTypeHint: String, Sendable, Equatable, Hashable { case none, video, photo }
public enum XTextEntityKind: String, Sendable, Equatable, Hashable { case mention, hashtag, cashtag, url }
public enum XMediaType: String, Sendable, Equatable, Hashable { case photo, video, animatedGif = "animated_gif" }
public enum XVideoUrlKind: String, Sendable, Equatable, Hashable {
    case mp4, hls, xStatus, unsupported
    public var isDirectStream: Bool { self == .mp4 || self == .hls }
}

public struct XPostReference: Sendable, Equatable, Hashable {
    public let tweetId: String, username: String?, mediaTypeHint: XMediaTypeHint, mediaIndex: Int?, isArticlePath: Bool, canonicalUrl: String
    public init(tweetId: String, username: String? = nil, mediaTypeHint: XMediaTypeHint = .none, mediaIndex: Int? = nil, isArticlePath: Bool = false, canonicalUrl: String? = nil) {
        self.tweetId = tweetId; self.username = username; self.mediaTypeHint = mediaTypeHint; self.mediaIndex = mediaIndex; self.isArticlePath = isArticlePath
        self.canonicalUrl = canonicalUrl ?? "https://x.com/\((username?.isEmpty == false) ? username! : "i")/status/\(tweetId)"
    }
}

public struct XTextEntity: Sendable, Equatable, Hashable {
    public let kind: XTextEntityKind, start: Int, end: Int, url: String, displayText: String
    public init(kind: XTextEntityKind, start: Int, end: Int, url: String, displayText: String) {
        self.kind = kind; self.start = start; self.end = end; self.url = url; self.displayText = displayText
    }
}

public struct XVideoVariant: Sendable, Equatable, Hashable {
    public let contentType: String, url: String, bitrate: Int?, width: Int?, height: Int?
    public init(contentType: String, url: String, bitrate: Int? = nil, width: Int? = nil, height: Int? = nil) {
        self.contentType = contentType; self.url = url; self.bitrate = bitrate; self.width = width; self.height = height
    }
}

public struct XMedia: Sendable, Equatable, Hashable {
    public let id: String, type: XMediaType, mediaUrl: String, width: Int, height: Int, altText: String?, durationMillis: Int, variants: [XVideoVariant], isAvailable: Bool, unavailabilityReason: String?
    public init(id: String = "", type: XMediaType, mediaUrl: String, width: Int = 0, height: Int = 0, altText: String? = nil, durationMillis: Int = 0, variants: [XVideoVariant] = [], isAvailable: Bool = true, unavailabilityReason: String? = nil) {
        self.id = id; self.type = type; self.mediaUrl = mediaUrl; self.width = width; self.height = height; self.altText = altText; self.durationMillis = durationMillis; self.variants = variants; self.isAvailable = isAvailable; self.unavailabilityReason = unavailabilityReason
    }
}

public struct XSelectedVideo: Sendable, Equatable, Hashable {
    public let url: String, contentType: String, fallbackHlsUrl: String?, posterUrl: String?, width: Int, height: Int, durationMillis: Int, bitrate: Int, isGif: Bool, isLooping: Bool, isMuted: Bool, isFromQuotedPost: Bool, mediaIndex: Int
    public init(url: String, contentType: String, fallbackHlsUrl: String? = nil, posterUrl: String? = nil, width: Int = 0, height: Int = 0, durationMillis: Int = 0, bitrate: Int = 0, isGif: Bool = false, isLooping: Bool = false, isMuted: Bool = false, isFromQuotedPost: Bool = false, mediaIndex: Int = 1) {
        self.url = url; self.contentType = contentType; self.fallbackHlsUrl = fallbackHlsUrl; self.posterUrl = posterUrl; self.width = width; self.height = height; self.durationMillis = durationMillis; self.bitrate = bitrate; self.isGif = isGif; self.isLooping = isLooping; self.isMuted = isMuted; self.isFromQuotedPost = isFromQuotedPost; self.mediaIndex = mediaIndex
    }
}

public struct XPollChoice: Sendable, Equatable, Hashable {
    public let label: String, count: Int64
    public init(label: String, count: Int64) { self.label = label; self.count = count }
}

public struct XPoll: Sendable, Equatable, Hashable {
    public let choices: [XPollChoice], totalVotes: Int64, isFinal: Bool
    public init(choices: [XPollChoice], totalVotes: Int64, isFinal: Bool) { self.choices = choices; self.totalVotes = totalVotes; self.isFinal = isFinal }
}

public struct XLinkCard: Sendable, Equatable, Hashable {
    public let title: String, description: String?, domain: String?, url: String, imageUrl: String?, imageWidth: Int?, imageHeight: Int?
    public init(title: String, description: String? = nil, domain: String? = nil, url: String, imageUrl: String? = nil, imageWidth: Int? = nil, imageHeight: Int? = nil) {
        self.title = title; self.description = description; self.domain = domain; self.url = url; self.imageUrl = imageUrl; self.imageWidth = imageWidth; self.imageHeight = imageHeight
    }
}

private final class XPostBox: Sendable, Equatable {
    let value: XPost
    init(_ value: XPost) { self.value = value }
    static func == (lhs: XPostBox, rhs: XPostBox) -> Bool { lhs.value == rhs.value }
}

public struct XPost: Sendable, Equatable {
    public let id: String, canonicalUrl: String, authorName: String, authorScreenName: String
    public let isVerified: Bool, createdAtEpochSeconds: Int64?, isRtl: Bool, plainText: String
    public let entities: [XTextEntity], media: [XMedia]
    private let _quotedPost: XPostBox?, _parentPost: XPostBox?
    public let poll: XPoll?, linkCard: XLinkCard?, isTruncatedNoteTweet: Bool, favoriteCount: Int64, conversationCount: Int64
    public var quotedPost: XPost? { self._quotedPost?.value }
    public var parentPost: XPost? { self._parentPost?.value }

    public init(id: String, canonicalUrl: String, authorName: String, authorScreenName: String, isVerified: Bool = false, createdAtEpochSeconds: Int64? = nil, isRtl: Bool = false, plainText: String = "", entities: [XTextEntity] = [], media: [XMedia] = [], quotedPost: XPost? = nil, parentPost: XPost? = nil, poll: XPoll? = nil, linkCard: XLinkCard? = nil, isTruncatedNoteTweet: Bool = false, favoriteCount: Int64 = 0, conversationCount: Int64 = 0) {
        self.id = id; self.canonicalUrl = canonicalUrl; self.authorName = authorName; self.authorScreenName = authorScreenName; self.isVerified = isVerified; self.createdAtEpochSeconds = createdAtEpochSeconds; self.isRtl = isRtl; self.plainText = plainText; self.entities = entities; self.media = media; self._quotedPost = quotedPost.map(XPostBox.init); self._parentPost = parentPost.map(XPostBox.init); self.poll = poll; self.linkCard = linkCard; self.isTruncatedNoteTweet = isTruncatedNoteTweet; self.favoriteCount = favoriteCount; self.conversationCount = conversationCount
    }
}

public enum XPostError: Error, Sendable, Equatable {
    case invalidTweetId, notFound, unavailable(reason: String?), rateLimited(retryAfterSeconds: Int?), networkError(message: String), parseError(message: String)
}
