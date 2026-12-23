import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import AlertComponent
import UndoUI
import PeerSelectionController
import ItemListUI

/// Reports a selection closed without a choice. Each screen of the flow (a picker, a create screen that replaces
/// it) is tracked; once one of them disappears and none is left in a navigation stack, the flow was cancelled.
/// (Not tied to the screens being released: a closed picker can stay allocated.)
private final class RequestedPeerSelectionLifetime {
    var completed = false
    private let cancelled: () -> Void
    private var screens: [() -> ViewController?] = []
    
    init(cancelled: @escaping () -> Void) {
        self.cancelled = cancelled
    }
    
    func track(_ controller: ViewController) {
        self.screens.append({ [weak controller] in
            return controller
        })
        let didDisappear: () -> Void = { [self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self.checkClosed()
            }
        }
        if let controller = controller as? PeerSelectionControllerImpl {
            controller.didDisappear = didDisappear
        } else if let controller = controller as? ContactMultiselectionControllerImpl {
            controller.didDisappear = didDisappear
        } else if let controller = controller as? ItemListController {
            controller.didDisappear = { _ in
                didDisappear()
            }
        }
    }
    
    private func checkClosed() {
        if self.completed {
            return
        }
        for screen in self.screens {
            // A removed controller keeps its (weak) navigation link, so look it up in the stack.
            if let controller = screen(), let navigationController = controller.navigationController as? NavigationController, navigationController.viewControllers.contains(where: { $0 === controller }) {
                return
            }
        }
        self.completed = true
        self.cancelled()
    }
}

/// A bot's "request peer" button: the picker (or multi-user picker), its confirmation and the create-group /
/// create-channel screens. `completion` gets the chosen peers; sending them to the bot is the caller's
/// (a chat's keyboard button by message id, a Mini App's `requestChat` by request id).
/// It is called once: with an empty list when the screens are closed without a choice.
func openRequestedPeerSelectionImpl(context: AccountContext, presentationData: PresentationData, botId: EnginePeer.Id?, botName: String, peerType: ReplyMarkupButtonRequestPeerType, maxQuantity: Int32, push: @escaping (ViewController) -> Void, present: @escaping (ViewController) -> Void, completion completionImpl: @escaping ([EnginePeer.Id]) -> Void) {
    let lifetime = RequestedPeerSelectionLifetime(cancelled: {
        completionImpl([])
    })
    let completion: ([EnginePeer.Id]) -> Void = { peerIds in
        if lifetime.completed {
            return
        }
        lifetime.completed = true
        completionImpl(peerIds)
    }
    
    let presentConfirmation: (String, Bool, @escaping () -> Void) -> Void = { peerName, isChannel, confirmed in
        func boldedMarkdown(_ string: String, ranges: [NSRange]) -> String {
            let markdownText = NSMutableString(string: string)
            for range in ranges.sorted(by: { $0.location > $1.location }) {
                markdownText.insert("**", at: range.location + range.length)
                markdownText.insert("**", at: range.location)
            }
            return markdownText as String
        }
        
        let titleString = presentationData.strings.RequestPeer_SelectionConfirmationTitle(peerName, botName).string
        var textString = ""
        
        if case .user = peerType {
        } else {
            var botAdminRights: TelegramChatAdminRights?
            switch peerType {
            case let .group(group):
                botAdminRights = group.botAdminRights
            case let .channel(channel):
                botAdminRights = channel.botAdminRights
            default:
                break
            }
            if let botAdminRights {
                if botAdminRights.rights.isEmpty {
                    let stringWithRanges = presentationData.strings.RequestPeer_SelectionConfirmationInviteAdminText(botName, peerName)
                    textString = boldedMarkdown(stringWithRanges.string, ranges: stringWithRanges.ranges.prefix(2).map { $0.range })
                } else {
                    let stringWithRanges = presentationData.strings.RequestPeer_SelectionConfirmationInviteWithRightsText(botName, peerName, stringForAdminRights(strings: presentationData.strings, adminRights: botAdminRights, isChannel: isChannel))
                    textString = boldedMarkdown(stringWithRanges.string, ranges: stringWithRanges.ranges.prefix(2).map { $0.range })
                }
            } else if case let .group(group) = peerType, group.botParticipant {
                let stringWithRanges = presentationData.strings.RequestPeer_SelectionConfirmationInviteText(botName, peerName)
                textString = boldedMarkdown(stringWithRanges.string, ranges: stringWithRanges.ranges.prefix(2).map { $0.range })
            }
        }
        
        let controller = AlertScreen(context: context, title: titleString, text: textString, actions: [
            AlertScreen.Action(title: presentationData.strings.Common_Cancel),
            AlertScreen.Action(title: presentationData.strings.RequestPeer_SelectionConfirmationSend, type: .default, action: {
                confirmed()
            })
        ])
        present(controller)
    }
    
    if case let .user(requestUser) = peerType, maxQuantity > 1, requestUser.isBot == nil && requestUser.isPremium == nil {
        var reachedLimitImpl: ((Int32) -> Void)?
        let controller = context.sharedContext.makeContactMultiselectionController(ContactMultiselectionControllerParams(context: context, mode: .requestedUsersSelection(isBot: requestUser.isBot, isPremium: requestUser.isPremium), isPeerEnabled: { peer in
            if case let .user(user) = peer, user.botInfo == nil {
                return true
            } else {
                return false
            }
        }, limit: maxQuantity, reachedLimit: { limit in
            reachedLimitImpl?(limit)
        }))
        controller.navigationPresentation = .modal
        reachedLimitImpl = { [weak controller] limit in
            guard let controller else {
                return
            }
            HapticFeedback().error()
            controller.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: presentationData.strings.RequestPeer_ReachedMaximum(limit), timeout: nil, customUndoText: nil), elevatedLayout: true, position: .bottom, animateInAsReplacement: false, action: { _ in return false }), in: .current)
        }
        
        let _ = (controller.result
        |> deliverOnMainQueue).startStandalone(next: { [weak controller] result in
            guard let controller else {
                return
            }
            var peerIds: [EnginePeer.Id] = []
            if case let .result(peerIdsValue, _) = result {
                peerIds = peerIdsValue.compactMap({ peerId in
                    if case let .peer(peerId) = peerId {
                        return peerId
                    } else {
                        return nil
                    }
                })
            }
            completion(peerIds)
            controller.dismiss()
        })
        
        lifetime.track(controller)
        push(controller)
    } else {
        var createNewGroupImpl: (() -> Void)?
        let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.excludeRecent, .doNotSearchMessages], requestPeerType: [peerType], hasContactSelector: false, createNewGroup: {
            createNewGroupImpl?()
        }, multipleSelection: maxQuantity > 1, multipleSelectionLimit: maxQuantity > 1 ? maxQuantity : nil, hasCreation: true, immediatelyActivateMultipleSelection: maxQuantity > 1))
           
        controller.peerSelected = { [weak controller] peer, _ in
            if case .user = peerType {
                completion([peer.id])
                controller?.dismiss()
            } else {
                var isChannel = false
                if case let .channel(channel) = peer, case .broadcast = channel.info {
                    isChannel = true
                }
                let peerName = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                presentConfirmation(peerName, isChannel, {
                    completion([peer.id])
                    controller?.dismiss()
                })
            }
        }
        controller.multiplePeersSelected = { [weak controller] peers, _, _, _, _, _ in
            let peerIds = peers.map { $0.id }
            completion(peerIds)
            controller?.dismiss()
        }
        createNewGroupImpl = { [weak controller] in
            switch peerType {
            case .createBot:
                break
            case .user:
                break
            case let .group(group):
                let createGroupController = createGroupControllerImpl(context: context, peerIds: group.botParticipant || group.botAdminRights != nil ? (botId.flatMap { [$0] } ?? []) : [], mode: .requestPeer(group), willComplete: { peerName, complete in
                    presentConfirmation(peerName, false, {
                        complete()
                    })
                }, completion: { peerId, dismiss in
                    completion([peerId])
                    dismiss()
                })
                createGroupController.navigationPresentation = .modal
                lifetime.track(createGroupController)
                controller?.replace(with: createGroupController)
            case let .channel(channel):
                let createChannelController = createChannelController(context: context, mode: .requestPeer(channel), willComplete: { peerName, complete in
                    presentConfirmation(peerName, true, {
                        complete()
                    })
                }, completion: { peerId, dismiss in
                    completion([peerId])
                    dismiss()
                })
                createChannelController.navigationPresentation = .modal
                lifetime.track(createChannelController)
                controller?.replace(with: createChannelController)
            }
        }
        lifetime.track(controller)
        push(controller)
    }
}
