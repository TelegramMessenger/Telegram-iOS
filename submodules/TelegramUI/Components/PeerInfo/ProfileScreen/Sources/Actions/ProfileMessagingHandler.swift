import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import TranslateUI
import ProfileModel

/// Opening the chat: Message, Search in the chat, Change Wallpaper, Translate (report I §1, §3; today's
/// `performButtonAction(.message)`, `openChatWithMessageSearch`, `openChatForThemeChange`, the Translate item and
/// `openChatForTranslation`).
final class ProfileMessagingHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .openCommunity:
            self.openCommunity()
        case .openPersonalChannel:
            self.openPersonalChannel()
        case .openChat:
            self.openChat(changeColors: false)
        case .searchInChat:
            self.openChatWithMessageSearch()
        case .changeWallpaper:
            self.openChat(changeColors: true)
        case .translateChat:
            self.translateChat()
        default:
            return false
        }
        return true
    }

    /// The user's chat (a secret chat's Message opens the user's cloud chat, as today).
    private func openChat(changeColors: Bool) {
        let environment = self.environment
        guard let peer = environment.userPeer, let navigationController = environment.navigationController else {
            return
        }
        environment.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: environment.context, chatLocation: .peer(peer), keepStack: .default, changeColors: changeColors))
    }

    /// The screen's own chat, with its search open (a secret chat searches the secret chat).
    private func openChatWithMessageSearch() {
        let environment = self.environment
        guard let navigationController = environment.navigationController else {
            return
        }
        // A topic's: back to the topic's chat in the stack, searching it (slice 5d).
        if let thread = environment.thread, let current = navigationController.viewControllers.first(where: { controller in
            if let controller = controller as? ChatController, case let .replyThread(message) = controller.chatLocation, message.peerId == thread.peerId, message.threadId == thread.threadId {
                return true
            }
            return false
        }) as? ChatController {
            var viewControllers = navigationController.viewControllers
            if let index = viewControllers.firstIndex(of: current) {
                viewControllers.removeSubrange(index + 1 ..< viewControllers.count)
            }
            navigationController.setViewControllers(viewControllers, animated: true)
            current.activateSearch(domain: .everything, query: "")
            return
        }
        guard let peer = environment.data?.chatPeer else {
            return
        }
        environment.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: environment.context, chatLocation: .peer(peer), keepStack: .default, activateMessageSearch: (.everything, "")))
    }

    /// Turns the chat's translation on, shows its messages' translation again, then opens the chat (today's Translate
    /// item: the toggles use the screen's chat id, the opened chat is the user's).
    private func translateChat() {
        let environment = self.environment
        let chatPeerId = environment.chatPeerId
        let _ = updateChatTranslationStateInteractively(engine: environment.context.engine, peerId: chatPeerId, threadId: nil, { current in
            return current?.withIsEnabled(true)
        }).startStandalone()
        Queue.mainQueue().after(0.2, { [weak self] in
            let _ = (environment.context.engine.messages.togglePeerMessagesTranslationHidden(peerId: chatPeerId, hidden: false)
            |> deliverOnMainQueue).startStandalone(completed: {
                self?.openChat(changeColors: false)
            })
        })
    }

    /// The personal channel card: the channel's chat, the profile kept below it (today's `openChat`, `keepStack: .always`).
    private func openPersonalChannel() {
        let environment = self.environment
        let context = environment.context
        guard let peer = environment.data?.personalChannel?.peer.peer, let navigationController = environment.navigationController else {
            return
        }
        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .always))
    }

    /// The community card: the community's sheet (today's `makeCommunityViewScreen(.sheet)`).
    private func openCommunity() {
        let environment = self.environment
        guard let community = environment.data?.linkedCommunityData else {
            return
        }
        environment.push(environment.context.sharedContext.makeCommunityViewScreen(context: environment.context, communityId: community.peer.id, mode: .sheet))
    }
}
