import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

// The topic lists' machine's executors on the core path (M5c, `docs/state-sync.md`, "The core path"): a hole's page
// (`_internal_requestMessageHistoryThreads`, each request once: the machine retries) with the stored topics inside its
// span it leaves out, their confirmation (`getForumTopicsByID` / `getSavedDialogsByID`, sent once), and the page's commit,
// guarded in the write's own transaction by the account resets since it was sent, the peer's stored boundary and the
// answer's age (`applyLoadMessageHistoryThreadsResultMerging`). A forum page's pts goes to the channel machine.
// `managedForumTopicListHoles` feeds the holes its views show instead of filling them.

/// A topic-list hole as the machine knows it: its peer, and its boundary as three numbers that give it back (none:
/// from the top).
struct SyncCoreTopicListHoleKey: Hashable {
    let peer: UInt64
    /// The boundary's date, id and thread (none: from the top).
    let index: [UInt64]?

    init(_ entry: ForumTopicListHolesEntry) {
        self.peer = UInt64(bitPattern: entry.peerId.toInt64())
        self.index = entry.index.map { index in
            [UInt64(UInt32(bitPattern: index.timestamp)), UInt64(UInt32(bitPattern: index.messageId)), UInt64(bitPattern: index.threadId)]
        }
    }

    init(_ hole: SyncCoreTopicListHole) {
        self.peer = hole.peer
        self.index = hole.index.map { [$0.timestamp, $0.messageId, $0.thread] }
    }

    var hole: SyncCoreTopicListHole {
        return SyncCoreTopicListHole(peer: self.peer, index: self.index.map { SyncCoreTopicListTopicIndex(timestamp: $0[0], messageId: $0[1], thread: $0[2]) })
    }

    var peerId: PeerId {
        return PeerId(Int64(bitPattern: self.peer))
    }

    /// The entry back from its key.
    var entry: ForumTopicListHolesEntry {
        return ForumTopicListHolesEntry(peerId: self.peerId, index: self.index.map { index in
            StoredPeerThreadCombinedState.Index(timestamp: Int32(bitPattern: UInt32(truncatingIfNeeded: index[0])), threadId: Int64(bitPattern: index[2]), messageId: Int32(bitPattern: UInt32(truncatingIfNeeded: index[1])))
        })
    }
}

/// A page's answer as the confirmation and the commit take it: the page, its hole, when its request went out (the age
/// the write checks, `FetchedAnswerAge`) and the account resets committed by then (`chatListResetEpoch`: the account
/// reset wipes the topic lists, so a page sent before one writes nothing).
final class SyncCoreTopicListPageBox {
    let entry: ForumTopicListHolesEntry
    let result: LoadMessageHistoryThreadsResult
    let fetchStartedAt: Double
    let resetEpoch: Int
    /// The counter changes noted before the request went out (`Transaction.messageCounterChangeMark`).
    let counterMark: Int64?

    init(entry: ForumTopicListHolesEntry, result: LoadMessageHistoryThreadsResult, fetchStartedAt: Double, resetEpoch: Int, counterMark: Int64?) {
        self.entry = entry
        self.result = result
        self.fetchStartedAt = fetchStartedAt
        self.resetEpoch = resetEpoch
        self.counterMark = counterMark
    }
}

/// The stored topics of `peerId` inside a page's span the page leaves out: below the hole's boundary (none: from the
/// top) and not below the page's own boundary (complete: down to the bottom), and not among the page's topics.
func syncCoreTopicListLeftOut(transaction: Transaction, entry: ForumTopicListHolesEntry, result: LoadMessageHistoryThreadsResult) -> [Int64] {
    let pageThreads = Set(result.items.map(\.threadId))
    var lower: StoredPeerThreadCombinedState.Index?
    if let boundary = result.combinedState.validIndexBoundary, boundary.messageId != 1 {
        lower = boundary
    }
    var leftOut: [Int64] = []
    for item in transaction.getMessageHistoryThreadIndex(peerId: entry.peerId, limit: Int(Int32.max)) {
        if pageThreads.contains(item.threadId) {
            continue
        }
        let index = StoredPeerThreadCombinedState.Index(timestamp: item.index.timestamp, threadId: item.threadId, messageId: item.index.id.id)
        if let upper = entry.index, !(index < upper) {
            continue
        }
        if let lower, index < lower {
            continue
        }
        leftOut.append(item.threadId)
    }
    return leftOut
}

extension AccountStateManager.Impl {
    /// `send`: the hole's page from its boundary, sent once, with the stored topics inside its span it leaves out (read
    /// right after the answer).
    func syncCoreTopicListSend(_ host: any SyncCoreHosting, token: SyncCoreToken, entry: ForumTopicListHolesEntry) {
        let queue = self.queue
        let postbox = self.postbox
        let fetchStartedAt = FetchedAnswerAge.now()
        let resetEpoch = self.chatListResetEpoch.with { $0 }
        let counterMark = Atomic<Int64?>(value: nil)
        let accountPeerId = self.accountPeerId
        let network = self.network
        let signal = (postbox.transaction { transaction -> Void in
            let _ = counterMark.swap(transaction.messageCounterChangeMark())
        }
        |> castError(LoadMessageHistoryThreadsError.self)
        |> mapToSignal { _ -> Signal<LoadMessageHistoryThreadsResult, LoadMessageHistoryThreadsError> in
            return _internal_requestMessageHistoryThreads(accountPeerId: accountPeerId, postbox: postbox, network: network, peerId: entry.peerId, query: nil, offsetIndex: entry.index, limit: 100)
        })
        |> mapToSignal { result -> Signal<(LoadMessageHistoryThreadsResult, [Int64]), LoadMessageHistoryThreadsError> in
            return postbox.transaction { transaction -> (LoadMessageHistoryThreadsResult, [Int64]) in
                return (result, syncCoreTopicListLeftOut(transaction: transaction, entry: entry, result: result))
            }
            |> castError(LoadMessageHistoryThreadsError.self)
        }
        host.topicListInFlight(token).set(signal.start(next: { [weak host] result, leftOut in
            queue.async {
                let box = SyncCoreTopicListPageBox(entry: entry, result: result, fetchStartedAt: fetchStartedAt, resetEpoch: resetEpoch, counterMark: counterMark.with { $0 })
                host?.feedTopicList(.answered(token: token, answer: .page(content: box, leftOut: leftOut.map { UInt64(bitPattern: $0) })))
            }
        }, error: { [weak host] _ in
            queue.async {
                // The request reports no error code (`LoadMessageHistoryThreadsError.generic`): asked again after the
                // backoff, as every topic-list failure is (L-3).
                host?.feedTopicList(.answered(token: token, answer: .failed(error: .transient)))
            }
        }))
    }

    /// `confirm`: the topics a page left out, asked once by id; the answer is those the server has deleted
    /// (`forumTopicDeleted`; a saved dialog the answer does not hold). A topic the request cannot name is not asked and
    /// stays.
    func syncCoreTopicListConfirm(_ host: any SyncCoreHosting, token: SyncCoreToken, hole: SyncCoreTopicListHole, ids: [UInt64]) {
        let queue = self.queue
        let network = self.network
        let accountPeerId = self.accountPeerId
        let peerId = SyncCoreTopicListHoleKey(hole).peerId
        let threadIds = ids.map { Int64(bitPattern: $0) }
        let signal: Signal<[Int64], MTRpcError> = self.postbox.transaction { transaction -> (Peer?, [Int64: Peer]) in
            var threadPeers: [Int64: Peer] = [:]
            for threadId in threadIds {
                if let peer = transaction.getPeer(PeerId(threadId)) {
                    threadPeers[threadId] = peer
                }
            }
            return (transaction.getPeer(peerId), threadPeers)
        }
        |> castError(MTRpcError.self)
        |> mapToSignal { peer, threadPeers -> Signal<[Int64], MTRpcError> in
            guard let peer, let inputPeer = apiInputPeer(peer) else {
                return .single([])
            }
            let isSavedThreads = peerId == accountPeerId || ((peer as? TelegramChannel)?.flags.contains(.isMonoforum) ?? false)
            if isSavedThreads {
                var asked: [Int64] = []
                var inputPeers: [Api.InputPeer] = []
                for threadId in threadIds {
                    if let threadPeer = threadPeers[threadId], let inputThreadPeer = apiInputPeer(threadPeer) {
                        asked.append(threadId)
                        inputPeers.append(inputThreadPeer)
                    }
                }
                if inputPeers.isEmpty {
                    return .single([])
                }
                let parentPeer: Api.InputPeer? = peerId == accountPeerId ? nil : inputPeer
                return network.request(Api.functions.messages.getSavedDialogsByID(flags: parentPeer == nil ? 0 : 1 << 1, parentPeer: parentPeer, ids: inputPeers))
                |> map { result -> [Int64] in
                    var present = Set<Int64>()
                    let dialogs: [Api.SavedDialog]
                    switch result {
                    case let .savedDialogs(data):
                        dialogs = data.dialogs
                    case let .savedDialogsSlice(data):
                        dialogs = data.dialogs
                    case .savedDialogsNotModified:
                        // Nothing to tell: nothing is taken as deleted.
                        return []
                    }
                    for dialog in dialogs {
                        switch dialog {
                        case let .savedDialog(data):
                            present.insert(data.peer.peerId.toInt64())
                        case let .monoForumDialog(data):
                            present.insert(data.peer.peerId.toInt64())
                        }
                    }
                    return asked.filter { !present.contains($0) }
                }
            } else {
                return network.request(Api.functions.messages.getForumTopicsByID(peer: inputPeer, topics: threadIds.map { Int32(clamping: $0) }))
                |> map { result -> [Int64] in
                    var gone: [Int64] = []
                    for topic in result.payload.topics {
                        if case let .forumTopicDeleted(deleted) = topic {
                            gone.append(Int64(deleted.id))
                        }
                    }
                    return gone
                }
            }
        }
        host.topicListInFlight(token).set(signal.start(next: { [weak host] gone in
            queue.async {
                host?.feedTopicList(.confirmed(token: token, hole: hole, gone: gone.map { UInt64(bitPattern: $0) }))
            }
        }, error: { [weak host] _ in
            queue.async {
                host?.feedTopicList(.confirmFailed(token: token, error: .transient))
            }
        }))
    }

    /// `commit`: the page written in one transaction, guarded by the account resets since it was sent (none, or it writes
    /// nothing and is asked again), by the peer's stored boundary (still the hole's: a reset or a channel's topic reset
    /// in between wins) and by its age (an answer too old to store writes nothing: the hole is asked again). A forum
    /// page's pts goes to the channel machine (a too-long push carrying the pts: a poll unless the channel is past it),
    /// never into the store.
    func syncCoreTopicListCommit(_ host: any SyncCoreHosting, token: SyncCoreToken, plan: SyncCoreTopicListPlan) {
        let queue = self.queue
        let accountPeerId = self.accountPeerId
        guard let box = plan.content as? SyncCoreTopicListPageBox else {
            // Every page crosses with its box (`syncCoreTopicListSend`): nothing to write. Asked again, as the view
            // still shows the hole.
            host.feedTopicList(.committed(token: token, result: .boundaryMoved))
            host.wantTopicListHoleAgain(plan.hole)
            return
        }
        let entry = box.entry
        let openPeers = host.refsOpenPeers
        let skeletons = host.refsSkeletons
        let removed = plan.removed.map { Int64(bitPattern: $0) }
        let chatListResetEpoch = self.chatListResetEpoch
        let signal = self.postbox.transaction { transaction -> (SyncCoreTopicListCommitResult, Bool, (PeerId, Int32, SyncCoreChannelState?, Bool)?) in
            if chatListResetEpoch.with({ $0 }) != box.resetEpoch {
                Logger.shared.log("State", "SyncCoreHost: topic list \(entry.peerId) page from \(String(describing: entry.index)): an account reset committed since it was sent, writing nothing")
                return (.boundaryMoved, true, nil)
            }
            if transaction.getPeerThreadCombinedState(peerId: entry.peerId)?.validIndexBoundary != entry.index {
                Logger.shared.log("State", "SyncCoreHost: topic list \(entry.peerId) page from \(String(describing: entry.index)): the boundary moved, writing nothing")
                return (.boundaryMoved, false, nil)
            }
            if FetchedAnswerAge.isTooOldToStore(answeredAt: box.fetchStartedAt) {
                Logger.shared.log("State", "SyncCoreHost: topic list \(entry.peerId) page from \(String(describing: entry.index)): the answer is too old to store, writing nothing")
                return (.boundaryMoved, true, nil)
            }
            applyLoadMessageHistoryThreadsResultMerging(accountPeerId: accountPeerId, transaction: transaction, result: box.result, removed: removed, fetchStartedAt: box.fetchStartedAt, counterMark: box.counterMark)
            // What the page's top messages reference (their stories, reply targets, emoji) is registered as follow-ups
            // in its transaction, as the chat list's and the history's pages register theirs (M7b): a story no longer
            // live was never asked for (the truth server's stories wait, 2026-11-06).
            syncCoreRegisterReferences(transaction: transaction, messages: box.result.messages, openPeers: openPeers, skeletons: skeletons)
            var hint: (PeerId, Int32, SyncCoreChannelState?, Bool)?
            if let pts = box.result.pts, entry.peerId.namespace == Namespaces.Peer.CloudChannel {
                let stored = (transaction.getPeerChatState(entry.peerId) as? ChannelState).map(SyncCoreChannelState.init)
                let reachable = transaction.getPeer(entry.peerId).flatMap { apiInputChannel($0) } != nil
                hint = (entry.peerId, pts, stored, reachable)
            }
            return (.applied, false, hint)
        }
        host.topicListInFlight(token).set(signal.start(next: { [weak host] result, askAgain, hint in
            queue.async {
                guard let host else {
                    return
                }
                if host.observes {
                    let positions = hint.map { peerId, pts, stored, reachable in
                        [SyncCoreOnePosition(channel: SyncCoreChannelId(peerId.id._internalGetInt64Value()), stored: stored, reachable: reachable, pts: syncCoreField(pts), source: SyncCoreGroupsBox(groups: []))]
                    } ?? []
                    host.pageCommitted(.topicList(input: .committed(token: token, result: result)), positions: positions)
                } else {
                    if let (peerId, pts, stored, reachable) = hint {
                        host.feedChannel(.pushed(group: .tooLong(channel: SyncCoreChannelId(peerId.id._internalGetInt64Value()), stored: stored, reachable: reachable, pts: syncCoreField(pts)), source: SyncCoreGroupsBox(groups: [])))
                    }
                    host.feedTopicList(.committed(token: token, result: result))
                }
                // An answer too old to store, or sent before an account reset, wrote nothing and the machine forgot its
                // hole, which the view may still show: it is wanted again.
                if askAgain {
                    host.wantTopicListHoleAgain(plan.hole)
                }
            }
        }))
    }
}
