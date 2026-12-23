import Foundation
import CoreGraphics
import TelegramCore

/// The spoiler photos and videos revealed in News, for the screen's lifetime: one object shared by For you, Added and
/// the search, so a revealed picture stays revealed as its row is laid out again, recreated (scrolled away and back) or
/// switched between Compact and Expanded, where its thumbnail and its gallery photo are one picture. Per message: a
/// spoiler album's photos are revealed one by one, as in the chat. Text spoilers are not kept: as in the chat, a
/// revealed one lasts as long as its row's text does.
public final class NewsSpoilerReveals {
    public private(set) var revealedMedia = Set<EngineMessage.Id>()

    public init() {
    }

    /// Whether a message's photo or video is drawn concealed: marked as a spoiler (`MediaSpoilerMessageAttribute`) and
    /// not revealed yet.
    public func isMediaConcealed(messageId: EngineMessage.Id, hasSpoiler: Bool) -> Bool {
        return hasSpoiler && !self.revealedMedia.contains(messageId)
    }

    public func revealMedia(messageId: EngineMessage.Id) {
        self.revealedMedia.insert(messageId)
    }
}

/// Whether a mode morph carries the compact thumbnail and the gallery's first photo as one picture (rather than fading
/// each): both draw the whole picture, it is the same media, and it is not a concealed spoiler (a blurred picture under
/// dust; the dust would have to travel with it).
public func newsThumbnailSharesPicture(drawsWholePicture: Bool, isSameMedia: Bool, isConcealedSpoiler: Bool) -> Bool {
    return drawsWholePicture && isSameMedia && !isConcealedSpoiler
}

/// What a bubble's request to be laid out again (`ChatMessageFeedItemActions.requestUpdate`) does in the feed.
public enum NewsBubbleRelayout: Equatable {
    /// Laid out in place on the chat's animated update (a spoiler revealed: the reveal plays from the tap).
    case inPlace
    /// The row is laid out again, at once: the bubble's size changes (a quote toggled, a widget or a transcription
    /// grown), and the row's height is the list's. Skipped instead, a later request on the same bubble (a spoiler's
    /// reveal) would measure the pending size too and never apply.
    case rowLayout
}

public func newsBubbleRelayout(currentSize: CGSize, measuredSize: CGSize) -> NewsBubbleRelayout {
    return currentSize == measuredSize ? .inPlace : .rowLayout
}
