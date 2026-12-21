import Foundation
import Postbox

/// The unread counters a message is a member of (Postbox's `MessageCountersIndex`, the seed's `messageCounterKinds`):
/// - an unseen mention: a personal mention neither consumed nor pending (a local read sets `pending` until the server
///   confirms, so it stops counting at the read);
/// - an unseen reaction: a recent reaction to the account's message not seen yet;
/// - unseen poll votes: the poll's results say so (min results, `nil`, say nothing).
func messageCounterKinds(id: MessageId, attributes: [MessageAttribute], media: [Media]) -> MessageCounterKind {
    var kinds: MessageCounterKind = []
    for attribute in attributes {
        if let attribute = attribute as? ConsumablePersonalMentionMessageAttribute, !attribute.consumed, !attribute.pending {
            kinds.insert(.mention)
        } else if let attribute = attribute as? ReactionsMessageAttribute, attribute.hasUnseen {
            kinds.insert(.reaction)
        }
    }
    for item in media {
        if let poll = item as? TelegramMediaPoll, poll.results.hasUnseenVotes == true {
            kinds.insert(.pollVote)
        }
    }
    return kinds
}

/// A message as a read here of `kinds` leaves it (the seed's `messageCounterKeptOutVersion`, what Postbox stores of a
/// copy whose kinds a pending read keeps out): an unseen mention consumed pending (what a local read stores until the
/// server confirms), the reactions all seen, a poll's results without unseen votes.
func messageCounterKeptOutVersion(kinds: MessageCounterKind, attributes: [MessageAttribute], media: [Media]) -> ([MessageAttribute], [Media]) {
    var attributes = attributes
    for i in 0 ..< attributes.count {
        if kinds.contains(.mention), let attribute = attributes[i] as? ConsumablePersonalMentionMessageAttribute, !attribute.consumed, !attribute.pending {
            attributes[i] = ConsumablePersonalMentionMessageAttribute(consumed: false, pending: true)
        } else if kinds.contains(.reaction), let attribute = attributes[i] as? ReactionsMessageAttribute, attribute.hasUnseen {
            attributes[i] = attribute.withAllSeen()
        }
    }
    var media = media
    if kinds.contains(.pollVote) {
        media = media.map { item -> Media in
            if let poll = item as? TelegramMediaPoll, poll.results.hasUnseenVotes == true {
                return poll.withoutUnreadResults()
            }
            return item
        }
    }
    return (attributes, media)
}

/// An update's word about a message that is not stored (a stored one moves through its own update): for each of
/// `kinds`, whether it is a member now, in its chat's key and, with `threadId`, its thread's, where those keep the kind
/// (`serverMessageCounterKinds`).
/// A message deleted here whose delete the server has not taken (its `CloudChatRemoveMessages` entry still queued, or a
/// clear up to it) becomes no member: the server's delete answers the app's own request, so no update would take it out
/// again (truth seed 115 of 1-250).
func updateUnstoredMessageCounters(transaction: Transaction, id: MessageId, threadId: Int64?, kinds: [MessageCounterKind], isMember: Bool) {
    guard id.namespace == Namespaces.Message.Cloud else {
        return
    }
    if isMember && messageDeletionQueued(transaction: transaction, id: id, threadId: threadId) {
        return
    }
    var scopes: [Int64?] = [nil]
    if let threadId {
        scopes.append(threadId)
    }
    for scope in scopes {
        let kept = serverMessageCounterKinds(transaction: transaction, peerId: id.peerId, threadId: scope)
        for kind in kinds where kept.contains(kind) {
            transaction.setUnstoredMessageCounterMembership(MessageCounterKey(peerId: id.peerId, threadId: scope, kind: kind), id: id.id, isMember: isMember)
        }
    }
}

/// Whether a delete here of `id` waits in the chat's `CloudChatRemoveMessages` log: the message's own delete, or a clear of
/// the chat (or of `threadId`) up to it with no date range.
func messageDeletionQueued(transaction: Transaction, id: MessageId, threadId: Int64?) -> Bool {
    var queued = false
    transaction.operationLogEnumerateEntries(peerId: id.peerId, tag: OperationLogTags.CloudChatRemoveMessages, { entry in
        if let operation = entry.contents as? CloudChatRemoveMessagesOperation {
            if operation.messageIds.contains(id) {
                queued = true
            }
        } else if let operation = entry.contents as? CloudChatClearHistoryOperation {
            if operation.minTimestamp == nil && operation.maxTimestamp == nil && (operation.threadId == nil || operation.threadId == threadId) && operation.topMessageId.namespace == id.namespace && id.id <= operation.topMessageId.id {
                queued = true
            }
        }
        return !queued
    })
    return queued
}
