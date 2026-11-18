import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit

func _internal_topPeerActiveLiveLocationMessages(viewTracker: AccountViewTracker, accountPeerId: PeerId, peerId: PeerId) -> Signal<(Peer?, [Message]), NoError> {
    return viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 50, fixedCombinedReadStates: nil, tag: .tag(.liveLocation), orderStatistics: [], additionalData: [.peer(accountPeerId)])
    |> map { (view, _, _) -> (Peer?, [Message]) in
        var accountPeer: Peer?
        for entry in view.additionalData {
            if case let .peer(_, peer) = entry {
                accountPeer = peer
                break
            }
        }
        
        let timestamp = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
        var result: [Message] = []
        for entry in view.entries {
            for media in entry.message.media {
                if let location = media as? TelegramMediaMap, let liveBroadcastingTimeout = location.liveBroadcastingTimeout {
                    if liveBroadcastingTimeout == liveLocationIndefinitePeriod || entry.message.timestamp + liveBroadcastingTimeout > timestamp {
                        result.append(entry.message)
                    }
                } else {
                    assertionFailure()
                }
            }
        }
        // Every emission, for every subscriber: the tracker's throttle keeps it to one request per message per interval.
        let revalidatedIds = liveLocationMessageIdsToRevalidate(result, accountPeerId: accountPeerId, timestamp: timestamp)
        if !revalidatedIds.isEmpty {
            viewTracker.refreshLiveLocationsForMessageIds(messageIds: Set(revalidatedIds))
        }
        return (accountPeer, result)
    }
}

/// How long another person's live location must have gone without an update before a chat that shows it asks the
/// server for it again (`AccountViewTracker.refreshLiveLocationsForMessageIds`), and how often it asks.
let liveLocationRevalidationInterval: Int32 = 5 * 60

/// A live location with less time left than this ends by itself soon enough not to be asked for.
let liveLocationRevalidationMinimumRemaining: Int32 = 15 * 60

/// The messages among a chat's active live locations (`_internal_topPeerActiveLiveLocationMessages`) to fetch again,
/// so that a stop this client missed is applied. A live location ends early only by its sender's stop, an edit that
/// rewrites its period to end then; a client that missed that edit (a too-long difference keeps the stored messages
/// below a chat's top and drops the edits of its gap) keeps showing an indefinite one forever, and a long one for the
/// rest of its period. These are other people's cloud live locations that are indefinite or have more than
/// `liveLocationRevalidationMinimumRemaining` left, and have not been updated for `liveLocationRevalidationInterval`:
/// one whose position keeps arriving is not stopped.
func liveLocationMessageIdsToRevalidate(_ messages: [Message], accountPeerId: PeerId, timestamp: Int32) -> [MessageId] {
    var result: [MessageId] = []
    for message in messages {
        guard message.id.namespace == Namespaces.Message.Cloud else {
            continue
        }
        switch message.id.peerId.namespace {
        case Namespaces.Peer.CloudUser, Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel:
            break
        default:
            continue
        }
        guard message.flags.contains(.Incoming), message.author?.id != accountPeerId else {
            continue
        }
        guard let map = message.media.first(where: { $0 is TelegramMediaMap }) as? TelegramMediaMap, let period = map.liveBroadcastingTimeout else {
            continue
        }
        if period != liveLocationIndefinitePeriod && Int64(message.timestamp) + Int64(period) - Int64(timestamp) <= Int64(liveLocationRevalidationMinimumRemaining) {
            continue
        }
        if liveLocationUpdateTimestamp(EngineMessage(message)) > timestamp - liveLocationRevalidationInterval {
            continue
        }
        result.append(message.id)
    }
    return result
}

/// Fetches `messageIds` (cloud messages of one chat: the caller groups them by chat) and applies the answer as a history fill applies its
/// confirmation (`applyStoredMessageConfirmation`): a message the server still has is stored again from its fresh copy,
/// one it no longer has (`messageEmpty`, or left out) is deleted as a received deletion deletes it. Only messages still
/// stored at the version read before the request are touched, so an edit or a deletion received while it was in flight
/// wins, and nothing that is not stored is added. A failed request changes nothing.
func _internal_refreshLiveLocationMessages(postbox: Postbox, network: Network, accountPeerId: PeerId, messageIds: [MessageId]) -> Signal<Void, NoError> {
    guard let peerId = messageIds.first?.peerId else {
        return .complete()
    }
    return postbox.transaction { transaction -> (Peer, [MessageId: UInt32])? in
        guard let peer = transaction.getPeer(peerId) else {
            Logger.shared.log("LiveLocation", "not refetching \(messageIds): \(peerId) is not stored")
            return nil
        }
        var versions: [MessageId: UInt32] = [:]
        for id in messageIds {
            if let message = transaction.getMessage(id) {
                versions[id] = message.stableVersion
            }
        }
        return (peer, versions)
    }
    |> mapToSignal { peerAndVersions -> Signal<Void, NoError> in
        guard let (peer, versions) = peerAndVersions, !versions.isEmpty else {
            return .complete()
        }
        let requestedIds = versions.keys.sorted()
        let inputMessages = requestedIds.map { Api.InputMessage.inputMessageID(.init(id: $0.id)) }
        let request: Signal<Api.messages.Messages, MTRpcError>
        if peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup {
            request = network.request(Api.functions.messages.getMessages(id: inputMessages))
        } else if peerId.namespace == Namespaces.Peer.CloudChannel, let inputChannel = apiInputChannel(peer) {
            request = network.request(Api.functions.channels.getMessages(channel: inputChannel, id: inputMessages))
        } else {
            Logger.shared.log("LiveLocation", "not refetching \(requestedIds): no input peer")
            return .complete()
        }
        Logger.shared.log("LiveLocation", "refetching \(requestedIds)")
        return request
        |> map(Optional.init)
        |> `catch` { error -> Signal<Api.messages.Messages?, NoError> in
            Logger.shared.log("LiveLocation", "refetching \(requestedIds) failed: \(error.errorCode) \(error.errorDescription ?? "")")
            return .single(nil)
        }
        |> mapToSignal { result -> Signal<Void, NoError> in
            guard let result else {
                return .complete()
            }
            return postbox.transaction { transaction -> Void in
                let knownForumPeerIds: Set<PeerId> = peer.isForumOrMonoForum ? [peerId] : []
                var confirmation = parseStoredMessageConfirmation(transaction: transaction, result, requested: requestedIds, accountPeerId: accountPeerId, knownForumPeerIds: knownForumPeerIds)
                // A channel's posts carry the pts they were fetched at, as a channel's history fill stamps them.
                if case let .channelMessages(channelMessagesData) = result {
                    confirmation.existing = confirmation.existing.map { message in
                        var attributes = message.attributes
                        attributes.append(ChannelMessageStateVersionAttribute(pts: channelMessagesData.pts))
                        return message.withUpdatedAttributes(attributes)
                    }
                }
                applyStoredMessageConfirmation(transaction: transaction, accountPeerId: accountPeerId, mediaBox: postbox.mediaBox, confirmation: confirmation, versions: versions)
            }
        }
    }
}

/// When a live location message last reported a position: every update edits the message, so its edit date,
/// else the date it was sent.
public func liveLocationUpdateTimestamp(_ message: EngineMessage) -> Int32 {
    for attribute in message.attributes {
        if let attribute = attribute as? EditedMessageAttribute {
            return attribute.date
        }
    }
    return message.timestamp
}

/// Keeps only the newest live location of each author, in the order given. An indefinite live location
/// never expires, so one shared from a phone its owner no longer uses stays active beside the one from
/// the new phone; the newest is the one updated last, ties going to the later message. Only users are
/// grouped: messages posted as a chat (a channel, an anonymous admin) or without an author are all kept, as
/// they may come from different people.
public func newestLiveLocationPerAuthor(_ messages: [EngineMessage]) -> [EngineMessage] {
    func userAuthorId(_ message: EngineMessage) -> EnginePeer.Id? {
        if case let .user(user) = message.author {
            return user.id
        }
        return nil
    }
    
    var newestByAuthor: [EnginePeer.Id: EngineMessage] = [:]
    for message in messages {
        guard let authorId = userAuthorId(message) else {
            continue
        }
        if let current = newestByAuthor[authorId] {
            let currentKey = (liveLocationUpdateTimestamp(current), current.index)
            let messageKey = (liveLocationUpdateTimestamp(message), message.index)
            if messageKey > currentKey {
                newestByAuthor[authorId] = message
            }
        } else {
            newestByAuthor[authorId] = message
        }
    }
    return messages.filter { message in
        guard let authorId = userAuthorId(message) else {
            return true
        }
        return newestByAuthor[authorId]?.id == message.id
    }
}
