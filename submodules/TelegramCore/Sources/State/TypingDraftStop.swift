import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

/// How long after a draft ends with its author's message an update of it still counts as late: update dates are whole
/// server seconds, so an update sent just before the message can be dated a second later. A bot reusing the id for its
/// next reply loses at most this long of that reply's drafts.
let liveTypingDraftMessageEndSlack: Int32 = 2

/// The same after a stop: the bot streams on until the stop reaches it, so its updates on their way are dated up to a few
/// seconds later.
let liveTypingDraftStopSlack: Int32 = 5

// Applies a stop to the live draft at `peerAndThreadId`. Shared by the incoming
// sendMessageStopDraftAction update and by the local Stop button, which cannot wait for a
// server echo: the initiating session does not receive one.
//
// A non-matching randomId is ignored — it refers to a draft that has already been replaced. `stoppedAt` is the server
// time of the stop (server seconds).
func applyTypingDraftStop(transaction: Transaction, peerAndThreadId: PeerAndThreadId, randomId: Int64, stoppedAt: Int32) {
    guard let current = transaction.getCurrentTypingDraft(location: peerAndThreadId), current.id == randomId else {
        return
    }
    let keepOnStop = typingDraftKeepOnStop(current.attributes)

    // A draft in a thread is stored under both its own key and the peer-wide one, the way
    // AddPeerLiveTypingDraftUpdate writes it. Stopping only one would leave a live copy.
    var locations = Set<PeerAndThreadId>()
    locations.insert(peerAndThreadId)
    if peerAndThreadId.threadId != nil {
        locations.insert(PeerAndThreadId(peerId: peerAndThreadId.peerId, threadId: nil))
    }

    for location in locations {
        transaction.markTypingDraftFinished(location: location, id: randomId, timestamp: stoppedAt + liveTypingDraftStopSlack)
    }
    transaction.combineTypingDrafts(locations: locations, update: { _, current in
        guard let current, current.id == randomId else {
            return current
        }
        if !keepOnStop {
            return nil
        }
        // Same random_id, so combineTypingDrafts keeps the stableId and only bumps the
        // version: the bubble stays put and nothing re-animates.
        return stoppedTypingDraft(current)
    })
}

/// The local Stop button's request is done: the bot has heard of the stop by now or never will (a failed stop is kept,
/// as when it was pressed). Over a slow link it went on streaming until then, so its updates up to now are late, and
/// one that came meanwhile and brought the draft back is stopped again. A bot reusing the id for a new reply already
/// streaming at this moment loses it up to here.
func applyConfirmedTypingDraftStop(transaction: Transaction, peerAndThreadId: PeerAndThreadId, randomId: Int64, stoppedAt: Int32) {
    var locations = [peerAndThreadId]
    if peerAndThreadId.threadId != nil {
        locations.append(PeerAndThreadId(peerId: peerAndThreadId.peerId, threadId: nil))
    }
    for location in locations {
        transaction.markTypingDraftFinished(location: location, id: randomId, timestamp: stoppedAt + liveTypingDraftStopSlack)
    }
    // A keep-on-stop draft that is still the stopped one needs nothing: rewriting it would only update its bubble.
    if let current = transaction.getCurrentTypingDraft(location: peerAndThreadId), current.id == randomId, !current.isStopped {
        applyTypingDraftStop(transaction: transaction, peerAndThreadId: peerAndThreadId, randomId: randomId, stoppedAt: stoppedAt)
    }
}

func typingDraftKeepOnStop(_ attributes: [MessageAttribute]) -> Bool {
    for attribute in attributes {
        if let attribute = attribute as? TypingDraftMessageAttribute {
            return attribute.keepOnStop
        }
    }
    return false
}

// Rewrites a draft tuple as stopped: the Stop button goes away (canStop), it stops gating
// outgoing messages and stops expiring (isStopped).
func stoppedTypingDraft(_ value: (id: Int64, namespace: MessageId.Namespace, threadId: Int64?, authorId: PeerId, timestamp: Int32, text: String, attributes: [MessageAttribute], isStopped: Bool)) -> (id: Int64, namespace: MessageId.Namespace, threadId: Int64?, authorId: PeerId, timestamp: Int32, text: String, attributes: [MessageAttribute], isStopped: Bool) {
    var attributes: [MessageAttribute] = []
    for attribute in value.attributes {
        if let attribute = attribute as? TypingDraftMessageAttribute {
            attributes.append(TypingDraftMessageAttribute(randomId: attribute.randomId, canStop: false, keepOnStop: attribute.keepOnStop, isStopped: true, blockGroups: attribute.blockGroups))
        } else {
            attributes.append(attribute)
        }
    }
    return (value.id, value.namespace, value.threadId, value.authorId, value.timestamp, value.text, attributes, true)
}

func _internal_stopIncomingTypingDraft(postbox: Postbox, network: Network, peerId: PeerId, threadId: Int64?) -> Signal<Never, NoError> {
    return postbox.transaction { transaction -> (Api.InputPeer, Int64)? in
        let peerAndThreadId = PeerAndThreadId(peerId: peerId, threadId: threadId)
        guard let current = transaction.getCurrentTypingDraft(location: peerAndThreadId) else {
            return nil
        }
        var canStop = false
        for attribute in current.attributes {
            if let attribute = attribute as? TypingDraftMessageAttribute {
                canStop = attribute.canStop
                break
            }
        }
        guard canStop else {
            return nil
        }
        guard let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer) else {
            return nil
        }

        // Optimistic: the server does not echo this update back to the initiating session,
        // so the local store is the only thing that can hide the button and the draft. No
        // revert on failure — the draft is ephemeral, and resurrecting content the user
        // just dismissed is worse than a stop the server never heard about.
        // By the server's clock, which dates the updates still on their way.
        applyTypingDraftStop(transaction: transaction, peerAndThreadId: peerAndThreadId, randomId: current.id, stoppedAt: Int32(network.globalTime))

        return (inputPeer, current.id)
    }
    |> mapToSignal { result -> Signal<Never, NoError> in
        guard let (inputPeer, randomId) = result else {
            return .complete()
        }
        var flags: Int32 = 0
        let topMessageId = threadId.flatMap { Int32(clamping: $0) }
        if topMessageId != nil {
            flags |= 1 << 0
        }
        return network.request(Api.functions.messages.setTyping(flags: flags, peer: inputPeer, topMsgId: topMessageId, action: .sendMessageStopDraftAction(.init(randomId: randomId))))
        |> `catch` { _ -> Signal<Api.Bool, NoError> in
            return .single(.boolFalse)
        }
        |> ignoreValues
        |> then(postbox.transaction { transaction -> Void in
            applyConfirmedTypingDraftStop(transaction: transaction, peerAndThreadId: PeerAndThreadId(peerId: peerId, threadId: threadId), randomId: randomId, stoppedAt: Int32(network.globalTime))
        }
        |> ignoreValues)
    }
}
