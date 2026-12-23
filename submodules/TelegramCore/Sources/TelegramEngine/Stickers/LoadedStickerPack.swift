import Foundation
import Postbox
internal import TelegramApi
import SwiftSignalKit

extension StickerPackReference {
    init(_ stickerPackInfo: StickerPackCollectionInfo) {
        self = .id(id: stickerPackInfo.id.id, accessHash: stickerPackInfo.accessHash)
    }
    
    var apiInputStickerSet: Api.InputStickerSet {
        switch self {
        case let .id(id, accessHash):
            return .inputStickerSetID(.init(id: id, accessHash: accessHash))
        case let .name(name):
            return .inputStickerSetShortName(.init(shortName: name))
        case .animatedEmoji:
            return .inputStickerSetAnimatedEmoji
        case let .dice(emoji):
            return .inputStickerSetDice(.init(emoticon: emoji))
        case .animatedEmojiAnimations:
            return .inputStickerSetAnimatedEmojiAnimations
        case .premiumGifts:
            return .inputStickerSetPremiumGifts
        case .emojiGenericAnimations:
            return .inputStickerSetEmojiGenericAnimations
        case .iconStatusEmoji:
            return .inputStickerSetEmojiDefaultStatuses
        case .iconChannelStatusEmoji:
            return .inputStickerSetEmojiChannelDefaultStatuses
        case .iconTopicEmoji:
            return .inputStickerSetEmojiDefaultTopicIcons
        case .tonGifts:
            return .inputStickerSetTonGifts
        }
    }
}

public enum LoadedStickerPack {
    case fetching
    case none
    case result(info: StickerPackCollectionInfo.Accessor, items: [StickerPackItem], installed: Bool)
}

/// A `messages.getStickerSet` answer's pack: its info (namespaced by its kind) and items with their index keys; nil for
/// not modified.
func parsedRemoteStickerPack(_ result: Api.messages.StickerSet) -> (StickerPackCollectionInfo, [StickerPackItem])? {
    let info: StickerPackCollectionInfo
    var items: [StickerPackItem] = []
    switch result {
    case .stickerSetNotModified:
        return nil
    case let .stickerSet(stickerSetData):
        let (set, packs, keywords, documents) = (stickerSetData.set, stickerSetData.packs, stickerSetData.keywords, stickerSetData.documents)
        let namespace: ItemCollectionId.Namespace
        switch set {
            case let .stickerSet(stickerSetData):
                let flags = stickerSetData.flags
                if (flags & (1 << 3)) != 0 {
                    namespace = Namespaces.ItemCollection.CloudMaskPacks
                } else if (flags & (1 << 7)) != 0 {
                    namespace = Namespaces.ItemCollection.CloudEmojiPacks
                } else {
                    namespace = Namespaces.ItemCollection.CloudStickerPacks
                }
        }
        info = StickerPackCollectionInfo(apiSet: set, namespace: namespace)
        var indexKeysByFile: [MediaId: [MemoryBuffer]] = [:]
        for pack in packs {
            switch pack {
                case let .stickerPack(stickerPackData):
                    let (text, fileIds) = (stickerPackData.emoticon, stickerPackData.documents)
                    let key = ValueBoxKey(text).toMemoryBuffer()
                    for fileId in fileIds {
                        let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)
                        if indexKeysByFile[mediaId] == nil {
                            indexKeysByFile[mediaId] = [key]
                        } else {
                            indexKeysByFile[mediaId]!.append(key)
                        }
                    }
            }
        }
        for keyword in keywords {
            switch keyword {
            case let .stickerKeyword(stickerKeywordData):
                let (documentId, texts) = (stickerKeywordData.documentId, stickerKeywordData.keyword)
                for text in texts {
                    let key = ValueBoxKey(text).toMemoryBuffer()
                    let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: documentId)
                    if indexKeysByFile[mediaId] == nil {
                        indexKeysByFile[mediaId] = [key]
                    } else {
                        indexKeysByFile[mediaId]!.append(key)
                    }
                }
            }
        }
        
        for apiDocument in documents {
            if let file = telegramMediaFileFromApiDocument(apiDocument, altDocuments: []), let id = file.id {
                let fileIndexKeys: [MemoryBuffer]
                if let indexKeys = indexKeysByFile[id] {
                    fileIndexKeys = indexKeys
                } else {
                    fileIndexKeys = []
                }
                items.append(StickerPackItem(index: ItemCollectionItemIndex(index: Int32(items.count), id: id.id), file: file, indexKeys: fileIndexKeys))
            }
        }
    }
    
    return (info, items)
}

/// What a fetched pack writes: an installed copy's items, and the pack cached by id and short name.
func storeRemoteStickerPack(transaction: Transaction, info: StickerPackCollectionInfo, items: [StickerPackItem]) {
    if transaction.getItemCollectionInfo(collectionId: info.id) != nil {
        transaction.replaceItemCollectionItems(collectionId: info.id, items: items)
    }
    cacheStickerPack(transaction: transaction, info: info, items: items)
}

func updatedRemoteStickerPack(postbox: Postbox, network: Network, reference: StickerPackReference) -> Signal<(StickerPackCollectionInfo, [StickerPackItem])?, NoError> {
    return network.request(Api.functions.messages.getStickerSet(stickerset: reference.apiInputStickerSet, hash: 0))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.messages.StickerSet?, NoError> in
            return .single(nil)
        }
        |> mapToSignal { result -> Signal<(StickerPackCollectionInfo, [StickerPackItem])?, NoError> in
            guard let result = result else {
                return .single(nil)
            }
            guard let (info, items) = parsedRemoteStickerPack(result) else {
                return .complete()
            }
            return postbox.transaction { transaction -> (StickerPackCollectionInfo, [StickerPackItem])? in
                storeRemoteStickerPack(transaction: transaction, info: info, items: items)
                
                return (info, items)
            }
        }
}

func _internal_loadedStickerPack(postbox: Postbox, network: Network, reference: StickerPackReference, forceActualized: Bool, ignoreCache: Bool = false) -> Signal<LoadedStickerPack, NoError> {
    return _internal_cachedStickerPack(postbox: postbox, network: network, reference: reference, forceRemote: forceActualized)
    |> map { result -> LoadedStickerPack in
        switch result {
            case .none:
                return .none
            case .fetching:
                return .fetching
            case let .result(info, items, installed):
                return .result(info: info, items: items, installed: installed)
        }
    }
}

/// Emits exactly once: the first `.result`, or nil. A pack its owner deleted loads as `.none`
/// and an emoji can name no pack at all, so waiting for a `.result` alone never ends for them.
func _internal_customEmojiPack(file: TelegramMediaFile, loadPack: (StickerPackReference) -> Signal<LoadedStickerPack, NoError>) -> Signal<LoadedStickerPack?, NoError> {
    var packReference: StickerPackReference?
    for attribute in file.attributes {
        if case let .CustomEmoji(_, _, _, reference) = attribute {
            packReference = reference
            break
        }
    }
    guard let packReference else {
        return .single(nil)
    }
    return (loadPack(packReference)
    |> filter { pack in
        if case .fetching = pack {
            return false
        } else {
            return true
        }
    }
    |> map { pack -> LoadedStickerPack? in
        if case .result = pack {
            return pack
        } else {
            return nil
        }
    }
    |> then(.single(nil)))
    |> take(1)
}
