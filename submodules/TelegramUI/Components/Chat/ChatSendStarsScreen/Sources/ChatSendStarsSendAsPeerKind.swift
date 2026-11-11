import Foundation
import TelegramCore

/// What the "send as" menu of a star reaction calls a peer the account can react as: a channel peer is a broadcast
/// channel or a group (a megagroup, a channel's discussion group included), told apart by its info.
enum ChatSendStarsSendAsPeerKind: Equatable {
    case personal
    case channel
    case group
    case bot
}

func chatSendStarsSendAsPeerKind(_ peer: EnginePeer, accountPeerId: EnginePeer.Id) -> ChatSendStarsSendAsPeerKind {
    if peer.id == accountPeerId {
        return .personal
    } else if case let .channel(channel) = peer {
        if case .broadcast = channel.info {
            return .channel
        } else {
            return .group
        }
    } else if case .legacyGroup = peer {
        return .group
    } else {
        return .bot
    }
}
