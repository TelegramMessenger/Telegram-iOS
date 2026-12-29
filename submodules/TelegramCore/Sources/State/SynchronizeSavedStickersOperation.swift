import Foundation
import Postbox
internal import TelegramApi
import SwiftSignalKit


func addSynchronizeSavedStickersOperation(transaction: Transaction, operation: SynchronizeSavedStickersOperationContent) {
    let tag: PeerOperationLogTag = OperationLogTags.SynchronizeSavedStickers
    let peerId = PeerId(0)
    
    var topOperation: (SynchronizeSavedStickersOperation, Int32)?
    transaction.operationLogEnumerateEntries(peerId: peerId, tag: tag, { entry in
        if let operation = entry.contents as? SynchronizeSavedStickersOperation {
            topOperation = (operation, entry.tagLocalIndex)
        }
        return false
    })
    
    if let (topOperation, topLocalIndex) = topOperation, case .sync = topOperation.content {
        let _ = transaction.operationLogRemoveEntry(peerId: peerId, tag: tag, tagLocalIndex: topLocalIndex)
    }
    
    transaction.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeSavedStickersOperation(content: operation))
    transaction.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeSavedStickersOperation(content: .sync))
}

public enum AddSavedStickerError {
    case generic
    case notFound
}

public func getIsStickerSaved(transaction: Transaction, fileId: MediaId) -> Bool {
    if let _ = transaction.getOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudSavedStickers, itemId: RecentMediaItemId(fileId).rawValue) {
        return true
    } else{
        return false
    }
}

public func addSavedSticker(postbox: Postbox, network: Network, file: TelegramMediaFile, limit: Int = 5) -> Signal<Void, AddSavedStickerError> {
    return addSavedSticker(postbox: postbox, network: network, file: file, limit: limit, locallyApplied: nil)
}

func addSavedStickerWithResult(postbox: Postbox, network: Network, file: TelegramMediaFile, limit: Int = 5) -> Signal<Bool, AddSavedStickerError> {
    return Signal { subscriber in
        let locallyApplied = Atomic<Bool>(value: false)
        return addSavedSticker(postbox: postbox, network: network, file: file, limit: limit, locallyApplied: { applied in
            let _ = locallyApplied.swap(applied)
        }).start(error: { error in
            subscriber.putError(error)
        }, completed: {
            subscriber.putNext(locallyApplied.with { $0 })
            subscriber.putCompletion()
        })
    }
}

private func addSavedSticker(postbox: Postbox, network: Network, file: TelegramMediaFile, limit: Int, locallyApplied: ((Bool) -> Void)?) -> Signal<Void, AddSavedStickerError> {
    return postbox.transaction { transaction -> Signal<Void, AddSavedStickerError> in
        for attribute in file.attributes {
            if case let .Sticker(_, maybePackReference, _) = attribute {
                if let packReference = maybePackReference {
                    var fetchReference: StickerPackReference?
                    switch packReference {
                    case .name:
                        fetchReference = packReference
                    case let .id(id, _):
                        let items = transaction.getItemCollectionItems(collectionId: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: id))
                        var found = false
                    inner: for item in items {
                        if let stickerItem = item as? StickerPackItem {
                            if stickerItem.file.fileId == file.fileId {
                                let stringRepresentations = stickerItem.getStringRepresentationsOfIndexKeys()
                                found = true
                                let applied = addSavedStickerWithResult(transaction: transaction, file: stickerItem.file._parse(), stringRepresentations: stringRepresentations)
                                locallyApplied?(applied)
                                break inner
                            }
                        }
                    }
                        if !found {
                            fetchReference = packReference
                        }
                    case .animatedEmoji, .animatedEmojiAnimations, .dice, .premiumGifts, .emojiGenericAnimations, .iconStatusEmoji, .iconChannelStatusEmoji, .iconTopicEmoji, .tonGifts:
                        break
                    }
                    if let fetchReference = fetchReference {
                        return network.request(Api.functions.messages.getStickerSet(stickerset: fetchReference.apiInputStickerSet, hash: 0))
                        |> mapError { _ -> AddSavedStickerError in
                            return .generic
                        }
                        |> mapToSignal { result -> Signal<Void, AddSavedStickerError> in
                            var stickerStringRepresentations: [String]?
                            switch result {
                            case .stickerSetNotModified:
                                break
                            case let .stickerSet(stickerSetData):
                                let packs = stickerSetData.packs
                                var stringRepresentationsByFile: [MediaId: [String]] = [:]
                                for pack in packs {
                                    switch pack {
                                    case let .stickerPack(stickerPackData):
                                        let (text, fileIds) = (stickerPackData.emoticon, stickerPackData.documents)
                                        for fileId in fileIds {
                                            let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)
                                            if stringRepresentationsByFile[mediaId] == nil {
                                                stringRepresentationsByFile[mediaId] = [text]
                                            } else {
                                                stringRepresentationsByFile[mediaId]!.append(text)
                                            }
                                        }
                                    }
                                }
                                stickerStringRepresentations = stringRepresentationsByFile[file.fileId]
                            }
                            if let stickerStringRepresentations = stickerStringRepresentations {
                                return postbox.transaction { transaction -> Void in
                                    let applied = addSavedStickerWithResult(transaction: transaction, file: file, stringRepresentations: stickerStringRepresentations)
                                    locallyApplied?(applied)
                                } |> mapError { _ -> AddSavedStickerError in }
                            } else {
                                return .fail(.notFound)
                            }
                        }
                    }
                    return .complete()
                } else {
                    return postbox.transaction { transaction -> Void in
                        let applied = addSavedStickerWithResult(transaction: transaction, file: file, stringRepresentations: [])
                        locallyApplied?(applied)
                    } |> mapError { _ -> AddSavedStickerError in }
                }
            }
        }
        return .complete()
    } |> mapError { _ -> AddSavedStickerError in } |> switchToLatest
}

public func addSavedSticker(transaction: Transaction, file: TelegramMediaFile, stringRepresentations: [String], limit: Int = 5) {
    let _ = addSavedStickerWithResult(transaction: transaction, file: file, stringRepresentations: stringRepresentations, limit: limit)
}

func addSavedStickerWithResult(transaction: Transaction, file: TelegramMediaFile, stringRepresentations: [String], limit: Int = 5, synchronize: Bool = true) -> Bool {
    var locallyApplied = false
    if let resource = file.resource as? CloudDocumentMediaResource {
        if let entry = CodableEntry(SavedStickerItem(file: file, stringRepresentations: stringRepresentations)) {
            transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudSavedStickers, item: OrderedItemListEntry(id: RecentMediaItemId(file.fileId).rawValue, contents: entry), removeTailIfCountExceeds: limit)
            locallyApplied = true
        }
        if synchronize {
            addSynchronizeSavedStickersOperation(transaction: transaction, operation: .add(id: resource.fileId, accessHash: resource.accessHash, fileReference: .standalone(media: file)))
        }
    }
    return locallyApplied
}

public func removeSavedSticker(transaction: Transaction, mediaId: MediaId) {
    if let entry = transaction.getOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudSavedStickers, itemId: RecentMediaItemId(mediaId).rawValue), let item = entry.contents.get(SavedStickerItem.self) {
        if let resource = item.file._parse().resource as? CloudDocumentMediaResource {
            transaction.removeOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudSavedStickers, itemId: entry.id)
            addSynchronizeSavedStickersOperation(transaction: transaction, operation: .remove(id: resource.fileId, accessHash: resource.accessHash))
        }
    }
}

public func removeSavedSticker(postbox: Postbox, mediaId: MediaId) -> Signal<Void, NoError> {
    return postbox.transaction { transaction in
        if let entry = transaction.getOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudSavedStickers, itemId: RecentMediaItemId(mediaId).rawValue), let item = entry.contents.get(SavedStickerItem.self) {
            if let resource = item.file._parse().resource as? CloudDocumentMediaResource {
                transaction.removeOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudSavedStickers, itemId: entry.id)
                addSynchronizeSavedStickersOperation(transaction: transaction, operation: .remove(id: resource.fileId, accessHash: resource.accessHash))
            }
        }
    }
    
}
