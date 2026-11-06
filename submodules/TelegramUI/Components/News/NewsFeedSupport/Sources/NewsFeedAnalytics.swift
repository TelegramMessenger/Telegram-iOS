import Foundation
import CoreGraphics
import TelegramCore

// What News tells the server about reading and acting on its posts: read metrics (`messages.reportReadMetrics`) and
// actions the server does not see itself (`messages.reportFeedEvents`). A For you post and a search result carry the
// recommendation they came with, as the `preview` role; Added's posts carry none.

/// A post row on screen, for News' read metrics.
public struct NewsReadMetricsRow: Equatable {
    /// The post's first message (an album's lowest id), as the channel's history reports an album.
    public let messageId: EngineMessage.Id
    public let frame: CGRect
    /// The row shows the whole post: an expanded row whose text is not cut. Its height is then the post's full
    /// height; a compact card or a cut text is a preview, whose full height is not measured.
    public let showsWholePost: Bool

    public init(messageId: EngineMessage.Id, frame: CGRect, showsWholePost: Bool) {
        self.messageId = messageId
        self.frame = frame
        self.showsWholePost = showsWholePost
    }
}

/// A News post's attribution: its recommendation, as `preview`, if it came with one.
public func newsFeedAttribution(_ recommendation: EngineFeedRecommendation?) -> EngineFeedAttribution? {
    return recommendation.map { EngineFeedAttribution(recommendation: $0, role: .preview) }
}

/// The tracker's entries for the rows that meet `viewport`, each with its post's attribution. A preview's full height
/// is 0 (not measured): the read then reports 0 for both ratios, as the server's contract allows.
public func newsReadMetricsEntries(rows: [NewsReadMetricsRow], viewport: CGRect, recommendation: (EngineMessage.Id) -> EngineFeedRecommendation?) -> [MessageReadMetricsTracker.VisibleMessageEntry] {
    guard viewport.height > 0.0 else {
        return []
    }
    var result: [MessageReadMetricsTracker.VisibleMessageEntry] = []
    for row in rows {
        let visibleTop = max(row.frame.minY, viewport.minY)
        let visibleBottom = min(row.frame.maxY, viewport.maxY)
        if visibleTop >= visibleBottom {
            continue
        }
        result.append(MessageReadMetricsTracker.VisibleMessageEntry(
            messageId: row.messageId,
            visibleTopPx: visibleTop - row.frame.minY,
            visibleBottomPx: visibleBottom - row.frame.minY,
            postHeightPx: row.showsWholePost ? row.frame.height : 0.0,
            viewportHeightPx: viewport.height,
            attribution: newsFeedAttribution(recommendation(row.messageId))
        ))
    }
    return result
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
