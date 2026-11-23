import Foundation
import TelegramCore

/// Whether a user's profile header is the one of a chat with the user, which has Search in place of Message
/// (`peerInfoHeaderButtons`' `isOpenedFromChat`). A channel's direct-messages thread with the user
/// (`sharedMediaFromForumTopic`, the `.monoforum` entry) is the channel's chat, not the user's: its header has Message,
/// which opens the user's own chat, as from anywhere else.
public func peerInfoHeaderIsInUserChat(isOpenedFromChat: Bool, sharedMediaFromForumTopic: (EnginePeer.Id, Int64)?) -> Bool {
    return isOpenedFromChat && sharedMediaFromForumTopic == nil
}
