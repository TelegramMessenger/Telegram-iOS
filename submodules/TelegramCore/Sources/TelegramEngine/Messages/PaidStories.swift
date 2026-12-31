import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

/// What a story's `media` holds. A paid story's comes inside `messageMediaPaidMedia`, and is unwrapped when the story
/// arrives: the full media becomes the story's own, a preview becomes a blurred image. Nothing past the parser deals with
/// `TelegramMediaPaidContent` in a story.
struct ParsedStoryMedia {
    let media: Media
    let alternativeMediaList: [Media]
    let paid: Stories.Item.Paid?
}

/// The id of a locked story's preview. It differs from any full media's (a namespace of its own), so a viewer reloads when
/// the story unlocks, and from any other story's, so two previews never share a cached picture.
func lockedStoryMediaId(peerId: PeerId, storyId: Int32) -> MediaId {
    func mixed(_ value: UInt64) -> UInt64 {
        var value = value
        value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
        value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
        return value ^ (value >> 31)
    }
    let id = mixed(mixed(UInt64(bitPattern: peerId.toInt64())) &+ UInt64(UInt32(bitPattern: storyId)))
    return MediaId(namespace: Namespaces.Media.LockedStoryPreview, id: Int64(bitPattern: id))
}

private func alternativeStoryMedia(_ media: Api.MessageMedia) -> [Media] {
    if case let .messageMediaDocument(data) = media, let altDocuments = data.altDocuments {
        return altDocuments.compactMap { telegramMediaFileFromApiDocument($0, altDocuments: []) }
    }
    return []
}

func parsedStoryMedia(_ media: Api.MessageMedia, peerId: PeerId, storyId: Int32) -> ParsedStoryMedia? {
    guard case let .messageMediaPaidMedia(paidMedia) = media else {
        guard let parsedMedia = textMediaAndExpirationTimerFromApiMedia(media, peerId).media else {
            return nil
        }
        return ParsedStoryMedia(media: parsedMedia, alternativeMediaList: alternativeStoryMedia(media), paid: nil)
    }
    // A story has one media.
    guard let apiMedia = paidMedia.extendedMedia.first, let parsed = TelegramExtendedMedia(apiExtendedMedia: apiMedia, peerId: peerId) else {
        return nil
    }
    switch parsed {
    case let .full(fullMedia):
        var alternativeMediaList: [Media] = []
        if case let .messageExtendedMedia(data) = apiMedia {
            alternativeMediaList = alternativeStoryMedia(data.media)
        }
        return ParsedStoryMedia(media: fullMedia, alternativeMediaList: alternativeMediaList, paid: Stories.Item.Paid(amount: paidMedia.starsAmount, state: .unlocked))
    case let .preview(dimensions, immediateThumbnailData, videoDuration):
        let preview = TelegramMediaImage(imageId: lockedStoryMediaId(peerId: peerId, storyId: storyId), representations: [], immediateThumbnailData: immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
        return ParsedStoryMedia(media: preview, alternativeMediaList: [], paid: Stories.Item.Paid(amount: paidMedia.starsAmount, state: .locked(dimensions: dimensions, videoDuration: videoDuration)))
    }
}

/// The media of an arriving story, or what this account already has of it when only a preview arrives. The price and the
/// media behind it never change, so a preview tells nothing new about a story that was unlocked here: a `min` item is
/// written for everyone, and the server was seen to send a bought story as a preview again. The copy stored by id counts
/// too, since most lists are parsed without the item they replace.
func storyMediaKeepingUnlocked(_ media: ParsedStoryMedia, existingItem: Stories.Item?, storyId: StoryId, transaction: Transaction) -> ParsedStoryMedia {
    guard media.paid?.isLocked == true else {
        return media
    }
    func unlocked(_ item: Stories.Item?) -> ParsedStoryMedia? {
        guard let item, let paid = item.paid, !paid.isLocked, let media = item.media else {
            return nil
        }
        return ParsedStoryMedia(media: media, alternativeMediaList: item.alternativeMediaList, paid: paid)
    }
    if let result = unlocked(existingItem) {
        return result
    }
    guard case let .item(stored)? = transaction.getStory(id: storyId)?.get(Stories.StoredItem.self) else {
        return media
    }
    return unlocked(stored) ?? media
}

/// The item with a bought story's media, or nil when there is nothing to change: a free story, or one that has it already.
private func storyUnlocked(_ item: Stories.Item, media: Media, alternativeMediaList: [Media]) -> Stories.Item? {
    guard let paid = item.paid else {
        return nil
    }
    let updated = Stories.Item(
        id: item.id,
        timestamp: item.timestamp,
        expirationTimestamp: item.expirationTimestamp,
        media: media,
        alternativeMediaList: alternativeMediaList,
        mediaAreas: item.mediaAreas,
        text: item.text,
        entities: item.entities,
        views: item.views,
        privacy: item.privacy,
        isPinned: item.isPinned,
        isExpired: item.isExpired,
        isPublic: item.isPublic,
        isCloseFriends: item.isCloseFriends,
        isContacts: item.isContacts,
        isSelectedContacts: item.isSelectedContacts,
        isForwardingDisabled: item.isForwardingDisabled,
        isEdited: item.isEdited,
        isMy: item.isMy,
        myReaction: item.myReaction,
        paid: Stories.Item.Paid(amount: paid.amount, state: .unlocked),
        myPaidReactionCount: item.myPaidReactionCount,
        myPaidReactionPrivacy: item.myPaidReactionPrivacy,
        forwardInfo: item.forwardInfo,
        music: item.music,
        authorId: item.authorId,
        folderIds: item.folderIds
    )
    return updated == item ? nil : updated
}

/// Rewrites every stored copy of the story where it is: in the active list, by id and in the list caches. None is added, so
/// a story stored by id only, one that expired, stays out of the active list. `transform` returns nil for a copy that stays
/// as it is.
func _internal_transformStoredStory(transaction: Transaction, peerId: PeerId, id: Int32, transform: (Stories.Item) -> Stories.Item?) {
    var activeEntries = transaction.getStoryItems(peerId: peerId)
    var activeEntriesChanged = false
    for index in activeEntries.indices where activeEntries[index].id == id {
        guard case let .item(item)? = activeEntries[index].value.get(Stories.StoredItem.self), item.id == id, let updated = transform(item) else {
            continue
        }
        let value = Stories.StoredItem.item(updated)
        if let entry = CodableEntry(value) {
            activeEntries[index] = StoryItemsTableEntry(value: entry, id: value.id, expirationTimestamp: value.expirationTimestamp, isCloseFriends: value.isCloseFriends, isLiveStream: value.isLiveStream)
            activeEntriesChanged = true
        }
    }
    let storyId = StoryId(peerId: peerId, id: id)
    // Read before the list is written: that writes each listed story's entry too.
    let stored = transaction.getStory(id: storyId)?.get(Stories.StoredItem.self)
    if activeEntriesChanged {
        transaction.setStoryItems(peerId: peerId, items: activeEntries)
    }
    if case let .item(item)? = stored, item.id == id, let updated = transform(item), let entry = CodableEntry(Stories.StoredItem.item(updated)) {
        transaction.setStory(id: storyId, value: entry)
    }
    _internal_transformStoryListCacheItems(transaction: transaction, peerId: peerId, id: id, transform: transform)
}

/// Unlocks every stored copy of the story and returns the event for open viewers. A story no store has is only told about,
/// for the lists that hold what the server found. A preview in the update changes nothing.
func _internal_applyStoryExtendedMedia(transaction: Transaction, peerId: PeerId, id: Int32, extendedMedia: [Api.MessageExtendedMedia]) -> InternalStoryUpdate? {
    guard let first = extendedMedia.first, case let .messageExtendedMedia(data) = first, let media = textMediaAndExpirationTimerFromApiMedia(data.media, peerId).media else {
        return nil
    }
    let alternativeMediaList = alternativeStoryMedia(data.media)
    _internal_transformStoredStory(transaction: transaction, peerId: peerId, id: id) { item in
        return storyUnlocked(item, media: media, alternativeMediaList: alternativeMediaList)
    }
    // A story only a list cache has is stored by id as well: `storyMediaKeepingUnlocked` looks there.
    let storyId = StoryId(peerId: peerId, id: id)
    if transaction.getStory(id: storyId) == nil, let item = _internal_cachedStoryItemValue(transaction: transaction, peerId: peerId, id: id), let entry = CodableEntry(Stories.StoredItem.item(item)) {
        transaction.setStory(id: storyId, value: entry)
    }
    return .unlocked(peerId: peerId, id: id, media: media, alternativeMediaList: alternativeMediaList)
}

/// The media of a story to post: inside a paid one when the story has a price.
func paidStoryInputMedia(_ media: Api.InputMedia, price: Int64?) -> Api.InputMedia {
    guard let price, price > 0 else {
        return media
    }
    return .inputMediaPaidMedia(.init(flags: 0, starsAmount: price, extendedMedia: [media], payload: nil))
}

/// The paid stories the server refused and the author was not told about yet.
func _internal_refusedPaidStories(account: Account) -> Signal<[Stories.RefusedItem], NoError> {
    let viewKey = PostboxViewKey.storiesState(key: .local)
    return account.postbox.combinedView(keys: [viewKey])
    |> map { views -> [Stories.RefusedItem] in
        return (views.views[viewKey] as? StoryStatesView)?.value?.get(Stories.LocalState.self)?.refused ?? []
    }
    |> distinctUntilChanged
}

func _internal_removeRefusedPaidStory(account: Account, stableId: Int32) -> Signal<Never, NoError> {
    return account.postbox.transaction { transaction -> Void in
        guard var state = transaction.getLocalStoryState()?.get(Stories.LocalState.self), state.refused.contains(where: { $0.stableId == stableId }) else {
            return
        }
        state.refused.removeAll(where: { $0.stableId == stableId })
        transaction.setLocalStoryState(state: CodableEntry(state))
    }
    |> ignoreValues
}

public extension EngineStoryItem.Views {
    /// How many Stars the story got.
    var starCount: Int {
        return Int(self.reactions.first(where: { $0.value == .stars })?.count ?? 0)
    }
}
