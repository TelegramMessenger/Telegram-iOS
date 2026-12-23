import Foundation
import Postbox

// M6b task 8 (owner, 2026-11-01: "Keep local, re-base"): a writer that replaces a folder's local pinned chats with the
// server's (the account reset, a chat-list first page, a pinned-order push) while a pinned-chats entry is queued for the
// folder keeps the local changes and moves the queued entry's base (`previousItemIds`) to the server's list it read.
// Before, it wrote the server's list over the local one and left the entry's base as it was: the local changes were lost,
// and a later local unpin of a chat the old base did not hold read as the server's addition and was undone (truth
// session core small seed 4 of the outbox smoke).

/// The three-way merge of the pinned chats (`synchronizePinnedChats`'): the local list with the chats the server removed
/// since `base` left out, then the chats the server has that were not removed locally since `base`. Secret chats are
/// never the server's, so they count as neither removed.
func mergedPinnedItemIds(base: [PinnedItemId], local: [PinnedItemId], server: [PinnedItemId]) -> [PinnedItemId] {
    if base == local {
        return server
    }
    let isCloud: (PinnedItemId) -> Bool = { item in
        switch item {
        case let .peer(peerId):
            return peerId.namespace != Namespaces.Peer.SecretChat
        }
    }
    let locallyRemoved = Set(base.filter(isCloud)).subtracting(Set(local.filter(isCloud)))
    let remotelyRemoved = Set(base.filter(isCloud)).subtracting(Set(server))
    var result = local.filter { !remotelyRemoved.contains($0) }
    result.append(contentsOf: server.filter { !locallyRemoved.contains($0) && !result.contains($0) })
    return result
}

/// The operation log's peer of a folder's pinned-chats entries (`addSynchronizePinnedChatsOperation`'s).
private func pinnedChatsLogPeerId(_ groupId: PeerGroupId) -> PeerId {
    return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(0), id: PeerId.Id._internalFromInt64Value(Int64(groupId.rawValue)))
}

/// Stores the server's pinned chats of `groupId`, `server`, read from an answer or a push. With a pinned-chats entry
/// queued for the folder the local changes since its base are kept (the merge the entry's sync would make, at once) and
/// the entry's base becomes `server`, so its sync merges the local changes against what the server had; with none the
/// server's list is written as it is.
///
/// `local` is the folder's pinned list the merge keeps changes of, when the writer read it before it changed the chat
/// list: the account reset excludes every chat first, which empties the stored list, so it passes the list it read
/// before (a chat it names that the server's dialogs omit is included again, pinned). Nil reads the stored list.
///
/// `since` is the mark of the pinned lists' server writes the writer read when its request went out
/// (`pinnedItemsServerWriteMark`). A pinned sync's write answered after it is newer than `server`: that write's list is
/// taken as the server's instead (the truth server's old seed 239; owner, 2026-11-05: "Epoch guard, both
/// (Recommended)": a reset read the server's list before the app's reorder landed and wrote it after, with no entry
/// queued any more, over the app's pin).
func setServerPinnedItemIds(transaction: Transaction, groupId: PeerGroupId, server readServer: [PinnedItemId], local: [PinnedItemId]? = nil, since mark: Int64?) {
    var server = readServer
    if let mark, let written = transaction.pinnedItemsServerWrite(groupId: groupId, since: mark) {
        Logger.shared.log("State", "pinned chats \(groupId.rawValue): the server's list read is older than the sync's write answered since; taking the write's")
        server = written
    }
    let logPeerId = pinnedChatsLogPeerId(groupId)
    var queued: (index: Int32, base: [PinnedItemId])?
    transaction.operationLogEnumerateEntries(peerId: logPeerId, tag: OperationLogTags.SynchronizePinnedChats, { entry in
        if let operation = entry.contents as? SynchronizePinnedChatsOperation {
            queued = (entry.tagLocalIndex, operation.previousItemIds)
        }
        return true
    })
    guard let queued else {
        transaction.setPinnedItemIds(groupId: groupId, itemIds: server)
        return
    }
    let stored = transaction.getPinnedItemIds(groupId: groupId)
    let merged = mergedPinnedItemIds(base: queued.base, local: local ?? stored, server: server)
    // A writer that passes `local` (the reset) has just changed the chat list, so the stored list is no guide: the merge
    // is always written.
    if local != nil || merged != stored {
        transaction.setPinnedItemIds(groupId: groupId, itemIds: merged)
    }
    transaction.operationLogUpdateEntry(peerId: logPeerId, tag: OperationLogTags.SynchronizePinnedChats, tagLocalIndex: queued.index, { entry in
        guard entry != nil else {
            return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .none)
        }
        return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .update(SynchronizePinnedChatsOperation(previousItemIds: server)))
    })
}

/// The operation log's peer of the pinned saved chats' entries (`addSynchronizePinnedSavedChatsOperation`'s).
private let pinnedSavedChatsLogPeerId = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(0), id: PeerId.Id._internalFromInt64Value(0))

/// Stores the server's pinned order of the account's saved chats, `server` (thread ids), read from a saved chats page.
/// As `setServerPinnedItemIds`, "keep local, re-base": with a pinned saved chats entry queued, the local changes since
/// its base are kept and the entry's base becomes `server`; with none the server's order is written as it is (the
/// truth-server plan's decision 7; owner, 2026-11-03: "Fix the loop, both paths (Recommended)"). A page wrote the
/// server's order over a local pin still queued, which its sync then read as no change.
func setServerSavedChatsPinnedThreads(transaction: Transaction, accountPeerId: PeerId, server serverThreadIds: [Int64]) {
    let server = serverThreadIds.map { PinnedItemId.peer(PeerId($0)) }
    var queued: (index: Int32, base: [PinnedItemId])?
    transaction.operationLogEnumerateEntries(peerId: pinnedSavedChatsLogPeerId, tag: OperationLogTags.SynchronizePinnedSavedChats, { entry in
        if let operation = entry.contents as? SynchronizePinnedChatsOperation {
            queued = (entry.tagLocalIndex, operation.previousItemIds)
        }
        return true
    })
    guard let queued else {
        transaction.setPeerPinnedThreads(peerId: accountPeerId, threadIds: serverThreadIds)
        return
    }
    let stored = transaction.getPeerPinnedThreads(peerId: accountPeerId).map { PinnedItemId.peer(PeerId($0)) }
    let merged = mergedPinnedItemIds(base: queued.base, local: stored, server: server)
    if merged != stored {
        transaction.setPeerPinnedThreads(peerId: accountPeerId, threadIds: merged.compactMap { item -> Int64? in
            if case let .peer(peerId) = item {
                return peerId.toInt64()
            }
            return nil
        })
    }
    transaction.operationLogUpdateEntry(peerId: pinnedSavedChatsLogPeerId, tag: OperationLogTags.SynchronizePinnedSavedChats, tagLocalIndex: queued.index, { entry in
        guard entry != nil else {
            return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .none)
        }
        return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .update(SynchronizePinnedChatsOperation(previousItemIds: server)))
    })
}
