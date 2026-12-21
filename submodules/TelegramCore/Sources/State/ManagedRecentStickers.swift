import Foundation
import Postbox
internal import TelegramApi
import SwiftSignalKit
import NetworkPrimitives

/// The hash of an ordered list's item ids, as the server computes a list's hash (`combineInt64Hash`).
func hashForIds(_ ids: [Int64]) -> Int64 {
    var acc: UInt64 = 0
    
    for id in ids {
        combineInt64Hash(&acc, with: UInt64(bitPattern: id))
    }
    return finalizeInt64Hash(acc)
}

/// `items` without a repeated id, the first kept.
private func uniqueOrderedListItems(_ sourceItems: [OrderedItemListEntry]) -> [OrderedItemListEntry] {
    var items: [OrderedItemListEntry] = []
    var existingIds = Set<Data>()
    for item in sourceItems {
        let id = item.id.makeData()
        if !existingIds.contains(id) {
            existingIds.insert(id)
            items.append(item)
        }
    }
    return items
}

private func managedRecentMedia(postbox: Postbox, network: Network, collectionId: Int32, extractItemId: @escaping (MemoryBuffer) -> Int64?, reverseHashOrder: Bool, forceFetch: Bool, fetch: @escaping (Int64) -> Signal<[OrderedItemListEntry]?, NoError>) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Signal<Void, NoError> in
        var itemIds = transaction.getOrderedListItemIds(collectionId: collectionId).compactMap(extractItemId)
        if reverseHashOrder {
            itemIds.reverse()
        }
        return fetch(forceFetch ? 0 : hashForIds(itemIds))
            |> mapToSignal { sourceItems in
                if let sourceItems = sourceItems {
                    let items = uniqueOrderedListItems(sourceItems)
                    return postbox.transaction { transaction -> Void in
                        transaction.replaceOrderedItemListItems(collectionId: collectionId, items: items)
                    }
                } else {
                    return .complete()
                }
            }
    } |> switchToLatest
}

/// `once`: the outbox's `.sync` on the core path (M6b, A3), the request sent once (a definite answer ends it).
func managedRecentStickers(postbox: Postbox, network: Network, forceFetch: Bool = false, once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    return managedRecentMedia(postbox: postbox, network: network, collectionId: Namespaces.OrderedItemList.CloudRecentStickers, extractItemId: { RecentMediaItemId($0).mediaId.id }, reverseHashOrder: false, forceFetch: forceFetch, fetch: { hash in
        return syncCoreRetryRequestIfNotFrozen(network.request(Api.functions.messages.getRecentStickers(flags: 0, hash: hash)), once: once, logTag: "ManagedRecentStickers", describe: { "messages.getRecentStickers" })
        |> mapToSignal { result -> Signal<[OrderedItemListEntry]?, NoError> in
            guard let result else {
                return .single(nil)
            }
            switch result {
                case .recentStickersNotModified:
                    return .single(nil)
                case let .recentStickers(recentStickersData):
                    let stickers = recentStickersData.stickers
                    var items: [OrderedItemListEntry] = []
                    for sticker in stickers {
                        if let file = telegramMediaFileFromApiDocument(sticker, altDocuments: []), let id = file.id {
                            if let entry = CodableEntry(RecentMediaItem(file)) {
                                items.append(OrderedItemListEntry(id: RecentMediaItemId(id).rawValue, contents: entry))
                            }
                        }
                    }
                    return .single(items)
            }
        }
    })
}

/// `once`: the outbox's `.sync` on the core path (M6b, A3), the request sent once (a definite answer ends it).
func managedRecentGifs(postbox: Postbox, network: Network, forceFetch: Bool = false, once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    return managedRecentMedia(postbox: postbox, network: network, collectionId: Namespaces.OrderedItemList.CloudRecentGifs, extractItemId: { RecentMediaItemId($0).mediaId.id }, reverseHashOrder: false, forceFetch: forceFetch, fetch: { hash in
        return syncCoreRetryRequestIfNotFrozen(network.request(Api.functions.messages.getSavedGifs(hash: hash)), once: once, logTag: "ManagedRecentStickers", describe: { "messages.getSavedGifs" })
            |> mapToSignal { result -> Signal<[OrderedItemListEntry]?, NoError> in
                guard let result else {
                    return .single(nil)
                }
                switch result {
                    case .savedGifsNotModified:
                        return .single(nil)
                    case let .savedGifs(savedGifsData):
                        let gifs = savedGifsData.gifs
                        var items: [OrderedItemListEntry] = []
                        for gif in gifs {
                            if let file = telegramMediaFileFromApiDocument(gif, altDocuments: []), let id = file.id {
                                if let entry = CodableEntry(RecentMediaItem(file)) {
                                    items.append(OrderedItemListEntry(id: RecentMediaItemId(id).rawValue, contents: entry))
                                }
                            }
                        }
                        return .single(items)
                }
        }
    })
}

/// `once`: the outbox's `.sync` on the core path (M6b, A3), the request sent once (a definite answer ends it).
func managedSavedStickers(postbox: Postbox, network: Network, forceFetch: Bool = false, once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    return managedRecentMedia(postbox: postbox, network: network, collectionId: Namespaces.OrderedItemList.CloudSavedStickers, extractItemId: { RecentMediaItemId($0).mediaId.id }, reverseHashOrder: true, forceFetch: forceFetch, fetch: { hash in
        return syncCoreRetryRequestIfNotFrozen(network.request(Api.functions.messages.getFavedStickers(hash: hash)), once: once, logTag: "ManagedRecentStickers", describe: { "messages.getFavedStickers" })
            |> mapToSignal { result -> Signal<[OrderedItemListEntry]?, NoError> in
                guard let result else {
                    return .single(nil)
                }
                switch result {
                    case .favedStickersNotModified:
                        return .single(nil)
                    case let .favedStickers(favedStickersData):
                        let (packs, stickers) = (favedStickersData.packs, favedStickersData.stickers)
                        var fileStringRepresentations: [MediaId: [String]] = [:]
                        for pack in packs {
                            switch pack {
                                case let .stickerPack(stickerPackData):
                                    let (text, fileIds) = (stickerPackData.emoticon, stickerPackData.documents)
                                    for fileId in fileIds {
                                        let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)
                                        if fileStringRepresentations[mediaId] == nil {
                                            fileStringRepresentations[mediaId] = [text]
                                        } else {
                                            fileStringRepresentations[mediaId]!.append(text)
                                        }
                                    }
                            }
                        }
                        
                        var items: [OrderedItemListEntry] = []
                        for sticker in stickers {
                            if let file = telegramMediaFileFromApiDocument(sticker, altDocuments: []), let id = file.id {
                                var stringRepresentations: [String] = []
                                if let representations = fileStringRepresentations[id] {
                                    stringRepresentations = representations
                                }
                                if let entry = CodableEntry(SavedStickerItem(file: file, stringRepresentations: stringRepresentations)) {
                                    items.append(OrderedItemListEntry(id: RecentMediaItemId(id).rawValue, contents: entry))
                                }
                            }
                        }
                        return .single(items)
                }
        }
    })
}


// MARK: - The pull syncs' ordered lists (launch sync time, Part 4b)

/// A pull sync's ordered list: its collection, how an item's id enters the list's hash, the request for a hash and the
/// answer's items (nil: not modified). The old path's loop (`managedOrderedList`) and the refresh machine's single pass
/// (`synchronizeOrderedListOnce`) share it.
private struct OrderedListSource<T> {
    let collectionId: Int32
    let extractItemId: (MemoryBuffer) -> Int64?
    let request: (Int64) -> Signal<T, MTRpcError>
    let items: (T) -> Signal<[OrderedItemListEntry]?, NoError>
}

private let recentMediaItemHashId: (MemoryBuffer) -> Int64? = { rawId in
    return RecentMediaItemId(rawId).mediaId.id
}

/// A built-in and the star reaction enter a reaction list's hash as 0.
private let reactionItemHashId: (MemoryBuffer) -> Int64? = { rawId in
    switch RecentReactionItemId(rawId).id {
    case .builtin:
        return 0
    case let .custom(fileId):
        return fileId.id
    case .stars:
        return 0
    }
}

/// The old path's loop over a source, as each list's loop was: one pass of `managedRecentMedia` (the request retried by
/// `retryRequestIfNotFrozen`; the ids hash, or 0 where the list always asked with 0), then `period` seconds.
private func managedOrderedList<T>(postbox: Postbox, network: Network, source: OrderedListSource<T>, asksWithHashZero: Bool, period: Double) -> Signal<Void, NoError> {
    let poll = managedRecentMedia(postbox: postbox, network: network, collectionId: source.collectionId, extractItemId: source.extractItemId, reverseHashOrder: false, forceFetch: false, fetch: { hash in
        return source.request(asksWithHashZero ? 0 : hash)
        |> retryRequestIfNotFrozen
        |> mapToSignal { result -> Signal<[OrderedItemListEntry]?, NoError> in
            guard let result else {
                return .single(nil)
            }
            return source.items(result)
        }
    })
    return (poll |> then(.complete() |> suspendAwareDelay(period, queue: Queue.concurrentDefaultQueue()))) |> restart
}

/// One refresh of a source: the request once (the ids hash when `sendsHash`, else 0), the answer's items stored as the
/// old loop stores them, then the outcome; an error stores nothing.
private func synchronizeOrderedListSourceOnce<T>(postbox: Postbox, source: OrderedListSource<T>, sendsHash: Bool) -> Signal<RefreshOutcome, NoError> {
    return postbox.transaction { transaction -> Int64 in
        return sendsHash ? hashForIds(transaction.getOrderedListItemIds(collectionId: source.collectionId).compactMap(source.extractItemId)) : 0
    }
    |> mapToSignal { hash -> Signal<RefreshAnswer<T>, NoError> in
        return refreshAnswer(source.request(hash))
    }
    |> mapToSignal { answer -> Signal<RefreshOutcome, NoError> in
        switch answer {
        case let .error(error):
            return .single(refreshOutcome(failure: error))
        case let .value(value):
            return source.items(value)
            |> mapToSignal { items -> Signal<RefreshOutcome, NoError> in
                guard let items else {
                    return .single(.answered(nextMillis: nil))
                }
                return postbox.transaction { transaction -> RefreshOutcome in
                    transaction.replaceOrderedItemListItems(collectionId: source.collectionId, items: uniqueOrderedListItems(items))
                    return .answered(nextMillis: nil)
                }
            }
        }
    }
}

private func stickerListItems(_ result: Api.messages.Stickers) -> Signal<[OrderedItemListEntry]?, NoError> {
    switch result {
    case .stickersNotModified:
        return .single(nil)
    case let .stickers(stickersData):
        var items: [OrderedItemListEntry] = []
        for sticker in stickersData.stickers {
            if let file = telegramMediaFileFromApiDocument(sticker, altDocuments: []), let id = file.id {
                if let entry = CodableEntry(RecentMediaItem(file)) {
                    items.append(OrderedItemListEntry(id: RecentMediaItemId(id).rawValue, contents: entry))
                }
            }
        }
        return .single(items)
    }
}

private func stickerListSource(network: Network, collectionId: Int32, emoticon: String) -> OrderedListSource<Api.messages.Stickers> {
    return OrderedListSource(collectionId: collectionId, extractItemId: recentMediaItemHashId, request: { hash in
        return network.request(Api.functions.messages.getStickers(emoticon: emoticon, hash: hash))
    }, items: stickerListItems)
}

private func emojiStatusListSource(postbox: Postbox, network: Network, collectionId: Int32, request: @escaping (Int64) -> Signal<Api.account.EmojiStatuses, MTRpcError>) -> OrderedListSource<Api.account.EmojiStatuses> {
    return OrderedListSource(collectionId: collectionId, extractItemId: recentMediaItemHashId, request: request, items: { result in
        switch result {
        case .emojiStatusesNotModified:
            return .single(nil)
        case let .emojiStatuses(emojiStatusesData):
            let parsedStatuses = emojiStatusesData.statuses.compactMap(PeerEmojiStatus.init(apiStatus:))
            return _internal_resolveInlineStickers(postbox: postbox, network: network, fileIds: parsedStatuses.compactMap(\.emojiFileId))
            |> map { files -> [OrderedItemListEntry]? in
                var items: [OrderedItemListEntry] = []
                for status in parsedStatuses {
                    guard let fileId = status.emojiFileId, let file = files[fileId] else {
                        continue
                    }
                    if let entry = CodableEntry(RecentMediaItem(file)) {
                        items.append(OrderedItemListEntry(id: RecentMediaItemId(file.fileId).rawValue, contents: entry))
                    }
                }
                return items
            }
        }
    })
}

private func uniqueStarGiftListSource(accountPeerId: PeerId, postbox: Postbox, network: Network) -> OrderedListSource<Api.account.EmojiStatuses> {
    return OrderedListSource(collectionId: Namespaces.OrderedItemList.CloudUniqueStarGifts, extractItemId: { RecentStarGiftItemId($0).id }, request: { hash in
        return network.request(Api.functions.account.getCollectibleEmojiStatuses(hash: hash))
    }, items: { result in
        switch result {
        case .emojiStatusesNotModified:
            return .single(nil)
        case let .emojiStatuses(emojiStatusesData):
            let parsedStatuses = emojiStatusesData.statuses.compactMap(PeerEmojiStatus.init(apiStatus:))
            return _internal_resolveInlineStickers(postbox: postbox, network: network, fileIds: parsedStatuses.flatMap(\.associatedFileIds))
            |> map { files -> [OrderedItemListEntry]? in
                var items: [OrderedItemListEntry] = []
                for status in parsedStatuses {
                    switch status.content {
                    case let .starGift(id, fileId, title, slug, patternFileId, innerColor, outerColor, patternColor, textColor):
                        let slugComponents = slug.components(separatedBy: "-")
                        if let file = files[fileId], let patternFile = files[patternFileId], let numberString = slugComponents.last, let number = Int32(numberString) {
                            let gift = StarGift.UniqueGift(
                                id: id,
                                giftId: 0,
                                title: title,
                                number: number,
                                slug: slug,
                                owner: .peerId(accountPeerId),
                                attributes: [
                                    .model(name: "", file: file, rarity: .rare, crafted: true),
                                    .pattern(name: "", file: patternFile, rarity: .rare),
                                    .backdrop(name: "", id: 0, innerColor: innerColor, outerColor: outerColor, patternColor: patternColor, textColor: textColor, rarity: .rare)
                                ],
                                availability: StarGift.UniqueGift.Availability(issued: 0, total: 0),
                                giftAddress: nil,
                                resellAmounts: nil,
                                resellForTonOnly: false,
                                releasedBy: nil,
                                valueAmount: nil,
                                valueCurrency: nil,
                                valueUsdAmount: nil,
                                flags: [],
                                themePeerId: nil,
                                peerColor: nil,
                                hostPeerId: nil,
                                minOfferStars: nil,
                                craftChancePermille: nil
                            )
                            if let entry = CodableEntry(RecentStarGiftItem(gift)) {
                                items.append(OrderedItemListEntry(id: RecentStarGiftItemId(id).rawValue, contents: entry))
                            }
                        }
                    default:
                        break
                    }
                }
                return items
            }
        }
    })
}

private func emojiListSource(postbox: Postbox, network: Network, collectionId: Int32, request: @escaping (Int64) -> Signal<Api.EmojiList, MTRpcError>) -> OrderedListSource<Api.EmojiList> {
    return OrderedListSource(collectionId: collectionId, extractItemId: recentMediaItemHashId, request: request, items: { result in
        switch result {
        case .emojiListNotModified:
            return .single(nil)
        case let .emojiList(emojiListData):
            let documentIds = emojiListData.documentId
            return _internal_resolveInlineStickers(postbox: postbox, network: network, fileIds: documentIds)
            |> map { files -> [OrderedItemListEntry]? in
                var items: [OrderedItemListEntry] = []
                for fileId in documentIds {
                    guard let file = files[fileId] else {
                        continue
                    }
                    if let entry = CodableEntry(RecentMediaItem(file)) {
                        items.append(OrderedItemListEntry(id: RecentMediaItemId(file.fileId).rawValue, contents: entry))
                    }
                }
                return items
            }
        }
    })
}

private func reactionListSource(postbox: Postbox, network: Network, collectionId: Int32, request: @escaping (Int64) -> Signal<Api.messages.Reactions, MTRpcError>) -> OrderedListSource<Api.messages.Reactions> {
    return OrderedListSource(collectionId: collectionId, extractItemId: reactionItemHashId, request: request, items: { result in
        switch result {
        case .reactionsNotModified:
            return .single(nil)
        case let .reactions(reactionsData):
            let parsedReactions = reactionsData.reactions.compactMap(MessageReaction.Reaction.init(apiReaction:))
            return _internal_resolveInlineStickers(postbox: postbox, network: network, fileIds: parsedReactions.compactMap { reaction -> Int64? in
                switch reaction {
                case .builtin:
                    return nil
                case let .custom(fileId):
                    return fileId
                case .stars:
                    return nil
                }
            })
            |> map { files -> [OrderedItemListEntry]? in
                var items: [OrderedItemListEntry] = []
                for reaction in parsedReactions {
                    let item: RecentReactionItem
                    switch reaction {
                    case let .builtin(value):
                        item = RecentReactionItem(.builtin(value))
                    case let .custom(fileId):
                        guard let file = files[fileId] else {
                            continue
                        }
                        item = RecentReactionItem(.custom(TelegramMediaFile.Accessor(file)))
                    case .stars:
                        item = RecentReactionItem(.stars)
                    }
                    if let entry = CodableEntry(item) {
                        items.append(OrderedItemListEntry(id: item.id.rawValue, contents: entry))
                    }
                }
                return items
            }
        }
    })
}

/// The ordered lists the refresh machine refreshes on the core path (launch sync time, Part 4b).
enum RefreshOrderedList: CaseIterable {
    case greetingStickers
    case premiumStickers
    case allPremiumStickers
    case recentStatusEmoji
    case featuredStatusEmoji
    case featuredChannelStatusEmoji
    case uniqueStarGifts
    case profilePhotoEmoji
    case groupPhotoEmoji
    case backgroundIconEmoji
    case disabledChannelStatusEmoji
    case recentReactions
    case topReactions
    case defaultTagReactions
}

/// One refresh of an ordered list on the refresh machine: one request (the ids hash when `sendsHash`), no retry.
func synchronizeOrderedListOnce(postbox: Postbox, network: Network, accountPeerId: PeerId, list: RefreshOrderedList, sendsHash: Bool) -> Signal<RefreshOutcome, NoError> {
    switch list {
    case .greetingStickers:
        return synchronizeOrderedListSourceOnce(postbox: postbox, source: stickerListSource(network: network, collectionId: Namespaces.OrderedItemList.CloudGreetingStickers, emoticon: "👋⭐️"), sendsHash: sendsHash)
    case .premiumStickers:
        return synchronizeOrderedListSourceOnce(postbox: postbox, source: stickerListSource(network: network, collectionId: Namespaces.OrderedItemList.CloudPremiumStickers, emoticon: "⭐️⭐️"), sendsHash: sendsHash)
    case .allPremiumStickers:
        return synchronizeOrderedListSourceOnce(postbox: postbox, source: stickerListSource(network: network, collectionId: Namespaces.OrderedItemList.CloudAllPremiumStickers, emoticon: "📂⭐️"), sendsHash: sendsHash)
    case .recentStatusEmoji:
        return synchronizeOrderedListSourceOnce(postbox: postbox, source: recentStatusEmojiSource(postbox: postbox, network: network), sendsHash: sendsHash)
    case .featuredStatusEmoji:
        return synchronizeOrderedListSourceOnce(postbox: postbox, source: featuredStatusEmojiSource(postbox: postbox, network: network), sendsHash: sendsHash)
    case .featuredChannelStatusEmoji:
        return synchronizeOrderedListSourceOnce(postbox: postbox, source: featuredChannelStatusEmojiSource(postbox: postbox, network: network), sendsHash: sendsHash)
    case .uniqueStarGifts:
        return synchronizeOrderedListSourceOnce(postbox: postbox, source: uniqueStarGiftListSource(accountPeerId: accountPeerId, postbox: postbox, network: network), sendsHash: sendsHash)
    case .profilePhotoEmoji:
        return synchronizeOrderedListSourceOnce(postbox: postbox, source: profilePhotoEmojiSource(postbox: postbox, network: network), sendsHash: sendsHash)
    case .groupPhotoEmoji:
        return synchronizeOrderedListSourceOnce(postbox: postbox, source: groupPhotoEmojiSource(postbox: postbox, network: network), sendsHash: sendsHash)
    case .backgroundIconEmoji:
        return synchronizeOrderedListSourceOnce(postbox: postbox, source: backgroundIconEmojiSource(postbox: postbox, network: network), sendsHash: sendsHash)
    case .disabledChannelStatusEmoji:
        return synchronizeOrderedListSourceOnce(postbox: postbox, source: disabledChannelStatusEmojiSource(postbox: postbox, network: network), sendsHash: sendsHash)
    case .recentReactions:
        return synchronizeOrderedListSourceOnce(postbox: postbox, source: recentReactionsSource(postbox: postbox, network: network), sendsHash: sendsHash)
    case .topReactions:
        return synchronizeOrderedListSourceOnce(postbox: postbox, source: topReactionsSource(postbox: postbox, network: network), sendsHash: sendsHash)
    case .defaultTagReactions:
        return synchronizeOrderedListSourceOnce(postbox: postbox, source: defaultTagReactionsSource(postbox: postbox, network: network), sendsHash: sendsHash)
    }
}

private func recentStatusEmojiSource(postbox: Postbox, network: Network) -> OrderedListSource<Api.account.EmojiStatuses> {
    return emojiStatusListSource(postbox: postbox, network: network, collectionId: Namespaces.OrderedItemList.CloudRecentStatusEmoji, request: { hash in
        return network.request(Api.functions.account.getRecentEmojiStatuses(hash: hash))
    })
}

private func featuredStatusEmojiSource(postbox: Postbox, network: Network) -> OrderedListSource<Api.account.EmojiStatuses> {
    return emojiStatusListSource(postbox: postbox, network: network, collectionId: Namespaces.OrderedItemList.CloudFeaturedStatusEmoji, request: { hash in
        return network.request(Api.functions.account.getDefaultEmojiStatuses(hash: hash))
    })
}

private func featuredChannelStatusEmojiSource(postbox: Postbox, network: Network) -> OrderedListSource<Api.account.EmojiStatuses> {
    return emojiStatusListSource(postbox: postbox, network: network, collectionId: Namespaces.OrderedItemList.CloudFeaturedChannelStatusEmoji, request: { hash in
        return network.request(Api.functions.account.getChannelDefaultEmojiStatuses(hash: hash))
    })
}

private func profilePhotoEmojiSource(postbox: Postbox, network: Network) -> OrderedListSource<Api.EmojiList> {
    return emojiListSource(postbox: postbox, network: network, collectionId: Namespaces.OrderedItemList.CloudFeaturedProfilePhotoEmoji, request: { hash in
        return network.request(Api.functions.account.getDefaultProfilePhotoEmojis(hash: hash))
    })
}

private func groupPhotoEmojiSource(postbox: Postbox, network: Network) -> OrderedListSource<Api.EmojiList> {
    return emojiListSource(postbox: postbox, network: network, collectionId: Namespaces.OrderedItemList.CloudFeaturedGroupPhotoEmoji, request: { hash in
        return network.request(Api.functions.account.getDefaultGroupPhotoEmojis(hash: hash))
    })
}

private func backgroundIconEmojiSource(postbox: Postbox, network: Network) -> OrderedListSource<Api.EmojiList> {
    return emojiListSource(postbox: postbox, network: network, collectionId: Namespaces.OrderedItemList.CloudFeaturedBackgroundIconEmoji, request: { hash in
        return network.request(Api.functions.account.getDefaultBackgroundEmojis(hash: hash))
    })
}

private func disabledChannelStatusEmojiSource(postbox: Postbox, network: Network) -> OrderedListSource<Api.EmojiList> {
    return emojiListSource(postbox: postbox, network: network, collectionId: Namespaces.OrderedItemList.CloudDisabledChannelStatusEmoji, request: { hash in
        return network.request(Api.functions.account.getChannelRestrictedStatusEmojis(hash: hash))
    })
}

private func recentReactionsSource(postbox: Postbox, network: Network) -> OrderedListSource<Api.messages.Reactions> {
    return reactionListSource(postbox: postbox, network: network, collectionId: Namespaces.OrderedItemList.CloudRecentReactions, request: { hash in
        return network.request(Api.functions.messages.getRecentReactions(limit: 100, hash: hash))
    })
}

private func topReactionsSource(postbox: Postbox, network: Network) -> OrderedListSource<Api.messages.Reactions> {
    return reactionListSource(postbox: postbox, network: network, collectionId: Namespaces.OrderedItemList.CloudTopReactions, request: { hash in
        return network.request(Api.functions.messages.getTopReactions(limit: 32, hash: hash))
    })
}

private func defaultTagReactionsSource(postbox: Postbox, network: Network) -> OrderedListSource<Api.messages.Reactions> {
    return reactionListSource(postbox: postbox, network: network, collectionId: Namespaces.OrderedItemList.CloudDefaultTagReactions, request: { hash in
        return network.request(Api.functions.messages.getDefaultTagReactions(hash: hash))
    })
}

// The old path's loops: today's requests, hashes, retries and periods.

func managedGreetingStickers(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    return managedOrderedList(postbox: postbox, network: network, source: stickerListSource(network: network, collectionId: Namespaces.OrderedItemList.CloudGreetingStickers, emoticon: "👋⭐️"), asksWithHashZero: true, period: 3.0 * 60.0 * 60.0)
}

func managedPremiumStickers(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    return managedOrderedList(postbox: postbox, network: network, source: stickerListSource(network: network, collectionId: Namespaces.OrderedItemList.CloudPremiumStickers, emoticon: "⭐️⭐️"), asksWithHashZero: true, period: 3.0 * 60.0 * 60.0)
}

func managedAllPremiumStickers(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    return managedOrderedList(postbox: postbox, network: network, source: stickerListSource(network: network, collectionId: Namespaces.OrderedItemList.CloudAllPremiumStickers, emoticon: "📂⭐️"), asksWithHashZero: true, period: 3.0 * 60.0 * 60.0)
}

func managedRecentStatusEmoji(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    return managedOrderedList(postbox: postbox, network: network, source: recentStatusEmojiSource(postbox: postbox, network: network), asksWithHashZero: false, period: 3.0 * 60.0 * 60.0)
}

func managedFeaturedStatusEmoji(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    return managedOrderedList(postbox: postbox, network: network, source: featuredStatusEmojiSource(postbox: postbox, network: network), asksWithHashZero: false, period: 3.0 * 60.0 * 60.0)
}

func managedFeaturedChannelStatusEmoji(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    return managedOrderedList(postbox: postbox, network: network, source: featuredChannelStatusEmojiSource(postbox: postbox, network: network), asksWithHashZero: false, period: 3.0 * 60.0 * 60.0)
}

func managedUniqueStarGifts(accountPeerId: PeerId, postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    return managedOrderedList(postbox: postbox, network: network, source: uniqueStarGiftListSource(accountPeerId: accountPeerId, postbox: postbox, network: network), asksWithHashZero: false, period: 1.0 * 60.0 * 60.0)
}

func managedProfilePhotoEmoji(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    return managedOrderedList(postbox: postbox, network: network, source: profilePhotoEmojiSource(postbox: postbox, network: network), asksWithHashZero: false, period: 3.0 * 60.0 * 60.0)
}

func managedGroupPhotoEmoji(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    return managedOrderedList(postbox: postbox, network: network, source: groupPhotoEmojiSource(postbox: postbox, network: network), asksWithHashZero: false, period: 3.0 * 60.0 * 60.0)
}

func managedBackgroundIconEmoji(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    return managedOrderedList(postbox: postbox, network: network, source: backgroundIconEmojiSource(postbox: postbox, network: network), asksWithHashZero: false, period: 3.0 * 60.0 * 60.0)
}

func managedDisabledChannelStatusIconEmoji(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    return managedOrderedList(postbox: postbox, network: network, source: disabledChannelStatusEmojiSource(postbox: postbox, network: network), asksWithHashZero: false, period: 3.0 * 60.0 * 60.0)
}

func managedRecentReactions(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    return managedOrderedList(postbox: postbox, network: network, source: recentReactionsSource(postbox: postbox, network: network), asksWithHashZero: false, period: 3.0 * 60.0 * 60.0)
}

func managedTopReactions(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    return managedOrderedList(postbox: postbox, network: network, source: topReactionsSource(postbox: postbox, network: network), asksWithHashZero: false, period: 3.0 * 60.0 * 60.0)
}

func managedDefaultTagReactions(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    return managedOrderedList(postbox: postbox, network: network, source: defaultTagReactionsSource(postbox: postbox, network: network), asksWithHashZero: false, period: 3.0 * 60.0 * 60.0)
}
