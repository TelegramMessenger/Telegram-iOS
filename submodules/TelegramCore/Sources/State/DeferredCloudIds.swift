import Foundation
import Postbox
internal import TelegramApi

// The account's own sent message keeps its place (the no-hidden-gap design's R6): when the chat's history is behind the
// send, its Cloud id would stand above messages not stored yet, beside the ones shown (an open view holds such a message
// back, so the message would vanish). The sending copy then keeps its local id, delivered, and takes the Cloud id once
// the messages before it are stored (`applyDeferredCloudIds`). Every site that gives a sending copy its Cloud id in place
// (here and `ApplyUpdateMessage.swift`'s two) names the store to Postbox after `updateMessage`
// (`Transaction.storeSentMessageInPlace`, the history model's `sentInPlace`): no hole when the answer carried a pts, R2
// below it when not, the derived anchor raised over it; nothing when the Cloud id was stored already (the copy merged).

/// The pts before the send's update for `cloudId` in its answer (the channel's for a channel, the account's otherwise),
/// or nil when the answer carries none.
func sentMessagePtsBefore(_ result: Api.Updates, cloudId: MessageId.Id) -> Int32? {
    if case let .updateShortSentMessage(data) = result {
        return data.pts - data.ptsCount
    }
    for update in result.allUpdates {
        switch update {
        case let .updateNewChannelMessage(data):
            if data.message.id()?.id == cloudId {
                return data.pts - data.ptsCount
            }
        case let .updateNewMessage(data):
            if data.message.id()?.id == cloudId {
                return data.pts - data.ptsCount
            }
        default:
            break
        }
    }
    return nil
}

/// Whether a sent message may take its Cloud id now: the chat already stores the id (the difference brought it: the
/// copy merges into it), or its state has reached `ptsBefore` (every update before the send's: whatever lies between
/// the chat's history and the message is stored) and no id from just above the newest Cloud message stored below the id
/// up to the id lies in a hole (stored there, the message would be held back from an open view). A newer message stored
/// is no reason by itself: stored out of order, it has R2's hole below it, over the id.
func sentMessageCloudIdIsInPlace(transaction: Transaction, peerId: PeerId, cloudId: MessageId.Id, ptsBefore: Int32?) -> Bool {
    if transaction.messageExists(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: cloudId)) {
        return true
    }
    if let ptsBefore {
        let statePts: Int32?
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            statePts = (transaction.getPeerChatState(peerId) as? ChannelState)?.pts
        } else {
            statePts = (transaction.getState() as? AuthorizedAccountState)?.state?.pts
        }
        if let statePts, statePts < ptsBefore {
            return false
        }
    }
    let below: MessageId.Id
    if cloudId > 1 {
        below = transaction.messageIdsInRange(peerId: peerId, namespace: Namespaces.Message.Cloud, range: 1 ... (cloudId - 1), limit: 1, fromUpperBound: true).first?.id ?? 0
    } else {
        below = 0
    }
    if transaction.getHoles(peerId: peerId, namespace: Namespaces.Message.Cloud).intersects(integersIn: Int(below) + 1 ... Int(cloudId)) {
        return false
    }
    return true
}

/// The id the server knows `messageId` by: a sending copy kept for its Cloud id is the server's message by that id, so a
/// reply to it, or its deletion for everyone, names that one; any other message its own id.
func sentMessageReferenceId(transaction: Transaction, messageId: MessageId) -> MessageId {
    guard messageId.namespace == Namespaces.Message.Local, let message = transaction.getMessage(messageId), let attribute = message.attributes.first(where: { $0 is DeferredCloudIdMessageAttribute }) as? DeferredCloudIdMessageAttribute else {
        return messageId
    }
    return MessageId(peerId: messageId.peerId, namespace: Namespaces.Message.Cloud, id: attribute.id)
}

/// Gives every sending copy kept for its Cloud id the id once its gap has filled, lowest id first (an album in order):
/// at the end of every replay and of every history fill. A chat that stores the id already (the difference brought the
/// message) has the copy merged into it, as a send answered after its message arrived is.
func applyDeferredCloudIds(transaction: Transaction) {
    var kept: [(MessageId, DeferredCloudIdMessageAttribute)] = []
    for id in transaction.getMessageIdsWithLocalTag(.DeferredCloudId) {
        guard let message = transaction.getMessage(id), let attribute = message.attributes.first(where: { $0 is DeferredCloudIdMessageAttribute }) as? DeferredCloudIdMessageAttribute else {
            continue
        }
        kept.append((id, attribute))
    }
    kept.sort(by: { $0.1.id < $1.1.id })
    for (id, attribute) in kept {
        guard sentMessageCloudIdIsInPlace(transaction: transaction, peerId: id.peerId, cloudId: attribute.id, ptsBefore: attribute.pts) else {
            continue
        }
        let cloudId = MessageId(peerId: id.peerId, namespace: Namespaces.Message.Cloud, id: attribute.id)
        let cloudIdStored = transaction.messageExists(id: cloudId)
        transaction.updateMessage(id, update: { current in
            var localTags = current.localTags
            localTags.remove(.DeferredCloudId)
            return .update(StoreMessage(id: MessageId(peerId: current.id.peerId, namespace: Namespaces.Message.Cloud, id: attribute.id), customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: StoreMessageFlags(current.flags), tags: current.tags, globalTags: current.globalTags, localTags: localTags, forwardInfo: current.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: current.author?.id, text: current.text, attributes: current.attributes.filter { !($0 is DeferredCloudIdMessageAttribute) }, media: current.media))
        })
        // The id taken in place (P2), unless the copy merged into the message the difference brought.
        if !cloudIdStored {
            transaction.storeSentMessageInPlace(cloudId, sequenced: attribute.pts != nil)
        }
    }
}
