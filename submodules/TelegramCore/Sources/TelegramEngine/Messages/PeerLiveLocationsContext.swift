import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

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
        return (accountPeer, result)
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
