import Foundation
import Postbox

/// Reading mentions marks them pending until the server confirms (`ManagedConsumePersonalMessagesActions`); a pending
/// mention is no unseen one any more (`messageCounterKinds`), so it stops counting at the read.
func markMentionsSeenInteractively(transaction: Transaction, ids: [MessageId]) {
    for id in ids {
        if let message = transaction.getMessage(id) {
            var consume = false
            inner: for attribute in message.attributes {
                if let attribute = attribute as? ConsumablePersonalMentionMessageAttribute, !attribute.consumed, !attribute.pending {
                    consume = true
                    break inner
                }
            }
            if consume {
                transaction.updateMessage(id, update: { currentMessage in
                    var attributes = currentMessage.attributes
                    loop: for j in 0 ..< attributes.count {
                        if let attribute = attributes[j] as? ConsumablePersonalMentionMessageAttribute {
                            attributes[j] = ConsumablePersonalMentionMessageAttribute(consumed: attribute.consumed, pending: true)
                            break loop
                        }
                    }
                    return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
                })

                transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: id, action: ConsumePersonalMessageAction())
            }
        }
    }
}

/// A local read-all of `kind` in a chat (`threadId` nil) or a thread: its key is zero, unconfirmed until the server
/// acknowledges the read (`confirmMessageCounterReadAll`, with the version returned, which the queued operation
/// carries; read it after every other counter change of the transaction). A chat's read-all reads its threads' too; a
/// thread's moves the chat's count by an amount only the server knows, so the chat's key is unconfirmed. Nil when the
/// chat or thread keeps no key of the kind.
func zeroMessageCounterForReadAll(transaction: Transaction, peerId: PeerId, threadId: Int64?, kind: MessageCounterKind) -> Int32? {
    if threadId != nil && serverMessageCounterKinds(transaction: transaction, peerId: peerId, threadId: nil).contains(kind) {
        // Any thread's read-all (an ordinary reply thread's too, whose own key does not exist) moves the chat's count.
        transaction.setMessageCounterConfirmed(MessageCounterKey(peerId: peerId, threadId: nil, kind: kind), confirmed: false)
    }
    guard serverMessageCounterKinds(transaction: transaction, peerId: peerId, threadId: threadId).contains(kind) else {
        return nil
    }
    let key = MessageCounterKey(peerId: peerId, threadId: threadId, kind: kind)
    zeroMessageCounter(transaction: transaction, key: key)
    if threadId == nil {
        for other in transaction.getMessageCounterKeys(peerId: peerId) where other.kind == kind && other.threadId != nil {
            zeroMessageCounter(transaction: transaction, key: other)
        }
    }
    return transaction.getMessageCounterVersion(key)
}

/// Zero and unconfirmed. A key already so is left as it is: a repeated read-all keeps the version the queued one
/// carries (a reset moves it even when nothing changes).
private func zeroMessageCounter(transaction: Transaction, key: MessageCounterKey) {
    if transaction.getMessageCounterStats(key) == MessageCounterStats(count: 0, knownMembers: 0, lowest: nil, confirmed: false) && transaction.getMessageCounterHoles(key).isEmpty {
        return
    }
    transaction.resetMessageCounter(key, holeUpperBound: 0, count: 0, confirmed: false, answerMessageIds: [])
}

/// Whether a read-all of `kind` goes to the server, decided before it reads or zeroes anything: the key counted some, or was
/// unconfirmed (it may count some), or no answer has set it (nothing is known). A kind the chat or thread keeps no key of
/// is not sent (secret chats, an ordinary reply thread). It was sent only while the tag summary counted, so a chat whose
/// every unseen message was stored never sent it.
private func messageCounterReadAllIsSent(transaction: Transaction, peerId: PeerId, threadId: Int64?, kind: MessageCounterKind) -> Bool {
    guard serverMessageCounterKinds(transaction: transaction, peerId: peerId, threadId: threadId).contains(kind) else {
        return false
    }
    guard let stats = transaction.getMessageCounterStats(MessageCounterKey(peerId: peerId, threadId: threadId, kind: kind)) else {
        return true
    }
    return stats.count > 0 || !stats.confirmed
}

/// The stored messages a read-all of `kind` reads here, decided before it reads anything: the key's known members (a
/// topic's own key; an ordinary reply thread's from the chat's, by thread). A member the key does not know yet (inside a
/// hole) keeps its unseen attribute until the chat shows it, which reads it as any other.
private func messageCounterReadAllStoredIds(transaction: Transaction, peerId: PeerId, threadId: Int64?, kind: MessageCounterKind) -> Set<MessageId> {
    let key: MessageCounterKey
    var threadFilter: Int64?
    if let threadId, serverMessageCounterKinds(transaction: transaction, peerId: peerId, threadId: threadId).contains(kind) {
        key = MessageCounterKey(peerId: peerId, threadId: threadId, kind: kind)
    } else {
        key = MessageCounterKey(peerId: peerId, threadId: nil, kind: kind)
        threadFilter = threadId
    }
    var result = Set<MessageId>()
    for id in transaction.getMessageCounterMembers(key, from: Int32.min, limit: 0) {
        let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id)
        guard let message = transaction.getMessage(messageId) else {
            continue
        }
        if let threadFilter, message.threadId != threadFilter {
            continue
        }
        result.insert(messageId)
    }
    return result
}

/// The `maxId` a queued read-all carries: the chat's newest stored cloud message (a later read-all with a newer one
/// replaces it).
private func messageCounterReadAllMaxId(transaction: Transaction, peerId: PeerId) -> MessageId.Id {
    return transaction.getTopPeerMessageIndex(peerId: peerId, namespace: Namespaces.Message.Cloud)?.id.id ?? 0
}

/// The server acknowledged a read-all: its key is confirmed if nothing moved it since (its version is the one the
/// read left). An operation queued before counters carries no version and confirms nothing.
/// A read of `id` here acknowledged by the server (`readMessageContents`): the keys of its chat and of its thread move
/// their version (`touchMessageCounter`), of every kind, as a read of contents clears the message's mentions, reactions
/// and votes alike on the server; so an answer the server gave before it had the read, written after the
/// acknowledgement ended the pending-read guard, takes nothing and the key is asked again (unread counters plan 3: a
/// race the counters world found).
/// The clear's window is noted too (`messageCounterClearWindow`).
func acknowledgeMessageCounterRead(transaction: Transaction, id: MessageId) {
    let threadId = transaction.getMessage(id)?.threadId
    let now = messageCounterClearClock()
    for key in transaction.getMessageCounterKeys(peerId: id.peerId) where key.threadId == nil || key.threadId == threadId {
        transaction.touchMessageCounter(key)
        transaction.noteMessageCounterClear(key, at: now)
    }
}

func confirmMessageCounterReadAll(transaction: Transaction, key: MessageCounterKey, version: Int32?) {
    if let version, transaction.getMessageCounterVersion(key) == version {
        transaction.setMessageCounterConfirmed(key, confirmed: true)
    }
    // As a message's read acknowledged: an answer taken before the server read all is raced, of this key and of the keys
    // its local read moved (`zeroMessageCounterForReadAll`): a thread's read-all left the chat's key unconfirmed, a
    // chat's zeroed its threads' keys. Otherwise the chat's equal pre-read count confirmed it (plan 3's final review).
    // Each is a clear (`messageCounterClearWindow`).
    let now = messageCounterClearClock()
    transaction.touchMessageCounter(key)
    transaction.noteMessageCounterClear(key, at: now)
    for other in transaction.getMessageCounterKeys(peerId: key.peerId) where other != key && other.kind == key.kind && (key.threadId == nil || other.threadId == nil) {
        transaction.touchMessageCounter(other)
        transaction.noteMessageCounterClear(other, at: now)
    }
}

/// How long after a clear (a read-all's commit, a read's acknowledgement: the server changed the key without an update the
/// client will see) a change of the key cannot be told from one made before the clear: an update made before it and
/// delivered after counts again. A key moved within the window is forgotten instead (`forgetMessageCountersMovedAfterClears`;
/// unread counters, "confirmed means exact", D5 and D6 at clears; the owner, 2026-11-14: 30 s).
let messageCounterClearWindow: Double = 30.0

/// The clear window's clock: the system uptime, monotonic. Tests replace it.
nonisolated(unsafe) var messageCounterClearClock: () -> Double = { ProcessInfo.processInfo.systemUptime }

/// The keys cleared within the window that a replay moved are forgotten (asked again) instead of left confirmed.
func forgetMessageCountersMovedAfterClears(transaction: Transaction) {
    let since = messageCounterClearClock() - messageCounterClearWindow
    for key in transaction.takeMessageCounterKeysMovedAfterClear(since: since) {
        forgetMessageCounter(transaction: transaction, key: key, reason: .afterClear)
    }
}

/// "Mark all mentions read" in a chat (`threadId` nil) or a topic: its stored mentions consumed, its counter key zeroed,
/// and the server's read queued when the key had any to read (`messageCounterReadAllIsSent`). Returns the consumed ids.
func markAllMentionsSeenInteractively(transaction: Transaction, peerId: PeerId, threadId: Int64?) -> Set<MessageId> {
    // Decided before anything is read here: consuming the stored mentions below takes them out of the key.
    let sendsRead = messageCounterReadAllIsSent(transaction: transaction, peerId: peerId, threadId: threadId, kind: .mention)
    let ids = messageCounterReadAllStoredIds(transaction: transaction, peerId: peerId, threadId: threadId, kind: .mention)

    for id in ids {
        transaction.updateMessage(id, update: { currentMessage in
            let storeForwardInfo = currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init)
            var attributes = currentMessage.attributes
            for i in 0 ..< attributes.count {
                if let attribute = attributes[i] as? ConsumablePersonalMentionMessageAttribute {
                    attributes[i] = ConsumablePersonalMentionMessageAttribute(consumed: true, pending: attribute.pending)
                    break
                }
            }
            return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
        })
    }

    let counterVersion = zeroMessageCounterForReadAll(transaction: transaction, peerId: peerId, threadId: threadId, kind: .mention)
    let maxId = messageCounterReadAllMaxId(transaction: transaction, peerId: peerId)
    if sendsRead {
        addSynchronizeMarkAllUnseenPersonalMessagesOperation(transaction: transaction, peerId: peerId, maxId: maxId, threadId: threadId, counterVersion: counterVersion)
    }

    return ids
}

/// "Mark all reactions and votes read" in a chat or a thread: the stored messages' unseen reactions and votes seen, both
/// counter keys zeroed, and the server's reads queued. Returns the updated ids.
func markAllReactionsAndPollVotesSeenInteractively(transaction: Transaction, peerId: PeerId, threadId: Int64?) -> Set<MessageId> {
    // Decided before anything is read here: the stored messages' reactions and votes seen below leave the keys.
    let sendsReactionsRead = messageCounterReadAllIsSent(transaction: transaction, peerId: peerId, threadId: threadId, kind: .reaction)
    let sendsPollVotesRead = messageCounterReadAllIsSent(transaction: transaction, peerId: peerId, threadId: threadId, kind: .pollVote)
    let reactionIds = messageCounterReadAllStoredIds(transaction: transaction, peerId: peerId, threadId: threadId, kind: .reaction)
    let pollVoteIds = messageCounterReadAllStoredIds(transaction: transaction, peerId: peerId, threadId: threadId, kind: .pollVote)

    let ids = reactionIds.union(pollVoteIds)

    for id in ids {
        transaction.updateMessage(id, update: { currentMessage in
            let storeForwardInfo = currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init)
            var attributes = currentMessage.attributes
            for i in 0 ..< attributes.count {
                if let attribute = attributes[i] as? ReactionsMessageAttribute {
                    attributes[i] = attribute.withAllSeen()
                    break
                }
            }
            var media = currentMessage.media
            for i in 0 ..< media.count {
                if let poll = media[i] as? TelegramMediaPoll {
                    media[i] = poll.withoutUnreadResults()
                }
            }
            return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: media))
        })
    }

    let reactionVersion = zeroMessageCounterForReadAll(transaction: transaction, peerId: peerId, threadId: threadId, kind: .reaction)
    let pollVoteVersion = zeroMessageCounterForReadAll(transaction: transaction, peerId: peerId, threadId: threadId, kind: .pollVote)
    let maxId = messageCounterReadAllMaxId(transaction: transaction, peerId: peerId)
    if sendsReactionsRead {
        addSynchronizeMarkAllUnseenReactionsOperation(transaction: transaction, peerId: peerId, maxId: maxId, threadId: threadId, counterVersion: reactionVersion)
    }
    if sendsPollVotesRead {
        addSynchronizeMarkAllUnseenPollVotesOperation(transaction: transaction, peerId: peerId, maxId: maxId, threadId: threadId, counterVersion: pollVoteVersion)
    }

    return ids
}
