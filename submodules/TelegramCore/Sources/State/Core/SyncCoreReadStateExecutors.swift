import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit

// The read state's machine's executors on the core path (M6a, `docs/state-sync.md`, "The core path"). A slot is a chat
// (Postbox's synchronize-read-state table: a push of the local read state, or a validation) or a thread of one (a forum
// topic, a comment thread, a monoforum's saved dialog: `PreferencesKeys.pendingThreadReads`, pushes only). Each request
// is sent once (the machine retries with the account's backoff): a push is `messages.readHistory` /
// `channels.readHistory` (+ `markDialogUnread`) or `messages.readEncryptedHistory` for a chat, `messages.readDiscussion`
// / `messages.readSavedHistory` for a thread; a validation is today's `getHistory(limit 1)` then `getPeerDialogs`. An
// error is transient or definite as the history fills classify it (`historyFillRequestErrorIsDefinite`). The commit is
// one transaction guarded by the store's local mark (at or below the plan's, else nothing is written: a newer local read
// or a newer read update from the server wins; the machine's ruling 4) and writes from the host's own record of the
// answer (ruling 7), as the old path writes: a push settles the stored operation, a validation stores the server's read
// state over the stored outgoing mark, a definite answer settles it, logged. `managedSynchronizePeerReadStates` and
// `managedThreadReadPushes` feed the stored operations instead of running them.

/// A read-state slot as the host knows it: a chat, and a thread of it (none: the chat itself).
struct SyncCoreReadStateSlot: Hashable {
    let peerId: PeerId
    let threadId: Int64?

    init(peerId: PeerId, threadId: Int64?) {
        self.peerId = peerId
        self.threadId = threadId
    }

    init(_ key: SyncCoreReadStateKey) {
        self.peerId = PeerId(Int64(bitPattern: key.peer))
        self.threadId = key.thread.map { Int64(bitPattern: $0) }
    }

    var key: SyncCoreReadStateKey {
        return SyncCoreReadStateKey(peer: UInt64(bitPattern: self.peerId.toInt64()), thread: self.threadId.map { UInt64(bitPattern: $0) })
    }
}

/// What the store holds for a slot: a push of the local mark `mark`, or a validation (`mark` the local mark).
struct SyncCoreReadStateStored: Equatable {
    let mark: UInt64
    let push: Bool
}

/// A message id as a read mark (ids are positive; a negative one counts as nothing read).
func syncCoreReadMark(_ id: Int32) -> UInt64 {
    return UInt64(max(0, id))
}

/// The chat's local read state that a push sends: the cloud namespace's, or a secret chat's incoming one.
func syncCoreLocalReadState(transaction: Transaction, peerId: PeerId) -> (MessageId.Namespace, PeerReadState)? {
    guard let readStates = transaction.getPeerReadStates(peerId) else {
        return nil
    }
    for (namespace, readState) in readStates {
        if namespace == Namespaces.Message.Cloud || namespace == Namespaces.Message.SecretIncoming {
            return (namespace, readState)
        }
    }
    return nil
}

/// A read state's incoming mark as the machine compares it: the read id, or a secret chat's read date (the index's
/// rest is compared by the commit's own check, `pushedReadStateCoversLocalMark`).
func syncCoreReadMark(_ readState: PeerReadState?) -> UInt64 {
    switch readState {
    case let .idBased(maxIncomingReadId, _, _, _, _)?:
        return syncCoreReadMark(maxIncomingReadId)
    case let .indexBased(maxIncomingReadIndex, _, _, _)?:
        return syncCoreReadMark(maxIncomingReadIndex.timestamp)
    case nil:
        return 0
    }
}

/// The chat's stored operation as the machine takes it, with its local mark; nil when none is stored.
func syncCoreStoredReadState(transaction: Transaction, peerId: PeerId, operation: PeerReadStateSynchronizationOperation?) -> SyncCoreReadStateStored? {
    guard let operation else {
        return nil
    }
    let mark = syncCoreReadMark(syncCoreLocalReadState(transaction: transaction, peerId: peerId)?.1)
    switch operation {
    case .Push:
        return SyncCoreReadStateStored(mark: mark, push: true)
    case .Validate:
        return SyncCoreReadStateStored(mark: mark, push: false)
    }
}

/// The host's record of an answer, which the commit writes from (never the machine's numbers).
final class SyncCoreReadStateAnswerBox {
    enum Content {
        /// Nothing to send or to write (a chat that keeps no read state or has none, a secret chat's validation, no
        /// dialog on the server): the commit settles the stored operation.
        case nothing
        /// The chat's local read state, which the server now has.
        case pushed(namespace: MessageId.Namespace, state: PeerReadState)
        /// The server's read state (`getPeerDialogs`), read after `resetEpoch` account resets.
        case server(state: PeerReadState, resetEpoch: Int)
        /// A thread read up to `maxId`, which the server now has.
        case threadPushed(maxId: Int32)
    }

    let content: Content

    init(_ content: Content) {
        self.content = content
    }
}

private func syncCoreReadStateRequest<T>(_ request: Signal<T, MTRpcError>) -> Signal<T, SyncCoreRequestError> {
    return request
    |> mapError { error -> SyncCoreRequestError in
        return syncCoreHistoryFailure(error)
    }
}

/// An answer that ends a request whatever it carried: the request's error, as the machine takes it.
private func syncCoreReadStateAnswer(_ signal: Signal<SyncCoreReadStateAnswer, SyncCoreRequestError>) -> Signal<SyncCoreReadStateAnswer, NoError> {
    return signal
    |> `catch` { error -> Signal<SyncCoreReadStateAnswer, NoError> in
        return .single(.failed(error: error))
    }
}

private let syncCoreReadStatePeerNotStored = SyncCoreRequestError.definite(code: 0, description: "the peer is not stored")

/// A chat's push: its local read state, read now, sent once.
private func syncCorePeerReadPush(postbox: Postbox, network: Network, peerId: PeerId, addUpdateGroups: @escaping ([UpdateGroup]) -> Void) -> Signal<SyncCoreReadStateAnswer, NoError> {
    return ayuGramReadStateGated(syncCorePeerReadPushAyuGramSource(postbox: postbox, network: network, peerId: peerId, addUpdateGroups: addUpdateGroups), postbox: postbox, peerId: peerId, maxId: 1)
}

private func syncCorePeerReadPushAyuGramSource(postbox: Postbox, network: Network, peerId: PeerId, addUpdateGroups: @escaping ([UpdateGroup]) -> Void) -> Signal<SyncCoreReadStateAnswer, NoError> {
    return postbox.transaction { transaction -> (Peer?, (MessageId.Namespace, PeerReadState)?) in
        return (transaction.getPeer(peerId), syncCoreLocalReadState(transaction: transaction, peerId: peerId))
    }
    |> mapToSignal { peer, local -> Signal<SyncCoreReadStateAnswer, NoError> in
        guard let peer else {
            return .single(.failed(error: syncCoreReadStatePeerNotStored))
        }
        guard peerKeepsReadState(peer), let (namespace, readState) = local else {
            return .single(.pushed(content: SyncCoreReadStateAnswerBox(.nothing)))
        }
        let pushed = SyncCoreReadStateAnswerBox(.pushed(namespace: namespace, state: readState))
        let sent: Signal<Void, SyncCoreRequestError>
        if peerId.namespace == Namespaces.Peer.SecretChat {
            // A read date of zero (nothing read yet, or a push no read accompanied) is not one the server takes
            // (MAX_DATE_INVALID): nothing to send, as on the old path.
            guard case let .indexBased(maxIncomingReadIndex, _, _, _) = readState, maxIncomingReadIndex.timestamp > 0 else {
                return .single(.pushed(content: pushed))
            }
            guard let inputPeer = apiInputSecretChat(peer) else {
                return .single(.failed(error: .transient))
            }
            sent = syncCoreReadStateRequest(network.request(Api.functions.messages.readEncryptedHistory(peer: inputPeer, maxDate: maxIncomingReadIndex.timestamp)))
            |> map { _ -> Void in
                return Void()
            }
        } else {
            guard case let .idBased(maxIncomingReadId, _, _, _, markedUnread) = readState else {
                return .single(.pushed(content: pushed))
            }
            guard let inputPeer = apiInputPeer(peer) else {
                return .single(.failed(error: .transient))
            }
            let read: Signal<Void, SyncCoreRequestError>
            switch inputPeer {
            case let .inputPeerChannel(inputPeerChannelData):
                read = syncCoreReadStateRequest(network.request(Api.functions.channels.readHistory(channel: Api.InputChannel.inputChannel(.init(channelId: inputPeerChannelData.channelId, accessHash: inputPeerChannelData.accessHash)), maxId: maxIncomingReadId)))
                |> map { _ -> Void in
                    return Void()
                }
            default:
                read = syncCoreReadStateRequest(network.request(Api.functions.messages.readHistory(peer: inputPeer, maxId: maxIncomingReadId)))
                |> map { result -> Void in
                    switch result {
                    case let .affectedMessages(affectedMessagesData):
                        addUpdateGroups([.updatePts(pts: affectedMessagesData.pts, ptsCount: affectedMessagesData.ptsCount)])
                    }
                    return Void()
                }
            }
            if markedUnread {
                sent = read
                |> mapToSignal { _ -> Signal<Void, SyncCoreRequestError> in
                    return syncCoreReadStateRequest(network.request(Api.functions.messages.markDialogUnread(flags: 1 << 0, parentPeer: nil, peer: .inputDialogPeer(.init(peer: inputPeer)))))
                    |> map { _ -> Void in
                        return Void()
                    }
                }
            } else {
                sent = read
            }
        }
        return ayuGramReadStateGated(syncCoreReadStateAnswer(sent
        |> map { _ -> SyncCoreReadStateAnswer in
            return .pushed(content: pushed)
        }), postbox: postbox, peerId: peerId, readState: readState)
    }
}

/// A chat's validation, as the old path's (`dialogReadState`): the dialog's top message (`getHistory`, limit 1), then
/// its read state (`getPeerDialogs`), each sent once. A chat with nothing to validate answers with its local mark and
/// nothing to write (`nothing`), so the commit settles the operation unless a newer read came.
private func syncCorePeerReadValidation(postbox: Postbox, network: Network, accountPeerId: PeerId, peerId: PeerId, resetEpoch: Int) -> Signal<SyncCoreReadStateAnswer, NoError> {
    return postbox.transaction { transaction -> (Peer?, UInt64) in
        return (transaction.getPeer(peerId), syncCoreReadMark(syncCoreLocalReadState(transaction: transaction, peerId: peerId)?.1))
    }
    |> mapToSignal { peer, localMark -> Signal<SyncCoreReadStateAnswer, NoError> in
        let nothing: SyncCoreReadStateAnswer = .state(mark: localMark, content: SyncCoreReadStateAnswerBox(.nothing))
        guard let peer else {
            return .single(.failed(error: syncCoreReadStatePeerNotStored))
        }
        // A secret chat has no dialog on the server, and a channel the account is not a member of no read state
        // (NonMemberChannelReadState.swift): nothing to validate, as on the old path.
        if peerId.namespace == Namespaces.Peer.SecretChat || !peerKeepsReadState(peer) {
            return .single(nothing)
        }
        guard let inputPeer = apiInputPeer(peer) else {
            return .single(.failed(error: .transient))
        }
        let topMessage = syncCoreReadStateRequest(network.request(Api.functions.messages.getHistory(peer: inputPeer, offsetId: Int32.max, offsetDate: Int32.max, addOffset: 0, limit: 1, maxId: Int32.max, minId: 1, hash: 0)))
        |> map { result -> Bool in
            let apiMessages: [Api.Message]
            switch result {
            case let .channelMessages(data):
                apiMessages = data.messages
            case let .messages(data):
                apiMessages = data.messages
            case let .messagesSlice(data):
                apiMessages = data.messages
            case .messagesNotModified:
                apiMessages = []
            }
            return apiMessages.first?.timestamp != nil
        }
        return syncCoreReadStateAnswer(topMessage
        |> mapToSignal { hasTopMessage -> Signal<SyncCoreReadStateAnswer, SyncCoreRequestError> in
            guard hasTopMessage else {
                // No dialog: nothing to validate.
                return .single(nothing)
            }
            return syncCoreReadStateRequest(network.request(Api.functions.messages.getPeerDialogs(peers: [.inputDialogPeer(.init(peer: inputPeer))])))
            |> mapToSignal { result -> Signal<SyncCoreReadStateAnswer, SyncCoreRequestError> in
                switch result {
                case let .peerDialogs(data):
                    guard let dialog = data.dialogs.first(where: { $0.peerId == peerId }) else {
                        // The answer leaves the chat out: asked again after the backoff, as the old path's `.retry`.
                        return .fail(.transient)
                    }
                    switch dialog {
                    case let .dialog(dialogData):
                        let state: PeerReadState = .idBased(maxIncomingReadId: dialogData.readInboxMaxId, maxOutgoingReadId: dialogData.readOutboxMaxId, maxKnownId: dialogData.topMessage, count: dialogData.unreadCount, markedUnread: (dialogData.flags & (1 << 3)) != 0)
                        let answer: SyncCoreReadStateAnswer = .state(mark: syncCoreReadMark(dialogData.readInboxMaxId), content: SyncCoreReadStateAnswerBox(.server(state: state, resetEpoch: resetEpoch)))
                        // The dialog's draft, non-empty and newer than the local one (finding A; owner, 2026-11-05: "Apply
                        // it (Recommended)"), as the old path's validation applies it.
                        let draft = dialogData.draft
                        return postbox.transaction { transaction -> Void in
                            _internal_applyFetchedDialogDraft(transaction: transaction, accountPeerId: accountPeerId, peerId: peerId, threadId: nil, draft: draft)
                        }
                        |> castError(SyncCoreRequestError.self)
                        |> map { _ -> SyncCoreReadStateAnswer in
                            return answer
                        }
                    case .dialogCommunity:
                        return .single(nothing)
                    case .dialogFolder:
                        return .fail(.transient)
                    }
                }
            }
        })
    }
}

private enum SyncCoreThreadReadRequest {
    case discussion(Api.InputPeer)
    case savedHistory(Api.InputPeer, Api.InputPeer)
}

/// A thread's push of `maxId`, sent once: `messages.readSavedHistory` for a monoforum (the thread is the sub-peer),
/// `messages.readDiscussion` otherwise (`PendingThreadReads.swift`). A chat or sub-peer that is not stored or cannot be
/// named is a definite answer (the old path drops it, logged).
private func syncCoreThreadReadPush(postbox: Postbox, network: Network, peerId: PeerId, threadId: Int64, maxId: Int32) -> Signal<SyncCoreReadStateAnswer, NoError> {
    return ayuGramReadStateGated(syncCoreThreadReadPushAyuGramSource(postbox: postbox, network: network, peerId: peerId, threadId: threadId, maxId: maxId), postbox: postbox, peerId: peerId, maxId: maxId)
}

private func syncCoreThreadReadPushAyuGramSource(postbox: Postbox, network: Network, peerId: PeerId, threadId: Int64, maxId: Int32) -> Signal<SyncCoreReadStateAnswer, NoError> {
    return postbox.transaction { transaction -> SyncCoreThreadReadRequest? in
        guard let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer) else {
            return nil
        }
        if peer.isMonoForum {
            guard let subPeer = transaction.getPeer(PeerId(threadId)).flatMap(apiInputPeer) else {
                return nil
            }
            return .savedHistory(inputPeer, subPeer)
        }
        return .discussion(inputPeer)
    }
    |> mapToSignal { request -> Signal<SyncCoreReadStateAnswer, NoError> in
        let sent: Signal<Void, SyncCoreRequestError>
        switch request {
        case nil:
            return .single(.failed(error: .definite(code: 0, description: "the chat or its sub-peer is not stored or cannot be named")))
        case let .discussion(inputPeer)?:
            sent = syncCoreReadStateRequest(network.request(Api.functions.messages.readDiscussion(peer: inputPeer, msgId: Int32(clamping: threadId), readMaxId: maxId)))
            |> map { _ -> Void in
                return Void()
            }
        case let .savedHistory(inputPeer, subPeer)?:
            sent = syncCoreReadStateRequest(network.request(Api.functions.messages.readSavedHistory(parentPeer: inputPeer, peer: subPeer, maxId: maxId)))
            |> map { _ -> Void in
                return Void()
            }
        }
        return syncCoreReadStateAnswer(sent
        |> map { _ -> SyncCoreReadStateAnswer in
            return .pushed(content: SyncCoreReadStateAnswerBox(.threadPushed(maxId: maxId)))
        })
    }
}

/// The thread's queued read mark (`PreferencesKeys.pendingThreadReads`), nil when none is queued.
private func syncCoreQueuedThreadRead(transaction: Transaction, peerId: PeerId, threadId: Int64) -> Int32? {
    let items = transaction.getPreferencesEntry(key: PreferencesKeys.pendingThreadReads)?.get(PendingThreadReads.self)?.items ?? []
    return items.first(where: { $0.peerId == peerId.toInt64() && $0.threadId == threadId })?.maxId
}

/// Drops the thread's queued read when it is at or below `maxId` (a higher one queued since stays).
private func syncCoreSettleThreadRead(transaction: Transaction, peerId: PeerId, threadId: Int64, maxId: Int32) {
    transaction.updatePreferencesEntry(key: PreferencesKeys.pendingThreadReads, { entry in
        let items = entry?.get(PendingThreadReads.self)?.items ?? []
        let updated = items.filter { !($0.peerId == peerId.toInt64() && $0.threadId == threadId && $0.maxId <= maxId) }
        if updated == items {
            return entry
        }
        return PreferencesEntry(PendingThreadReads(items: updated))
    })
}

extension AccountStateManager.Impl {
    /// `send`: the slot's request, sent once (`syncCorePeerReadPush`, `syncCorePeerReadValidation`,
    /// `syncCoreThreadReadPush`); its answer, or its error as the machine takes it, is fed back.
    func syncCoreReadStateSend(_ host: SyncCoreHost, token: SyncCoreToken, slot: SyncCoreReadStateSlot, request: SyncCoreReadStateRequest) {
        let queue = self.queue
        let signal: Signal<SyncCoreReadStateAnswer, NoError>
        if let threadId = slot.threadId {
            switch request {
            case let .push(mark):
                signal = syncCoreThreadReadPush(postbox: self.postbox, network: self.network, peerId: slot.peerId, threadId: threadId, maxId: Int32(clamping: mark))
            case .validate:
                // A thread has nothing to validate (its reads are pushes only): the server is taken to have nothing,
                // so a queued mark above it is pushed.
                signal = .single(.state(mark: 0, content: SyncCoreReadStateAnswerBox(.nothing)))
            }
        } else {
            switch request {
            case .push:
                signal = syncCorePeerReadPush(postbox: self.postbox, network: self.network, peerId: slot.peerId, addUpdateGroups: { [weak self] groups in
                    self?.addUpdateGroups(groups)
                })
            case .validate:
                signal = syncCorePeerReadValidation(postbox: self.postbox, network: self.network, accountPeerId: self.accountPeerId, peerId: slot.peerId, resetEpoch: self.chatListResetEpoch.with { $0 })
            }
        }
        host.readStateInFlight(token).set(signal.start(next: { [weak host] answer in
            queue.async {
                host?.feedReadState(.answered(token: token, answer: answer))
            }
        }))
    }

    /// `commit`: one transaction, guarded by the store's local mark (at or below the plan's, else `superseded` and
    /// nothing written), writing from the answer's record: a push settles the stored operation when the local state is
    /// still covered by the one pushed (`pushedReadStateCoversLocalMark`), or, queued to sync after it (`thenSync`),
    /// turns it into a validation; a validation stores the server's read state over the stored outgoing mark (unless an
    /// account reset committed since it was sent), as the old path's `validatePeerReadState`; a definite answer settles
    /// it, logged. A superseded commit, and a push turned into a validation, hand the slot's stored operation back to the
    /// machine.
    func syncCoreReadStateCommit(_ host: SyncCoreHost, token: SyncCoreToken, plan: SyncCoreReadStatePlan) {
        let queue = self.queue
        let key: SyncCoreReadStateKey
        let mark: UInt64
        let content: SyncCoreReadStateAnswerBox.Content
        switch plan {
        case let .pushed(planKey, planMark, planContent), let .validated(planKey, planMark, planContent):
            key = planKey
            mark = planMark
            if let box = planContent as? SyncCoreReadStateAnswerBox {
                content = box.content
            } else {
                assertionFailure("a read-state answer that is not a SyncCoreReadStateAnswerBox")
                content = .nothing
            }
        case let .rejected(planKey, planMark, error):
            key = planKey
            mark = planMark
            content = .nothing
            Logger.shared.log("SynchronizePeerReadStates", "SyncCoreHost: \(SyncCoreReadStateSlot(planKey)) up to \(planMark): a definite answer (\(error)); not asked again")
        }
        let committedPush: Bool
        if case .pushed = plan {
            committedPush = true
        } else {
            committedPush = false
        }
        let slot = SyncCoreReadStateSlot(key)
        let chatListResetEpoch = self.chatListResetEpoch
        let signal = self.postbox.transaction { transaction -> (SyncCoreReadStateCommitResult, SyncCoreReadStateStored?) in
            if let threadId = slot.threadId {
                if let queued = syncCoreQueuedThreadRead(transaction: transaction, peerId: slot.peerId, threadId: threadId), syncCoreReadMark(queued) > mark {
                    return (.superseded, SyncCoreReadStateStored(mark: syncCoreReadMark(queued), push: true))
                }
                syncCoreSettleThreadRead(transaction: transaction, peerId: slot.peerId, threadId: threadId, maxId: Int32(clamping: mark))
                return (.applied, nil)
            }
            let peerId = slot.peerId
            let superseded = { (reason: String) -> (SyncCoreReadStateCommitResult, SyncCoreReadStateStored?) in
                Logger.shared.log("SynchronizePeerReadStates", "SyncCoreHost: \(peerId) up to \(mark): \(reason), writing nothing")
                return (.superseded, syncCoreStoredReadState(transaction: transaction, peerId: peerId, operation: transaction.getIncomingReadStateSynchronizationOperation(peerId)))
            }
            let local = syncCoreLocalReadState(transaction: transaction, peerId: peerId)
            if syncCoreReadMark(local?.1) > mark {
                return superseded("the local read mark moved past it (\(String(describing: local?.1)))")
            }
            switch content {
            case .nothing, .threadPushed:
                // A push with nothing to send (no read state stored) queued to sync after it is validated, as on the old
                // path: the server's read state is what the chat lacks. A chat that keeps no read state (a non-member
                // channel's) or a secret chat's is settled (`testAPushWithNothingToPushQueuedToSyncAfterItIsValidated`).
                if committedPush, case .nothing = content, peerId.namespace != Namespaces.Peer.SecretChat, case .Push(_, true)? = transaction.getIncomingReadStateSynchronizationOperation(peerId), let peer = transaction.getPeer(peerId), peerKeepsReadState(peer) {
                    transaction.setNeedsIncomingReadStateSynchronization(peerId)
                    return (.applied, syncCoreStoredReadState(transaction: transaction, peerId: peerId, operation: .Validate))
                }
                transaction.confirmSynchronizedIncomingReadState(peerId)
            case let .pushed(namespace, pushed):
                if let current = transaction.getPeerReadStates(peerId)?.first(where: { $0.0 == namespace })?.1, !pushedReadStateCoversLocalMark(local: current, pushed: pushed) {
                    return superseded("the local read state is not the one pushed (\(current) over \(pushed))")
                }
                // A push queued to sync after it (`thenSync`: a writer that kept the local mark over an answer it could not
                // vouch for, the account reset among them) is validated once the server has it, as the old path's
                // synchronizer does (`pushPeerReadState`, then `validatePeerReadState`): the validation goes back to the
                // machine as the store's operation (`testAPushQueuedToSyncAfterItIsValidatedOnceItCommits`).
                if case .Push(_, true)? = transaction.getIncomingReadStateSynchronizationOperation(peerId) {
                    transaction.setNeedsIncomingReadStateSynchronization(peerId)
                    return (.applied, syncCoreStoredReadState(transaction: transaction, peerId: peerId, operation: .Validate))
                }
                transaction.confirmSynchronizedIncomingReadState(peerId)
            case let .server(readState, resetEpoch):
                if chatListResetEpoch.with({ $0 }) != resetEpoch {
                    return superseded("an account reset committed since the validation was sent")
                }
                // As `validatePeerReadState` writes: the server's state over the stored outgoing mark, a local mark
                // ahead of the server's kept with its push (R-2, R-3).
                var updatedReadState = readState
                if case let .idBased(updatedMaxIncomingReadId, updatedMaxOutgoingReadId, updatedMaxKnownId, updatedCount, updatedMarkedUnread) = readState, let readStates = transaction.getPeerReadStates(peerId) {
                    for (namespace, state) in readStates {
                        if namespace == Namespaces.Message.Cloud {
                            switch state {
                            case let .idBased(_, maxOutgoingReadId, _, _, _):
                                updatedReadState = .idBased(maxIncomingReadId: updatedMaxIncomingReadId, maxOutgoingReadId: max(updatedMaxOutgoingReadId, maxOutgoingReadId), maxKnownId: updatedMaxKnownId, count: updatedCount, markedUnread: updatedMarkedUnread)
                            case .indexBased:
                                break
                            }
                            break
                        }
                    }
                }
                let localReadState = transaction.getPeerReadStates(peerId)?.first(where: { $0.0 == Namespaces.Message.Cloud })?.1
                if let kept = readStateKeepingLocalMark(local: localReadState, server: updatedReadState) {
                    resetIncomingReadStates(transaction: transaction, [peerId: [Namespaces.Message.Cloud: kept]], pushingLocalMarksOf: [peerId], keepingValidation: false)
                } else {
                    transaction.resetIncomingReadStates([peerId: [Namespaces.Message.Cloud: updatedReadState]])
                }
            }
            return (.applied, nil)
        }
        host.readStateInFlight(token).set(signal.start(next: { [weak host] result, stored in
            queue.async {
                guard let host else {
                    return
                }
                host.feedReadState(.committed(token: token, result: result))
                // The store's operation is the machine's again (its newer mark, or what the reset left).
                host.readStateCommitEnded(slot, stored: stored)
            }
        }))
    }
}
