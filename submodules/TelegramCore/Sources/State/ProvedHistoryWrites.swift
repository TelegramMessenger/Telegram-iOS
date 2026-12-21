import Foundation
import Postbox
import SwiftSignalKit

// The proved history writes (phase C4b.1 of the proved store, `docs/superpowers/specs/2026-12-03-proved-store-design.md`,
// L2): a fill's commit, a dialog's top (C4b.1), the account reset's write of each chat and a channel's previous-state
// write with its forum topics' resets (C4b.2a) decided by the linked Lean (`SyncCore/Writes/`, proved against the history
// model's writes in `SyncCore/Proofs/Writes/`), which returns the index moves TelegramCore asks Postbox for, each one
// C4a's named move. The writer reads the write's view off the store, calls the write and applies its moves in order; a
// fill's close and its fill-to-top raise read the store where they run, as `historyFillStore` does, and expand there.
//
// `.swift` is today's writers; `.lean` the proved writes; `.checked` today's writers with each fill's guard checked
// against the proved one's decision (a difference is an assertionFailure). Its switch fixes it at launch
// (`ProvedHistoryWritesSwitch.swift`): the app runs `.lean` since C4b.2b's gate (the killswitch and Debug Settings choose
// `.swift`), which covers the old path's fill and the comments opener's close too; tests set it (`PROVED_HISTORY_WRITES`).

enum ProvedHistoryWrites: Equatable {
    case swift
    case lean
    case checked

    private static let value = Atomic<ProvedHistoryWrites>(value: .swift)

    /// The writes the next commit runs.
    static var current: ProvedHistoryWrites {
        return value.with { $0 }
    }

    /// Sets the writes (tests).
    static func set(_ writes: ProvedHistoryWrites) {
        let _ = value.swap(writes)
    }

    /// The writes `PROVED_HISTORY_WRITES` names (`swift`, `lean`, `checked`), nil without one.
    static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> ProvedHistoryWrites? {
        switch environment["PROVED_HISTORY_WRITES"] {
        case "swift":
            return .swift
        case "lean":
            return .lean
        case "checked":
            return .checked
        default:
            return nil
        }
    }
}

/// The index's space of a fill (`SyncCore.Index.Space`): its thread (0 for none) and its tag; a custom tag's only as
/// nonzero, since a write names no space but its own and the main history (`ProvedHistoryWriteSpaces`).
func provedHistoryWriteSpace(threadId: Int64?, space: MessageHistoryHoleOperationSpace) -> SyncCoreSpace {
    let thread = threadId.map { UInt64(bitPattern: $0) } ?? 0
    switch space {
    case .everywhere:
        return SyncCoreSpace(thread: thread, tag: 0, custom: 0)
    case let .tag(tag):
        return SyncCoreSpace(thread: thread, tag: UInt64(tag.rawValue), custom: 0)
    case let .customTag(_, regularTag):
        return SyncCoreSpace(thread: thread, tag: UInt64(regularTag?.rawValue ?? 0), custom: 1)
    }
}

private func sameSpace(_ a: SyncCoreSpace, _ b: SyncCoreSpace) -> Bool {
    return a.thread == b.thread && a.tag == b.tag && a.custom == b.custom
}

private func provedId(_ n: UInt64) -> MessageId.Id {
    return MessageId.Id(clamping: n)
}

private func provedRanges(_ indices: IndexSet) -> [SyncCoreIdRange] {
    return indices.rangeView.map { SyncCoreIdRange(lo: UInt64($0.lowerBound), hi: UInt64($0.upperBound - 1)) }
}

/// The spaces a write names: its own (the fill's), the main history, and any space without a custom tag.
private struct ProvedHistoryWriteSpaces {
    let own: SyncCoreSpace
    let threadId: Int64?
    let space: MessageHistoryHoleOperationSpace

    func resolve(_ sp: SyncCoreSpace) -> (Int64?, MessageHistoryHoleOperationSpace) {
        if sameSpace(sp, self.own) {
            return (self.threadId, self.space)
        }
        if sp.custom == 0 {
            // The main history, a tag's space (the pinned tag's), a thread's own or one of its tags' (a topic's reset).
            let threadId: Int64? = sp.thread == 0 ? nil : Int64(bitPattern: sp.thread)
            return (threadId, sp.tag == 0 ? .everywhere : .tag(MessageTags(rawValue: UInt32(clamping: sp.tag))))
        }
        assertionFailure("a proved history write names \(sp), neither its own space \(self.own) nor a space without a custom tag")
        return (self.threadId, self.space)
    }
}

/// Applies the index moves that need nothing but Postbox's named moves (every `Call` but a fill's store and its
/// confirmation's deletions, which `applyFill` applies with the fill's messages).
private func applyIndexCall(transaction: Transaction, peerId: PeerId, spaces: ProvedHistoryWriteSpaces, call: SyncCoreWritesCall) {
    let namespace = Namespaces.Message.Cloud
    switch call {
    case let .addHole(sp, lo, hi):
        if lo <= hi {
            let (threadId, space) = spaces.resolve(sp)
            transaction.addHole(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: provedId(lo) ... provedId(hi))
        }
    case let .addHoleEverywhere(lo, hi):
        if lo <= hi {
            transaction.addHoleInEverySpace(peerId: peerId, namespace: namespace, range: provedId(lo) ... provedId(hi))
        }
    case let .setAnchor(a):
        setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: .id(provedId(a)))
    case let .closeRange(sp, lo, hi):
        if lo <= hi {
            let (threadId, space) = spaces.resolve(sp)
            transaction.closeHistoryRange(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: provedId(lo) ... provedId(hi))
        }
    case let .raiseMark(thread, closed, top):
        var indices = IndexSet()
        for range in closed where range.lo <= range.hi {
            indices.insert(integersIn: Int(range.lo) ... Int(range.hi))
        }
        // Through the funnel, whose check (a channel's, the answer's newest at most the close's top) is the model's
        // `raiseMark` condition that Postbox's Swift rules leave to it; its Lean index checks it again.
        raiseHistoryThreadFillMark(transaction: transaction, peerId: peerId, threadId: Int64(bitPattern: thread), closed: indices, answerIds: [provedId(top)])
    case .dropAnchor:
        setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: .none)
    case .markUnverified, .markUnverifiedAll:
        // A stale page's ids, or what a reset channel stores: the channel's `invalidatedPts` already covers them.
        break
    case .storeUpper, .storeFill, .deleteIds, .storeRandom, .deleteAsReceived:
        assertionFailure("\(call) is its writer's to apply")
    }
}

// MARK: - A fill's commit

/// What a fill's proved write reads of the core path's guard (`syncCoreHistoryCommit`), each read once, when the write
/// decides, inside its transaction.
struct ProvedFillGuard {
    /// A gap was written since the request went out (an epoch moved, or a hole was added inside the range).
    let gapMoved: (Transaction) -> Bool
    /// The gap invalidated the page (`syncCoreHistoryStaleInvalidated`).
    let invalidated: (Transaction) -> Bool
    /// The store's newest id when the page was answered (a stale page closes only at or below it).
    let knownTopId: MessageId.Id
    let reconciles: Bool
    /// The stored ids read inside the window, nil when none was read.
    let candidates: [MessageId]?
    /// The candidates the confirmation asked.
    let batch: [MessageId]
    /// Told the write's decision before anything is written.
    let decided: (ProvedFillDecision) -> Void
}

enum ProvedFillDecision: Equatable {
    case guarded
    case raced
    case stale
    case applied
}

/// The decision's half of a fill's view: everything but what the commit stores and deletes. `unguarded`: the old path's
/// fill, which has no guard (C4b.2b): its steps are the commit's whatever the guard would say (`writesFillUnguarded`).
struct ProvedFillDecided {
    fileprivate let read: SyncCoreWritesFillRead
    fileprivate let closedRange: ClosedRange<MessageId.Id>
    fileprivate var unguarded: Bool = false
}

func provedFillDecision(_ outcome: SyncCoreWritesOutcome) -> ProvedFillDecision {
    switch outcome {
    case .guarded:
        return .guarded
    case .raced:
        return .raced
    case .stale:
        return .stale
    case .applied:
        return .applied
    }
}

/// The fill's view as the guard reads it (`FillCommitView`): what the commit stores and deletes is left empty, as the
/// decision reads none of it.
func provedFillGuardRead(gapMoved: Bool, invalidated: Bool, filledRange: ClosedRange<MessageId.Id>, reconciles: Bool, candidates: [MessageId]?, batch: [MessageId], confirmed: Bool, answerIds: [MessageId.Id], knownTopId: MessageId.Id, sp: SyncCoreSpace, newestAtSend: MessageId.Id?) -> SyncCoreWritesFillRead {
    return SyncCoreWritesFillRead(
        gapMoved: gapMoved,
        invalidated: invalidated,
        shapeOk: true,
        filled: SyncCoreIdRange(lo: UInt64(max(0, filledRange.lowerBound)), hi: UInt64(max(0, filledRange.upperBound))),
        reconciles: reconciles,
        candsRead: candidates != nil,
        cands: (candidates ?? []).map { UInt64(max(0, $0.id)) },
        batch: batch.map { UInt64(max(0, $0.id)) },
        confirmed: confirmed,
        answer: answerIds.map { UInt64(max(0, $0)) },
        next: UInt64(max(0, Int64(knownTopId) + 1)),
        sp: sp,
        page: [],
        gone: [],
        newestAtSend: UInt64(max(0, newestAtSend ?? 0)),
        reopened: []
    )
}

/// Decides a fill's commit (`writeFill`'s outcome) and tells the guard; nil when it writes nothing.
func provedFillDecide(transaction: Transaction, guard provedGuard: ProvedFillGuard, threadId: Int64?, space: MessageHistoryHoleOperationSpace, answerIds: [MessageId.Id], filledRange: ClosedRange<MessageId.Id>, closedRange: ClosedRange<MessageId.Id>, confirmed: Bool, newestAtSend: MessageId.Id?) -> ProvedFillDecided? {
    let read = provedFillGuardRead(gapMoved: provedGuard.gapMoved(transaction), invalidated: provedGuard.invalidated(transaction), filledRange: filledRange, reconciles: provedGuard.reconciles, candidates: provedGuard.candidates, batch: provedGuard.batch, confirmed: confirmed, answerIds: answerIds, knownTopId: provedGuard.knownTopId, sp: provedHistoryWriteSpace(threadId: threadId, space: space), newestAtSend: newestAtSend)
    let decision = provedFillDecision(syncCoreWritesFillCommit(r: read, lo: UInt64(max(0, closedRange.lowerBound)), hi: UInt64(max(0, closedRange.upperBound))))
    provedGuard.decided(decision)
    switch decision {
    case .guarded, .raced:
        return nil
    case .stale, .applied:
        return ProvedFillDecided(read: read, closedRange: closedRange)
    }
}

/// The old path's fill (`Holes.swift`, C4b.2b): no guard, so nothing raced and nothing stale; the decision writes the
/// commit's steps (`appliedSteps`), as the old path's Swift writes whatever its range says (§4.6 of the proved store's
/// design: the old path's plans stay trusted until phase H).
func provedFillUnguarded(threadId: Int64?, space: MessageHistoryHoleOperationSpace, reconciles: Bool, candidates: [MessageId]?, answerIds: [MessageId.Id], filledRange: ClosedRange<MessageId.Id>, closedRange: ClosedRange<MessageId.Id>, confirmed: Bool, newestAtSend: MessageId.Id?) -> ProvedFillDecided {
    let read = provedFillGuardRead(gapMoved: false, invalidated: false, filledRange: filledRange, reconciles: reconciles, candidates: candidates, batch: candidates ?? [], confirmed: confirmed, answerIds: answerIds, knownTopId: Int32.max - 1, sp: provedHistoryWriteSpace(threadId: threadId, space: space), newestAtSend: newestAtSend)
    return ProvedFillDecided(read: read, closedRange: closedRange, unguarded: true)
}

/// What a fill's proved write leaves for its result: the ids it holed again and the holes its close kept.
struct ProvedFillWritten {
    var reopenedIds: [MessageId] = []
    var keptBelowNewer = IndexSet()
}

/// A fill's commit as the proved write makes it, in place of `historyFillStore`'s Swift writes: the page stored as a fill
/// of its space, the confirmation applied (its deletions; a stale page's ids left to the channel's `invalidatedPts`),
/// the close (read where it runs: the space's proven top and its holes in I-2's window) with a channel thread's mark, a
/// confirming chat's re-holes, and a channel's fill-to-top raise (read where it runs: the anchor and the main holes it
/// passes).
func provedFillApply(transaction: Transaction, postbox: Postbox, accountPeerId: PeerId, peerId: PeerId, threadId: Int64?, space: MessageHistoryHoleOperationSpace, decided: ProvedFillDecided, answerIds: [MessageId.Id], answerToStore: [StoreMessage], confirmation: StoredMessageConfirmation?, reconciliation: HistoryFillReconciliation?, newestAtSend: MessageId.Id?) -> ProvedFillWritten {
    let namespace = Namespaces.Message.Cloud
    let closedRange = decided.closedRange
    var read = decided.read
    read.page = answerToStore.compactMap { message -> UInt64? in
        if case let .Id(id) = message.id, id.peerId == peerId, id.namespace == namespace {
            return UInt64(max(0, id.id))
        }
        return nil
    }
    // What `applyStoredMessageConfirmation` deletes (a missing candidate still at the version it was read at) and what
    // it leaves stored (one written again meanwhile), read before anything is written.
    var reopened: [MessageId] = []
    if let confirmation, let reconciliation {
        var gone: [UInt64] = []
        for id in confirmation.missing.sorted() {
            if let message = transaction.getMessage(id) {
                if let version = reconciliation.versions[id], message.stableVersion == version {
                    gone.append(UInt64(max(0, id.id)))
                } else if closedRange.contains(id.id) {
                    reopened.append(id)
                }
            }
        }
        read.gone = gone
        read.reopened = reopened.map { UInt64(max(0, $0.id)) }
    }
    let spaces = ProvedHistoryWriteSpaces(own: read.sp, threadId: threadId, space: space)
    var written = ProvedFillWritten()
    written.reopenedIds = reopened

    let steps: [SyncCoreWritesStep]
    let lo = UInt64(max(0, closedRange.lowerBound))
    let hi = UInt64(max(0, closedRange.upperBound))
    switch decided.unguarded ? syncCoreWritesFillUnguarded(r: read, lo: lo, hi: hi) : syncCoreWritesFillCommit(r: read, lo: lo, hi: hi) {
    case let .stale(s), let .applied(s):
        steps = s
    case .guarded, .raced:
        assertionFailure("a fill's proved write decided to write, then not")
        return written
    }
    for step in steps {
        switch step {
        case let .call(call):
            switch call {
            case let .storeFill(_, _, closed):
                let _ = transaction.addMessages(answerToStore, location: .Fill(space, threadId: threadId, range: provedId(closed.lo) ... provedId(closed.hi)))
            case .deleteIds:
                if let confirmation, let reconciliation {
                    applyStoredMessageConfirmation(transaction: transaction, accountPeerId: accountPeerId, mediaBox: postbox.mediaBox, confirmation: confirmation, versions: reconciliation.versions)
                }
            default:
                applyIndexCall(transaction: transaction, peerId: peerId, spaces: spaces, call: call)
            }
        case let .closeFill(sp, answer, closed, newestAtSendRead, channel):
            let proven = historyFillSpaceProvenTop(transaction: transaction, peerId: peerId, threadId: threadId, namespace: namespace, space: space) ?? 0
            let kept = historyFillHolesKeptBelowNewerStore(transaction: transaction, peerId: peerId, threadId: threadId, namespace: namespace, space: space, answerIds: answerIds, closedRange: closedRange, newestAtSend: newestAtSend)
            written.keptBelowNewer = kept
            let view = SyncCoreWritesCloseRead(proven: UInt64(max(0, proven)), keptHoles: provedRanges(kept))
            for call in syncCoreWritesCloseSteps(v: view, sp: sp, answer: answer, lo: closed.lo, hi: closed.hi, newestAtSend: newestAtSendRead, channel: channel) {
                applyIndexCall(transaction: transaction, peerId: peerId, spaces: spaces, call: call)
            }
        case let .raiseOverMainHoles(n):
            let anchor = historyAnchorId(transaction: transaction, peerId: peerId)
            let lowestPassed = Int64(anchor ?? 0) + 1
            var passed: [SyncCoreIdRange] = []
            if lowestPassed <= Int64(n) {
                passed = provedRanges(transaction.getHoles(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, in: MessageId.Id(clamping: lowestPassed) ... provedId(n)))
            }
            let view = SyncCoreWritesRaiseRead(anchor: anchor.map { UInt64(max(0, $0)) }, passed: passed)
            for call in syncCoreWritesRaiseSteps(v: view, n: n) {
                applyIndexCall(transaction: transaction, peerId: peerId, spaces: spaces, call: call)
            }
        }
    }
    // Any other main fill of a channel may have raised Postbox's anchor, which the channel's state mirrors.
    if threadId == nil, case .everywhere = space, peerId.namespace == Namespaces.Peer.CloudChannel {
        syncChannelAnchorMirror(transaction: transaction, peerId: peerId)
    }
    if !reopened.isEmpty {
        Logger.shared.log("fetchMessageHistoryHole", "proved fill of \(peerId) space \(space): \(reopened) answered as gone but written again meanwhile; left stored under a hole")
    }
    return written
}

// MARK: - A dialog's top

/// A chat's dialog top as the proved write reads it before the page's tops are stored (`TopView`, `TopArgs`).
struct ProvedDialogTop {
    let peerId: PeerId
    let view: SyncCoreWritesTopView
    let args: SyncCoreWritesTopArgs
}

/// Reads each listed chat's view for its dialog's top (`fetchedChatTopMessageIds`), before the page stores them: its
/// anchor and, for a chat whose fills confirm, the lowest id it stores above the top. `newStates` are the channels the
/// page gives their first state.
func provedDialogTopsRead(transaction: Transaction, tops: [PeerId: MessageId.Id], newStates: Set<PeerId>) -> [ProvedDialogTop] {
    var result: [ProvedDialogTop] = []
    for (peerId, top) in tops.sorted(by: { $0.key < $1.key }) where top > 0 {
        let confirms = peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup
        guard confirms || peerId.namespace == Namespaces.Peer.CloudChannel else {
            continue
        }
        var lowestAbove: UInt64?
        if confirms, top < Int32.max - 1 {
            if let id = transaction.messageIdsInRange(peerId: peerId, namespace: Namespaces.Message.Cloud, range: (top + 1) ... (Int32.max - 1), limit: 1).first {
                lowestAbove = UInt64(max(0, id.id))
            }
        }
        let anchor = historyAnchorId(transaction: transaction, peerId: peerId).map { UInt64(max(0, $0)) }
        result.append(ProvedDialogTop(peerId: peerId, view: SyncCoreWritesTopView(anchor: anchor, lowestAbove: lowestAbove), args: SyncCoreWritesTopArgs(top: UInt64(top), confirms: confirms, newState: newStates.contains(peerId))))
    }
    return result
}

/// Applies each chat's dialog top (`writeDialogTop`) after the page stored the tops (`storeUpper`, the page's
/// `.UpperHistoryBlock` store of every chat's).
func provedDialogTopsApply(transaction: Transaction, tops: [ProvedDialogTop]) {
    for top in tops {
        let spaces = ProvedHistoryWriteSpaces(own: SyncCoreSpace(thread: 0, tag: 0, custom: 0), threadId: nil, space: .everywhere)
        for call in syncCoreWritesDialogTop(v: top.view, a: top.args) {
            if case .storeUpper = call {
                continue
            }
            applyIndexCall(transaction: transaction, peerId: top.peerId, spaces: spaces, call: call)
        }
    }
}

// MARK: - The account reset's write of a chat

/// A chat's part of the account reset as the proved write decides it (`writeResetChat`, proved against the model's
/// reset in `SyncCore/Proofs/Writes/Reset.lean`): its view read before the reset's first write, its calls by pass.
struct ProvedResetChat {
    let peerId: PeerId
    let calls: SyncCoreWritesResetCalls
}

/// The reset's chats, by peer, each decided once its view is read (`provedResetDecide`) and applied pass by pass.
struct ProvedResetChats {
    private(set) var chats: [PeerId: ProvedResetChat] = [:]

    /// Decides each chat's write: `views` read before the reset's first write, `args` how the answer meets the chat.
    init(views: [PeerId: SyncCoreWritesResetView], args: [PeerId: SyncCoreWritesResetArgs]) {
        for (peerId, view) in views {
            guard let a = args[peerId] else {
                continue
            }
            self.chats[peerId] = ProvedResetChat(peerId: peerId, calls: syncCoreWritesResetChat(v: view, a: a))
        }
    }

    /// Applies one pass of the chats in `peerIds` (every chat when nil), in peer order: each call but a store and a
    /// deletion, which the reset makes with the messages.
    func apply(transaction: Transaction, pass: KeyPath<SyncCoreWritesResetCalls, [SyncCoreWritesCall]>, peerIds: Set<PeerId>? = nil) {
        for (peerId, chat) in self.chats.sorted(by: { $0.key < $1.key }) {
            if let peerIds, !peerIds.contains(peerId) {
                continue
            }
            provedApplyIndexCalls(transaction: transaction, peerId: peerId, calls: chat.calls[keyPath: pass])
        }
    }
}

/// A chat's view for the account reset (`ResetView`): its anchor, its newest stored id and the ids stored above its
/// dialog's top, read before the reset writes anything.
func provedResetView(transaction: Transaction, peerId: PeerId, above: [MessageId.Id]) -> SyncCoreWritesResetView {
    let anchor = historyAnchorId(transaction: transaction, peerId: peerId).map { UInt64(max(0, $0)) }
    let newest = transaction.getTopPeerMessageIndex(peerId: peerId, namespace: Namespaces.Message.Cloud).map { UInt64(max(0, $0.id.id)) }
    return SyncCoreWritesResetView(anchor: anchor, newest: newest, above: above.map { UInt64(max(0, $0)) })
}

/// Applies a write's index moves in the main history's terms: every call but a store and a deletion, which the writer
/// makes with its messages.
func provedApplyIndexCalls(transaction: Transaction, peerId: PeerId, calls: [SyncCoreWritesCall]) {
    let spaces = ProvedHistoryWriteSpaces(own: SyncCoreSpace(thread: 0, tag: 0, custom: 0), threadId: nil, space: .everywhere)
    for call in calls {
        switch call {
        case .storeUpper, .storeRandom, .storeFill, .deleteIds, .deleteAsReceived:
            continue
        default:
            applyIndexCall(transaction: transaction, peerId: peerId, spaces: spaces, call: call)
        }
    }
}

// MARK: - A channel's previous-state write

/// A channel's previous-state write after a too-long answer or a dialogs reset (`writePreviousState`, proved against the
/// model's too-long answer in `SyncCore/Proofs/Writes/Prev.lean`): the hole from the prepass's start (`start`) to just
/// below the batch's top (`top`, 0 without one) in every space and in the pinned tag from 1, then the anchor at the top
/// when it is below it (read here, after the batch's stores).
func provedPreviousStateApply(transaction: Transaction, peerId: PeerId, start: MessageId.Id, top: MessageId.Id?) {
    let anchor = historyAnchorId(transaction: transaction, peerId: peerId).map { UInt64(max(0, $0)) }
    let view = SyncCoreWritesPrevView(start: UInt64(max(0, start)), anchor: anchor)
    provedApplyIndexCalls(transaction: transaction, peerId: peerId, calls: syncCoreWritesPreviousState(v: view, top: UInt64(max(0, top ?? 0))))
}

/// A forum topic's holes in a topic list reset (`topicReset`): from `lower` up, the topic `.everywhere` and in each tag.
func provedTopicResetApply(transaction: Transaction, peerId: PeerId, threadId: Int64, lower: MessageId.Id) {
    let tags = MessageTags.all.map { UInt64($0.rawValue) }
    provedApplyIndexCalls(transaction: transaction, peerId: peerId, calls: syncCoreWritesTopicReset(tags: tags, th: UInt64(bitPattern: threadId), lower: UInt64(max(0, lower))))
}

// MARK: - The comments opener's close (C4b.2b)

/// The comments opener's close (`replyThreadCloseFilledHoles`, and the old path's close after a `.threadFromChannel` fill)
/// as the proved write makes it (`writeThreadClose`): each range of `closed` closed in the thread's space, then, with
/// `answerIds`, a channel thread's fill mark raised over them (`raiseHistoryThreadFillMark`'s).
func provedThreadCloseApply(transaction: Transaction, peerId: PeerId, threadId: Int64, closed: IndexSet, answerIds: [MessageId.Id]) {
    let sp = provedHistoryWriteSpace(threadId: threadId, space: .everywhere)
    let spaces = ProvedHistoryWriteSpaces(own: sp, threadId: threadId, space: .everywhere)
    let calls = syncCoreWritesThreadClose(sp: sp, parts: provedRanges(closed), answer: answerIds.map { UInt64(max(0, $0)) }, channel: peerId.namespace == Namespaces.Peer.CloudChannel)
    for call in calls {
        applyIndexCall(transaction: transaction, peerId: peerId, spaces: spaces, call: call)
    }
}

