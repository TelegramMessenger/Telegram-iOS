import Foundation
import Postbox

/// The server's unread counts of a chat or a topic, as an answer carries them (a dialog, a forum topic, a monoforum
/// dialog: reactions only).
struct ServerMessageCounters: Equatable {
    var mentions: Int32
    var reactions: Int32
    var pollVotes: Int32

    init(mentions: Int32, reactions: Int32, pollVotes: Int32) {
        self.mentions = mentions
        self.reactions = reactions
        self.pollVotes = pollVotes
    }

    func count(_ kind: MessageCounterKind) -> Int32 {
        if kind == .mention {
            return self.mentions
        } else if kind == .reaction {
            return self.reactions
        } else {
            return self.pollVotes
        }
    }
}

/// How an answer's counts are written into the counter index (the spec's "Resets" and "Chat-list and topic-list
/// pages").
enum ServerCounterWriteKind {
    /// What the key knew is not trusted after the answer (the account reset and the first launch, a too-long answer, a
    /// channel's `getPeerDialogs` reset, a missing chat's resolution, a topic reset): the key is reset to the answer.
    case reset
    /// An authoritative page (a dialogs page, chat-folder dialogs, a topic page or a fetched topic, a confirmation): an
    /// equal count confirms the key, a different one resets it.
    case page
}

/// The kinds whose counts are kept for a chat (`threadId` nil) or a thread: every kind for a chat; for a thread, every
/// kind for a forum topic, reactions for a monoforum thread (its dialog carries no other count); none for a secret chat
/// or any other thread (an ordinary reply thread, Saved Messages' threads: the owner).
func serverMessageCounterKinds(transaction: Transaction, peerId: PeerId, threadId: Int64?) -> [MessageCounterKind] {
    return messageCounterKeptKinds(peerId: peerId, peer: threadId == nil ? nil : transaction.getPeer(peerId), threadId: threadId)
}

/// `serverMessageCounterKinds` from the chat's peer (read only for a thread; nil when not stored), as Postbox's seed
/// takes it (`SeedConfiguration.messageCounterKeptKinds`, the one-time conversion's).
func messageCounterKeptKinds(peerId: PeerId, peer: Peer?, threadId: Int64?) -> [MessageCounterKind] {
    if peerId.namespace == Namespaces.Peer.SecretChat {
        return []
    }
    guard threadId != nil else {
        return MessageCounterKind.all
    }
    guard let peer else {
        return []
    }
    if peer.isMonoForum {
        return [.reaction]
    } else if peer.isForum {
        return MessageCounterKind.all
    } else {
        return []
    }
}

/// Writes an answer's counts of a chat or a thread whose newest message is `topMessageId`, each kind the key keeps
/// (`serverMessageCounterKinds`) as `writeServerMessageCounter` does. `answerMessageIds`: the chat's messages the answer
/// carried, which its counts covered (its top alone when nil).
/// `pageMark`: a page's `Transaction.messageCounterChangeMark` from when its request went out (a key changed since takes
/// nothing from it).
func writeServerMessageCounters(transaction: Transaction, peerId: PeerId, threadId: Int64?, topMessageId: MessageId.Id, counters: ServerMessageCounters, kind: ServerCounterWriteKind, answerMessageIds: [MessageId.Id]? = nil, pageMark: Int64? = nil, aheadPts: Int32? = nil) {
    for counterKind in serverMessageCounterKinds(transaction: transaction, peerId: peerId, threadId: threadId) {
        writeServerMessageCounter(transaction: transaction, key: MessageCounterKey(peerId: peerId, threadId: threadId, kind: counterKind), topMessageId: topMessageId, count: counters.count(counterKind), kind: kind, answerMessageIds: answerMessageIds, pageMark: pageMark, aheadPts: aheadPts)
    }
}

/// Writes one kind's count, if the chat or thread keeps it. `aheadPts`: the answer's pts when it counts updates the store
/// has not applied yet (`messageCounterAheadPts`).
func writeServerMessageCounter(transaction: Transaction, peerId: PeerId, threadId: Int64?, counterKind: MessageCounterKind, topMessageId: MessageId.Id, count: Int32, kind: ServerCounterWriteKind, pageMark: Int64? = nil, aheadPts: Int32? = nil) {
    if serverMessageCounterKinds(transaction: transaction, peerId: peerId, threadId: threadId).contains(counterKind) {
        writeServerMessageCounter(transaction: transaction, key: MessageCounterKey(peerId: peerId, threadId: threadId, kind: counterKind), topMessageId: topMessageId, count: count, kind: kind, pageMark: pageMark, aheadPts: aheadPts)
    }
}

/// A channel's answer's pts when it is ahead of the channel's stored state (it then counts updates the store has not
/// applied, still on their way; unread counters, "confirmed means exact", D5); nil for another chat, an answer without a
/// pts, or a channel with no stored state.
func messageCounterAheadPts(transaction: Transaction, peerId: PeerId, answerPts: Int32?) -> Int32? {
    guard peerId.namespace == Namespaces.Peer.CloudChannel, let answerPts else {
        return nil
    }
    guard let state = transaction.getPeerChatState(peerId) as? ChannelState, answerPts > state.pts else {
        return nil
    }
    return answerPts
}

/// The keys written by an answer ahead of the store (`noteMessageCounterWriteAhead`) that changed before the store caught
/// up with the answer's pts are forgotten: by pts order such a change came from an update at or below the answer's pts,
/// which the answer had already counted, or from an update without a pts of unknown age (confirmed means exact, D5). A
/// note whose channel caught up first goes. Run at the end of every replay.
func forgetMessageCountersMovedBeforeCatchingUp(transaction: Transaction) {
    let moved = transaction.takeMessageCounterKeysMovedBeforeCatchingUp(caughtUp: { key, answerPts in
        guard let state = transaction.getPeerChatState(key.peerId) as? ChannelState else {
            return true
        }
        return state.pts >= answerPts
    })
    for key in moved {
        forgetMessageCounter(transaction: transaction, key: key, reason: .olderThanServerWrite)
    }
}

/// One key's server count. A reset, or a page whose count differs from the key's (or a key no answer has set yet), resets
/// the key: one hole `[1, top]`, the count, confirmed, the top message an answer id (Postbox learns it, stored before or
/// after). A page whose count is the key's confirms it and keeps what it knew. A key with a local read the server has not
/// acknowledged takes nothing (its count already has the read) and is left unconfirmed, to be confirmed after the
/// acknowledgement (the spec's "Local reads first", for resets too). A chat without messages (top 0) counts nothing: its
/// key is 0 with no hole; a count with no top is not believed. An answer ahead of the store (`aheadPts`, a channel's) is
/// written as any other and noted: a change of the key before the store catches up forgets it
/// (`forgetMessageCountersMovedBeforeCatchingUp`). Any other write drops the key's note: its count is the server's at a
/// pts the store has reached.
private func writeServerMessageCounter(transaction: Transaction, key: MessageCounterKey, topMessageId: MessageId.Id, count: Int32, kind: ServerCounterWriteKind, answerMessageIds: [MessageId.Id]? = nil, pageMark: Int64? = nil, aheadPts: Int32? = nil) {
    guard topMessageId > 0 || count == 0 else {
        return
    }
    if messageCounterHasPendingLocalRead(transaction: transaction, key: key) {
        transaction.setMessageCounterConfirmed(key, confirmed: false)
        return
    }
    if case .page = kind, let pageMark, transaction.messageCounterChanged(key, since: pageMark) {
        // The page's count predates a change made while it was in flight, which it may or may not count.
        transaction.setMessageCounterConfirmed(key, confirmed: false)
        return
    }
    if case .page = kind, let stats = transaction.getMessageCounterStats(key), stats.count == count {
        transaction.setMessageCounterConfirmed(key, confirmed: true)
    } else {
        var answer = answerMessageIds ?? []
        if topMessageId > 0 && !answer.contains(topMessageId) {
            answer.append(topMessageId)
        }
        transaction.resetMessageCounter(key, holeUpperBound: topMessageId, count: count, confirmed: true, answerMessageIds: answer)
    }
    if let aheadPts {
        transaction.noteMessageCounterWriteAhead(key, answerPts: aheadPts)
    } else {
        transaction.dropMessageCounterWriteAhead(key)
    }
}

/// Why a key was forgotten (`forgetMessageCounter`; the log names it).
enum MessageCounterForgetReason: String {
    /// A delete or read of contents by global id named a message not stored here: its chat is unknown.
    case unattributed
    /// An `updateChannelTooLong`: the server could not deliver all of the channel's updates, those without a pts too.
    case channelTooLong
    /// A change of a key written from a channel's answer ahead of the store, before the store caught up with the answer:
    /// an update the answer already counted, or one without a pts of unknown age.
    case olderThanServerWrite
    /// An update of the key shortly after a clear (a read-all's commit, a local read's acknowledgement) that may predate
    /// the clear.
    case afterClear
    /// One message's counter state arrived both with and without a pts in one batch, in an order the client cannot tell.
    case batchOrder
    /// The `differenceTooLong` reset's answer for the chat is older than what is stored (a chat keeping messages above
    /// its top, a chat with the account past the reset's pts, a channel past its answer's): a message kept above the
    /// answer's top would otherwise be a known non-member of the key the answer's write left.
    case answerBehindTheStore
}

/// The key's members forgotten when the client cannot vouch for them (unread counters, "confirmed means exact"): one
/// hole up to the key's top, its count kept, unconfirmed, its version moved (an answer in flight is raced), so its next
/// answer re-learns it (a different count resets it; an equal one confirms a key that knows nothing it could have
/// wrong). The top covers every id the key may count: its holes, its members and the chat's newest stored message; one
/// left above it would be a known non-member whose later change moves nothing. A key with a local read the server has
/// not acknowledged, or a read-all still queued, is forgotten too: its count already leaves the read out (a read-all's
/// zero stays zero), the read's guards do not rest on what the key knows (a stored copy is kept out by the message
/// table, a server count is not taken while the read is pending), and a read-all's commit then finds the version moved,
/// so the key stays unconfirmed and is asked again after it. `logged`: false for a bulk forget that logs one line.
func forgetMessageCounter(transaction: Transaction, key: MessageCounterKey, reason: MessageCounterForgetReason, logged: Bool = true) {
    guard let stats = transaction.getMessageCounterStats(key) else {
        return
    }
    var top: MessageId.Id = 0
    for hole in transaction.getMessageCounterHoles(key) {
        top = max(top, hole.upperBound)
    }
    if let highest = transaction.getMessageCounterMembers(key, from: 0, limit: 0).last {
        top = max(top, highest)
    }
    if let newest = transaction.getTopPeerMessageIndex(peerId: key.peerId, namespace: Namespaces.Message.Cloud) {
        top = max(top, newest.id.id)
    }
    if logged {
        Logger.shared.log("MessageCounterForget", "\(key): \(reason.rawValue), count \(stats.count)")
    }
    transaction.resetMessageCounter(key, holeUpperBound: top, count: stats.count, confirmed: false, answerMessageIds: [])
}

/// A delete or read of contents by global id (the account's common box: private chats, basic groups, a bot's forum
/// topics) named messages not stored here: no chat is known, so no key can take those ids out. Every key of those chats
/// that could count one is forgotten (asked again): its count above its known members (its holes count something), or a
/// known member whose message is not stored. A key that could not count one stays as it is.
func forgetMessageCountersOfUnattributedIds(transaction: Transaction) {
    let keys = transaction.getMessageCounterKeys(where: { key in
        return key.peerId.namespace == Namespaces.Peer.CloudUser || key.peerId.namespace == Namespaces.Peer.CloudGroup
    })
    for key in keys {
        guard let stats = transaction.getMessageCounterStats(key) else {
            continue
        }
        var couldCount = stats.count > stats.knownMembers
        if !couldCount && stats.knownMembers > 0 {
            for id in transaction.getMessageCounterMembers(key, from: 0, limit: 0) {
                if !transaction.messageExists(id: MessageId(peerId: key.peerId, namespace: Namespaces.Message.Cloud, id: id)) {
                    couldCount = true
                    break
                }
            }
        }
        if couldCount {
            forgetMessageCounter(transaction: transaction, key: key, reason: .unattributed)
        }
    }
}

/// An `updateChannelTooLong` for these channels (the owner, 2026-11-24): the server could not deliver all of a channel's
/// updates, those without a pts (reactions, votes, reads of contents) too, and neither its difference nor its reset
/// carries those, so every key of the channel, its threads' too, is forgotten (confirmed means exact). A session reset
/// forgets nothing: a channel whose updates it lost is named too long.
func forgetChannelMessageCountersOnTooLong(transaction: Transaction, channels: Set<PeerId>) {
    if channels.isEmpty {
        return
    }
    let keys = channels.sorted().flatMap { transaction.getMessageCounterKeys(peerId: $0) }
    for key in keys {
        forgetMessageCounter(transaction: transaction, key: key, reason: .channelTooLong, logged: false)
    }
    if !keys.isEmpty {
        Logger.shared.log("MessageCounterForget", "\(MessageCounterForgetReason.channelTooLong.rawValue): \(keys.count) keys of \(channels.count) channels")
    }
}

/// A confirmed key's count that a confirmation's answer contradicts (unread counters plan 5, the drift log): drift the
/// index did not see (a push without a pts lost, or counted twice), unless the answer is ahead of the store (`answerPts`
/// above `storedPts`: a pts-carrying update still on its way). Logged as `MessageCounterDrift`; the truth gate cannot see
/// it, the log is how real drift is measured.
struct MessageCounterDrift: Equatable, CustomStringConvertible {
    var key: MessageCounterKey
    var stored: Int32
    var server: Int32
    var answerPts: Int32?
    var storedPts: Int32?

    var description: String {
        return "\(self.key): confirmed \(self.stored), server \(self.server), answer pts \(self.answerPts.map { "\($0)" } ?? "none"), stored pts \(self.storedPts.map { "\($0)" } ?? "none")"
    }
}

/// The drift a confirmation's answer shows for `key`, read before the answer's messages are stored (storing one inside
/// the key's hole unconfirms it): confirmed stats whose count differs from the server's, with no local read pending (the
/// write takes nothing then); nil otherwise. The stored pts is the channel's for a channel, the account's otherwise.
func messageCounterDrift(transaction: Transaction, key: MessageCounterKey, serverCount: Int32, answerPts: Int32?) -> MessageCounterDrift? {
    guard let stats = transaction.getMessageCounterStats(key), stats.confirmed, stats.count != serverCount else {
        return nil
    }
    if messageCounterHasPendingLocalRead(transaction: transaction, key: key) {
        return nil
    }
    let storedPts: Int32?
    if key.peerId.namespace == Namespaces.Peer.CloudChannel {
        storedPts = (transaction.getPeerChatState(key.peerId) as? ChannelState)?.pts
    } else {
        storedPts = (transaction.getState() as? AuthorizedAccountState)?.state?.pts
    }
    return MessageCounterDrift(key: key, stored: stats.count, server: serverCount, answerPts: answerPts, storedPts: storedPts)
}

/// A push kept out because a read of its message here is still pending (unread counters plan 5): a reaction or poll
/// update the server sent before it had the read would count the message again, so it is kept seen. The update may carry
/// something new since (a reaction after the read), so the message's keys of `kind` (its chat's, its thread's) are
/// unconfirmed, asked again once the read is acknowledged, and their version moves: an answer taken before is raced.
/// Unconfirmed first: the touch writes the stats, and a write of a confirmed key that counts nothing drops its holes.
func messageCounterKeptOut(transaction: Transaction, id: MessageId, threadId: Int64?, kind: MessageCounterKind) {
    var keys = [MessageCounterKey(peerId: id.peerId, threadId: nil, kind: kind)]
    if let threadId {
        keys.append(MessageCounterKey(peerId: id.peerId, threadId: threadId, kind: kind))
    }
    for key in keys {
        transaction.setMessageCounterConfirmed(key, confirmed: false)
        transaction.touchMessageCounter(key)
    }
}

/// Whether the key has a local read the server has not acknowledged: a read of one message still pending (mentions:
/// `consumeUnseenPersonalMessage`; reactions and votes share `readReactionOrPollVote`), or a read-all of the kind still
/// queued for the chat, whatever its thread (a page skipped once too often is repaired by the next confirmation).
func messageCounterHasPendingLocalRead(transaction: Transaction, key: MessageCounterKey) -> Bool {
    let actionType: PendingMessageActionType
    let readAllTag: PeerOperationLogTag
    if key.kind == .mention {
        actionType = .consumeUnseenPersonalMessage
        readAllTag = OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages
    } else if key.kind == .reaction {
        actionType = .readReactionOrPollVote
        readAllTag = OperationLogTags.SynchronizeMarkAllUnseenReactions
    } else {
        actionType = .readReactionOrPollVote
        readAllTag = OperationLogTags.SynchronizeMarkAllUnseenPollVotes
    }
    if let pending = transaction.getPendingMessageActionsSummary(peerId: key.peerId, type: actionType, namespace: Namespaces.Message.Cloud), pending > 0 {
        return true
    }
    return messageCounterHasQueuedReadAll(transaction: transaction, key: key, tag: readAllTag)
}

/// Whether a read-all of the key's kind is queued for its chat, whatever its thread.
func messageCounterHasQueuedReadAll(transaction: Transaction, key: MessageCounterKey) -> Bool {
    let tag: PeerOperationLogTag
    switch key.kind {
    case .mention:
        tag = OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages
    case .reaction:
        tag = OperationLogTags.SynchronizeMarkAllUnseenReactions
    default:
        tag = OperationLogTags.SynchronizeMarkAllUnseenPollVotes
    }
    return messageCounterHasQueuedReadAll(transaction: transaction, key: key, tag: tag)
}

private func messageCounterHasQueuedReadAll(transaction: Transaction, key: MessageCounterKey, tag: PeerOperationLogTag) -> Bool {
    var queued = false
    transaction.operationLogEnumerateEntries(peerId: key.peerId, tag: tag, { _ in
        queued = true
        return false
    })
    return queued
}
