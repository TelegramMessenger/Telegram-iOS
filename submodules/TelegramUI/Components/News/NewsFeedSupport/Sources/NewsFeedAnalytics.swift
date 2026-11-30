import Foundation
import CoreGraphics
import TelegramCore

// What News tells the server about reading and acting on its posts: read metrics (`messages.reportReadMetrics`) and
// actions the server does not see itself (`messages.reportFeedEvents`). A read's role is the post's layout; an action's
// is `preview`. A For you post and a search result carry the recommendation they came with; Added's posts carry none.

/// A post row on screen, for News' read metrics.
public struct NewsReadMetricsRow: Equatable {
    /// The post's first message (an album's lowest id), as the channel's history reports an album.
    public let messageId: EngineMessage.Id
    public let frame: CGRect
    /// `card`, `cut` or `whole`: what the row shows of the post, measured by its frame.
    public let layout: EngineFeedRecommendationRole

    public init(messageId: EngineMessage.Id, frame: CGRect, layout: EngineFeedRecommendationRole) {
        self.messageId = messageId
        self.frame = frame
        self.layout = layout
    }
}

/// A card's or a cut post's read is sent, with the shown part's numbers (reads.md §5, decided 19 Nov "as written for
/// now"). false: only a whole post's reads are sent.
public let newsCardIsRead = true

/// A News post's attribution: its recommendation, as `preview`, if it came with one.
public func newsFeedAttribution(_ recommendation: EngineFeedRecommendation?) -> EngineFeedAttribution? {
    return recommendation.map { EngineFeedAttribution(recommendation: $0, role: .preview) }
}

/// The tracker's entries for the rows in view in `viewport` (the list's area no bar covers), each with its post's
/// attribution: the recommendation (Added's posts: none, rank 0) and the row's layout as the role, so a change of layout
/// ends the read and starts the next (`MessageReadMetricsTracker`). A row is in view while half of it shows, or half of
/// the viewport for a row taller than it. A card or a cut post counts only with `cardIsRead`.
public func newsReadMetricsEntries(rows: [NewsReadMetricsRow], viewport: CGRect, recommendation: (EngineMessage.Id) -> EngineFeedRecommendation?, cardIsRead: Bool = newsCardIsRead) -> [MessageReadMetricsTracker.VisibleMessageEntry] {
    guard viewport.height > 0.0 else {
        return []
    }
    var result: [MessageReadMetricsTracker.VisibleMessageEntry] = []
    for row in rows where cardIsRead || row.layout == .whole {
        let visibleTop = max(row.frame.minY, viewport.minY)
        let visibleBottom = min(row.frame.maxY, viewport.maxY)
        if visibleTop >= visibleBottom || visibleBottom - visibleTop < min(row.frame.height, viewport.height) / 2.0 {
            continue
        }
        result.append(MessageReadMetricsTracker.VisibleMessageEntry(
            messageId: row.messageId,
            visibleTopPx: visibleTop - row.frame.minY,
            visibleBottomPx: visibleBottom - row.frame.minY,
            postHeightPx: row.frame.height,
            viewportHeightPx: viewport.height,
            attribution: EngineFeedAttribution(recommendation: recommendation(row.messageId) ?? EngineFeedRecommendation(messageId: row.messageId, id: nil, rank: 0), role: row.layout)
        ))
    }
    return result
}

/// A post read in its long press's card: the card scrolls over the whole post.
public struct NewsPreviewRead: Equatable {
    public let messageId: EngineMessage.Id
    /// The post's laid-out height in the card.
    public let contentHeight: CGFloat
    /// The card's height: the read's viewport.
    public let cardHeight: CGFloat
    public let scrollOffset: CGFloat

    public init(messageId: EngineMessage.Id, contentHeight: CGFloat, cardHeight: CGFloat, scrollOffset: CGFloat) {
        self.messageId = messageId
        self.contentHeight = contentHeight
        self.cardHeight = cardHeight
        self.scrollOffset = scrollOffset
    }
}

/// The card's read: the post, whole (the card shows all of its text), seen from the scroll offset over the card's height.
public func newsPreviewReadMetricsEntry(_ read: NewsPreviewRead, recommendation: EngineFeedRecommendation?) -> MessageReadMetricsTracker.VisibleMessageEntry {
    let contentHeight = max(0.0, read.contentHeight)
    let visibleTop = min(max(read.scrollOffset, 0.0), contentHeight)
    let visibleBottom = max(visibleTop, min(read.scrollOffset + read.cardHeight, contentHeight))
    return MessageReadMetricsTracker.VisibleMessageEntry(
        messageId: read.messageId,
        visibleTopPx: visibleTop,
        visibleBottomPx: visibleBottom,
        postHeightPx: contentHeight,
        viewportHeightPx: read.cardHeight,
        attribution: EngineFeedAttribution(recommendation: recommendation ?? EngineFeedRecommendation(messageId: read.messageId, id: nil, rank: 0), role: .whole)
    )
}

/// The `open_media` kind of the media a message shows: its photo or file, or its link preview's. nil for a sticker.
public func newsOpenMediaKind(_ message: EngineMessage) -> EngineFeedMediaKind? {
    for media in message.media {
        if let kind = EngineFeedMediaKind(media: media) {
            return kind
        }
    }
    for media in message.media {
        if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
            if let file = content.file, let kind = EngineFeedMediaKind(media: file) {
                return kind
            }
            if let image = content.image, let kind = EngineFeedMediaKind(media: image) {
                return kind
            }
        }
    }
    return nil
}
