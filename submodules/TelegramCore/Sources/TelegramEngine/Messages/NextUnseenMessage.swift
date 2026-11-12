import Foundation
import Postbox
import SwiftSignalKit

/// The chat screen's jump buttons' answer (`TelegramEngine.Messages.earliestUnseenPersonalMentionMessage` and its
/// reaction and poll vote siblings): the message to go to, nil when there is none (the button then reads all).
public enum EarliestUnseenPersonalMentionMessageResult: Equatable {
    case loading
    case result(MessageId?)
}

/// The next unseen message of a counter key (the spec's "Jump to the next unseen").
enum NextUnseenMessage: Equatable {
    case message(MessageId)
    case none
    case loading
}

/// The key's next unseen message: its lowest member once no hole lies below it, stored or not (the chat's navigation
/// fills the history around one that is not); else one fill (`fillMessageCounterHole`, the key's lowest hole from its
/// bottom) and the key read again; `.none` when it counts nothing or its chat or thread keeps no key of its kind
/// (`serverMessageCounterKinds`: an ordinary reply thread). `.loading` comes before a fill. A fill that changes nothing
/// (it ended on a definite error) ends the jump with `.loading`: the button does nothing rather than read everything.
func _internal_nextUnseenMessage(postbox: Postbox, network: Network, accountPeerId: PeerId, key: MessageCounterKey, stateManager: AccountStateManager? = nil) -> Signal<NextUnseenMessage, NoError> {
    enum Step {
        case answer(NextUnseenMessage)
        case fill(holes: [ClosedRange<MessageId.Id>], version: Int32?)
    }
    return postbox.transaction { transaction -> Step in
        guard serverMessageCounterKinds(transaction: transaction, peerId: key.peerId, threadId: key.threadId).contains(key.kind), let stats = transaction.getMessageCounterStats(key), stats.count > 0 else {
            return .answer(.none)
        }
        let holes = transaction.getMessageCounterHoles(key)
        if let lowest = stats.lowest, !holes.contains(where: { $0.lowerBound < lowest }) {
            return .answer(.message(MessageId(peerId: key.peerId, namespace: Namespaces.Message.Cloud, id: lowest)))
        }
        if holes.isEmpty {
            // Not reached while the invariants hold (no hole: the count is the known members, the lowest one of them).
            return .answer(.none)
        }
        return .fill(holes: holes, version: transaction.getMessageCounterVersion(key))
    }
    |> mapToSignal { step -> Signal<NextUnseenMessage, NoError> in
        switch step {
        case let .answer(answer):
            return .single(answer)
        case let .fill(holes, version):
            // The core path's counters machine runs the fill (its lowest hole), the old path the executor itself.
            let fill: Signal<Never, NoError>
            if let stateManager, stateManager.usesLeanSyncCore, let hole = holes.sorted(by: { $0.lowerBound < $1.lowerBound }).first {
                fill = stateManager.fillMessageCounter(key: key, range: hole) |> take(1) |> ignoreValues
            } else {
                fill = fillMessageCounterHole(postbox: postbox, network: network, accountPeerId: accountPeerId, key: key)
            }
            let filled = fill
            |> map { _ -> Bool in }
            |> then(postbox.transaction { transaction -> Bool in
                return transaction.getMessageCounterHoles(key) != holes || transaction.getMessageCounterVersion(key) != version
            })
            return .single(.loading)
            |> then(filled
            |> mapToSignal { progressed -> Signal<NextUnseenMessage, NoError> in
                if progressed {
                    return _internal_nextUnseenMessage(postbox: postbox, network: network, accountPeerId: accountPeerId, key: key, stateManager: stateManager)
                }
                Logger.shared.log("MessageCounterFill", "\(key): the jump's fill changed nothing; no next unseen")
                return .single(.loading)
            })
        }
    }
}

/// `_internal_nextUnseenMessage` as the jump buttons take it.
func _internal_earliestUnseenMessage(account: Account, key: MessageCounterKey) -> Signal<EarliestUnseenPersonalMentionMessageResult, NoError> {
    return _internal_nextUnseenMessage(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, key: key, stateManager: account.stateManager)
    |> map { next -> EarliestUnseenPersonalMentionMessageResult in
        switch next {
        case let .message(id):
            return .result(id)
        case .none:
            return .result(nil)
        case .loading:
            return .loading
        }
    }
}

/// The chat screen's button counts: the chat's (or the thread's) counter keys of the kinds it keeps
/// (`serverMessageCounterKinds`; 0 for the others). A local read has already left its key, so nothing pending is
/// subtracted.
func _internal_unseenMessageCounterCounts(postbox: Postbox, peerId: PeerId, threadId: Int64?) -> Signal<(mentionCount: Int32, reactionCount: Int32, pollVoteCount: Int32), NoError> {
    return postbox.transaction { transaction -> [MessageCounterKind] in
        return serverMessageCounterKinds(transaction: transaction, peerId: peerId, threadId: threadId)
    }
    |> mapToSignal { kinds -> Signal<(mentionCount: Int32, reactionCount: Int32, pollVoteCount: Int32), NoError> in
        let keys = Set(kinds.map { MessageCounterKey(peerId: peerId, threadId: threadId, kind: $0) })
        if keys.isEmpty {
            return .single((0, 0, 0))
        }
        let viewKey: PostboxViewKey = .messageCounterStats(keys: keys)
        return postbox.combinedView(keys: [viewKey])
        |> map { views -> (mentionCount: Int32, reactionCount: Int32, pollVoteCount: Int32) in
            let stats = (views.views[viewKey] as? MessageCounterStatsView)?.stats ?? [:]
            let count: (MessageCounterKind) -> Int32 = { kind in
                return stats[MessageCounterKey(peerId: peerId, threadId: threadId, kind: kind)]?.count ?? 0
            }
            return (count(.mention), count(.reaction), count(.pollVote))
        }
    }
    |> distinctUntilChanged(isEqual: { lhs, rhs in
        return lhs.mentionCount == rhs.mentionCount && lhs.reactionCount == rhs.reactionCount && lhs.pollVoteCount == rhs.pollVoteCount
    })
}
