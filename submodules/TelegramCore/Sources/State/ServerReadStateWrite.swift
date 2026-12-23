import Foundation
import Postbox

// M6's decision 0, R-2 and R-3: every writer of the server's read state keeps a local incoming mark that is ahead of the
// server's (`localReadMarkIsAheadOfServer`), and keeps its push queued, or queues one. `Transaction.resetIncomingReadStates`
// clears the chat's queued operation, so a writer that called it alone overwrote a local read the server had not got yet
// and erased its push (the account reset, a chat-list page, the pinned sync, chat filters, the view tracker); the replay
// kept the mark but queued a validation in the same transaction, which the reset cleared.

/// The state to store for the server's `server` over the local `local`: the local incoming mark, count and unread mark,
/// with the server's outgoing mark and top, when the local mark is ahead of the server's; nil when the server's state is
/// stored as it is.
func readStateKeepingLocalMark(local: PeerReadState?, server: PeerReadState) -> PeerReadState? {
    guard case let .idBased(localMaxIncomingReadId, _, _, localCount, localMarkedUnread)? = local else {
        return nil
    }
    guard case let .idBased(serverMaxIncomingReadId, serverMaxOutgoingReadId, serverMaxKnownId, serverCount, serverMarkedUnread) = server else {
        return nil
    }
    if localReadMarkIsAheadOfServer(localMaxIncomingReadId: localMaxIncomingReadId, serverMaxIncomingReadId: serverMaxIncomingReadId, serverCount: serverCount, serverMarkedUnread: serverMarkedUnread) {
        return .idBased(maxIncomingReadId: localMaxIncomingReadId, maxOutgoingReadId: serverMaxOutgoingReadId, maxKnownId: serverMaxKnownId, count: localCount, markedUnread: localMarkedUnread)
    }
    return nil
}

/// Stores `states`, the server's read states, keeping each local incoming mark that is ahead of the server's
/// (`readStateKeepingLocalMark`) with its push queued. `context` names the writer in the log.
func resetIncomingReadStatesKeepingLocalMarks(transaction: Transaction, _ states: [PeerId: [MessageId.Namespace: PeerReadState]], context: String) {
    var written = states
    var pushing = Set<PeerId>()
    for (peerId, namespaces) in states {
        guard let localStates = transaction.getPeerReadStates(peerId) else {
            continue
        }
        for (namespace, server) in namespaces {
            let local = localStates.first(where: { $0.0 == namespace })?.1
            if let kept = readStateKeepingLocalMark(local: local, server: server) {
                written[peerId]?[namespace] = kept
                pushing.insert(peerId)
                Logger.shared.log("State", "\(context): the local read mark of \(peerId) is ahead of the server's (\(String(describing: local)) over \(server)); kept, and pushed")
            }
        }
    }
    resetIncomingReadStates(transaction: transaction, written, pushingLocalMarksOf: pushing)
}

/// `transaction.resetIncomingReadStates(states)`, then a push queued for each of `peerIds`, whose stored mark is ahead
/// of the server's. A push already queued keeps its `thenSync`; a queued validation is kept after the push when
/// `keepingValidation` (false for validation itself, whose answer is what found the server behind).
func resetIncomingReadStates(transaction: Transaction, _ states: [PeerId: [MessageId.Namespace: PeerReadState]], pushingLocalMarksOf peerIds: Set<PeerId>, keepingValidation: Bool = true) {
    var thenSync: [PeerId: Bool] = [:]
    for peerId in peerIds {
        switch transaction.getIncomingReadStateSynchronizationOperation(peerId) {
        case let .Push(_, value)?:
            thenSync[peerId] = value
        case .Validate?:
            thenSync[peerId] = keepingValidation
        case nil:
            thenSync[peerId] = false
        }
    }
    transaction.resetIncomingReadStates(states)
    for (peerId, thenSync) in thenSync {
        transaction.setNeedsIncomingReadStatePush(peerId, thenSync: thenSync)
    }
}
