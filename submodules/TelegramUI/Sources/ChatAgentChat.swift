import Foundation
import TelegramCore
import TelegramPresentationData
import AccountContext

/// Whether the chat with `peerId` is an agent's: one of the server's `agent_bot_ids` (`isAgentBotPeer`), or the bot this
/// build hardcodes (`chatForcesBubbleFreeMode`). Sending a message there dismisses the keyboard and pins the message to
/// the top of the screen at once, for the answer to stream into below it.
///
/// Reads the app configuration: call it once per chat, never per message or layout pass.
func chatIsAgentChat(appConfiguration: AppConfiguration, peerId: EnginePeer.Id?) -> Bool {
    guard let peerId else {
        return false
    }
    return chatForcesBubbleFreeMode(peerId: peerId) || isAgentBotPeer(appConfiguration: appConfiguration, peerId: peerId)
}
