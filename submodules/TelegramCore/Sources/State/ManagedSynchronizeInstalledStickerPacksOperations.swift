import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

private final class ManagedSynchronizeInstalledStickerPacksOperationsHelper {
    var operationDisposables: [Int32: Disposable] = [:]
    
    func update(_ entries: [PeerMergedOperationLogEntry]) -> (disposeOperations: [Disposable], beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)]) {
        var disposeOperations: [Disposable] = []
        var beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)] = []
        
        var hasRunningOperationForPeerId = Set<PeerId>()
        var validMergedIndices = Set<Int32>()
        for entry in entries {
            if !hasRunningOperationForPeerId.contains(entry.peerId) {
                hasRunningOperationForPeerId.insert(entry.peerId)
                validMergedIndices.insert(entry.mergedIndex)
                
                if self.operationDisposables[entry.mergedIndex] == nil {
                    let disposable = MetaDisposable()
                    beginOperations.append((entry, disposable))
                    self.operationDisposables[entry.mergedIndex] = disposable
                }
            }
        }
        
        var removeMergedIndices: [Int32] = []
        for (mergedIndex, disposable) in self.operationDisposables {
            if !validMergedIndices.contains(mergedIndex) {
                removeMergedIndices.append(mergedIndex)
                disposeOperations.append(disposable)
            }
        }
        
        for mergedIndex in removeMergedIndices {
            self.operationDisposables.removeValue(forKey: mergedIndex)
        }
        
        return (disposeOperations, beginOperations)
    }
    
    func reset() -> [Disposable] {
        let disposables = Array(self.operationDisposables.values)
        self.operationDisposables.removeAll()
        return disposables
    }
}

private func withTakenOperation(postbox: Postbox, peerId: PeerId, tag: PeerOperationLogTag, tagLocalIndex: Int32, _ f: @escaping (Transaction, PeerMergedOperationLogEntry?) -> Signal<Void, NoError>) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Signal<Void, NoError> in
        var result: PeerMergedOperationLogEntry?
        transaction.operationLogUpdateEntry(peerId: peerId, tag: tag, tagLocalIndex: tagLocalIndex, { entry in
            if let entry = entry, let _ = entry.mergedIndex, entry.contents is SynchronizeInstalledStickerPacksOperation  {
                result = entry.mergedEntry!
                return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .none)
            } else {
                return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .none)
            }
        })
        
        return f(transaction, result)
        } |> switchToLatest
}

/// On the core path (the Lean sync core on) the entries go to the outbox's machine, the namespace's one slot merged
/// against the oldest queued base once the account is not updating (M6b); otherwise each runs here.
func managedSynchronizeInstalledStickerPacksOperations(postbox: Postbox, network: Network, stateManager: AccountStateManager, namespace: SynchronizeInstalledStickerPacksOperationNamespace) -> Signal<Void, NoError> {
    if stateManager.usesLeanSyncCore {
        let outboxTag: SyncCoreOutboxTag
        switch namespace {
        case .stickers:
            outboxTag = .installedStickers
        case .masks:
            outboxTag = .installedMasks
        case .emoji:
            outboxTag = .installedEmoji
        }
        return syncCoreOutboxLoop(postbox: postbox, stateManager: stateManager, tag: outboxTag, runner: SyncCoreOutboxRunner(pick: .oldest, run: { _, entries, _, attempt in
            guard let operation = entries.first?.contents as? SynchronizeInstalledStickerPacksOperation else {
                return .complete()
            }
            return stateManager.isUpdating
            |> filter { !$0 }
            |> take(1)
            |> mapToSignal { _ -> Signal<Void, NoError> in
                return postbox.transaction { transaction -> Signal<Void, NoError> in
                    return synchronizeInstalledStickerPacks(transaction: transaction, postbox: postbox, network: network, stateManager: stateManager, namespace: namespace, operation: operation, once: attempt)
                }
                |> switchToLatest
            }
        }))
    }
    return Signal { _ in
        let tag: PeerOperationLogTag
        switch namespace {
            case .stickers:
                tag = OperationLogTags.SynchronizeInstalledStickerPacks
            case .masks:
                tag = OperationLogTags.SynchronizeInstalledMasks
            case .emoji:
                tag = OperationLogTags.SynchronizeInstalledEmoji
        }
        
        let helper = Atomic<ManagedSynchronizeInstalledStickerPacksOperationsHelper>(value: ManagedSynchronizeInstalledStickerPacksOperationsHelper())
        
        let disposable = postbox.mergedOperationLogView(tag: tag, limit: 10).start(next: { view in
            let (disposeOperations, beginOperations) = helper.with { helper -> (disposeOperations: [Disposable], beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)]) in
                return helper.update(view.entries)
            }
            
            for disposable in disposeOperations {
                disposable.dispose()
            }
            
            for (entry, disposable) in beginOperations {
                let signal = withTakenOperation(postbox: postbox, peerId: entry.peerId, tag: tag, tagLocalIndex: entry.tagLocalIndex, { transaction, entry -> Signal<Void, NoError> in
                    if let entry = entry {
                        if let operation = entry.contents as? SynchronizeInstalledStickerPacksOperation {
                            return stateManager.isUpdating
                            |> filter { !$0 }
                            |> take(1)
                            |> mapToSignal { _ -> Signal<Void, NoError> in
                                return postbox.transaction { transaction -> Signal<Void, NoError> in
                                    return synchronizeInstalledStickerPacks(transaction: transaction, postbox: postbox, network: network, stateManager: stateManager, namespace: namespace, operation: operation)
                                }
                                |> switchToLatest
                            }
                        } else {
                            assertionFailure()
                        }
                    }
                    return .complete()
                })
                |> then(postbox.transaction { transaction -> Void in
                    let _ = transaction.operationLogRemoveEntry(peerId: entry.peerId, tag: tag, tagLocalIndex: entry.tagLocalIndex)
                })
                
                disposable.set((signal |> delay(0.0, queue: Queue.concurrentDefaultQueue())).start())
            }
        })
        
        return ActionDisposable {
            let disposables = helper.with { helper -> [Disposable] in
                return helper.reset()
            }
            for disposable in disposables {
                disposable.dispose()
            }
            disposable.dispose()
        }
    }
}

private func hashForStickerPackInfos(_ infos: [StickerPackCollectionInfo]) -> Int64 {
    var acc: UInt64 = 0
    
    for info in infos {
        combineInt64Hash(&acc, with: UInt64(bitPattern: Int64(info.hash)))
    }
    
    return finalizeInt64Hash(acc)
}

private enum SynchronizeInstalledStickerPacksError {
    case restart
    case done
    case frozen
}

/// A pack's info and items as the server has them; nil items when the request was definitely refused (a transient error
/// is asked again, O-6), so the caller keeps the stored items (M6's O-5: a failed fetch wrote an empty item list over
/// them).
private func fetchStickerPack(network: Network, info: StickerPackCollectionInfo, once: SyncCoreOutboxAttempt? = nil) -> Signal<(StickerPackCollectionInfo, [ItemCollectionItem]?), NoError> {
    return requestRetryingTransientErrors(network.request(Api.functions.messages.getStickerSet(stickerset: .inputStickerSetID(.init(id: info.id.id, accessHash: info.accessHash)), hash: 0)), once: once, logTag: "SynchronizeInstalledStickerPacks", describe: { "messages.getStickerSet" })
    |> map { result -> (StickerPackCollectionInfo, [ItemCollectionItem]?) in
        var items: [ItemCollectionItem] = []
        var updatedInfo = info
        switch result {
        case .stickerSetNotModified:
            break
        case let .stickerSet(stickerSetData):
            let (stickerSet, packs, keywords, documents) = (stickerSetData.set, stickerSetData.packs, stickerSetData.keywords, stickerSetData.documents)
            updatedInfo = StickerPackCollectionInfo(apiSet: stickerSet, namespace: info.id.namespace)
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
                    break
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
            break
        }
        return (updatedInfo, items)
    }
    |> `catch` { error -> Signal<(StickerPackCollectionInfo, [ItemCollectionItem]?), NoError> in
        Logger.shared.log("SynchronizeInstalledStickerPacks", "messages.getStickerSet \(info.id.id): \(error.errorCode) \(error.errorDescription ?? ""); the stored items are kept")
        return .single((info, nil))
    }
}

private func resolveStickerPacks(network: Network, remoteInfos: [ItemCollectionId: (StickerPackCollectionInfo, Bool)], localInfos: [ItemCollectionId: StickerPackCollectionInfo], once: SyncCoreOutboxAttempt? = nil) -> Signal<[ItemCollectionId: [ItemCollectionItem]], NoError> {
    var signals: [Signal<(ItemCollectionId, [ItemCollectionItem]?), NoError>] = []
    for (id, remoteInfoAndIsStale) in remoteInfos {
        let (remoteInfo, isStale) = remoteInfoAndIsStale
        let localInfo = localInfos[id]
        if localInfo == nil || localInfo!.hash != remoteInfo.hash || isStale {
            signals.append(fetchStickerPack(network: network, info: remoteInfo, once: once)
            |> map { (info, items) in
                return (info.id, items)
            })
        }
    }
    return combineLatest(signals)
        |> map { result -> [ItemCollectionId: [ItemCollectionItem]] in
            var dict: [ItemCollectionId: [ItemCollectionItem]] = [:]
            for (id, items) in result {
                // A pack whose fetch failed is left out: its stored items are kept (O-5).
                if let items = items {
                    dict[id] = items
                }
            }
            return dict
        }
}

private struct InstallRemoteStickerPacksResult {
    var ids: Set<ItemCollectionId>
    var archivedCount: Int
    
    init(ids: Set<ItemCollectionId>, archivedCount: Int) {
        self.ids = ids
        self.archivedCount = archivedCount
    }
}

private func installRemoteStickerPacks(postbox: Postbox, network: Network, namespace: SynchronizeInstalledStickerPacksOperationNamespace, infos: [StickerPackCollectionInfo], once: SyncCoreOutboxAttempt? = nil) -> Signal<InstallRemoteStickerPacksResult, NoError> {
    var signals: [Signal<InstallRemoteStickerPacksResult, NoError>] = []
    for info in infos {
        let install = requestRetryingTransientErrors(network.request(Api.functions.messages.installStickerSet(stickerset: .inputStickerSetID(.init(id: info.id.id, accessHash: info.accessHash)), archived: .boolFalse)), once: once, logTag: "SynchronizeInstalledStickerPacks", describe: { "messages.installStickerSet" })
        |> map { result -> InstallRemoteStickerPacksResult in
            switch result {
            case .stickerSetInstallResultSuccess:
                return InstallRemoteStickerPacksResult(ids: Set(), archivedCount: 0)
            case let .stickerSetInstallResultArchive(stickerSetInstallResultArchiveData):
                let archivedSets = stickerSetInstallResultArchiveData.sets
                var archivedIds = Set<ItemCollectionId>()
                for archivedSet in archivedSets {
                    switch archivedSet {
                    case let .stickerSetCovered(stickerSetCoveredData):
                        let set = stickerSetCoveredData.set
                        archivedIds.insert(StickerPackCollectionInfo(apiSet: set, namespace: info.id.namespace).id)
                    case let .stickerSetMultiCovered(stickerSetMultiCoveredData):
                        let set = stickerSetMultiCoveredData.set
                        archivedIds.insert(StickerPackCollectionInfo(apiSet: set, namespace: info.id.namespace).id)
                    case let .stickerSetFullCovered(stickerSetFullCoveredData):
                        let set = stickerSetFullCoveredData.set
                        archivedIds.insert(StickerPackCollectionInfo(apiSet: set, namespace: info.id.namespace).id)
                    case let .stickerSetNoCovered(stickerSetNoCoveredData):
                        let set = stickerSetNoCoveredData.set
                        archivedIds.insert(StickerPackCollectionInfo(apiSet: set, namespace: info.id.namespace).id)
                    }
                }
                return InstallRemoteStickerPacksResult(ids: archivedIds, archivedCount: archivedIds.count)
            }
        }
        |> mapToSignal { result -> Signal<InstallRemoteStickerPacksResult, MTRpcError> in
            // On the pending syncs' base at once (owner, 2026-11-04: "Store per answer (Recommended)"): the set is
            // installed, and the sets the server archived to make room are not.
            return postbox.transaction { transaction -> InstallRemoteStickerPacksResult in
                noteSynchronizeInstalledStickerPacksAnswer(transaction: transaction, namespace: namespace, .installed(info.id))
                if !result.ids.isEmpty {
                    noteSynchronizeInstalledStickerPacksAnswer(transaction: transaction, namespace: namespace, .removed(Array(result.ids)))
                }
                return result
            }
            |> castError(MTRpcError.self)
        }
        |> `catch` { _ -> Signal<InstallRemoteStickerPacksResult, NoError> in
            return .single(InstallRemoteStickerPacksResult(ids: Set(), archivedCount: 0))
        }
        signals.append(install)
    }
    return combineLatest(signals)
    |> map { results -> InstallRemoteStickerPacksResult in
        var result = InstallRemoteStickerPacksResult(ids: Set(), archivedCount: 0)
        for resultValue in results {
            result.ids.formUnion(resultValue.ids)
            result.archivedCount += resultValue.archivedCount
        }
        return result
    }
}

private func removeRemoteStickerPacks(postbox: Postbox, network: Network, namespace: SynchronizeInstalledStickerPacksOperationNamespace, infos: [StickerPackCollectionInfo], once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    if infos.count > 0 {
        if infos.count > 1 {
            return requestRetryingTransientErrors(network.request(Api.functions.messages.toggleStickerSets(flags: 1 << 0, stickersets: infos.map { .inputStickerSetID(.init(id: $0.id.id, accessHash: $0.accessHash)) })), once: once, logTag: "SynchronizeInstalledStickerPacks", describe: { "messages.toggleStickerSets" })
            |> mapToSignal { _ -> Signal<Void, MTRpcError> in
                // On the pending syncs' base at once (owner, 2026-11-04: "Store per answer (Recommended)").
                return postbox.transaction { transaction -> Void in
                    noteSynchronizeInstalledStickerPacksAnswer(transaction: transaction, namespace: namespace, .removed(infos.map { $0.id }))
                }
                |> castError(MTRpcError.self)
            }
            |> `catch` { _ -> Signal<Void, NoError> in
                return .single(Void())
            }
        } else if let info = infos.first {
            return requestRetryingTransientErrors(network.request(Api.functions.messages.uninstallStickerSet(stickerset: .inputStickerSetID(.init(id: info.id.id, accessHash: info.accessHash)))), once: once, logTag: "SynchronizeInstalledStickerPacks", describe: { "messages.uninstallStickerSet" })
            |> mapToSignal { _ -> Signal<Void, MTRpcError> in
                // On the pending syncs' base at once (owner, 2026-11-04: "Store per answer (Recommended)").
                return postbox.transaction { transaction -> Void in
                    noteSynchronizeInstalledStickerPacksAnswer(transaction: transaction, namespace: namespace, .removed(infos.map { $0.id }))
                }
                |> castError(MTRpcError.self)
            }
            |> `catch` { _ -> Signal<Void, NoError> in
                return .single(Void())
            }
        }
    }
    return .single(Void())
}

private func archiveRemoteStickerPacks(postbox: Postbox, network: Network, namespace: SynchronizeInstalledStickerPacksOperationNamespace, infos: [StickerPackCollectionInfo], once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    if infos.count > 0 {
        if infos.count > 1 {
            return requestRetryingTransientErrors(network.request(Api.functions.messages.toggleStickerSets(flags: 1 << 1, stickersets: infos.map { .inputStickerSetID(.init(id: $0.id.id, accessHash: $0.accessHash)) })), once: once, logTag: "SynchronizeInstalledStickerPacks", describe: { "messages.toggleStickerSets" })
            |> mapToSignal { _ -> Signal<Void, MTRpcError> in
                // On the pending syncs' base at once (owner, 2026-11-04: "Store per answer (Recommended)").
                return postbox.transaction { transaction -> Void in
                    noteSynchronizeInstalledStickerPacksAnswer(transaction: transaction, namespace: namespace, .removed(infos.map { $0.id }))
                }
                |> castError(MTRpcError.self)
            }
            |> `catch` { _ -> Signal<Void, NoError> in
                return .single(Void())
            }
        } else if let info = infos.first {
            return requestRetryingTransientErrors(network.request(Api.functions.messages.installStickerSet(stickerset: .inputStickerSetID(.init(id: info.id.id, accessHash: info.accessHash)), archived: .boolTrue)), once: once, logTag: "SynchronizeInstalledStickerPacks", describe: { "messages.installStickerSet" })
            |> mapToSignal { _ -> Signal<Void, MTRpcError> in
                // On the pending syncs' base at once (owner, 2026-11-04: "Store per answer (Recommended)").
                return postbox.transaction { transaction -> Void in
                    noteSynchronizeInstalledStickerPacksAnswer(transaction: transaction, namespace: namespace, .removed(infos.map { $0.id }))
                }
                |> castError(MTRpcError.self)
            }
            |> `catch` { _ -> Signal<Void, NoError> in
                return .single(Void())
            }
        }
    }
    return .single(Void())
}

private func reorderRemoteStickerPacks(postbox: Postbox, network: Network, namespace: SynchronizeInstalledStickerPacksOperationNamespace, ids: [ItemCollectionId], once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    var flags: Int32 = 0
    switch namespace {
        case .stickers:
            break
        case .masks:
            flags |= (1 << 0)
        case .emoji:
            flags |= (1 << 1)
    }
    return requestRetryingTransientErrors(network.request(Api.functions.messages.reorderStickerSets(flags: flags, order: ids.map { $0.id })), once: once, logTag: "SynchronizeInstalledStickerPacks", describe: { "messages.reorderStickerSets" })
        |> mapToSignal { result -> Signal<Api.Bool, MTRpcError> in
            // On the pending syncs' base at once (owner, 2026-11-04: "Store per answer (Recommended)").
            return postbox.transaction { transaction -> Api.Bool in
                noteSynchronizeInstalledStickerPacksAnswer(transaction: transaction, namespace: namespace, .reordered(ids))
                return result
            }
            |> castError(MTRpcError.self)
        }
        |> `catch` { _ -> Signal<Api.Bool, NoError> in
            return .single(.boolFalse)
        }
        |> mapToSignal { _ -> Signal<Void, NoError> in
            return .complete()
        }
}

private func synchronizeInstalledStickerPacks(transaction: Transaction, postbox: Postbox, network: Network, stateManager: AccountStateManager, namespace: SynchronizeInstalledStickerPacksOperationNamespace, operation: SynchronizeInstalledStickerPacksOperation, once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    let collectionNamespace: ItemCollectionId.Namespace
    switch namespace {
    case .stickers:
        collectionNamespace = Namespaces.ItemCollection.CloudStickerPacks
    case .masks:
        collectionNamespace = Namespaces.ItemCollection.CloudMaskPacks
    case .emoji:
        collectionNamespace = Namespaces.ItemCollection.CloudEmojiPacks
    }
    
    let localCollectionInfos = transaction.getItemCollectionsInfos(namespace: collectionNamespace).map { $0.1 as! StickerPackCollectionInfo }
    let localStateCollectionOrder = localCollectionInfos.map({ $0.id })
    let localPreviousStateCollectionOrder = operation.previousPacks
    
    if localStateCollectionOrder == localPreviousStateCollectionOrder {
        return continueSynchronizeInstalledStickerPacks(
            transaction: transaction,
            postbox: postbox,
            network: network,
            stateManager: stateManager,
            namespace: namespace,
            operation: operation,
            once: once
        )
    }
    
    let locallyAddedInfos = localCollectionInfos.filter { !localPreviousStateCollectionOrder.contains($0.id) }
    
    if locallyAddedInfos.isEmpty {
        return continueSynchronizeInstalledStickerPacks(
            transaction: transaction,
            postbox: postbox,
            network: network,
            stateManager: stateManager,
            namespace: namespace,
            operation: operation,
            once: once
        )
    }
    
    var fetchSignals: [Signal<(StickerPackCollectionInfo, [ItemCollectionItem]?), NoError>] = []
    for info in locallyAddedInfos {
        fetchSignals.append(fetchStickerPack(network: network, info: info, once: once))
    }
    let fetchedPacks = combineLatest(fetchSignals)
    
    return fetchedPacks
    |> mapToSignal { fetchedPacks -> Signal<Void, NoError> in
        return postbox.transaction { transaction -> Signal<Void, NoError> in
            var currentInfos = transaction.getItemCollectionsInfos(namespace: collectionNamespace).map { $0.1 as! StickerPackCollectionInfo }
            for (info, items) in fetchedPacks {
                // A pack whose fetch failed keeps its stored items (O-5).
                guard let items = items else {
                    continue
                }
                if let index = currentInfos.firstIndex(where: { $0.id == info.id }) {
                    currentInfos[index] = info
                    transaction.replaceItemCollectionItems(collectionId: info.id, items: items)
                }
            }
            transaction.replaceItemCollectionInfos(namespace: collectionNamespace, itemCollectionInfos: currentInfos.map { ($0.id, $0) })
            
            return continueSynchronizeInstalledStickerPacks(
                transaction: transaction,
                postbox: postbox,
                network: network,
                stateManager: stateManager,
                namespace: namespace,
                operation: operation,
                once: once
            )
        }
        |> switchToLatest
    }
}

/*#if DEBUG

func debugFetchAllStickers(account: Account) -> Signal<Never, NoError> {
    let orderedItemListCollectionIds: [Int32] = [Namespaces.OrderedItemList.CloudSavedStickers]
    let namespaces: [ItemCollectionId.Namespace] = [Namespaces.ItemCollection.CloudStickerPacks]
    let stickerItems: Signal<[TelegramMediaFile], NoError> = account.postbox.itemCollectionsView(orderedItemListCollectionIds: orderedItemListCollectionIds, namespaces: namespaces, aroundIndex: nil, count: 10000000)
    |> map { view -> [TelegramMediaFile] in
        var files: [TelegramMediaFile] = []
        for entry in view.entries {
            guard let item = entry.item as? StickerPackItem else {
                continue
            }
            if !item.file.isAnimatedSticker {
                continue
            }
            files.append(item.file)
        }
        return files
    }
    |> take(1)
    
    return stickerItems
    |> mapToSignal { files -> Signal<Never, NoError> in
        var loadFileSignals: [Signal<Never, NoError>] = []
        
        let tempDir = TempBox.shared.tempDirectory()
        print("debugFetchAllStickers into \(tempDir.path)")
        
        for file in files {
            loadFileSignals.append(Signal { subscriber in
                let fetch = fetchedMediaResource(mediaBox: account.postbox.mediaBox, reference: stickerPackFileReference(file).resourceReference(file.resource)).start()
                let data = (account.postbox.mediaBox.resourceData(file.resource)
                |> filter { $0.complete }
                |> take(1)).start(next: { data in
                    if let dataValue = try? Data(contentsOf: URL(fileURLWithPath: data.path)), let unpackedData = TGGUnzipData(dataValue, 5 * 1024 * 1024) {
                        let filePath = tempDir.path + "/\(file.fileId.id).json"
                        let _ = try? unpackedData.write(to: URL(fileURLWithPath: filePath), options: .atomic)
                        subscriber.putCompletion()
                    }
                })
                
                return ActionDisposable {
                    fetch.dispose()
                    data.dispose()
                }
            })
        }
        
        return combineLatest(loadFileSignals)
        |> ignoreValues
    }
}

#endif*/

private func continueSynchronizeInstalledStickerPacks(transaction: Transaction, postbox: Postbox, network: Network, stateManager: AccountStateManager, namespace: SynchronizeInstalledStickerPacksOperationNamespace, operation: SynchronizeInstalledStickerPacksOperation, once: SyncCoreOutboxAttempt? = nil) -> Signal<Void, NoError> {
    let collectionNamespace: ItemCollectionId.Namespace
    switch namespace {
    case .stickers:
        collectionNamespace = Namespaces.ItemCollection.CloudStickerPacks
    case .masks:
        collectionNamespace = Namespaces.ItemCollection.CloudMaskPacks
    case .emoji:
        collectionNamespace = Namespaces.ItemCollection.CloudEmojiPacks
    }
    
    let localCollectionInfos = transaction.getItemCollectionsInfos(namespace: collectionNamespace).map { $0.1 as! StickerPackCollectionInfo }
    let initialLocalHash = hashForStickerPackInfos(localCollectionInfos)
    
    let request: Signal<Api.messages.AllStickers, MTRpcError>
    switch namespace {
    case .stickers:
        request = requestRetryingTransientErrors(network.request(Api.functions.messages.getAllStickers(hash: initialLocalHash)), once: once, logTag: "SynchronizeInstalledStickerPacks", describe: { "messages.getAllStickers" })
    case .masks:
        request = requestRetryingTransientErrors(network.request(Api.functions.messages.getMaskStickers(hash: initialLocalHash)), once: once, logTag: "SynchronizeInstalledStickerPacks", describe: { "messages.getMaskStickers" })
    case .emoji:
        request = requestRetryingTransientErrors(network.request(Api.functions.messages.getEmojiStickers(hash: initialLocalHash)), once: once, logTag: "SynchronizeInstalledStickerPacks", describe: { "messages.getEmojiStickers" })
    }
    
    // `request` asks a transient error again with the backoff; a definite answer (FROZEN_METHOD_INVALID among them)
    // ends the operation, logged (M6's O-6: `retryRequestIfNotFrozen` asked every other definite answer again for ever).
    let sequence = request
    |> map(Optional.init)
    |> `catch` { _ -> Signal<Api.messages.AllStickers?, NoError> in
        return .single(nil)
    }
    |> mapError { _ -> SynchronizeInstalledStickerPacksError in
    }
    |> mapToSignal { result -> Signal<Void, SynchronizeInstalledStickerPacksError> in
        guard let result else {
            return .fail(.frozen)
        }
        return postbox.transaction { transaction -> Signal<Void, SynchronizeInstalledStickerPacksError> in
            let checkLocalCollectionInfos = transaction.getItemCollectionsInfos(namespace: collectionNamespace).map { $0.1 as! StickerPackCollectionInfo }
            if checkLocalCollectionInfos != localCollectionInfos {
                return .fail(.restart)
            }
            
            let localInitialStateCollectionOrder = operation.previousPacks
            let localInitialStateCollectionIds = Set(localInitialStateCollectionOrder)
            
            let localCollectionOrder = checkLocalCollectionInfos.map { $0.id }
            let localCollectionIds = Set(localCollectionOrder)
            
            var remoteCollectionInfos: [StickerPackCollectionInfo] = []
            // Whether the answer lists the server's sets (not `allStickersNotModified`, which stands for the app's own).
            var listsServerSets = false
            switch result {
                case let .allStickers(allStickersData):
                    listsServerSets = true
                    let sets = allStickersData.sets
                    for apiSet in sets {
                        let info = StickerPackCollectionInfo(apiSet: apiSet, namespace: collectionNamespace)
                        remoteCollectionInfos.append(info)
                    }
                case .allStickersNotModified:
                    remoteCollectionInfos = checkLocalCollectionInfos
            }
            
            let remoteCollectionOrder = remoteCollectionInfos.map { $0.id }
            let remoteCollectionIds = Set(remoteCollectionOrder)
            
            var remoteInfos: [ItemCollectionId: StickerPackCollectionInfo] = [:]
            for info in remoteCollectionInfos {
                remoteInfos[info.id] = info
            }
            var localInfos: [ItemCollectionId: StickerPackCollectionInfo] = [:]
            for info in checkLocalCollectionInfos {
                localInfos[info.id] = info
            }
            
            if localInitialStateCollectionOrder == localCollectionOrder {
                if checkLocalCollectionInfos == remoteCollectionInfos {
                    return .fail(.done)
                } else {
                    var resolveRemoteInfos: [ItemCollectionId: (StickerPackCollectionInfo, Bool)] = [:]
                    for (id, info) in remoteInfos {
                        resolveRemoteInfos[id] = (info, false)
                    }
                    return resolveStickerPacks(network: network, remoteInfos: resolveRemoteInfos, localInfos: localInfos, once: once)
                    |> mapError { _ -> SynchronizeInstalledStickerPacksError in
                    }
                    |> mapToSignal { replaceItems -> Signal<Void, SynchronizeInstalledStickerPacksError> in
                        return postbox.transaction { transaction -> Signal<Void, SynchronizeInstalledStickerPacksError> in
                            let storeSignal: Signal<Void, NoError>
                            if localCollectionIds.isEmpty {
                                var incrementalSignal = postbox.transaction { transaction -> Void in
                                    transaction.replaceItemCollectionInfos(namespace: collectionNamespace, itemCollectionInfos: remoteCollectionInfos.map { ($0.id, $0) })
                                    moveSynchronizeInstalledStickerPacksBase(transaction: transaction, namespace: namespace, to: remoteCollectionOrder)
                                    for id in localCollectionIds.subtracting(remoteCollectionIds) {
                                        transaction.replaceItemCollectionItems(collectionId: id, items: [])
                                    }
                                }
                                for (id, items) in replaceItems {
                                    let partSignal = postbox.transaction { transaction -> Void in
                                        transaction.replaceItemCollectionItems(collectionId: id, items: items)
                                    }
                                    incrementalSignal = incrementalSignal
                                    |> then(
                                        partSignal
                                        |> delay(0.01, queue: Queue.concurrentDefaultQueue())
                                    )
                                }
                                storeSignal = incrementalSignal
                            } else {
                                storeSignal = postbox.transaction { transaction -> Void in
                                    transaction.replaceItemCollectionInfos(namespace: collectionNamespace, itemCollectionInfos: remoteCollectionInfos.map { ($0.id, $0) })
                                    moveSynchronizeInstalledStickerPacksBase(transaction: transaction, namespace: namespace, to: remoteCollectionOrder)
                                    for (id, items) in replaceItems {
                                        transaction.replaceItemCollectionItems(collectionId: id, items: items)
                                    }
                                    for id in localCollectionIds.subtracting(remoteCollectionIds) {
                                        transaction.replaceItemCollectionItems(collectionId: id, items: [])
                                    }
                                }
                            }
                            

                            let storePremiumSignal: Signal<Void, SynchronizeInstalledStickerPacksError> = postbox.transaction { transaction -> Void in
                                var premiumStickers: [OrderedItemListEntry] = []
                                for (id, _) in remoteInfos {
                                    let items = transaction.getItemCollectionItems(collectionId: id)
                                    for item in items {
                                        if let stickerItem = item as? StickerPackItem, stickerItem.file.isPremiumSticker,
                                           let entry = CodableEntry(RecentMediaItem(stickerItem.file._parse())) {
                                            premiumStickers.append(OrderedItemListEntry(id: RecentMediaItemId(stickerItem.file.fileId).rawValue, contents: entry))
                                        }
                                    }
                                }
                                transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.PremiumStickers, items: premiumStickers)
                            } |> castError(SynchronizeInstalledStickerPacksError.self)
                            
                            return (
                                storeSignal
                                |> mapError { _ -> SynchronizeInstalledStickerPacksError in }
                            )
                            |> then(storePremiumSignal)
                            |> then(.fail(.done))
                        }
                        |> castError(SynchronizeInstalledStickerPacksError.self)
                        |> switchToLatest
                    }
                }
            } else {
                // The answer on the pending syncs' base at once (owner, 2026-11-04: "Store at answer (Recommended)").
                // Not when the app changed nothing (above): the store follows, and the base then still reads as the app's.
                // Not for `allStickersNotModified`: its sets are the app's own copy, no word of the server's.
                if listsServerSets {
                    noteSynchronizeInstalledStickerPacksAnswer(transaction: transaction, namespace: namespace, .listed(remote: remoteCollectionOrder, local: localCollectionOrder))
                }
                let locallyRemovedCollectionIds = localInitialStateCollectionIds.subtracting(localCollectionIds)
                let locallyAddedCollectionIds = localCollectionIds.subtracting(localInitialStateCollectionIds)
                let remotelyAddedCollections = remoteCollectionInfos.filter { info in
                    return !locallyRemovedCollectionIds.contains(info.id) && !localCollectionIds.contains(info.id)
                }
                let remotelyRemovedCollectionIds = remoteCollectionIds.subtracting(localInitialStateCollectionIds).subtracting(locallyAddedCollectionIds)
                
                var resultingCollectionInfos: [(StickerPackCollectionInfo, Bool)] = []
                resultingCollectionInfos.append(contentsOf: remotelyAddedCollections.map { ($0, false) })
                var remoteCollectionInfoMap: [ItemCollectionId: StickerPackCollectionInfo] = [:]
                for info in remoteCollectionInfos {
                    remoteCollectionInfoMap[info.id] = info
                }
                for info in checkLocalCollectionInfos {
                    if !remotelyRemovedCollectionIds.contains(info.id) {
                        if let remoteInfo = remoteCollectionInfoMap[info.id] {
                            resultingCollectionInfos.append((remoteInfo, false))
                        } else {
                            resultingCollectionInfos.append((info, true))
                        }
                    }
                }
                
                let resultingCollectionIds = Set(resultingCollectionInfos.map { $0.0.id })
                let removeRemoteCollectionIds = remoteCollectionIds.subtracting(resultingCollectionIds)
                let addRemoteCollectionIds = resultingCollectionIds.subtracting(remoteCollectionIds)
                
                var removeRemoteCollectionInfos: [StickerPackCollectionInfo] = []
                for id in removeRemoteCollectionIds {
                    if let info = remoteInfos[id] {
                        removeRemoteCollectionInfos.append(info)
                    } else if let info = localInfos[id] {
                        removeRemoteCollectionInfos.append(info)
                    }
                }
                
                var addRemoteCollectionInfos: [StickerPackCollectionInfo] = []
                for id in addRemoteCollectionIds {
                    if let info = remoteInfos[id] {
                        addRemoteCollectionInfos.append(info)
                    } else if let info = localInfos[id] {
                        addRemoteCollectionInfos.append(info)
                    }
                }
                
                let infosToArchive = removeRemoteCollectionInfos.filter { info in
                    return operation.archivedPacks.contains(info.id)
                }
                let infosToRemove = removeRemoteCollectionInfos.filter { info in
                    return !operation.archivedPacks.contains(info.id)
                }
                
                let archivedOrRemovedIds = (combineLatest(archiveRemoteStickerPacks(postbox: postbox, network: network, namespace: namespace, infos: infosToArchive, once: once), removeRemoteStickerPacks(postbox: postbox, network: network, namespace: namespace, infos: infosToRemove, once: once))
                |> mapToSignal { _ -> Signal<Void, NoError> in
                    return .complete()
                }
                |> then(Signal<Void, NoError>.single(Void())))
                |> mapToSignal { _ -> Signal<Set<ItemCollectionId>, NoError> in
                    return installRemoteStickerPacks(postbox: postbox, network: network, namespace: namespace, infos: addRemoteCollectionInfos, once: once)
                    |> mapToSignal { result -> Signal<Set<ItemCollectionId>, NoError> in
                        let ids = result.ids
                        if result.archivedCount != 0 {
                            stateManager.installedStickerPacksArchived(count: result.archivedCount)
                        }
                        
                        return (reorderRemoteStickerPacks(postbox: postbox, network: network, namespace: namespace, ids: resultingCollectionInfos.map({ $0.0.id }).filter({ !ids.contains($0) }), once: once)
                        |> then(Signal<Void, NoError>.single(Void())))
                        |> map { _ -> Set<ItemCollectionId> in
                            return ids
                        }
                    }
                }
                
                var resultingInfos: [ItemCollectionId: (StickerPackCollectionInfo, Bool)] = [:]
                for info in resultingCollectionInfos {
                    resultingInfos[info.0.id] = info
                }
                
                let resolvedItems = resolveStickerPacks(network: network, remoteInfos: resultingInfos, localInfos: localInfos, once: once)
                
                return combineLatest(archivedOrRemovedIds, resolvedItems)
                |> mapError { _ -> SynchronizeInstalledStickerPacksError in }
                |> mapToSignal { archivedOrRemovedIds, replaceItems -> Signal<Void, SynchronizeInstalledStickerPacksError> in
                    return (postbox.transaction { transaction -> Signal<Void, SynchronizeInstalledStickerPacksError> in
                        let finalCheckLocalCollectionInfos = transaction.getItemCollectionsInfos(namespace: collectionNamespace).map { $0.1 as! StickerPackCollectionInfo }
                        if finalCheckLocalCollectionInfos != localCollectionInfos {
                            return .fail(.restart)
                        }
                        
                        let storedInfos = resultingCollectionInfos.filter({ info in
                            return !archivedOrRemovedIds.contains(info.0.id)
                        })
                        transaction.replaceItemCollectionInfos(namespace: collectionNamespace, itemCollectionInfos: storedInfos.map({ ($0.0.id, $0.0) }))
                        // The server's sets once the calls above have run (owner, 2026-11-04: "Move base at store
                        // (Recommended)").
                        moveSynchronizeInstalledStickerPacksBase(transaction: transaction, namespace: namespace, to: storedInfos.map { $0.0.id })
                        for (id, items) in replaceItems {
                            if !archivedOrRemovedIds.contains(id) {
                                transaction.replaceItemCollectionItems(collectionId: id, items: items)
                            }
                        }
                        for id in localCollectionIds.subtracting(resultingCollectionIds).union(archivedOrRemovedIds) {
                            transaction.replaceItemCollectionItems(collectionId: id, items: [])
                        }
                        
                        var premiumStickers: [OrderedItemListEntry] = []
                        for id in resultingCollectionIds {
                            let items = transaction.getItemCollectionItems(collectionId: id)
                            for item in items {
                                if let stickerItem = item as? StickerPackItem, stickerItem.file.isPremiumSticker,
                                   let entry = CodableEntry(RecentMediaItem(stickerItem.file._parse())) {
                                    premiumStickers.append(OrderedItemListEntry(id: RecentMediaItemId(stickerItem.file.fileId).rawValue, contents: entry))
                                }
                            }
                        }
                        transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.PremiumStickers, items: premiumStickers)
                        
                        return .complete()
                    }
                    |> mapError { _ -> SynchronizeInstalledStickerPacksError in
                    })
                    |> switchToLatest
                    |> then(.fail(.done))
                }
            }
        }
        |> mapError { _ -> SynchronizeInstalledStickerPacksError in
        }
        |> switchToLatest
    }
    
    return (sequence
    |> `catch` { error -> Signal<Void, SynchronizeInstalledStickerPacksError> in
        switch error {
            case .frozen:
                return .fail(.frozen)
            case .done:
                return .fail(.done)
            case .restart:
                // The app's sets changed while the sync was out: it runs again from a fresh read of them and of the
                // entry's current base (owner, 2026-11-05: "Fresh re-read, both (Recommended)"). A restart from the first
                // read found the same change again and again (the old path asked getAllStickers for ever), and ending the
                // run instead (the core path, a2a49297a3) lost a local change when the writer queued no entry (a pushed
                // order, a sent message's packs moved up).
                return postbox.transaction { transaction -> Signal<Void, NoError> in
                    let current = currentSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: namespace) ?? operation
                    return synchronizeInstalledStickerPacks(transaction: transaction, postbox: postbox, network: network, stateManager: stateManager, namespace: namespace, operation: current, once: once)
                }
                |> switchToLatest
                |> castError(SynchronizeInstalledStickerPacksError.self)
        }
    }) |> `catch` { _ -> Signal<Void, NoError> in
        return .complete()
    }
}
