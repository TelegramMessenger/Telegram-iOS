import Foundation
import Postbox
import SwiftSignalKit

/// Where a chat's feed stood when a request for its history went out, so that its answer is not stored over what
/// another process applied meanwhile.
///
/// An answer can predate a deletion or an edit the feed delivers while it is on its way. The app's own are in Postbox's
/// records of recent deletions and edits (`fetchedMessagesWithoutRecentDeletions`, `fetchedMessagesWithRecentEdits`),
/// but those are in memory, so the notification extension's are not in them: a message it deleted would come back, with
/// its deletion behind the stored pts and the fill's hole closed, so nothing would ever remove it. When another process
/// has committed since and the feed's pts is no longer the one at the send, the answer is dropped and asked for again.
/// The pts may have been moved by this process alone: that costs one more request, after a commit of another process,
/// which are rare while the app runs.
struct ForeignFeedMark: Equatable {
    private let externalCommits: Int64
    private let pts: Int32?

    /// Read before the request goes out. `peerId` nil (a comment thread asked for by its channel post, whose group only
    /// the answer names): any commit of another process counts.
    init(transaction: Transaction, peerId: PeerId?) {
        self.externalCommits = transaction.externalCommitSequence()
        self.pts = peerId.flatMap { ForeignFeedMark.feedPts(transaction: transaction, peerId: $0) }
    }

    /// Whether another process may have moved the feed since this mark, read in the transaction that would store.
    func moved(transaction: Transaction, peerId: PeerId?) -> Bool {
        if transaction.externalCommitSequence() == self.externalCommits {
            return false
        }
        guard let peerId else {
            return true
        }
        return ForeignFeedMark.feedPts(transaction: transaction, peerId: peerId) != self.pts
    }

    /// A channel's own pts; the account's for private chats and basic groups.
    private static func feedPts(transaction: Transaction, peerId: PeerId) -> Int32? {
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            return (transaction.getPeerChatState(peerId) as? ChannelState)?.pts
        }
        return (transaction.getState() as? AuthorizedAccountState)?.state?.pts
    }
}

private struct FeedMovedByAnotherProcess: Error {
}

/// `attempt`, a request and its store, started again from its request each time it reports that it stored nothing because
/// another process moved the feed meanwhile (the closure it is given, called before its value); the old path's fills and
/// revalidations. The core path's machine asks again itself (its commit is `raced`). It never gives up; the wait grows
/// to 5 s.
func askingAgainWhenAnotherProcessMovesTheFeed<T>(describe: @escaping () -> String, _ attempt: @escaping (_ moved: @escaping () -> Void) -> Signal<T, NoError>) -> Signal<T, NoError> {
    let guarded = deferred { () -> Signal<T, FeedMovedByAnotherProcess> in
        let moved = Atomic<Bool>(value: false)
        return attempt({
            let _ = moved.swap(true)
        })
        |> castError(FeedMovedByAnotherProcess.self)
        |> mapToSignal { value -> Signal<T, FeedMovedByAnotherProcess> in
            if moved.with({ $0 }) {
                return .fail(FeedMovedByAnotherProcess())
            }
            return .single(value)
        }
    }
    return retryingOnError(guarded, retryDelay: { _, failures in
        Logger.shared.log("State", "\(describe()): another process moved the chat's feed since it was sent; storing nothing, asking again (\(failures))")
        return min(5.0, 0.2 * Double(failures))
    })
    |> `catch` { _ -> Signal<T, NoError> in
        // Never: every failure above has a delay.
        return .never()
    }
}
