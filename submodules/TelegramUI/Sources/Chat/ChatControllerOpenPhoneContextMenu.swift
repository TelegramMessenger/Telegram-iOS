import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import AsyncDisplayKit
import Display
import TelegramNotices
import ContextUI
import AccountContext
import ChatMessageItemView
import ChatMessageItemCommon
import AvatarNode
import UndoUI
import MessageUI
import PeerInfoUI
import ChatControllerInteraction

extension ChatControllerImpl: MFMessageComposeViewControllerDelegate {
    func openPhoneContextMenu(number: String, params: ChatControllerInteraction.LongTapParams) -> Void {
        guard let message = params.message, let contentNode = params.contentNode else {
            return
        }
        
        guard let messages = self.chatDisplayNode.historyNode.messageGroupInCurrentHistoryView(message.id) else {
            return
        }
        
        var updatedMessages = messages
        for i in 0 ..< updatedMessages.count {
            if updatedMessages[i].id == message.id {
                let message = updatedMessages.remove(at: i)
                updatedMessages.insert(message, at: 0)
                break
            }
        }
        
        let recognizer: TapLongTapOrDoubleTapGestureRecognizer? = params.gesture
        let gesture: ContextGesture? = nil
        
        let source: ContextContentSource = .extracted(ChatMessageLinkContextExtractedContentSource(chatNode: self.chatDisplayNode, contentNode: contentNode))
        
        params.progress?.set(.single(true))
        
        let _ = (self.context.engine.peers.resolvePeerByPhone(phone: number)
        |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self else {
                return
            }
            params.progress?.set(.single(false))
            
            let items = chatPhoneContextMenuItems(host: self.entityContextMenuHost(), number: number, peer: peer)
            
            self.canReadHistory.set(false)
            
            let controller = makeContextController(presentationData: self.presentationData, source: source, items: .single(ContextController.Items(content: .list(items))), recognizer: recognizer, gesture: gesture, disableScreenshots: false)
            controller.dismissed = { [weak self] in
                self?.canReadHistory.set(true)
            }
            
            self.window?.presentInGlobalOverlay(controller)
        })
    }
    
    /// The chat as the host of its mention, hashtag and phone number menus (`ChatEntityContextMenus.swift`).
    func entityContextMenuHost() -> ChatEntityContextMenuHost {
        return ChatEntityContextMenuHost(
            context: self.context,
            presentationData: self.presentationData,
            openPeer: { [weak self] peer, navigation in
                self?.openPeer(peer: peer, navigation: navigation, fromMessage: nil)
            },
            callPeer: { [weak self] peerId, isVideo in
                self?.controllerInteraction?.callPeer(peerId, isVideo)
            },
            openUrl: { [weak self] url in
                self?.openUrl(url, concealed: false)
            },
            openHashtag: { [weak self] hashtag in
                self?.controllerInteraction?.openHashtag(nil, hashtag)
            },
            inviteToTelegram: { [weak self] numbers in
                self?.inviteToTelegram(numbers: numbers)
            },
            present: { [weak self] c, presentationContext in
                self?.present(c, in: presentationContext)
            },
            parentController: { [weak self] in
                return self
            },
            push: { [weak self] c in
                self?.push(c)
            }
        )
    }
    
    private func inviteToTelegram(numbers: [String]) {
        if MFMessageComposeViewController.canSendText() {
            let composer = MFMessageComposeViewController()
            composer.messageComposeDelegate = self
            composer.recipients = Array(Set(numbers))
            let url = self.presentationData.strings.InviteText_URL
            let body = self.presentationData.strings.InviteText_SingleContact(url).string
            composer.body = body
            self.messageComposeController = composer
            if let window = self.view.window {
                window.rootViewController?.present(composer, animated: true)
            }
        }
    }
    
    @objc public func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
        self.messageComposeController = nil
        
        controller.dismiss(animated: true, completion: nil)
    }
}

final class ChatMessageLinkContextExtractedContentSource: ContextExtractedContentSource {
    let keepInPlace: Bool = false
    let ignoreContentTouches: Bool = true
    let blurBackground: Bool = true
    let adjustContentHorizontally = true
    
    /// The window area the content shows in, nil once its screen is gone.
    private let contentAreaInScreenSpace: () -> CGRect?
    private let contentNode: ContextExtractedContentContainingNode
    
    var shouldBeDismissed: Signal<Bool, NoError> {
        return .single(false)
    }
    
    convenience init(chatNode: ChatControllerNode, contentNode: ContextExtractedContentContainingNode) {
        self.init(contentNode: contentNode, contentAreaInScreenSpace: { [weak chatNode] in
            guard let chatNode else {
                return nil
            }
            return chatNode.convert(chatNode.frameForVisibleArea(), to: nil)
        })
    }
    
    /// A link lifted out of a bubble outside a chat (a feed row's: `openChatMessageFeedLongTap`).
    init(contentNode: ContextExtractedContentContainingNode, contentAreaInScreenSpace: @escaping () -> CGRect?) {
        self.contentNode = contentNode
        self.contentAreaInScreenSpace = contentAreaInScreenSpace
    }
    
    func takeView() -> ContextControllerTakeViewInfo? {
        guard let contentAreaInScreenSpace = self.contentAreaInScreenSpace() else {
            return nil
        }
        
        let transition = ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut)
        transition.updateAlpha(node: self.contentNode.contentNode, alpha: 1.0)
        
        return ContextControllerTakeViewInfo(containingItem: .node(self.contentNode), contentAreaInScreenSpace: contentAreaInScreenSpace)
    }
    
    func putBack() -> ContextControllerPutBackViewInfo? {
        guard let contentAreaInScreenSpace = self.contentAreaInScreenSpace() else {
            return nil
        }
        
        let transition = ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut)
        transition.updateAlpha(node: self.contentNode.contentNode, alpha: 0.0, completion: { _ in
            self.contentNode.removeFromSupernode()
        })
        
        return ContextControllerPutBackViewInfo(contentAreaInScreenSpace: contentAreaInScreenSpace)
    }
}
