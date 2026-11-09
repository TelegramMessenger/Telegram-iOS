import Postbox

public enum AddSynchronizeInstalledStickerPacksOperationContent {
    case sync
    case add([ItemCollectionId])
    case remove([ItemCollectionId])
    case archive([ItemCollectionId])
}

public func addSynchronizeInstalledStickerPacksOperation(transaction: Transaction, namespace: ItemCollectionId.Namespace, content: AddSynchronizeInstalledStickerPacksOperationContent, noDelay: Bool) {
    let operationNamespace: SynchronizeInstalledStickerPacksOperationNamespace
    switch namespace {
        case Namespaces.ItemCollection.CloudStickerPacks:
            operationNamespace = .stickers
        case Namespaces.ItemCollection.CloudMaskPacks:
            operationNamespace = .masks
        case Namespaces.ItemCollection.CloudEmojiPacks:
            operationNamespace = .emoji
        default:
            return
    }
    addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: operationNamespace, content: content, noDelay: noDelay)
}

func addSynchronizeInstalledStickerPacksOperation(transaction: Transaction, namespace: SynchronizeInstalledStickerPacksOperationNamespace, content: AddSynchronizeInstalledStickerPacksOperationContent, noDelay: Bool) {
    var updateLocalIndex: Int32?
    let tag: PeerOperationLogTag
    let itemCollectionNamespace: ItemCollectionId.Namespace
    switch namespace {
        case .stickers:
            tag = OperationLogTags.SynchronizeInstalledStickerPacks
            itemCollectionNamespace = Namespaces.ItemCollection.CloudStickerPacks
        case .masks:
            tag = OperationLogTags.SynchronizeInstalledMasks
            itemCollectionNamespace = Namespaces.ItemCollection.CloudMaskPacks
        case .emoji:
            tag = OperationLogTags.SynchronizeInstalledEmoji
            itemCollectionNamespace = Namespaces.ItemCollection.CloudEmojiPacks
    }
    var previousStickerPackIds: [ItemCollectionId]?
    var archivedPacks: [ItemCollectionId] = []
    transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: tag, { entry in
        updateLocalIndex = entry.tagLocalIndex
        if let operation = entry.contents as? SynchronizeInstalledStickerPacksOperation {
            previousStickerPackIds = operation.previousPacks
            archivedPacks = operation.archivedPacks
        } else {
            assertionFailure()
        }
        return false
    })
    let previousPacks = previousStickerPackIds ?? transaction.getItemCollectionsInfos(namespace: itemCollectionNamespace).map { $0.0 }
    switch content {
        case .sync:
            break
        case let .add(ids):
            let idsSet = Set(ids)
            archivedPacks = archivedPacks.filter({ !idsSet.contains($0) })
        case let .remove(ids):
            let idsSet = Set(ids)
            archivedPacks = archivedPacks.filter({ !idsSet.contains($0) })
        case let .archive(ids):
            for id in ids {
                if !archivedPacks.contains(id) {
                    archivedPacks.append(id)
                }
            }
    }
    let operationContents = SynchronizeInstalledStickerPacksOperation(previousPacks: previousPacks, archivedPacks: archivedPacks, noDelay: noDelay)
    if let updateLocalIndex = updateLocalIndex {
        let _ = transaction.operationLogRemoveEntry(peerId: PeerId(0), tag: tag, tagLocalIndex: updateLocalIndex)
    }
    transaction.operationLogAddEntry(peerId: PeerId(0), tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: operationContents)
}

/// A sync stored the server's sets of `namespace` (`ids`, in order): every pending sync of it now has that as its base
/// (`previousPacks`), the state both sides were known to hold. A local change made after the store merges into a pending
/// entry and keeps its base (`addSynchronizeInstalledStickerPacksOperation`); with the base from before the store, the
/// next sync read the sets the app held all along as added here and a set it uninstalled as added on the server, and
/// put that set back (the truth server's stickers, smoke seed 5 on both paths; owner, 2026-11-04: "Move base at store
/// (Recommended)"). An entry's indices stay, so no loop takes it for a new one.
func moveSynchronizeInstalledStickerPacksBase(transaction: Transaction, namespace: SynchronizeInstalledStickerPacksOperationNamespace, to ids: [ItemCollectionId]) {
    updateSynchronizeInstalledStickerPacksBase(transaction: transaction, namespace: namespace, { _ in ids })
}

/// What an answered call of the installed sets' sync did on the server, put on every pending sync's base of its kind
/// right after the answer (the truth server's stickers, core 11, 13, 99, 260; owner, 2026-11-04: "Store per answer
/// (Recommended)"): an installed set goes first, an uninstalled or archived one goes, a reorder puts the sets it names
/// first in its order. A sync cancelled or disposed after its calls landed but before its store (a newer entry replaced
/// it) left the base without them, and a local change measured against it read as none.
enum SynchronizeInstalledStickerPacksAnswer {
    case installed(ItemCollectionId)
    case removed([ItemCollectionId])
    case reordered([ItemCollectionId])
    /// A merging sync's `getAllStickers` (or emoji) answer, `remote`, with the app's sets `local` it merges (owner,
    /// 2026-11-04: "Store at answer (Recommended)"): the base takes the server's sets either side already had (the app,
    /// or the base itself), in the server's order. A set the app installed whose call landed without its answer (core
    /// 11, 13, 99, 198) is then known to both; a set installed elsewhere is not taken in, so a sync stopped right after
    /// the answer still reads it as installed there, not as uninstalled here (the folders' lesson, 1b318b389e); a set
    /// the app uninstalled that the server still has stays, so the uninstall is still sent.
    case listed(remote: [ItemCollectionId], local: [ItemCollectionId])

    func applied(to base: [ItemCollectionId]) -> [ItemCollectionId] {
        switch self {
        case let .installed(id):
            return base.contains(id) ? base : [id] + base
        case let .removed(ids):
            return base.filter { !ids.contains($0) }
        case let .reordered(order):
            let named = order.filter { base.contains($0) }
            return named + base.filter { !named.contains($0) }
        case let .listed(remote, local):
            return remote.filter { local.contains($0) || base.contains($0) }
        }
    }
}

/// The oldest pending sync of `namespace`, with its base as it stands now (the notes and stores move it), for a sync that
/// runs again from a fresh read (owner, 2026-11-05: "Fresh re-read, both (Recommended)").
func currentSynchronizeInstalledStickerPacksOperation(transaction: Transaction, namespace: SynchronizeInstalledStickerPacksOperationNamespace) -> SynchronizeInstalledStickerPacksOperation? {
    let tag: PeerOperationLogTag
    switch namespace {
        case .stickers:
            tag = OperationLogTags.SynchronizeInstalledStickerPacks
        case .masks:
            tag = OperationLogTags.SynchronizeInstalledMasks
        case .emoji:
            tag = OperationLogTags.SynchronizeInstalledEmoji
    }
    var result: SynchronizeInstalledStickerPacksOperation?
    transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: tag, { entry in
        result = entry.contents as? SynchronizeInstalledStickerPacksOperation
        return result == nil
    })
    return result
}

func noteSynchronizeInstalledStickerPacksAnswer(transaction: Transaction, namespace: SynchronizeInstalledStickerPacksOperationNamespace, _ answer: SynchronizeInstalledStickerPacksAnswer) {
    updateSynchronizeInstalledStickerPacksBase(transaction: transaction, namespace: namespace, { answer.applied(to: $0) })
}

private func updateSynchronizeInstalledStickerPacksBase(transaction: Transaction, namespace: SynchronizeInstalledStickerPacksOperationNamespace, _ f: ([ItemCollectionId]) -> [ItemCollectionId]) {
    let tag: PeerOperationLogTag
    switch namespace {
        case .stickers:
            tag = OperationLogTags.SynchronizeInstalledStickerPacks
        case .masks:
            tag = OperationLogTags.SynchronizeInstalledMasks
        case .emoji:
            tag = OperationLogTags.SynchronizeInstalledEmoji
    }
    var updates: [(Int32, [ItemCollectionId])] = []
    transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: tag, { entry in
        if let operation = entry.contents as? SynchronizeInstalledStickerPacksOperation {
            let base = f(operation.previousPacks)
            if base != operation.previousPacks {
                updates.append((entry.tagLocalIndex, base))
            }
        }
        return true
    })
    for (index, base) in updates {
        transaction.operationLogUpdateEntry(peerId: PeerId(0), tag: tag, tagLocalIndex: index, { entry in
            guard let operation = entry?.contents as? SynchronizeInstalledStickerPacksOperation else {
                return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .none)
            }
            return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .update(SynchronizeInstalledStickerPacksOperation(previousPacks: base, archivedPacks: operation.archivedPacks, noDelay: operation.noDelay)))
        })
    }
}

func addSynchronizeMarkFeaturedStickerPacksAsSeenOperation(transaction: Transaction, ids: [ItemCollectionId]) {
    var updateLocalIndex: Int32?
    let tag: PeerOperationLogTag = OperationLogTags.SynchronizeMarkFeaturedStickerPacksAsSeen
    var previousIds = Set<ItemCollectionId>()
    transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: tag, { entry in
        updateLocalIndex = entry.tagLocalIndex
        if let operation = entry.contents as? SynchronizeMarkFeaturedStickerPacksAsSeenOperation {
            previousIds = Set(operation.ids)
        } else {
            assertionFailure()
        }
        return false
    })
    let operationContents = SynchronizeMarkFeaturedStickerPacksAsSeenOperation(ids: Array(previousIds.union(Set(ids))))
    if let updateLocalIndex = updateLocalIndex {
        let _ = transaction.operationLogRemoveEntry(peerId: PeerId(0), tag: tag, tagLocalIndex: updateLocalIndex)
    }
    transaction.operationLogAddEntry(peerId: PeerId(0), tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: operationContents)
}
