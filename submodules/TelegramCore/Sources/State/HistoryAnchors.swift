import Foundation
import Postbox

/// A chat's history anchor (the no-hidden-gap design, `docs/superpowers/specs/2026-11-15-chat-history-no-hidden-gap-design.md`):
/// the newest id of its cloud history known to have nothing missing below it in any space; Postbox keeps it
/// (`MessageHistoryAnchor`), moves it on in-order delivery and raises it to just below its lowest hole. TelegramCore
/// reads and writes it here only; nil for a chat that keeps none.
func historyAnchor(transaction: Transaction, peerId: PeerId) -> MessageHistoryAnchor? {
    return transaction.getMessageHistoryAnchor(peerId: peerId, namespace: Namespaces.Message.Cloud)
}

/// The anchor's id, nil for `.none` or a chat that keeps none.
func historyAnchorId(transaction: Transaction, peerId: PeerId) -> MessageId.Id? {
    if case let .id(id)? = historyAnchor(transaction: transaction, peerId: peerId) {
        return id
    }
    return nil
}

/// Sets the chat's anchor as given (a reset sets the top it holes below). A channel's is also written into its
/// `ChannelState.synchronizedUntilMessageId`, which older builds read, first: Postbox reads a channel's anchor as the
/// higher of the two (`storedMessageHistoryAnchor`), so a lowered one read before its mirror is would read the old one.
func setHistoryAnchor(transaction: Transaction, peerId: PeerId, anchor: MessageHistoryAnchor) {
    if case let .id(id) = anchor {
        writeChannelAnchorMirror(transaction: transaction, peerId: peerId, id: id)
    } else {
        writeChannelAnchorMirror(transaction: transaction, peerId: peerId, id: nil)
    }
    transaction.setMessageHistoryAnchor(peerId: peerId, namespace: Namespaces.Message.Cloud, anchor: anchor)
}

/// Raises the chat's anchor to `id`, never lowering it.
func raiseHistoryAnchor(transaction: Transaction, peerId: PeerId, to id: MessageId.Id) {
    if let current = historyAnchorId(transaction: transaction, peerId: peerId), current >= id {
        syncChannelAnchorMirror(transaction: transaction, peerId: peerId)
        return
    }
    setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: .id(id))
}

/// Raises the chat's anchor to `id` on the main history's word alone (a fill that reached the top of a channel's main
/// history): every space shares the anchor, and below the fill's page the main history keeps holes another space need
/// not hold (a thread or a tag filled to its top earlier, a message of it made unseen since). Each main hole the anchor
/// passes goes into every space first (each tag, each thread above its fill mark: `addHoleInEverySpace`), so no space
/// is left with a message at or below the anchor that is neither stored nor under one of its holes (R1).
func raiseHistoryAnchorOverMainHoles(transaction: Transaction, peerId: PeerId, to id: MessageId.Id) {
    let lowestPassed = (historyAnchorId(transaction: transaction, peerId: peerId) ?? 0) + 1
    if lowestPassed <= id {
        let passed = transaction.getHoles(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, in: lowestPassed ... id)
        for part in passed.rangeView {
            transaction.addHoleInEverySpace(peerId: peerId, namespace: Namespaces.Message.Cloud, range: Int32(part.lowerBound) ... Int32(part.upperBound - 1))
        }
    }
    raiseHistoryAnchor(transaction: transaction, peerId: peerId, to: id)
}

/// R1's anchor from a dialog (the no-hidden-gap design) for a private chat or basic group still without one
/// (`setFirstHistoryAnchorsFromDialogTops`): the dialog's top, stored already. What lies below the top is unknown, so
/// `[1, top - 1]` is holed in every space (each tag, each stored thread), with nothing stored there too: a history a
/// fill closed earlier says nothing of what came since, and a message the account's difference still owes below the top
/// must stay under a hole of each of its spaces. A channel's comes with its new state: `setNewChannelStateFromDialogTop`.
func setHistoryAnchorFromDialogTop(transaction: Transaction, peerId: PeerId, topMessageId: MessageId.Id) {
    if let current = historyAnchorId(transaction: transaction, peerId: peerId), current > topMessageId {
        syncChannelAnchorMirror(transaction: transaction, peerId: peerId)
        return
    }
    if topMessageId > 1 {
        transaction.addHoleInEverySpace(peerId: peerId, namespace: Namespaces.Message.Cloud, range: 1 ... (topMessageId - 1))
    }
    setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: .id(topMessageId))
}

/// A channel's new state from a dialog (a channel without a `ChannelState`: the pinned chats' sync, a folder's, the old
/// path's chat-list page): its pts the dialog's, and its anchor the dialog's top, stored already, as the state's mirror
/// (F-1: every message above the top is newer than the dialog's pts). The ids between the anchor it had and the top are
/// holed in every space (each tag, each stored thread), from 1 without one; every id at or below an anchor is stored or
/// under a hole of each of its spaces already (the history model's `SpacesOk`), so it is not holed again (owner,
/// 2026-12-13: the cleaner rule, `setHistoryAnchorForPtsJump`'s, in place of `[1, top - 1]`).
///
/// An anchor above the top stays (a fill to the top raised it while the channel had no state; phase C2's H3, owner
/// 2026-12-02): everything at or below it is stored or holed already, and lowered below posts that wait under a hole (the
/// account reset's, over posts the server may have deleted) it let in-order delivery from the new state clear that hole.
///
/// The anchor is read before the state is written: Postbox reads a channel's anchor as the higher of its own and the
/// state's mirror, and a read that differs writes and raises it (`messageHistoryAnchor`), so read after the mirror it
/// was the top raised over the posts stored above it, and the holes below the top were never written (test 6, owner
/// 2026-12-13).
func setNewChannelStateFromDialogTop(transaction: Transaction, peerId: PeerId, pts: Int32, topMessageId: MessageId.Id) {
    let current = historyAnchorId(transaction: transaction, peerId: peerId)
    let kept = current.map { $0 > topMessageId } ?? false
    if !kept {
        let lowestUnknown = (current ?? 0) + 1
        if lowestUnknown <= topMessageId - 1 {
            transaction.addHoleInEverySpace(peerId: peerId, namespace: Namespaces.Message.Cloud, range: lowestUnknown ... (topMessageId - 1))
        }
    }
    transaction.setPeerChatState(peerId, state: ChannelState(pts: pts, invalidatedPts: nil, synchronizedUntilMessageId: topMessageId))
    if kept {
        syncChannelAnchorMirror(transaction: transaction, peerId: peerId)
    } else {
        setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: .id(topMessageId))
    }
}

/// A channel's new state from a dialog whose anchor the proved write (`ProvedHistoryWrites.swift`, `writeDialogTop`) has
/// moved already: its pts the dialog's, its anchor's mirror the anchor as it stands.
func setNewChannelStateMirroringAnchor(transaction: Transaction, peerId: PeerId, pts: Int32) {
    transaction.setPeerChatState(peerId, state: ChannelState(pts: pts, invalidatedPts: nil, synchronizedUntilMessageId: historyAnchorId(transaction: transaction, peerId: peerId)))
}

/// The first anchors dialogs give private chats and basic groups (`setHistoryAnchorFromDialogTop`): each chat of `tops`
/// without one yet. Without it, the chat's next in-order message would hole everything below itself, the stored top
/// among it. A channel's comes with its new state. A chat that keeps stored messages above its top takes none: they wait
/// under a hole for its next fill to confirm (an account reset's chat beyond the first page keeps the ones the server
/// deleted during the gap), and in-order delivery over an anchor at the top would clear that hole and show them; with
/// no anchor, the next in-order message holes everything below itself instead.
func setFirstHistoryAnchorsFromDialogTops(transaction: Transaction, tops: [PeerId: MessageId.Id]) {
    for (peerId, top) in tops where top > 0 && (peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup) {
        if historyAnchor(transaction: transaction, peerId: peerId) == MessageHistoryAnchor.none {
            if let newest = transaction.getTopPeerMessageIndex(peerId: peerId, namespace: Namespaces.Message.Cloud)?.id.id, newest > top {
                continue
            }
            setHistoryAnchorFromDialogTop(transaction: transaction, peerId: peerId, topMessageId: top)
        }
    }
}

/// R4's anchor (the no-hidden-gap design: a pts jump is a reset): a writer that moves a channel's pts forward without the
/// channel's own difference (the old path's chat-list page, the account reset) skips whatever the channel delivered in
/// between. The ids between the anchor and the answer's top are holed in every space (each tag, each stored thread) and
/// the anchor is the top, `.none` without one, from which in-order delivery at the new pts goes on.
func setHistoryAnchorForPtsJump(transaction: Transaction, peerId: PeerId, topMessageId: MessageId.Id?) {
    guard let top = topMessageId else {
        setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: .none)
        return
    }
    let lowestUnknown = (historyAnchorId(transaction: transaction, peerId: peerId) ?? 0) + 1
    if lowestUnknown <= top - 1 {
        transaction.addHoleInEverySpace(peerId: peerId, namespace: Namespaces.Message.Cloud, range: lowestUnknown ... (top - 1))
    }
    setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: .id(top))
}

/// After a fill of a channel thread's own space (`.everywhere`) that closed `closed`, raises the thread's fill mark to the
/// page's newest id, so a hole into every space (a too-long answer, a reset, a pts jump, a dialog's first anchor) starts
/// above it there: every comment made after the fill has a higher id. Postbox raises it only over what is closed or
/// holed below the page (`raiseMessageHistoryThreadFillMark`). A tag fill sees only its tag's messages, and a chat whose
/// fills confirm keeps its holes for the confirmation, so neither raises one.
func raiseHistoryThreadFillMark(transaction: Transaction, peerId: PeerId, threadId: Int64, closed: IndexSet, answerIds: [MessageId.Id]) {
    guard peerId.namespace == Namespaces.Peer.CloudChannel, let top = answerIds.max(), let closedTop = closed.last, top <= Int32(closedTop) else {
        return
    }
    transaction.raiseMessageHistoryThreadFillMark(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud, closed: closed, to: top)
}

/// A channel's `ChannelState.synchronizedUntilMessageId` made Postbox's anchor (older builds read the state's).
func syncChannelAnchorMirror(transaction: Transaction, peerId: PeerId) {
    writeChannelAnchorMirror(transaction: transaction, peerId: peerId, id: historyAnchorId(transaction: transaction, peerId: peerId))
}

private func writeChannelAnchorMirror(transaction: Transaction, peerId: PeerId, id: MessageId.Id?) {
    guard peerId.namespace == Namespaces.Peer.CloudChannel, let state = transaction.getPeerChatState(peerId) as? ChannelState else {
        return
    }
    if state.synchronizedUntilMessageId != id {
        transaction.setPeerChatState(peerId, state: state.withUpdatedSynchronizedUntilMessageId(id))
    }
}

/// The seed's initial anchor of a chat with none stored (a database from before anchors; forward only, its history is
/// trusted): a channel's `ChannelState.synchronizedUntilMessageId`, else its newest stored post when no hole lies at or
/// above it (the history the older build showed as complete up to its top; one inside a hole, as a channel opened from
/// News keeps its posts, gives none); a private chat's or basic group's newest stored message; `.none` without either.
func initialMessageHistoryAnchor(transaction: Transaction, peerId: PeerId, namespace: MessageId.Namespace) -> MessageHistoryAnchor {
    if peerId.namespace == Namespaces.Peer.CloudChannel {
        if let id = (transaction.getPeerChatState(peerId) as? ChannelState)?.synchronizedUntilMessageId {
            return .id(id)
        }
        if let top = transaction.getTopPeerMessageIndex(peerId: peerId, namespace: namespace)?.id.id {
            if let highestHoled = transaction.getHoles(peerId: peerId, namespace: namespace).last, highestHoled >= Int(top) {
                return .none
            }
            return .id(top)
        }
        return .none
    }
    if let top = transaction.getTopPeerMessageIndex(peerId: peerId, namespace: namespace) {
        return .id(top.id.id)
    }
    return .none
}

/// The seed's stored anchor as read: a channel's is the higher of Postbox's and its state's
/// `synchronizedUntilMessageId`. This build keeps the state's at or below Postbox's (`syncChannelAnchorMirror`), so a
/// higher one is an older build's, after a downgrade and an upgrade again: it moved the state's over a too-long answer's
/// hole and left Postbox's below, from which in-order delivery would clear that hole.
func storedMessageHistoryAnchor(transaction: Transaction, peerId: PeerId, anchor: MessageHistoryAnchor) -> MessageHistoryAnchor {
    guard peerId.namespace == Namespaces.Peer.CloudChannel, let mirror = (transaction.getPeerChatState(peerId) as? ChannelState)?.synchronizedUntilMessageId else {
        return anchor
    }
    if case let .id(id) = anchor, id >= mirror {
        return anchor
    }
    return .id(mirror)
}

/// Where the account's in-order delivery (its difference, `updateNewMessage`) stores a message: in order for a private
/// chat or basic group, whose history the account's pts covers; a channel's message the account's pts does not order
/// (if the server ever sends one there) out of order, holed below itself and claiming nothing above it, where it is no
/// dialogs answer's top (P6(a) of the C4a.2 plan; it was stored as a dialog's top, which cleared the holes above it).
func accountInOrderLocation(_ message: StoreMessage) -> AddMessagesLocation {
    if case let .Id(id) = message.id, id.peerId.namespace != Namespaces.Peer.CloudChannel {
        return .InOrder
    }
    return .Random
}
