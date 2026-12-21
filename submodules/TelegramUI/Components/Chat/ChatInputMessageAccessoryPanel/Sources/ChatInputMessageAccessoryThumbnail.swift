import Foundation
import CoreGraphics
import TelegramCore
import PhotoResources

/// The thumbnail the reply, edit and forward panel shows for a single message: which of its media, laid out at what
/// aspect, and whether it is drawn round (a video message).
public struct ChatInputMessageAccessoryThumbnail {
    public let media: EngineRawMedia
    public let dimensions: CGSize
    public let isRound: Bool
}

/// The thumbnail for a message's media, or nil when the panel shows none (stickers, media with nothing to draw). The
/// caller leaves out secret media.
public func chatInputMessageAccessoryThumbnail(media: [EngineRawMedia]) -> ChatInputMessageAccessoryThumbnail? {
    for media in media {
        if let image = media as? TelegramMediaImage {
            guard let representation = largestRepresentationForPhoto(image) else {
                return nil
            }
            return ChatInputMessageAccessoryThumbnail(media: image, dimensions: representation.dimensions.cgSize, isRound: false)
        } else if let file = media as? TelegramMediaFile {
            if file.isSticker || file.isAnimatedSticker || file.isCustomEmoji {
                return nil
            }
            // A video without a preview draws its stripped thumbnail, or its first frame once the file is local, as the
            // reply header in the bubble does.
            if file.isVideo, let dimensions = file.dimensions, dimensions.width > 0 && dimensions.height > 0 {
                return ChatInputMessageAccessoryThumbnail(media: file, dimensions: dimensions.cgSize, isRound: file.isInstantVideo)
            }
            guard let representation = largestImageRepresentation(file.previewRepresentations) else {
                return nil
            }
            return ChatInputMessageAccessoryThumbnail(media: file, dimensions: representation.dimensions.cgSize, isRound: file.isInstantVideo)
        }
    }
    return nil
}
