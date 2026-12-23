import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit

// The history machine's executors on the core path (M5 Task 6, `docs/state-sync.md`, "The core path"): a hole's request
// built from the machine's bounds (`historyFillRequest`: `getHistory`'s rule for every kind, H-e) and sent once (the
// machine backs off), its answer parsed as the old path parses it (`parseHistoryFillAnswer`); the stored candidates the
// answer leaves out, read for the machine's confirmation; the commit, guarded by what the host observed itself in the
// write's own transaction and written as the old path writes it (`historyFillStore`). `ManagedMessageHistoryHoles` feeds
// the holes its views show instead of filling them.

/// A hole's space with its namespace, interned by the host per session: the machine's key reads it as a number.
struct SyncCoreHistorySpace: Hashable {
    let namespace: MessageId.Namespace
    let space: MessageHistoryHoleOperationSpace
}

/// A machine entry as a dictionary key (the generated `SyncCoreHistoryEntry` is not `Hashable`).
struct SyncCoreHistoryEntryKey: Hashable {
    let peer: UInt64
    let thread: UInt64?
    let space: UInt64
    let around: Bool
    let start: UInt64
    let finish: UInt64
    let count: UInt64
    let aroundInfers: Bool
    let sparseAround: Bool
    let implicit: Bool
    let reconciles: Bool
    let validates: Bool
    let occupied: Bool

    init(_ entry: SyncCoreHistoryEntry) {
        self.peer = entry.key.peer
        self.thread = entry.key.thread
        self.space = entry.key.space
        switch entry.direction {
        case let .range(start, finish):
            self.around = false
            self.start = start
            self.finish = finish
        case let .around(anchor):
            self.around = true
            self.start = anchor
            self.finish = 0
        }
        self.count = entry.count
        self.aroundInfers = entry.shape.aroundInfers
        self.sparseAround = entry.shape.sparseAround
        self.implicit = entry.shape.implicit
        self.reconciles = entry.shape.reconciles
        self.validates = entry.shape.validates
        self.occupied = entry.shape.occupied
    }

    /// For the log: the peer, thread and space, the direction and the count.
    var historyDescription: String {
        let direction = self.around ? "around \(self.start)" : "\(self.start)...\(self.finish)"
        return "peer \(self.peer) thread \(self.thread.map { "\($0)" } ?? "-") space \(self.space) \(direction) count \(self.count)"
    }

    var entry: SyncCoreHistoryEntry {
        return SyncCoreHistoryEntry(
            key: SyncCoreHistoryKey(peer: self.peer, thread: self.thread, space: self.space),
            direction: self.around ? .around(anchor: self.start) : .range(start: self.start, finish: self.finish),
            count: self.count,
            shape: SyncCoreHistoryShape(aroundInfers: self.aroundInfers, sparseAround: self.sparseAround, implicit: self.implicit, reconciles: self.reconciles, validates: self.validates, occupied: self.occupied)
        )
    }
}

private func syncCoreHistoryId(_ id: MessageId.Id) -> UInt64 {
    return UInt64(clamping: Int64(id))
}

/// The machine's entry for a view's hole: the peer, the thread and the interned space; the direction by ids; the count;
/// and the facts `fetchMessageHistoryHole` reads about it (its shape): `aroundHoleFillRange` applies to a direct
/// no-thread everywhere Cloud fill, the sparse around rule to a thread or sub-peer (every hole with a thread is one) or a
/// custom tag, live locations close everything, and `historyFillReconciles` (`userIsForum`: the peer is a user with a
/// forum, which never reconciles). `occupied`: the thread opener's fill of a thread the server reported comments for (M5b,
/// T-2), whose empty page closes nothing.
func syncCoreHistoryEntry(_ viewEntry: MessageHistoryHolesViewEntry, space: UInt64, userIsForum: Bool, occupied: Bool = false) -> SyncCoreHistoryEntry {
    let hole: MessageHistoryViewPeerHole
    switch viewEntry.hole {
    case let .peer(peerHole):
        hole = peerHole
    }
    let direction: SyncCoreHistoryDirection
    switch viewEntry.direction {
    case let .range(start, end):
        direction = .range(start: syncCoreHistoryId(start.id), finish: syncCoreHistoryId(end.id))
    case let .aroundId(id):
        direction = .around(anchor: syncCoreHistoryId(id.id))
    }
    var isCustomTag = false
    var isLiveLocation = false
    switch viewEntry.space {
    case .everywhere:
        break
    case let .tag(tag):
        isLiveLocation = tag == .liveLocation
    case .customTag:
        isCustomTag = true
    }
    var isEverywhere = false
    if case .everywhere = viewEntry.space {
        isEverywhere = true
    }
    // `historyFillReconciles`, from the hole and what the host read of its peer.
    var reconciles = false
    if hole.threadId == nil && hole.namespace == Namespaces.Message.Cloud && !isCustomTag && !isLiveLocation {
        if hole.peerId.namespace == Namespaces.Peer.CloudGroup {
            reconciles = true
        } else if hole.peerId.namespace == Namespaces.Peer.CloudUser {
            reconciles = !userIsForum
        }
    }
    return SyncCoreHistoryEntry(
        key: SyncCoreHistoryKey(peer: UInt64(bitPattern: hole.peerId.toInt64()), thread: hole.threadId.map { UInt64(bitPattern: $0) }, space: space),
        direction: direction,
        count: UInt64(clamping: viewEntry.count),
        shape: SyncCoreHistoryShape(
            aroundInfers: hole.threadId == nil && isEverywhere && hole.namespace == Namespaces.Message.Cloud,
            sparseAround: hole.threadId != nil || isCustomTag,
            implicit: isLiveLocation,
            reconciles: reconciles,
            validates: false,
            occupied: occupied
        )
    )
}

/// A page as the machine's later steps take it: the parsed answer, what the host computed of it (`filledRange`, the
/// range the old path would close from the answer alone), when its request went out and its answer arrived (the ages
/// the write checks), the peer's gap epoch and Postbox's hole-addition sequence when it was sent (H-d), and what the host observed since: the candidates it
/// read with their versions, the batch it asked to confirm and the confirmation. Touched on the manager's queue only.
final class SyncCoreHistoryPageBox {
    let viewEntry: MessageHistoryHolesViewEntry
    /// The session the fill asks through: the network's, or the background download's for a preload fill, which its
    /// confirmation and follow-ups go through too.
    let source: FetchMessageHistoryHoleSource
    let peer: Peer
    let peerInput: FetchMessageHistoryHoleThreadInput
    let namespace: MessageId.Namespace
    let answer: HistoryFillAnswer
    let filledRange: ClosedRange<MessageId.Id>
    let strictFilledIndices: IndexSet
    let reconciles: Bool
    let sentAt: Double
    let answeredAt: Double
    let gapEpoch: Int
    let holeSequence: Int64
    /// The highest id known to exist when the request went out: the stored top or the page's highest. Every message made
    /// since has a higher id (the Lean model's `next`).
    let knownTopId: Int32
    /// The channel's `invalidatedPts`, and its own gap epoch (its too-long and reset commits), when the request went out.
    let invalidatedPtsAtSend: Int32?
    let channelGapsAtSend: Int
    /// The newest id the fill's space proved when the request went out (`historyFillSpaceProvenTop`, I-2's trigger).
    let newestAtSend: MessageId.Id?
    var candidates: [MessageId]?
    var candidateVersions: [MessageId: UInt32] = [:]
    var answerVersions: [MessageId: UInt32] = [:]
    var batch: [MessageId] = []
    var confirmation: StoredMessageConfirmation?

    init(viewEntry: MessageHistoryHolesViewEntry, source: FetchMessageHistoryHoleSource, peer: Peer, peerInput: FetchMessageHistoryHoleThreadInput, namespace: MessageId.Namespace, answer: HistoryFillAnswer, filledRange: ClosedRange<MessageId.Id>, strictFilledIndices: IndexSet, reconciles: Bool, sentAt: Double, answeredAt: Double, gapEpoch: Int, holeSequence: Int64, knownTopId: Int32, invalidatedPtsAtSend: Int32?, channelGapsAtSend: Int, newestAtSend: MessageId.Id?) {
        self.viewEntry = viewEntry
        self.source = source
        self.peer = peer
        self.peerInput = peerInput
        self.namespace = namespace
        self.answer = answer
        self.filledRange = filledRange
        self.strictFilledIndices = strictFilledIndices
        self.reconciles = reconciles
        self.sentAt = sentAt
        self.answeredAt = answeredAt
        self.gapEpoch = gapEpoch
        self.holeSequence = holeSequence
        self.knownTopId = knownTopId
        self.invalidatedPtsAtSend = invalidatedPtsAtSend
        self.channelGapsAtSend = channelGapsAtSend
        self.newestAtSend = newestAtSend
    }
}

/// A history request's error as the machine takes it (`historyFillRequestErrorIsDefinite`, owner decision D4).
func syncCoreHistoryFailure(_ error: MTRpcError) -> SyncCoreRequestError {
    if historyFillRequestErrorIsDefinite(error) {
        return .definite(code: UInt64(clamping: error.errorCode), description: error.errorDescription ?? "")
    }
    return .transient
}

/// Whether a page sent before a gap may still write (the Lean model's `staleCloseOk`, which `history_agrees_always`
/// proves safe, the page's ids unverified there): on a channel whose fill does not confirm, when what the page stores
/// cannot be a ghost the gap hid, and the closed range ends at or below an id that existed when the request went out
/// (every message made since has a higher id). Not a ghost: the page's pts is below the channel's `invalidatedPts`
/// (revalidated when shown), or the channel was invalidated since the request went out (its `invalidatedPts` rose, or
/// its own gap epoch moved: a too-long or reset commit, which sets `invalidatedPts` to its pts, the same value when the
/// resolve that opened an unjoined channel had already set it), so a page at or past `invalidatedPts` was fetched after
/// the gap's snapshot and reflects whatever it hid. Not for live locations, which close on the server's word alone.
/// Read in the commit's own transaction.
func syncCoreHistoryStaleCommitAllowed(transaction: Transaction, box: SyncCoreHistoryPageBox, closedRange: ClosedRange<MessageId.Id>, channelGaps: Int) -> Bool {
    guard box.peer is TelegramChannel, !box.reconciles, let pagePts = box.answer.channelPts else {
        return false
    }
    if case .tag(.liveLocation) = box.viewEntry.space {
        return false
    }
    guard let state = transaction.getPeerChatState(box.peer.id) as? ChannelState, let invalidatedPts = state.invalidatedPts else {
        return false
    }
    let invalidatedSinceSend = (box.invalidatedPtsAtSend.map { invalidatedPts > $0 } ?? true) || channelGaps != box.channelGapsAtSend
    if !(pagePts < invalidatedPts || invalidatedSinceSend) {
        return false
    }
    return closedRange.upperBound <= box.knownTopId
}

/// Whether a fill's closed range starts at or below its answer's lowest message, on a chat that does not confirm (the
/// Lean model's `fromPage`, part of the `closeOk` that `history_agrees_always` rests on): below the answer such a chat's
/// ids are ones nothing asked about. The machine closes what the page justifies, which starts at or below the page; the
/// guard keeps that a fact the host observed itself. A chat that confirms closes on its confirmations.
func syncCoreHistoryClosesFromAnswer(reconciles: Bool, answerIds: [MessageId.Id], closedRange: ClosedRange<MessageId.Id>) -> Bool {
    if reconciles {
        return true
    }
    guard let lowest = answerIds.min() else {
        return true
    }
    return closedRange.lowerBound <= lowest
}

/// The gaps written over a peer's history since the session began: the account resets (`chatListResetEpoch`, every
/// peer) and the channel commits that add a hole (too long, reset), each counted inside its own transaction.
func syncCoreHistoryGapEpoch(peerId: PeerId, resets: Atomic<Int>, gaps: Atomic<[PeerId: Int]>) -> Int {
    return resets.with { $0 } + (gaps.with { $0[peerId] } ?? 0)
}

extension AccountStateManager.Impl {
    /// Whether each user is a bot with a forum (`historyFillReconciles` reads it), for the holes' entries.
    func syncCoreHistoryReadUserForums(_ host: SyncCoreHost, peerIds: Set<PeerId>) {
        let queue = self.queue
        let _ = (self.postbox.transaction { transaction -> [PeerId: Bool] in
            var result: [PeerId: Bool] = [:]
            for peerId in peerIds {
                result[peerId] = transaction.getPeer(peerId)?.isForumOrMonoForum ?? false
            }
            return result
        }).start(next: { [weak host] result in
            queue.async {
                host?.historyUserForumsRead(result)
            }
        })
    }

    /// `send`: the hole's request from the machine's bounds, sent once; its answer parsed and boxed. A request that
    /// cannot be built (no peer, a sub-peer not stored, an unknown filter: the old path's `.never()`) answers
    /// `unavailable`. A preload fill asks through the background download session (`ChatHistoryPreloadManager`'s).
    func syncCoreHistorySend(_ host: SyncCoreHost, token: SyncCoreToken, viewEntry: MessageHistoryHolesViewEntry, bounds: SyncCoreHistoryBounds, preload: Bool) {
        let queue = self.queue
        let postbox = self.postbox
        let accountPeerId = self.accountPeerId
        let sources: Signal<FetchMessageHistoryHoleSource, NoError>
        if preload {
            sources = self.network.background()
            |> take(1)
            |> map { FetchMessageHistoryHoleSource.download($0) }
        } else {
            sources = .single(.network(self.network))
        }
        let hole: MessageHistoryViewPeerHole
        switch viewEntry.hole {
        case let .peer(peerHole):
            hole = peerHole
        }
        let peerInput: FetchMessageHistoryHoleThreadInput = .direct(peerId: hole.peerId, threadId: hole.threadId)
        let resets = self.chatListResetEpoch
        let gaps = self.historyGapEpochs
        let coreBounds = HistoryFillBounds(offsetId: Int32(clamping: bounds.offsetId), addOffset: Int32(clamping: bounds.addOffset), maxId: Int32(clamping: bounds.maxId), minId: Int32(clamping: bounds.minId))
        let count = Int(clamping: bounds.limit)
        let lo = Int32(clamping: bounds.lo)
        let minMaxRange = lo ... max(lo, Int32(clamping: bounds.hi))
        Logger.shared.log("State", "SyncCoreHost: history fill \(peerInput) direction \(viewEntry.direction) space \(viewEntry.space) count \(count)\(preload ? " (preload)" : "")")
        let signal: Signal<SyncCoreHistoryAnswer, NoError> = sources
        |> mapToSignal { source -> Signal<(FetchMessageHistoryHoleSource, Peer?, Peer?, Int64, Int32, Int32?, MessageId.Id?), NoError> in
            return postbox.transaction { transaction -> (FetchMessageHistoryHoleSource, Peer?, Peer?, Int64, Int32, Int32?, MessageId.Id?) in
                let holeSequence = transaction.holeAdditionSequence()
                let storedTopId = transaction.getTopPeerMessageId(peerId: hole.peerId, namespace: hole.namespace)?.id ?? 0
                let invalidatedPts = (transaction.getPeerChatState(hole.peerId) as? ChannelState)?.invalidatedPts
                let newestAtSend = historyFillSpaceProvenTop(transaction: transaction, peerId: hole.peerId, threadId: hole.threadId, namespace: hole.namespace, space: viewEntry.space)
                guard let peer = transaction.getPeer(hole.peerId) else {
                    return (source, nil, nil, holeSequence, storedTopId, invalidatedPts, newestAtSend)
                }
                let subPeer = peerInput.requestSubPeerId(accountPeerId: accountPeerId, peer: peer).flatMap(transaction.getPeer)
                return (source, peer, subPeer, holeSequence, storedTopId, invalidatedPts, newestAtSend)
            }
        }
        |> mapToSignal { [weak host] source, peer, subPeer, holeSequence, storedTopId, invalidatedPtsAtSend, newestAtSend -> Signal<SyncCoreHistoryAnswer, NoError> in
            if let peer, hole.peerId.namespace == Namespaces.Peer.CloudUser, hole.threadId == nil {
                // The user's forum flag as this fill reads it (M-1): one that changed since the host read it re-wants
                // the user's holes with the new shape.
                let isForum = peer.isForumOrMonoForum
                queue.async {
                    host?.historyUserForumSeen(hole.peerId, isForum: isForum)
                }
            }
            guard let peer, let inputPeer = forceApiInputPeer(peer), let build = historyFillRequest(accountPeerId: accountPeerId, source: source, peer: peer, inputPeer: inputPeer, subPeer: subPeer, hash: 0, peerInput: peerInput, direction: viewEntry.direction, space: viewEntry.space, count: count, coreBounds: coreBounds) else {
                Logger.shared.log("State", "SyncCoreHost: history fill \(peerInput) space \(viewEntry.space): the request cannot be built")
                return .single(.unavailable)
            }
            let sentAt = FetchedAnswerAge.now()
            let gapEpoch = syncCoreHistoryGapEpoch(peerId: hole.peerId, resets: resets, gaps: gaps)
            let channelGaps = gaps.with { $0[hole.peerId] } ?? 0
            let reconciles = historyFillReconciles(peer: peer, peerInput: peerInput, namespace: hole.namespace, space: viewEntry.space)
            return build.request
            |> mapToSignal { result -> Signal<SyncCoreHistoryAnswer, MTRpcError> in
                let answeredAt = FetchedAnswerAge.now()
                return postbox.transaction { transaction -> SyncCoreHistoryAnswer in
                    let answer = parseHistoryFillAnswer(transaction: transaction, postbox: postbox, result: result, accountPeerId: accountPeerId, peer: peer, peerInput: peerInput, namespace: hole.namespace, space: viewEntry.space)
                    let (filledRange, strictFilledIndices) = historyFillFilledRange(answer: answer, accountPeerId: accountPeerId, peer: peer, peerInput: peerInput, namespace: hole.namespace, direction: viewEntry.direction, space: viewEntry.space, count: count, minMaxRange: minMaxRange, implicitelyFillHole: build.implicitelyFillHole)
                    let box = SyncCoreHistoryPageBox(viewEntry: viewEntry, source: source, peer: peer, peerInput: peerInput, namespace: hole.namespace, answer: answer, filledRange: filledRange, strictFilledIndices: strictFilledIndices, reconciles: reconciles, sentAt: sentAt, answeredAt: answeredAt, gapEpoch: gapEpoch, holeSequence: holeSequence, knownTopId: max(storedTopId, answer.ids.max() ?? 0), invalidatedPtsAtSend: invalidatedPtsAtSend, channelGapsAtSend: channelGaps, newestAtSend: newestAtSend)
                    return .page(content: box, ids: answer.ids.map(syncCoreHistoryId), total: answer.serverCount.map { UInt64(clamping: Int64($0)) }, offsetIdOffset: answer.serverOffsetIdOffset.map { UInt64(clamping: Int64($0)) }, inexact: answer.serverInexact)
                }
                |> castError(MTRpcError.self)
            }
            |> `catch` { error -> Signal<SyncCoreHistoryAnswer, NoError> in
                Logger.shared.log("State", "SyncCoreHost: history fill \(peerInput) space \(viewEntry.space): \(error.errorCode) \(error.errorDescription ?? "")")
                return .single(.failed(error: syncCoreHistoryFailure(error)))
            }
        }
        host.historyInFlight(token).set(signal.start(next: { [weak host] answer in
            queue.async {
                host?.feedHistory(.answered(token: token, answer: answer))
            }
        }))
    }

    /// `readCandidates`: the stored messages the page leaves out over what it justifies (`filledRange`), with their
    /// versions and the answer's, kept with the page; those inside the machine's range cross back.
    func syncCoreHistoryReadCandidates(_ host: SyncCoreHost, token: SyncCoreToken, closed: SyncCoreHistoryIdRange, content: AnyObject?) {
        let queue = self.queue
        guard let box = content as? SyncCoreHistoryPageBox else {
            host.feedHistory(.candidates(token: token, ids: []))
            return
        }
        let signal = self.postbox.transaction { transaction -> ([MessageId], [MessageId: UInt32], [MessageId: UInt32]) in
            let candidates = historyFillCandidates(transaction: transaction, peer: box.peer, peerInput: box.peerInput, namespace: box.namespace, space: box.viewEntry.space, direction: box.viewEntry.direction, filledRange: box.filledRange, storeMessages: box.answer.storeMessages)
            return (candidates, historyFillVersions(transaction: transaction, ids: candidates), historyFillAnswerVersions(transaction: transaction, storeMessages: box.answer.storeMessages))
        }
        host.historyInFlight(token).set(signal.start(next: { [weak host] candidates, versions, answerVersions in
            queue.async {
                box.candidates = candidates
                box.candidateVersions = versions
                box.answerVersions = answerVersions
                let inside = candidates.map { syncCoreHistoryId($0.id) }.filter { $0 >= closed.lo && $0 <= closed.hi }
                host?.feedHistory(.candidates(token: token, ids: inside))
            }
        }))
    }

    /// `confirm`: the batch's confirmation (`confirmStoredMessagesOnce`, each request sent once), kept with the page;
    /// the ids it found gone cross back, or its error, classified (H-c: a failed confirmation closes nothing).
    func syncCoreHistoryConfirm(_ host: SyncCoreHost, token: SyncCoreToken, batch: [UInt64], content: AnyObject?) {
        let queue = self.queue
        guard let box = content as? SyncCoreHistoryPageBox else {
            host.feedHistory(.confirmed(token: token, gone: []))
            return
        }
        let ids = batch.map { MessageId(peerId: box.peer.id, namespace: box.namespace, id: Int32(clamping: $0)) }
        let signal = confirmStoredMessagesOnce(accountPeerId: self.accountPeerId, postbox: self.postbox, source: box.source, ids: ids, knownPeers: box.answer.parsedPeers)
        |> take(1)
        host.historyInFlight(token).set(signal.start(next: { [weak host] confirmation in
            queue.async {
                box.batch = ids
                box.confirmation = confirmation
                let gone = ids.filter { confirmation.missing.contains($0) }.map { syncCoreHistoryId($0.id) }
                host?.feedHistory(.confirmed(token: token, gone: gone))
            }
        }, error: { [weak host] error in
            queue.async {
                Logger.shared.log("State", "SyncCoreHost: history fill \(box.peerInput): its confirmation of \(ids.count) ids failed with \(error.errorCode) \(error.errorDescription ?? "")")
                host?.feedHistory(.confirmFailed(token: token, error: syncCoreHistoryFailure(error)))
            }
        }))
    }

    /// `commit`: guarded by what the host observed itself (Task 3's ruling): the range is a range inside what the page
    /// justifies (`filledRange`), on a chat that does not confirm it starts at or below the answer's lowest message
    /// (`syncCoreHistoryClosesFromAnswer`), every candidate the host read inside it was confirmed (on a chat that confirms), and,
    /// in the write's own transaction, no gap was written over the peer since the request went out (H-d): no account
    /// or channel reset (the epochs) and no hole added over the range by any writer (Postbox's hole additions: a
    /// missed-id gap, the open path's, the chat list's, `addHolesEverywhere`, even over ids already in a hole). A guard that
    /// fails writes nothing: `raced` when a gap came in between (asked again after the backoff: an unjoined channel's first
    /// poll answers too long while the open's fill is in flight), else `guarded`; an answer too old to store writes only its confirmation (`stale`); otherwise
    /// the page is written as the old path writes it, closing the machine's range (`applied`).
    func syncCoreHistoryCommit(_ host: SyncCoreHost, token: SyncCoreToken, plan: SyncCoreHistoryHostPlan) {
        let queue = self.queue
        let postbox = self.postbox
        let accountPeerId = self.accountPeerId
        guard let box = plan.content as? SyncCoreHistoryPageBox else {
            host.feedHistory(.committed(token: token, result: .guarded))
            host.historyFillCommitted(plan.entry, result: nil, committed: .guarded)
            return
        }
        let describe = "\(box.peerInput) space \(box.viewEntry.space)"
        guard plan.closed.lo <= plan.closed.hi else {
            Logger.shared.log("State", "SyncCoreHost: history fill \(describe): an empty range closes nothing")
            host.feedHistory(.committed(token: token, result: .guarded))
            host.historyFillCommitted(plan.entry, result: nil, committed: .guarded)
            return
        }
        let closedRange = Int32(clamping: plan.closed.lo) ... Int32(clamping: plan.closed.hi)
        if closedRange.lowerBound < box.filledRange.lowerBound || box.filledRange.upperBound < closedRange.upperBound {
            Logger.shared.log("State", "SyncCoreHost: history fill \(describe): \(closedRange) is not inside what the page justifies, \(box.filledRange); closing nothing")
            host.feedHistory(.committed(token: token, result: .guarded))
            host.historyFillCommitted(plan.entry, result: nil, committed: .guarded)
            return
        }
        if !syncCoreHistoryClosesFromAnswer(reconciles: box.reconciles, answerIds: box.answer.ids, closedRange: closedRange) {
            Logger.shared.log("State", "SyncCoreHost: history fill \(describe): \(closedRange) starts above its answer's lowest message, \(box.answer.ids.min() ?? 0); closing nothing")
            host.feedHistory(.committed(token: token, result: .guarded))
            host.historyFillCommitted(plan.entry, result: nil, committed: .guarded)
            return
        }
        if box.reconciles {
            let unconfirmed = (box.candidates ?? []).filter { closedRange.contains($0.id) && (box.confirmation == nil || !box.batch.contains($0)) }
            if box.candidates == nil || !unconfirmed.isEmpty {
                Logger.shared.log("State", "SyncCoreHost: history fill \(describe): \(unconfirmed) inside \(closedRange) not confirmed; closing nothing")
                host.feedHistory(.committed(token: token, result: .guarded))
                host.historyFillCommitted(plan.entry, result: nil, committed: .guarded)
                return
            }
        }
        let reconciliation = box.confirmation.map { _ in
            HistoryFillReconciliation(plan: HistoryFillConfirmationPlan(batch: box.batch, closedRange: closedRange), versions: box.candidateVersions, answerVersions: box.answerVersions)
        }
        let closedStrictFilledIndices = box.strictFilledIndices.intersection(IndexSet(integersIn: Int(closedRange.lowerBound) ... Int(closedRange.upperBound)))
        let resets = self.chatListResetEpoch
        let gaps = self.historyGapEpochs
        let peerId = box.peer.id
        let guarded = Atomic<Bool>(value: false)
        let staleWrite = Atomic<Bool>(value: false)
        let pendingReferences = host.historyPendingReferences
        let openPeers = host.refsOpenPeers
        let skeletons = host.refsSkeletons
        let signal = postbox.transaction { transaction -> Signal<FetchMessageHistoryHoleResult?, NoError> in
            let store = historyFillStore(transaction: transaction, postbox: postbox, source: box.source, accountPeerId: accountPeerId, peer: box.peer, peerInput: box.peerInput, namespace: box.namespace, space: box.viewEntry.space, answer: box.answer, filledRange: box.filledRange, closedRange: closedRange, closedStrictFilledIndices: closedStrictFilledIndices, reconciliation: reconciliation, sentAt: box.sentAt, answeredAt: box.answeredAt, newestAtSend: box.newestAtSend, pendingReferences: pendingReferences, writeGuard: { transaction in
                if syncCoreHistoryGapEpoch(peerId: peerId, resets: resets, gaps: gaps) != box.gapEpoch || transaction.holeAdded(peerId: peerId, namespace: box.namespace, intersecting: closedRange, since: box.holeSequence) {
                    if syncCoreHistoryStaleCommitAllowed(transaction: transaction, box: box, closedRange: closedRange, channelGaps: gaps.with { $0[peerId] } ?? 0) {
                        let _ = staleWrite.swap(true)
                        return true
                    }
                    let _ = guarded.swap(true)
                    return false
                }
                return true
            }, registerReferences: SyncCoreHost.storesFirst ? { transaction, messages in
                syncCoreRegisterReferences(transaction: transaction, messages: messages, openPeers: openPeers, skeletons: skeletons)
            } : nil)
            return store(box.confirmation)
        }
        |> switchToLatest
        let historyThreadCommitted = self.historyThreadCommitted
        host.historyInFlight(token).set(signal.start(next: { [weak host] result in
            queue.async {
                let committed: SyncCoreHistoryCommitResult
                if guarded.with({ $0 }) {
                    Logger.shared.log("State", "SyncCoreHost: history fill \(describe): a gap was written since it was sent; writing nothing, asked again after the backoff")
                    committed = .raced
                } else if result == nil {
                    Logger.shared.log("State", "SyncCoreHost: history fill \(describe): the answer is too old to store")
                    committed = .stale
                } else {
                    let stale = staleWrite.with({ $0 }) ? " (sent before the channel's gap, which invalidated it)" : ""
                    Logger.shared.log("State", "SyncCoreHost: history fill \(describe): closed \(closedRange)\(stale)")
                    committed = .applied
                }
                host?.feedHistory(.committed(token: token, result: committed))
                host?.historyFillCommitted(plan.entry, result: result, committed: committed)
                if case .applied = committed, case let .peer(hole) = box.viewEntry.hole, let threadId = hole.threadId {
                    // The thread's view takes its holes from its context, which reads them again (F-2).
                    historyThreadCommitted.putNext(PeerAndBoundThreadId(peerId: hole.peerId, threadId: threadId))
                }
                host?.historyFillEnded(box.viewEntry)
            }
        }))
    }
}
