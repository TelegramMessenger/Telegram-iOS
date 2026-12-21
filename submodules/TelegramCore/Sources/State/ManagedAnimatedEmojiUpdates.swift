import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

func managedAnimatedEmojiUpdates(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    let poll = _internal_loadedStickerPack(postbox: postbox, network: network, reference: .animatedEmoji, forceActualized: true)
    |> mapToSignal { _ -> Signal<Void, NoError> in
        return .complete()
    }
    return (poll |> then(.complete() |> suspendAwareDelay(2.0 * 60.0 * 60.0, queue: Queue.concurrentDefaultQueue()))) |> restart
}

func managedAnimatedEmojiAnimationsUpdates(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    let poll = _internal_loadedStickerPack(postbox: postbox, network: network, reference: .animatedEmojiAnimations, forceActualized: true)
    |> mapToSignal { _ -> Signal<Void, NoError> in
        return .complete()
    }
    return (poll |> then(.complete() |> suspendAwareDelay(2.0 * 60.0 * 60.0, queue: Queue.concurrentDefaultQueue()))) |> restart
}

func managedGenericEmojiEffects(postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    let poll = _internal_loadedStickerPack(postbox: postbox, network: network, reference: .emojiGenericAnimations, forceActualized: true)
    |> mapToSignal { _ -> Signal<Void, NoError> in
        return .complete()
    }
    return (poll |> then(.complete() |> suspendAwareDelay(2.0 * 60.0 * 60.0, queue: Queue.concurrentDefaultQueue()))) |> restart
}


/// The sticker sets the refresh machine refreshes on the core path (launch sync time, Part 4b): the three the old path
/// polls every 2 h and the three icon packs it loads once per process.
enum RefreshStickerSet: CaseIterable {
    case animatedEmoji
    case animatedEmojiAnimations
    case genericEmojiEffects
    case iconStatusEmoji
    case iconChannelStatusEmoji
    case iconTopicEmoji

    var reference: StickerPackReference {
        switch self {
        case .animatedEmoji:
            return .animatedEmoji
        case .animatedEmojiAnimations:
            return .animatedEmojiAnimations
        case .genericEmojiEffects:
            return .emojiGenericAnimations
        case .iconStatusEmoji:
            return .iconStatusEmoji
        case .iconChannelStatusEmoji:
            return .iconChannelStatusEmoji
        case .iconTopicEmoji:
            return .iconTopicEmoji
        }
    }

    /// The cache key the set's own entry is written under (`cacheStickerPack(…, reference:)`).
    var cacheCollectionId: ItemCollectionId {
        switch self {
        case .animatedEmoji:
            return ItemCollectionId(namespace: Namespaces.ItemCollection.CloudAnimatedEmoji, id: 0)
        case .animatedEmojiAnimations:
            return ItemCollectionId(namespace: Namespaces.ItemCollection.CloudAnimatedEmojiAnimations, id: 0)
        case .genericEmojiEffects:
            return ItemCollectionId(namespace: Namespaces.ItemCollection.CloudEmojiGenericAnimations, id: 0)
        case .iconStatusEmoji:
            return ItemCollectionId(namespace: Namespaces.ItemCollection.CloudIconStatusEmoji, id: 0)
        case .iconChannelStatusEmoji:
            return ItemCollectionId(namespace: Namespaces.ItemCollection.CloudIconChannelStatusEmoji, id: 0)
        case .iconTopicEmoji:
            return ItemCollectionId(namespace: Namespaces.ItemCollection.CloudIconTopicEmoji, id: 0)
        }
    }
}

/// One refresh of a sticker set: `messages.getStickerSet`, with the hash of the set's own cache entry when `sendsHash`
/// (that entry's hash and content come from one answer; an entry whose hash and info disagree sends 0), then the outcome.
/// A full answer writes what `_internal_cachedStickerPack(forceRemote: true)` writes: an installed copy's items, the pack
/// by id and short name, and the set's own entry when its hash changed. Not modified and an error write nothing.
func synchronizeStickerSetOnce(postbox: Postbox, network: Network, set: RefreshStickerSet, sendsHash: Bool) -> Signal<RefreshOutcome, NoError> {
    let reference = set.reference
    return postbox.transaction { transaction -> Int32? in
        guard let cached = transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStickerPacks, key: CachedStickerPack.cacheKey(set.cacheCollectionId)))?.get(CachedStickerPack.self), let info = cached.info else {
            return nil
        }
        return cached.hash == info.hash ? cached.hash : nil
    }
    |> mapToSignal { previousHash -> Signal<RefreshOutcome, NoError> in
        return refreshAnswer(network.request(Api.functions.messages.getStickerSet(stickerset: reference.apiInputStickerSet, hash: sendsHash ? (previousHash ?? 0) : 0)))
        |> mapToSignal { answer -> Signal<RefreshOutcome, NoError> in
            switch answer {
            case let .error(error):
                return .single(refreshOutcome(failure: error))
            case let .value(result):
                guard let (info, items) = parsedRemoteStickerPack(result) else {
                    return .single(.answered(nextMillis: nil))
                }
                return postbox.transaction { transaction -> RefreshOutcome in
                    storeRemoteStickerPack(transaction: transaction, info: info, items: items)
                    if info.hash != previousHash {
                        cacheStickerPack(transaction: transaction, info: info, items: items, reference: reference)
                    }
                    return .answered(nextMillis: nil)
                }
            }
        }
    }
}
