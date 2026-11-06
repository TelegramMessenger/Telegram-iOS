import Foundation
import Postbox
import SwiftSignalKit

func addSynchronizeMarkAllUnseenPersonalMessagesOperation(transaction: Transaction, peerId: PeerId, maxId: MessageId.Id) {
    let tag: PeerOperationLogTag = OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages
    
    var topLocalIndex: Int32?
    var currentMaxId: MessageId.Id?
    transaction.operationLogEnumerateEntries(peerId: peerId, tag: tag, { entry in
        topLocalIndex = entry.tagLocalIndex
        if let operation = entry.contents as? SynchronizeMarkAllUnseenPersonalMessagesOperation {
            currentMaxId = operation.maxId
        }
        return false
    })
    
    if let topLocalIndex = topLocalIndex {
        if let currentMaxId = currentMaxId, currentMaxId >= maxId {
            return
        }
        let _ = transaction.operationLogRemoveEntry(peerId: peerId, tag: tag, tagLocalIndex: topLocalIndex)
    }
    
    transaction.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeMarkAllUnseenPersonalMessagesOperation(maxId: maxId))
}

func addSynchronizeMarkAllUnseenReactionsOperation(transaction: Transaction, peerId: PeerId, maxId: MessageId.Id, threadId: Int64?) {
    addSynchronizeMarkAllUnseenThreadOperation(transaction: transaction, tag: OperationLogTags.SynchronizeMarkAllUnseenReactions, peerId: peerId, maxId: maxId, threadId: threadId)
}

func addSynchronizeMarkAllUnseenPollVotesOperation(transaction: Transaction, peerId: PeerId, maxId: MessageId.Id, threadId: Int64?) {
    addSynchronizeMarkAllUnseenThreadOperation(transaction: transaction, tag: OperationLogTags.SynchronizeMarkAllUnseenPollVotes, peerId: peerId, maxId: maxId, threadId: threadId)
}

/// The reactions' and poll votes' "mark all read" of one chat's thread (`threadId` nil: the whole chat), keeping the
/// highest `maxId` per thread. Only the same thread's queued entry is replaced (M6's O-1: the peer's oldest entry was
/// removed whatever its thread, so another thread's mark-read was lost). Both tags store
/// `SynchronizeMarkAllUnseenReactionsOperation`.
private func addSynchronizeMarkAllUnseenThreadOperation(transaction: Transaction, tag: PeerOperationLogTag, peerId: PeerId, maxId: MessageId.Id, threadId: Int64?) {
    var sameThreadLocalIndices: [Int32] = []
    var currentMaxId: MessageId.Id?
    transaction.operationLogEnumerateEntries(peerId: peerId, tag: tag, { entry in
        if let operation = entry.contents as? SynchronizeMarkAllUnseenReactionsOperation, operation.threadId == threadId {
            sameThreadLocalIndices.append(entry.tagLocalIndex)
            currentMaxId = max(currentMaxId ?? operation.maxId, operation.maxId)
        }
        return true
    })
    
    if let currentMaxId = currentMaxId, currentMaxId >= maxId {
        return
    }
    for tagLocalIndex in sameThreadLocalIndices {
        let _ = transaction.operationLogRemoveEntry(peerId: peerId, tag: tag, tagLocalIndex: tagLocalIndex)
    }
    
    transaction.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeMarkAllUnseenReactionsOperation(threadId: threadId, maxId: maxId))
}
