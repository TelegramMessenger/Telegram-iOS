import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import ChatListUI
import ForumCreateTopicScreen

// The empty list's actions, copied from `ChatListControllerImpl` (`emptyListAction` CLC:1685-1712,
// `dismissSelfIfCompletedPresentation` CLC:1675-1683) and `ChatListControllerNode` (CLCN:1347-1378).
extension ChatListV2Screen {
    /// The empty list's button: a folder is edited, a forum gets a new topic, the chats a new message.
    func emptyListAction(filter: ChatListFilter?) {
        guard let navigationController = self.navigationController as? NavigationController else {
            return
        }
        if let filter {
            self.push(chatListFilterPresetController(context: self.context, currentPreset: filter, updated: { _ in }))
        } else if case let .forum(peerId) = self.effectiveLocation {
            let context = self.context
            let controller = ForumCreateTopicScreen(context: context, peerId: peerId, mode: .create)
            controller.navigationPresentation = .modal
            controller.completion = { [weak controller] title, fileId, iconColor, _ in
                controller?.isInProgress = true
                let _ = (context.engine.peers.createForumChannelTopic(id: peerId, title: title, iconColor: iconColor, iconFileId: fileId)
                |> deliverOnMainQueue).startStandalone(next: { topicId in
                    let _ = context.sharedContext.navigateToForumThread(context: context, peerId: peerId, threadId: topicId, messageId: nil, navigationController: navigationController, activateInput: .text, scrollToEndIfExists: false, keepStack: .never, animated: true).startStandalone()
                }, error: { _ in
                    controller?.isInProgress = false
                })
            }
            self.push(controller)
        } else {
            self.composePressed()
        }
    }

    /// An empty forum's secondary button opens the forum as a chat.
    func secondaryEmptyAction() {
        // The inline forum's empty list has no secondary action (CLCN:2539).
        guard self.inlineData == nil, case let .forum(peerId) = self.location else {
            return
        }
        let chatController = self.context.sharedContext.makeChatController(context: self.context, chatLocation: .peer(id: peerId), subject: nil, botStart: nil, mode: .standard(.default), params: nil)
        (self.navigationController as? NavigationController)?.replaceController(self, with: chatController, animated: false)
    }

    func openArchiveSettings() {
        self.push(self.context.sharedContext.makeArchiveSettingsController(context: self.context))
    }

    /// A list that became empty: the archive closes once it has appeared (`dismissSelfIfCompletedPresentation`).
    func listBecameEmpty() {
        guard case .chatList(.archive) = self.location, self.hasAppeared, let navigationController = self.navigationController as? NavigationController else {
            return
        }
        navigationController.filterController(self, animated: true)
    }
}
