import Foundation
import Postbox
@testable import TelegramCore

/// Story items for the paid story tests: a photo story of an hour ago, with only the fields a test names set.
enum PaidStoryFixtures {
    static let author = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(8))

    static func peer(_ id: Int64) -> PeerId {
        return PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))
    }

    static func views(reactions: [MessageReaction] = [], topReactors: [ReactionsMessageAttribute.TopPeer] = [], paidUnlocksCount: Int = 0) -> Stories.Item.Views {
        return Stories.Item.Views(seenCount: 0, reactedCount: 0, forwardCount: 0, seenPeerIds: [], reactions: reactions, topReactors: topReactors, paidUnlocksCount: paidUnlocksCount, hasList: false)
    }

    static func item(id: Int32 = 1, media: Media? = nil, alternativeMediaList: [Media] = [], views: Stories.Item.Views? = nil, myReaction: MessageReaction.Reaction? = nil, paid: Stories.Item.Paid? = nil, myPaidReactionCount: Int32 = 0, myPaidReactionPrivacy: TelegramPaidReactionPrivacy? = nil) -> Stories.Item {
        return Stories.Item(id: id, timestamp: 1000, expirationTimestamp: 87400, media: media, alternativeMediaList: alternativeMediaList, mediaAreas: [], text: "text", entities: [], views: views, privacy: nil, isPinned: false, isExpired: false, isPublic: true, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: myReaction, paid: paid, myPaidReactionCount: myPaidReactionCount, myPaidReactionPrivacy: myPaidReactionPrivacy, forwardInfo: nil, music: nil, authorId: nil, folderIds: nil)
    }

    static func engineItem(_ item: Stories.Item) -> EngineStoryItem {
        return EngineStoryItem(id: item.id, timestamp: item.timestamp, expirationTimestamp: item.expirationTimestamp, media: EngineMedia(item.media!), alternativeMediaList: item.alternativeMediaList.map(EngineMedia.init), mediaAreas: item.mediaAreas, text: item.text, entities: item.entities, views: item.views.map { EngineStoryItem.Views(seenCount: $0.seenCount, reactedCount: $0.reactedCount, forwardCount: $0.forwardCount, seenPeers: [], reactions: $0.reactions, topReactors: $0.topReactors, paidUnlocksCount: $0.paidUnlocksCount, hasList: $0.hasList) }, privacy: nil, isPinned: item.isPinned, isExpired: item.isExpired, isPublic: item.isPublic, isPending: false, isCloseFriends: item.isCloseFriends, isContacts: item.isContacts, isSelectedContacts: item.isSelectedContacts, isForwardingDisabled: item.isForwardingDisabled, isEdited: item.isEdited, isMy: item.isMy, myReaction: item.myReaction, paid: item.paid, myPaidReactionCount: item.myPaidReactionCount, myPaidReactionPrivacy: item.myPaidReactionPrivacy, forwardInfo: nil, music: nil, author: nil, folderIds: item.folderIds)
    }
}
