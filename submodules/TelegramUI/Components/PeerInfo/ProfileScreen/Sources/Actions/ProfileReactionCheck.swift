import Foundation
import TelegramCore

/// Today's `canDeleteReaction` (report I §5): the account may delete all messages in the message's channel, and the user
/// is among the message's reactions' recent or top peers. Read through `EngineMessage` (`enginePeers`, `attributes`);
/// no engine accessor for the reactions exists, so the reactions attribute is found among the message's attributes.
func profileCanDeleteReaction(message: EngineMessage, authorId: EnginePeer.Id) -> Bool {
    guard case let .channel(channel)? = message.enginePeers[message.id.peerId], channel.hasPermission(.deleteAllMessages) else {
        return false
    }
    for attribute in message.attributes {
        guard let attribute = attribute as? ReactionsMessageAttribute else {
            continue
        }
        if attribute.recentPeers.contains(where: { $0.peerId == authorId }) || attribute.topPeers.contains(where: { $0.peerId == authorId }) {
            return true
        }
    }
    return false
}
