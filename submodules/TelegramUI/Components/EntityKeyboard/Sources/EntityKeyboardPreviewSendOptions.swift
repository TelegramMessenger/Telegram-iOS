import Foundation
import TelegramCore

// The send options a sticker's or GIF's preview menu in the chat keyboard offers beside a plain send. `chatPeerId` is
// the peer of the chat the keyboard sends to, a forum topic's or a reply thread's included (`ChatLocation.peerId`), and
// nil where the keyboard does not send to a chat. As in the composer's send menu (`ChatSendMessageContextScreen`),
// scheduling is not offered where messages are paid for, nor in a channel's direct messages.
public struct EntityKeyboardPreviewSendOptions: Equatable {
    public var canSendSilently: Bool
    public var canSchedule: Bool

    public init(chatPeerId: EnginePeer.Id?, accountPeerId: EnginePeer.Id, isMonoforum: Bool, hasPaidMessageStars: Bool) {
        guard let chatPeerId else {
            self.canSendSilently = false
            self.canSchedule = false
            return
        }
        self.canSendSilently = chatPeerId != accountPeerId && chatPeerId.namespace != Namespaces.Peer.SecretChat
        self.canSchedule = !hasPaidMessageStars && !isMonoforum
    }
}
