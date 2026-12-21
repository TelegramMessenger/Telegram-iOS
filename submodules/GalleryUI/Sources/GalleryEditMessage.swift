import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import AppBundle
import ContextUI

extension GalleryItemNode {
    /// The ⋯ menu's Edit, offered when the chat's Edit would edit the message there (`canEditMessageFromMediaGallery`):
    /// closes the viewer, opens the message in its chat and starts editing it, as the chat's own Edit does.
    func editMessageMenuItem(context: AccountContext, strings: PresentationStrings, peer: EnginePeer, messageId: EngineMessage.Id, threadId: Int64?) -> ContextMenuItem {
        // A forum's message is edited in its topic: `.peer` opens the forum's topic list, where nothing is edited.
        // Mirrors `forumAwareNavigateLocation` of the chat's own navigation to a message.
        let chatLocation: NavigateToChatControllerParams.Location
        if case let .channel(channel) = peer, channel.isForumOrMonoForum, let threadId {
            chatLocation = .replyThread(ChatReplyThreadMessage(peerId: peer.id, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false))
        } else {
            chatLocation = .peer(peer)
        }
        
        return .action(ContextMenuActionItem(text: strings.Conversation_MessageDialogEdit, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Edit"), color: theme.contextMenu.primaryColor) }, action: { [weak self] _, f in
            if let self, let navigationController = self.baseNavigationController() {
                self.beginCustomDismiss(.simpleAnimation)

                // The edit rides on this navigation's scroll to the message, as Reply's does: it starts when the chat
                // lands on the message and is dropped with the navigation if the chat never gets there.
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: chatLocation, subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false, setupEdit: true)))

                Queue.mainQueue().after(0.3) {
                    self.completeCustomDismiss(false)
                }
            }
            f(.default)
        }))
    }
}
