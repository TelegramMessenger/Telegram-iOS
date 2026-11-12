import Foundation
import Postbox
import SwiftSignalKit

/// The mentions' "mark all read" of a chat or one of its topics, keeping the highest `maxId` per thread as the
/// reactions' does; `counterVersion` is the version the read left on the counter key.
func addSynchronizeMarkAllUnseenPersonalMessagesOperation(transaction: Transaction, peerId: PeerId, maxId: MessageId.Id, threadId: Int64?, counterVersion: Int32?) {
    let tag: PeerOperationLogTag = OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages

    var sameThreadLocalIndices: [Int32] = []
    var currentMaxId: MessageId.Id?
    var currentCounterVersion: Int32?
    transaction.operationLogEnumerateEntries(peerId: peerId, tag: tag, { entry in
        if let operation = entry.contents as? SynchronizeMarkAllUnseenPersonalMessagesOperation, operation.threadId == threadId {
            sameThreadLocalIndices.append(entry.tagLocalIndex)
            if operation.maxId >= (currentMaxId ?? Int32.min) {
                currentCounterVersion = operation.counterVersion
            }
            currentMaxId = max(currentMaxId ?? operation.maxId, operation.maxId)
        }
        return true
    })

    guard let effectiveMaxId = markAllUnseenQueuedMaxId(currentMaxId: currentMaxId, currentCounterVersion: currentCounterVersion, maxId: maxId, counterVersion: counterVersion) else {
        return
    }
    for tagLocalIndex in sameThreadLocalIndices {
        let _ = transaction.operationLogRemoveEntry(peerId: peerId, tag: tag, tagLocalIndex: tagLocalIndex)
    }

    transaction.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeMarkAllUnseenPersonalMessagesOperation(threadId: threadId, maxId: effectiveMaxId, counterVersion: counterVersion))
}

/// The `maxId` a new "mark all read" queues, or nil when the queued one stands: one queued as far stands unless the new
/// read left the counter key at another version (the key moved since), which the entry must carry, as its
/// acknowledgement confirms the key only at the version the last read left; the entry keeps the higher `maxId`.
private func markAllUnseenQueuedMaxId(currentMaxId: MessageId.Id?, currentCounterVersion: Int32?, maxId: MessageId.Id, counterVersion: Int32?) -> MessageId.Id? {
    guard let currentMaxId, currentMaxId >= maxId else {
        return maxId
    }
    if let counterVersion, counterVersion != currentCounterVersion {
        return currentMaxId
    }
    return nil
}

func addSynchronizeMarkAllUnseenReactionsOperation(transaction: Transaction, peerId: PeerId, maxId: MessageId.Id, threadId: Int64?, counterVersion: Int32? = nil) {
    addSynchronizeMarkAllUnseenThreadOperation(transaction: transaction, tag: OperationLogTags.SynchronizeMarkAllUnseenReactions, peerId: peerId, maxId: maxId, threadId: threadId, counterVersion: counterVersion)
}

func addSynchronizeMarkAllUnseenPollVotesOperation(transaction: Transaction, peerId: PeerId, maxId: MessageId.Id, threadId: Int64?, counterVersion: Int32? = nil) {
    addSynchronizeMarkAllUnseenThreadOperation(transaction: transaction, tag: OperationLogTags.SynchronizeMarkAllUnseenPollVotes, peerId: peerId, maxId: maxId, threadId: threadId, counterVersion: counterVersion)
}

/// The reactions' and poll votes' "mark all read" of one chat's thread (`threadId` nil: the whole chat), keeping the
/// highest `maxId` per thread. Only the same thread's queued entry is replaced (M6's O-1: the peer's oldest entry was
/// removed whatever its thread, so another thread's mark-read was lost). Both tags store
/// `SynchronizeMarkAllUnseenReactionsOperation`.
private func addSynchronizeMarkAllUnseenThreadOperation(transaction: Transaction, tag: PeerOperationLogTag, peerId: PeerId, maxId: MessageId.Id, threadId: Int64?, counterVersion: Int32?) {
    var sameThreadLocalIndices: [Int32] = []
    var currentMaxId: MessageId.Id?
    var currentCounterVersion: Int32?
    transaction.operationLogEnumerateEntries(peerId: peerId, tag: tag, { entry in
        if let operation = entry.contents as? SynchronizeMarkAllUnseenReactionsOperation, operation.threadId == threadId {
            sameThreadLocalIndices.append(entry.tagLocalIndex)
            if operation.maxId >= (currentMaxId ?? Int32.min) {
                currentCounterVersion = operation.counterVersion
            }
            currentMaxId = max(currentMaxId ?? operation.maxId, operation.maxId)
        }
        return true
    })

    guard let effectiveMaxId = markAllUnseenQueuedMaxId(currentMaxId: currentMaxId, currentCounterVersion: currentCounterVersion, maxId: maxId, counterVersion: counterVersion) else {
        return
    }
    for tagLocalIndex in sameThreadLocalIndices {
        let _ = transaction.operationLogRemoveEntry(peerId: peerId, tag: tag, tagLocalIndex: tagLocalIndex)
    }

    transaction.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeMarkAllUnseenReactionsOperation(threadId: threadId, maxId: effectiveMaxId, counterVersion: counterVersion))
}
