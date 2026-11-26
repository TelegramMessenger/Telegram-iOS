import Foundation

/// One thread's stored holes and newest stored message (`PostboxViewKey.messageHistoryThreadHoles`), for a reader that
/// keeps a thread's holes outside a history view (TelegramCore's `ReplyThreadHoleTracker`: a comment thread's
/// `.external(.thread)` view takes its holes from it). Read again after every transaction with a hole operation of the
/// thread or a message operation of its chat. The view never initializes the thread's hole index (that first read
/// writes it as one hole): `holes` is nil until something else has.
final class MutableMessageHistoryThreadHolesView: MutablePostboxView {
    private let peerId: PeerId
    private let threadId: Int64
    private let namespace: MessageId.Namespace

    fileprivate var holes: IndexSet?
    fileprivate var newestId: MessageId.Id?

    init(postbox: PostboxImpl, peerId: PeerId, threadId: Int64, namespace: MessageId.Namespace) {
        self.peerId = peerId
        self.threadId = threadId
        self.namespace = namespace
        let _ = self.reload(postbox: postbox)
    }

    /// Reads the holes and the newest id again; true when either changed.
    private func reload(postbox: PostboxImpl) -> Bool {
        let holes: IndexSet?
        if postbox.messageHistoryMetadataTable.isThreadHoleIndexInitialized(peerId: self.peerId, threadId: self.threadId) {
            holes = postbox.messageHistoryThreadHoleIndexTable.closest(peerId: self.peerId, threadId: self.threadId, namespace: self.namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        } else {
            holes = nil
        }
        let newestId = postbox.messageHistoryThreadsTable.getTop(peerId: self.peerId, threadId: self.threadId, namespaces: [self.namespace])?.id.id
        if holes == self.holes && newestId == self.newestId {
            return false
        }
        self.holes = holes
        self.newestId = newestId
        return true
    }

    func replay(postbox: PostboxImpl, transaction: PostboxTransaction) -> Bool {
        var touched = transaction.currentOperationsByPeerId[self.peerId] != nil
        if !touched {
            touched = transaction.currentPeerHoleOperations.keys.contains(where: { key in
                return key.peerId == self.peerId && key.threadId == self.threadId && key.namespace == self.namespace
            })
        }
        return touched && self.reload(postbox: postbox)
    }

    func refreshDueToExternalTransaction(postbox: PostboxImpl) -> Bool {
        return self.reload(postbox: postbox)
    }

    func immutableView() -> PostboxView {
        return MessageHistoryThreadHolesView(self)
    }
}

public final class MessageHistoryThreadHolesView: PostboxView {
    /// The thread's stored holes; nil while its hole index is not initialized.
    public let holes: IndexSet?
    /// The id of the thread's newest stored message.
    public let newestId: MessageId.Id?

    init(_ view: MutableMessageHistoryThreadHolesView) {
        self.holes = view.holes
        self.newestId = view.newestId
    }
}
