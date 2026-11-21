import Foundation
import Postbox
import SwiftSignalKit

/// Numbers the open threads on the core path (`ReplyThreadHoleTracker.coreContext`, `AccountStateManager.showThreadHole`).
private let replyThreadCoreContexts = Atomic<Int>(value: 0)

/// The holes an open comment thread's view takes from the thread's stored `storedHoles`: those up to the thread's newest
/// comment known (the open's `maxMessageId`, or the newest stored when newer; above it the store's top hole stands for
/// nothing yet), without `excluded` (the opener's filled holes the store still holds).
func replyThreadViewHoles(storedHoles: IndexSet, newestStoredId: MessageId.Id?, maxMessageId: MessageId.Id?, excluded: IndexSet) -> IndexSet {
    let top = max(maxMessageId ?? 0, newestStoredId ?? 0)
    guard top > 0 else {
        return IndexSet()
    }
    var holes = storedHoles
    holes.remove(integersIn: Int(top) + 1 ..< Int(Int32.max))
    holes.subtract(excluded)
    return holes
}

/// An open comment thread's holes (the holes its `.external(.thread)` view takes: `ReplyThreadHistoryContext`'s
/// `state.holeIndices`) and their fills, apart from the context, which needs an `Account`, so the truth server's thread
/// views run the same code. Everything runs on `queue`; `updated` gets the holes the first time they are read and every
/// time they change.
///
/// The holes follow the store's (rule 31, docs/state-sync.md): Postbox applies no hole operation to an external view, so
/// every change of the thread's stored holes or newest message is read again (`PostboxViewKey.messageHistoryThreadHoles`)
/// and the view is made anew with them. A comment stored out of order above missing ones, holed below by its store, thus
/// waits for the hole's fill instead of standing beside the last one loaded; one delivered in order clears its own range
/// (Postbox's `.InOrder`) and shows at once.
final class ReplyThreadHoleTracker {
    private let queue: Queue
    private let postbox: Postbox
    private let network: Network
    private let accountPeerId: PeerId
    private let stateManager: AccountStateManager
    private let pendingReferences: PendingMessageReferences?
    private let peerId: PeerId
    private let threadId: Int64
    private let maxMessageId: MessageId.Id?
    private let updated: (IndexSet) -> Void

    /// On the core path (`usesLeanSyncCore`) the thread's hole goes to the history machine (`showThreadHole`) under this
    /// number, instead of being filled here.
    private let coreContext: Int?
    private var currentHole: (MessageHistoryHolesViewEntry, Disposable)?
    private var holes: IndexSet?
    /// The opener's filled holes (`ChatReplyThreadMessage.initialFilledHoles`) while the store still holds them: its close
    /// may land after the open. An id the store stops holding leaves, so a hole added there later counts.
    private var excluded: IndexSet

    private var storedHolesDisposable: Disposable?
    private var holesDisposable: Disposable?

    init(queue: Queue, postbox: Postbox, network: Network, accountPeerId: PeerId, stateManager: AccountStateManager, pendingReferences: PendingMessageReferences?, peerId: PeerId, threadId: Int64, maxMessage: MessageId?, initialFilledHoles: IndexSet, updated: @escaping (IndexSet) -> Void) {
        assert(queue.isCurrent())
        self.queue = queue
        self.postbox = postbox
        self.network = network
        self.accountPeerId = accountPeerId
        self.stateManager = stateManager
        self.pendingReferences = pendingReferences
        self.peerId = peerId
        self.threadId = threadId
        self.maxMessageId = maxMessage?.id
        self.excluded = initialFilledHoles
        self.updated = updated
        self.coreContext = stateManager.usesLeanSyncCore ? replyThreadCoreContexts.modify { $0 + 1 } : nil

        // The first read of a thread's holes makes it one hole when nothing has yet; the view never does.
        let key = PostboxViewKey.messageHistoryThreadHoles(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud)
        self.storedHolesDisposable = (postbox.transaction { transaction -> Void in
            let _ = transaction.getThreadIndexHoles(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud)
        }
        |> mapToSignal { _ -> Signal<MessageHistoryThreadHolesView?, NoError> in
            return postbox.combinedView(keys: [key])
            |> map { view -> MessageHistoryThreadHolesView? in
                return view.views[key] as? MessageHistoryThreadHolesView
            }
        }
        |> deliverOn(queue)).start(next: { [weak self] view in
            guard let self, let view else {
                return
            }
            self.takeStoredHoles(view.holes ?? IndexSet(integersIn: 1 ..< Int(Int32.max)), newestStoredId: view.newestId)
        })

        // On the core path the hole is matched by its peer too (H-f: a thread of another chat with the same id is not
        // this one's).
        let matchesPeer = self.coreContext != nil
        self.holesDisposable = (postbox.messageHistoryHolesView()
        |> map { view -> MessageHistoryHolesViewEntry? in
            return replyThreadHoleEntry(view.entries, peerId: peerId, threadId: threadId, matchesPeer: matchesPeer)
        }
        |> distinctUntilChanged
        |> deliverOn(queue)).start(next: { [weak self] entry in
            self?.setCurrentHole(entry: entry)
        })
    }

    deinit {
        self.dispose()
    }

    /// Stops reading and filling; the core path's machine forgets the thread's hole.
    func dispose() {
        if let coreContext = self.coreContext {
            self.stateManager.showThreadHole(context: coreContext, entry: nil)
        }
        self.currentHole?.1.dispose()
        self.currentHole = nil
        self.storedHolesDisposable?.dispose()
        self.holesDisposable?.dispose()
    }

    private func takeStoredHoles(_ stored: IndexSet, newestStoredId: MessageId.Id?) {
        self.excluded.formIntersection(stored)
        let holes = replyThreadViewHoles(storedHoles: stored, newestStoredId: newestStoredId, maxMessageId: self.maxMessageId, excluded: self.excluded)
        if self.holes != holes {
            self.holes = holes
            self.updated(holes)
        }
    }

    /// The view's first hole: on the core path the machine fills it, on the old path this; either way the holes follow
    /// the store's as the fill closes them.
    private func setCurrentHole(entry: MessageHistoryHolesViewEntry?) {
        if self.currentHole?.0 == entry {
            return
        }
        self.currentHole?.1.dispose()
        if let coreContext = self.coreContext {
            self.currentHole = entry.map { ($0, EmptyDisposable) }
            self.stateManager.showThreadHole(context: coreContext, entry: entry)
            return
        }
        if let entry {
            self.currentHole = (entry, self.fetchHole(entry: entry).start())
        } else {
            self.currentHole = nil
        }
    }

    private func fetchHole(entry: MessageHistoryHolesViewEntry) -> Signal<FetchMessageHistoryHoleResult?, NoError> {
        switch entry.hole {
        case let .peer(hole):
            let fetchCount = min(entry.count, 100)
            return fetchMessageHistoryHole(accountPeerId: self.accountPeerId, source: .network(self.network), postbox: self.postbox, peerInput: .direct(peerId: hole.peerId, threadId: hole.threadId), namespace: hole.namespace, direction: entry.direction, space: entry.space, count: fetchCount, pendingReferences: self.pendingReferences)
        }
    }
}
