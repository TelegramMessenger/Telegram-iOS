import Foundation
import TelegramCore

/// A paid-reaction leaderboard entry the sheet can draw: `peer` is nil for an anonymous sender.
struct ChatSendStarsShownTopPeer: Equatable {
    let peer: EnginePeer?
    let isMy: Bool
    let count: Int
}

/// The senders the sheet can draw, most Stars first, the account's own entry included and nothing cut: the view merges
/// that entry with the amount being sent and only then cuts the list (`chatSendStarsLeaderboard`), so no sender is lost
/// to a cut made before the merge. An anonymous sender is drawn without its peer, so it needs none. A sender to name whose
/// peer is not stored has no name or avatar to draw: the sheet refetches the message's reactions first
/// (`chatSendStarsMissingTopPeerIds`), which stores the senders' users and chats, and skips one still unknown after that.
func chatSendStarsShownTopPeers(_ topPeers: [ReactionsMessageAttribute.TopPeer], peer: (EnginePeer.Id) -> EnginePeer?) -> [ChatSendStarsShownTopPeer] {
    return chatSendStarsSortedByCount(topPeers.compactMap { topPeer -> ChatSendStarsShownTopPeer? in
        guard let topPeerId = topPeer.peerId, !topPeer.isAnonymous else {
            return ChatSendStarsShownTopPeer(peer: nil, isMy: topPeer.isMy, count: Int(topPeer.count))
        }
        guard let topPeerValue = peer(topPeerId) else {
            return nil
        }
        return ChatSendStarsShownTopPeer(peer: topPeerValue, isMy: topPeer.isMy, count: Int(topPeer.count))
    }, count: \.count)
}

/// The account's own entry, resolved as the other senders are: an anonymous one ("Show me in Top Senders" off) needs no
/// stored peer, whatever peer id it carries. Nil when the account has none, or when the peer it reacted as is unknown.
func chatSendStarsMyTopPeer(_ topPeers: [ReactionsMessageAttribute.TopPeer], peer: (EnginePeer.Id) -> EnginePeer?) -> ChatSendStarsShownTopPeer? {
    guard let topPeer = topPeers.first(where: { $0.isMy }) else {
        return nil
    }
    guard let topPeerId = topPeer.peerId, !topPeer.isAnonymous else {
        return ChatSendStarsShownTopPeer(peer: nil, isMy: true, count: Int(topPeer.count))
    }
    guard let topPeerValue = peer(topPeerId) else {
        return nil
    }
    return ChatSendStarsShownTopPeer(peer: topPeerValue, isMy: true, count: Int(topPeer.count))
}

/// The senders to name whose peer is not stored locally, for which the sheet refetches the message's reactions.
func chatSendStarsMissingTopPeerIds(_ topPeers: [ReactionsMessageAttribute.TopPeer], peer: (EnginePeer.Id) -> EnginePeer?) -> [EnginePeer.Id] {
    return topPeers.compactMap { topPeer -> EnginePeer.Id? in
        guard let topPeerId = topPeer.peerId, !topPeer.isAnonymous, peer(topPeerId) == nil else {
            return nil
        }
        return topPeerId
    }
}

/// The rows the sheet draws: the other senders and the account's own entry `my` (with the amount being sent, if any),
/// most Stars first, cut to `limit`. Every own entry in `entries` is replaced by `my`.
func chatSendStarsLeaderboard<T>(_ entries: [T], my: T?, isMy: (T) -> Bool, count: (T) -> Int, limit: Int) -> [T] {
    var result = entries.filter { !isMy($0) }
    if let my {
        result.append(my)
    }
    return Array(chatSendStarsSortedByCount(result, count: count).prefix(limit))
}

/// Most Stars first; equal counts keep their order (the server's), which `sort` alone does not promise.
private func chatSendStarsSortedByCount<T>(_ entries: [T], count: (T) -> Int) -> [T] {
    return entries.enumerated().sorted(by: { lhs, rhs in
        let lhsCount = count(lhs.element)
        let rhsCount = count(rhs.element)
        if lhsCount != rhsCount {
            return lhsCount > rhsCount
        }
        return lhs.offset < rhs.offset
    }).map(\.element)
}
