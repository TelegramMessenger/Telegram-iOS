import Foundation
import Postbox
import SwiftSignalKit
import NetworkPrimitives
internal import TelegramApi

/// Fills a hole of the key (`fillMessageCounterHole(postbox:network:accountPeerId:key:limit:)`), for the UI's jump to
/// the next unseen.
func _internal_fillMessageCounterHole(account: Account, key: MessageCounterKey) -> Signal<Never, NoError> {
    return fillMessageCounterHole(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, key: key)
}

/// Fills one hole of a counter key (the spec's "Jump to the next unseen"): its lowest hole (the next unseen is the lowest
/// member), from its bottom; one `getUnreadMentions` / `getUnreadReactions` / `getUnreadPollVotes` page of the hole's
/// oldest (`add_offset` −limit, `max_id` its top + 1, `min_id` its bottom − 1, the thread's topic or saved peer), its
/// messages stored as a history fill's are (a forum's unknown topics, reply targets and stories resolved first,
/// `withResolvedAssociatedMessages`), and its ids the key's members over what it covers: the whole hole when the page is
/// shorter than `limit`, else from the hole's bottom up to its highest id of the key, nothing when it lists none in the
/// hole (`fillMessageCounterPage`). The page's count is the key's, confirmed, unless a local read is pending; a
/// page that raced a change of the key is asked again, after `messageCounterRaceBackoff` of the pages that raced in a row
/// (`races`). Transient errors are asked again; a definite error ends the fill.
func fillMessageCounterHole(postbox: Postbox, network: Network, accountPeerId: PeerId, key: MessageCounterKey, limit: Int32 = 100, races: Int = 0) -> Signal<Never, NoError> {
    return requestMessageCounterFill(postbox: postbox, network: network, key: key, hole: nil, limit: limit, mode: .retrying)
    |> mapToSignal { request -> Signal<Never, NoError> in
        guard case let .answered(answer) = request else {
            return .complete()
        }
        return writeMessageCounterFill(postbox: postbox, network: network, accountPeerId: accountPeerId, answer: answer)
        |> mapToSignal { raced -> Signal<Never, NoError> in
            if raced {
                return fillMessageCounterHole(postbox: postbox, network: network, accountPeerId: accountPeerId, key: key, limit: limit, races: races + 1)
                |> delay(messageCounterRaceBackoff(races: races + 1), queue: Queue.concurrentDefaultQueue())
            }
            return .complete()
        }
    }
}

/// How long a counter key's fill waits after `races` of its pages raced a change of the key in a row, on both paths: 200 ms
/// a race, at most 5 s, so a key whose membership keeps changing (a busy chat's mentions) asks no faster than that.
func messageCounterRaceBackoff(races: Int) -> Double {
    return min(0.2 * Double(max(0, races)), 5.0)
}

/// A page's members written over `range`: each id the page lists, except one whose stored message is not a member any
/// more (a read here the server has not got yet, a message deleted meanwhile and not stored again); the rest of the range
/// holds no member. `count`, if given, is the key's server count.
func fillMessageCounterPage(transaction: Transaction, key: MessageCounterKey, range: ClosedRange<MessageId.Id>, pageIds: [MessageId.Id], count: Int32?) {
    var memberIds: [MessageId.Id] = []
    for id in pageIds where range.contains(id) {
        let messageId = MessageId(peerId: key.peerId, namespace: Namespaces.Message.Cloud, id: id)
        guard let message = transaction.getMessage(messageId) else {
            continue
        }
        // A read of it here the server has not acknowledged: the page, sent before, would count it again (plan 5).
        if transaction.getPendingMessageAction(type: key.kind == .mention ? .consumeUnseenPersonalMessage : .readReactionOrPollVote, id: messageId) != nil {
            continue
        }
        if messageCounterKinds(id: messageId, attributes: message.attributes, media: message.media).contains(key.kind) {
            memberIds.append(id)
        }
    }
    transaction.fillMessageCounterHole(key, range: range, memberIds: memberIds, count: count)
}
