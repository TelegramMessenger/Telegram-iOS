import Foundation
import TelegramCore
import TelegramPresentationData

/// Chats always shown in the bubble-free mode, whatever Appearance ▸ Bubble Mode says: the bot 8597026276.
private let chatsForcedIntoBubbleFreeMode: Set<EnginePeer.Id> = [
    EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(8597026276))
]

/// Whether the chat with `peerId` is shown in the bubble-free mode even with Bubble Mode on.
func chatForcesBubbleFreeMode(peerId: EnginePeer.Id?) -> Bool {
    guard let peerId else {
        return false
    }
    return chatsForcedIntoBubbleFreeMode.contains(peerId)
}

/// `presentationData` (Bubble Mode on) as the bubble-free mode shows a chat: in `theme`, with bubble-free corners, on the
/// plain page.
func bubbleFreeModePresentationData(_ presentationData: PresentationData, theme: PresentationTheme) -> PresentationData {
    var corners = presentationData.chatBubbleCorners
    corners.bubbleMode = false
    return presentationData.withUpdated(theme: theme).withChatBubbleCorners(corners).withUpdated(chatWallpaper: bubblelessChatWallpaper(theme: theme))
}
