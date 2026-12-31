import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

/// Stories as the server sends them, for the paid story tests.
enum PaidStoryApi {
    static func photo(id: Int64) -> Api.MessageMedia {
        return .messageMediaPhoto(.init(flags: 1 << 0, photo: .photo(.init(flags: 0, id: id, accessHash: 1, fileReference: Buffer(), date: 1, sizes: [], videoSizes: nil, dcId: 2)), ttlSeconds: nil, video: nil))
    }

    static func document(id: Int64) -> Api.Document {
        return .document(.init(flags: 0, id: id, accessHash: 1, fileReference: Buffer(), date: 1, mimeType: "video/mp4", size: 100, thumbs: nil, videoThumbs: nil, dcId: 2, attributes: [.documentAttributeVideo(.init(flags: 0, duration: 12.0, w: 720, h: 1280, preloadPrefixSize: nil, videoStartTs: nil, videoCodec: nil, displayMetadata: nil))]))
    }

    static func video(id: Int64, alternativeIds: [Int64] = []) -> Api.MessageMedia {
        return .messageMediaDocument(.init(flags: (1 << 0) | (alternativeIds.isEmpty ? 0 : 1 << 5), document: self.document(id: id), altDocuments: alternativeIds.isEmpty ? nil : alternativeIds.map(self.document(id:)), videoCover: nil, videoTimestamp: nil, ttlSeconds: nil))
    }

    static let preview: Api.MessageExtendedMedia = .messageExtendedMediaPreview(.init(flags: 7, w: 720, h: 1280, thumb: .photoStrippedSize(.init(type: "i", bytes: Buffer(data: Data([1, 40, 22, 9])))), videoDuration: 12))

    static func full(_ media: Api.MessageMedia) -> Api.MessageExtendedMedia {
        return .messageExtendedMedia(.init(media: media))
    }

    static func paid(_ media: Api.MessageExtendedMedia, stars: Int64 = 50) -> Api.MessageMedia {
        return .messageMediaPaidMedia(.init(starsAmount: stars, extendedMedia: [media]))
    }

    static func story(id: Int32 = 1, media: Api.MessageMedia, isMin: Bool = false, date: Int32 = 1000, expires: Int32 = 87400, views: Api.StoryViews? = nil, sentReaction: Api.Reaction? = nil, sentPaidReactionCount: Int32? = nil, sentPaidReactionPrivacy: Api.PaidReactionPrivacy? = nil) -> Api.StoryItem {
        var flags: Int32 = 1 << 7
        if isMin {
            flags |= 1 << 9
        }
        if views != nil {
            flags |= 1 << 3
        }
        if sentReaction != nil {
            flags |= 1 << 15
        }
        if sentPaidReactionCount != nil {
            flags |= 1 << 21
        }
        if sentPaidReactionPrivacy != nil {
            flags |= 1 << 22
        }
        return .storyItem(.init(flags: flags, id: id, date: date, fromId: nil, fwdFrom: nil, expireDate: expires, caption: nil, entities: nil, media: media, mediaAreas: nil, privacy: nil, views: views, sentReaction: sentReaction, albums: nil, music: nil, sentPaidReactionCount: sentPaidReactionCount, sentPaidReactionPrivacy: sentPaidReactionPrivacy))
    }
}
