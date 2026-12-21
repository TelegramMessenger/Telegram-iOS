import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TelegramNotices
import AccountContext
import ContextUI
import UndoUI
import PresentationDataUtils
import ChatListUI
import OldChannelsController
import DeleteChatPeerActionSheetItem
import TelegramIntents
import AlertHeaderComponent
import ComponentFlow
import AlertComponent
import AlertTransferHeaderComponent
import AvatarComponent
import PeerInfoUI
import OwnershipTransferController

/// The names the copied action flows reach on the old screen's node (`chatListDisplayNode.effectiveContainerNode`
/// …), backed by v2's page hosts: the folders' pages, and the inline forum's while it is open.
final class ChatListV2DisplayNodeShim {
    final class ContainerShim {
        private let currentHost: () -> ChatListV2PageInteractionHost
        private let allHosts: () -> [ChatListV2PageInteractionHost]
        var didBeginSelectingChats: (() -> Void)?

        /// The current page's host.
        var currentItemNode: ChatListV2PageInteractionHost {
            return self.currentHost()
        }

        var location: ChatListControllerLocation {
            return self.currentItemNode.location
        }

        init(currentHost: @escaping () -> ChatListV2PageInteractionHost, allHosts: @escaping () -> [ChatListV2PageInteractionHost]) {
            self.currentHost = currentHost
            self.allHosts = allHosts
        }

        /// `ChatListContainerNode.updateState`: the current page, then edit mode and the selection on every other page
        /// (`onlyCurrent`), or the whole change on every page.
        func updateState(onlyCurrent: Bool = true, _ f: (ChatListNodeState) -> ChatListNodeState) {
            let current = self.currentItemNode
            current.updateState(f)
            let updatedState = current.currentState
            for host in self.allHosts() where host !== current {
                if onlyCurrent {
                    host.updateState { state in
                        var state = state
                        state.editing = updatedState.editing
                        state.selectedPeerIds = updatedState.selectedPeerIds
                        return state
                    }
                } else {
                    host.updateState(f)
                }
            }
        }
    }

    let mainContainerNode: ContainerShim
    /// The inline forum's list (`ChatListControllerNode.inlineStackContainerNode`).
    let inlineContainerNode: ContainerShim
    private let hasInline: () -> Bool
    /// The inline forum's list while it is open, else the folders' (CLCN:1231-1237).
    var effectiveContainerNode: ContainerShim {
        return self.hasInline() ? self.inlineContainerNode : self.mainContainerNode
    }
    private let playArchiveAnimationImpl: () -> Void

    init(currentHost: @escaping () -> ChatListV2PageInteractionHost, allHosts: @escaping () -> [ChatListV2PageInteractionHost], inlineHost: @escaping () -> ChatListV2PageInteractionHost?, playArchiveAnimation: @escaping () -> Void) {
        self.mainContainerNode = ContainerShim(currentHost: currentHost, allHosts: allHosts)
        self.inlineContainerNode = ContainerShim(currentHost: {
            return inlineHost() ?? currentHost()
        }, allHosts: {
            // Without a forum open it is the folders' list, as `effectiveContainerNode` is.
            return inlineHost().flatMap { [$0] } ?? allHosts()
        })
        self.hasInline = {
            return inlineHost() != nil
        }
        self.playArchiveAnimationImpl = playArchiveAnimation
    }

    func playArchiveAnimation() {
        self.playArchiveAnimationImpl()
    }
}

// The action flows, copied from `ChatListControllerImpl` (CLC:5304-6289; design section 4): archive, delete and
// clear with their confirmations and undo, topics' actions, sub-chats, the archive's hidden-by-default toggle.
extension ChatListV2Screen {
    func v2ToolbarActionSelected(action: ToolbarActionOption) {
        let peerIds = self.chatListDisplayNode.effectiveContainerNode.currentItemNode.currentState.selectedPeerIds
        let threadIds = self.chatListDisplayNode.effectiveContainerNode.currentItemNode.currentState.selectedThreadIds
        if case .left = action {
            let signal: Signal<Never, NoError>
            var completion: (() -> Void)?
            if !threadIds.isEmpty, case let .forum(peerId) = self.chatListDisplayNode.effectiveContainerNode.location {
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: threadIds.first!))
                completion = { [weak self] in
                    self?.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                }
                signal = self.context.engine.messages.markForumThreadsAsRead(peerId: peerId, threadIds: Array(threadIds))
            } else if !peerIds.isEmpty {
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds.first!, threadId: nil))
                completion = { [weak self] in
                    self?.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                }
                signal = self.context.engine.messages.togglePeersUnreadMarkInteractively(peerIds: Array(peerIds), setToValue: false)
            } else if case let .chatList(groupId) = self.chatListDisplayNode.effectiveContainerNode.location {
                signal = chatListMarkAllChatsRead(context: self.context, groupId: groupId, filter: self.chatListDisplayNode.effectiveContainerNode.currentItemNode.chatListFilter)
            } else {
                signal = .complete()
            }
            let _ = (signal
            |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
                self?.donePressed()
                completion?()
            })
        } else if case .right = action {
            if !threadIds.isEmpty, case let .forum(peerId) = self.chatListDisplayNode.effectiveContainerNode.location {
                let alertScreen = AlertScreen(
                    context: self.context,
                    title: self.presentationData.strings.ChatList_DeleteTopicsAlert_Title(Int32(threadIds.count)),
                    text: self.presentationData.strings.ChatList_DeleteTopicsAlert_Text(Int32(threadIds.count)),
                    actions: [
                        AlertScreen.Action(title: self.presentationData.strings.Common_Cancel),
                        AlertScreen.Action(title: self.presentationData.strings.Common_Delete, type: .defaultDestructive, action: { [weak self] in
                            guard let strongSelf = self else {
                                return
                            }
                    
                            strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: threadIds.first))
                            strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                var state = state
                                for threadId in threadIds {
                                    state.pendingRemovalItemIds.insert(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
                                }
                                return state
                            })
                    
                            let text = strongSelf.presentationData.strings.ChatList_DeletedThreads(Int32(threadIds.count))
                    
                            strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .removedChat(context: strongSelf.context, title: NSAttributedString(string: text), text: nil), elevatedLayout: false, animateInAsReplacement: true, action: { value in
                                guard let strongSelf = self else {
                                    return false
                                }
                                if value == .commit {
                                    let presentationData = strongSelf.presentationData
                                    let progressSignal = Signal<Never, NoError> { subscriber in
                                        let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                                        self?.present(controller, in: .window(.root))
                                        return ActionDisposable { [weak controller] in
                                            Queue.mainQueue().async() {
                                                controller?.dismiss()
                                            }
                                        }
                                    }
                                    |> runOn(Queue.mainQueue())
                                    |> delay(0.8, queue: Queue.mainQueue())
                                    let progressDisposable = progressSignal.start()
                            
                                    let signal: Signal<Never, NoError> = strongSelf.context.engine.peers.removeForumChannelThreads(id: peerId, threadIds: Array(threadIds))
                                    |> afterDisposed {
                                        Queue.mainQueue().async {
                                            progressDisposable.dispose()
                                        }
                                    }
                                    let _ = (signal
                                    |> deliverOnMainQueue).start()
                            
                                    strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                        var state = state
                                        for threadId in threadIds {
                                            state.selectedThreadIds.remove(threadId)
                                        }
                                        return state
                                    })
                            
                                    return true
                                } else if value == .undo {
                                    strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: threadIds.first))
                                    strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                        var state = state
                                        for threadId in threadIds {
                                            state.pendingRemovalItemIds.remove(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
                                        }
                                        return state
                                    })
                                    self?.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: threadIds.first))
                                    return true
                                }
                                return false
                            }), in: .current)
                    
                            strongSelf.donePressed()
                        })
                    ]
                )
                self.present(alertScreen, in: .window(.root))
            } else if !peerIds.isEmpty {
                let _ = (self.context.engine.data.get(
                    EngineDataList(peerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))
                )
                |> deliverOnMainQueue).start(next: { [weak self] peers in
                    guard let self else {
                        return
                    }
                    
                    var havePrivateChats = false
                    var haveNonPrivateChats = false
                    for peer in peers {
                        if let peer {
                            switch peer {
                            case .user, .secretChat:
                                havePrivateChats = true
                            default:
                                haveNonPrivateChats = true
                            }
                        }
                    }
                    
                    var actions: [AlertScreen.Action] = []
                    if !havePrivateChats {
                        actions.append(AlertScreen.Action(title: self.presentationData.strings.Common_Cancel))
                    }
                    if havePrivateChats {
                        actions.append(AlertScreen.Action(title: haveNonPrivateChats ? self.presentationData.strings.ChatList_DeleteForAllWhenPossible : self.presentationData.strings.ChatList_DeleteForAll, type: .destructive, action: { [weak self] in
                            guard let strongSelf = self else {
                                return
                            }
                            
                            strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                var state = state
                                for peerId in peerIds {
                                    state.pendingRemovalItemIds.insert(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
                                }
                                return state
                            })
                            
                            let text = strongSelf.presentationData.strings.ChatList_DeletedChats(Int32(peerIds.count))
                            
                            strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .removedChat(context: strongSelf.context, title: NSAttributedString(string: text), text: nil), elevatedLayout: false, animateInAsReplacement: true, action: { value in
                                guard let strongSelf = self else {
                                    return false
                                }
                                if value == .commit {
                                    let presentationData = strongSelf.presentationData
                                    let progressSignal = Signal<Never, NoError> { subscriber in
                                        let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                                        self?.present(controller, in: .window(.root))
                                        return ActionDisposable { [weak controller] in
                                            Queue.mainQueue().async() {
                                                controller?.dismiss()
                                            }
                                        }
                                    }
                                    |> runOn(Queue.mainQueue())
                                    |> delay(0.8, queue: Queue.mainQueue())
                                    let progressDisposable = progressSignal.start()
                                    
                                    let signal: Signal<Never, NoError> = strongSelf.context.engine.peers.removePeerChats(peerIds: Array(peerIds), deleteGloballyIfPossible: true)
                                    |> afterDisposed {
                                        Queue.mainQueue().async {
                                            progressDisposable.dispose()
                                        }
                                    }
                                    let _ = (signal
                                             |> deliverOnMainQueue).start()
                                    
                                    strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                        var state = state
                                        for peerId in peerIds {
                                            state.selectedPeerIds.remove(peerId)
                                        }
                                        return state
                                    })
                                    
                                    return true
                                } else if value == .undo {
                                    strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds.first!, threadId: nil))
                                    strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                        var state = state
                                        for peerId in peerIds {
                                            state.pendingRemovalItemIds.remove(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
                                        }
                                        return state
                                    })
                                    self?.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds.first!, threadId: nil))
                                    return true
                                }
                                return false
                            }), in: .current)
                            
                            strongSelf.donePressed()
                        }))
                    }
                    actions.append(AlertScreen.Action(title: havePrivateChats ? self.presentationData.strings.ChatList_DeleteForMe : self.presentationData.strings.Common_Delete, type: havePrivateChats ? .destructive : .defaultDestructive, action: { [weak self] in
                        guard let strongSelf = self else {
                            return
                        }
                        
                        strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                            var state = state
                            for peerId in peerIds {
                                state.pendingRemovalItemIds.insert(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
                            }
                            return state
                        })
                        
                        let text = strongSelf.presentationData.strings.ChatList_DeletedChats(Int32(peerIds.count))
                        
                        strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .removedChat(context: strongSelf.context, title: NSAttributedString(string: text), text: nil), elevatedLayout: false, animateInAsReplacement: true, action: { value in
                            guard let strongSelf = self else {
                                return false
                            }
                            if value == .commit {
                                let presentationData = strongSelf.presentationData
                                let progressSignal = Signal<Never, NoError> { subscriber in
                                    let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                                    self?.present(controller, in: .window(.root))
                                    return ActionDisposable { [weak controller] in
                                        Queue.mainQueue().async() {
                                            controller?.dismiss()
                                        }
                                    }
                                }
                                |> runOn(Queue.mainQueue())
                                |> delay(0.8, queue: Queue.mainQueue())
                                let progressDisposable = progressSignal.start()
                                
                                let signal: Signal<Never, NoError> = strongSelf.context.engine.peers.removePeerChats(peerIds: Array(peerIds))
                                |> afterDisposed {
                                    Queue.mainQueue().async {
                                        progressDisposable.dispose()
                                    }
                                }
                                let _ = (signal
                                |> deliverOnMainQueue).start()
                                
                                strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                    var state = state
                                    for peerId in peerIds {
                                        state.selectedPeerIds.remove(peerId)
                                    }
                                    return state
                                })
                                
                                return true
                            } else if value == .undo {
                                strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds.first!, threadId: nil))
                                strongSelf.chatListDisplayNode.effectiveContainerNode.updateState(onlyCurrent: false, { state in
                                    var state = state
                                    for peerId in peerIds {
                                        state.pendingRemovalItemIds.remove(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
                                    }
                                    return state
                                })
                                self?.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds.first!, threadId: nil))
                                return true
                            }
                            return false
                        }), in: .current)
                        
                        strongSelf.donePressed()
                    }))
                    if havePrivateChats {
                        actions.append(AlertScreen.Action(title: self.presentationData.strings.Common_Cancel))
                    }
                    
                    let alertScreen = AlertScreen(
                        context: self.context,
                        configuration: AlertScreen.Configuration(actionAlignment: havePrivateChats ? .vertical : .default),
                        title: self.presentationData.strings.ChatList_DeleteChatsAlert_Title(Int32(peerIds.count)),
                        text: self.presentationData.strings.ChatList_DeleteChatsAlert_Text(Int32(peerIds.count)),
                        actions: actions
                    )
                    self.present(alertScreen, in: .window(.root))
                })
            }
        } else if case .middle = action {
            switch self.chatListDisplayNode.effectiveContainerNode.location {
            case let .chatList(groupId):
                if !peerIds.isEmpty {
                    if groupId == .root {
                        self.donePressed()
                        self.archiveChats(peerIds: Array(peerIds))
                    } else {
                        if !peerIds.isEmpty {
                            self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds.first!, threadId: nil))
                            let _ = (self.context.engine.peers.updatePeersGroupIdInteractively(peerIds: Array(peerIds), groupId: .root)
                            |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
                                guard let strongSelf = self else {
                                    return
                                }
                                strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                                strongSelf.donePressed()
                            })
                        }
                    }
                }
            case let .forum(peerId):
                let presentationData = self.presentationData
                let progressSignal = Signal<Never, NoError> { [weak self] subscriber in
                    let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
                    self?.present(controller, in: .window(.root))
                    return ActionDisposable { [weak controller] in
                        Queue.mainQueue().async() {
                            controller?.dismiss()
                        }
                    }
                }
                |> runOn(Queue.mainQueue())
                |> delay(0.8, queue: Queue.mainQueue())
                let progressDisposable = progressSignal.start()
                
                let signal: Signal<JoinChannelResult, JoinChannelError> = self.context.peerChannelMemberCategoriesContextsManager.join(engine: self.context.engine, peerId: peerId, hash: nil)
                |> afterDisposed {
                    Queue.mainQueue().async {
                        progressDisposable.dispose()
                    }
                }
                
                var didJoin = false
                self.joinForumDisposable.set((signal
                |> deliverOnMainQueue).startStrict(next: { [weak self] result in
                    guard let self else {
                        return
                    }
                    switch result {
                    case .joined:
                        didJoin = true
                    case let .webView(webView):
                        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                            guard let self, let peer else {
                                return
                            }
                            self.context.sharedContext.openJoinChatWebView(context: self.context, parentController: self, updatedPresentationData: nil, webView: webView, chatTitle: peer.compactDisplayTitle)
                        })
                    }
                }, error: { [weak self] error in
                    guard let strongSelf = self else {
                        return
                    }
                    let _ = (strongSelf.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                    |> deliverOnMainQueue).startStandalone(next: { peer in
                        guard let strongSelf = self, let peer = peer else {
                            return
                        }
                        
                        let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
                        
                        let text: String
                        switch error {
                        case .inviteRequestSent:
                            strongSelf.present(UndoOverlayController(presentationData: presentationData, content: .inviteRequestSent(title: presentationData.strings.Group_RequestToJoinSent, text: presentationData.strings.Group_RequestToJoinSentDescriptionGroup ), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                            return
                        case .tooMuchJoined:
                            (strongSelf.navigationController as? NavigationController)?.pushViewController(oldChannelsController(context: strongSelf.context, intent: .join, completed: { value in
                                if value {
                                    self?.toolbarActionSelected(action: .middle)
                                }
                            }))
                            return
                        case .tooMuchUsers:
                            text = presentationData.strings.Conversation_UsersTooMuchError
                        case .generic:
                            if case let .channel(channel) = peer, case .broadcast = channel.info {
                                text = presentationData.strings.Channel_ErrorAccessDenied
                            } else {
                                text = presentationData.strings.Group_ErrorAccessDenied
                            }
                        }
                        strongSelf.present(textAlertController(context: strongSelf.context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                    })
                }, completed: { [weak self] in
                    guard let self else {
                        return
                    }
                    if !didJoin {
                        return
                    }
                    Queue.mainQueue().after(0.5) { [weak self] in
                        guard let self else {
                            return
                        }

                        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                            guard let self, let peer = peer?._asPeer() else {
                                return
                            }
                            var canEditRank = false
                            if let channel = peer as? TelegramChannel, case .group = channel.info, channel.hasPermission(.editRank) {
                                canEditRank = true
                            } else if let group = peer as? TelegramGroup, !group.hasBannedPermission(.banEditRank) {
                                canEditRank = true
                            }
                            if canEditRank {
                                let context = self.context
                                let controller = UndoOverlayController(presentationData: self.presentationData, content: .actionSucceeded(title: nil, text: self.presentationData.strings.Chat_JoinedGroup_Text, cancel: self.presentationData.strings.Chat_JoinedGroup_AddTag, destructive: false), elevatedLayout: true, action: { [weak self] action in
                                    if let self, case .undo = action {
                                        let tagController = context.sharedContext.makeChatCustomRankSetupScreen(context: context, peerId: peerId, participantId: context.account.peerId, rank: nil, role: .member)
                                        self.push(tagController)
                                    }
                                    return true
                                })
                                self.present(controller, in: .current)
                            }
                        })
                    }
                }))
            case .savedMessagesChats:
                break
            }
        }
    }
    
    public func toggleArchivedFolderHiddenByDefault() {
        var updatedValue = false
        let _ = (updateChatArchiveSettings(engine: self.context.engine, { settings in
            var settings = settings
            settings.isHiddenByDefault = !settings.isHiddenByDefault
            updatedValue = settings.isHiddenByDefault
            return settings
        })
        |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.chatListDisplayNode.mainContainerNode.updateState { state in
                var state = state
                if updatedValue {
                    state.hiddenItemShouldBeTemporaryRevealed = false
                }
                state.peerIdWithRevealedOptions = nil
                return state
            }
            strongSelf.forEachController({ controller in
                if let controller = controller as? UndoOverlayController {
                    controller.dismissWithCommitActionAndReplacementAnimation()
                }
                return true
            })
            
            if updatedValue {
                strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .hidArchive(title: strongSelf.presentationData.strings.ChatList_UndoArchiveHiddenTitle, text: strongSelf.presentationData.strings.ChatList_UndoArchiveHiddenText, undo: false), elevatedLayout: false, animateInAsReplacement: true, action: { [weak self] value in
                    guard let strongSelf = self else {
                        return false
                    }
                    if value == .undo {
                        let _ = updateChatArchiveSettings(engine: strongSelf.context.engine, { settings in
                            var settings = settings
                            settings.isHiddenByDefault = false
                            return settings
                        }).startStandalone()
                        
                        return true
                    }
                    return false
                }), in: .current)
            } else {
                strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .revealedArchive(title: strongSelf.presentationData.strings.ChatList_UndoArchiveRevealedTitle, text: strongSelf.presentationData.strings.ChatList_UndoArchiveRevealedText, undo: false), elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false
                }), in: .current)
            }
        })
    }
    
    func hidePsa(_ id: EnginePeer.Id) {
        self.chatListDisplayNode.mainContainerNode.updateState { state in
            var state = state
            state.hiddenPsaPeerId = id
            state.peerIdWithRevealedOptions = nil
            return state
        }
        
        let _ = hideAccountPromoInfoChat(account: self.context.account, peerId: id).startStandalone()
    }
    
    public func deletePeerChat(peerId: EnginePeer.Id, joined: Bool) {
        switch chatListRowDeletion(location: self.location, accountPeerId: self.context.account.peerId) {
        case .peerChat:
            break
        case .savedMessagesSubChat:
            self.deleteSubChat(parentPeerId: self.context.account.peerId, peerId: peerId, isSavedMessages: true)
            return
        case let .monoforumSubChat(monoforumPeerId):
            self.deleteSubChat(parentPeerId: monoforumPeerId, peerId: peerId, isSavedMessages: false)
            return
        }

        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.RenderedPeer(id: peerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let strongSelf = self, let peer = peer, let chatPeer = peer.peers[peer.peerId], let mainPeer = peer.chatOrMonoforumMainPeer else {
                return
            }
            strongSelf.view.window?.endEditing(true)
            
            var canRemoveGlobally = false
            let limitsConfiguration = strongSelf.context.currentLimitsConfiguration.with { $0 }
            if peer.peerId.namespace == Namespaces.Peer.CloudUser && peer.peerId != strongSelf.context.account.peerId {
                if limitsConfiguration.maxMessageRevokeIntervalInPrivateChats == LimitsConfiguration.timeIntervalForever {
                    canRemoveGlobally = true
                }
            } else if peer.peerId.namespace == Namespaces.Peer.SecretChat {
                canRemoveGlobally = true
            }
            
            if case let .user(user) = chatPeer, user.botInfo == nil, canRemoveGlobally {
                strongSelf.maybeAskForPeerChatRemoval(peer: peer, joined: joined, completion: { _ in }, removed: {})
            } else {
                var actions: [AlertScreen.Action] = []
                var canClear = true
                var canStop = false
                var canRemoveGlobally = false
                
                var deleteTitle = strongSelf.presentationData.strings.Common_Delete
                var alertTitle = strongSelf.presentationData.strings.ChatList_DeleteChat
                if case let .channel(channel) = chatPeer {
                    if channel.isMonoForum {
                        canClear = false
                        canRemoveGlobally = false
                    } else {
                        if case .broadcast = channel.info {
                            canClear = false
                            deleteTitle = strongSelf.presentationData.strings.Channel_LeaveChannel
                            alertTitle = strongSelf.presentationData.strings.Channel_LeaveChannel
                        } else {
                            deleteTitle = strongSelf.presentationData.strings.Group_DeleteGroup
                            alertTitle = strongSelf.presentationData.strings.Group_DeleteGroup
                        }
                        if strongSelf.canDeletePeerGloballyAsCreator(mainPeer) {
                            canRemoveGlobally = true
                        }
                        if let addressName = channel.addressName, !addressName.isEmpty {
                            canClear = false
                        }
                    }
                } else if case .legacyGroup = chatPeer {
                    alertTitle = strongSelf.presentationData.strings.Group_DeleteGroup
                    if strongSelf.canDeletePeerGloballyAsCreator(mainPeer) {
                        canRemoveGlobally = true
                    }
                } else if case let .user(user) = chatPeer, user.botInfo != nil {
                    canStop = !user.flags.contains(.isSupport)
                    deleteTitle = strongSelf.presentationData.strings.ChatList_DeleteChat
                } else if case .secretChat = chatPeer {
                    canClear = true
                    deleteTitle = strongSelf.presentationData.strings.ChatList_DeleteChat
                }
                
                let limitsConfiguration = strongSelf.context.currentLimitsConfiguration.with { $0 }
                if case .user = chatPeer, chatPeer.id != strongSelf.context.account.peerId {
                    if limitsConfiguration.maxMessageRevokeIntervalInPrivateChats == LimitsConfiguration.timeIntervalForever {
                        canRemoveGlobally = true
                    }
                } else if case .secretChat = chatPeer {
                    canRemoveGlobally = true
                }
                
                var isGroupOrChannel = false
                switch mainPeer {
                case .legacyGroup, .channel:
                    isGroupOrChannel = true
                default:
                    break
                }
                
                let alertAction: DeleteChatPeerAction
                if canRemoveGlobally && isGroupOrChannel {
                    alertAction = .deleteAndLeave
                    
                    actions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.ChatList_DeleteForCurrentUser, type: .destructive, action: {
                        let proceed = {
                            self?.schedulePeerChatRemoval(peer: peer, type: .forLocalPeer, deleteGloballyIfPossible: false, completion: {
                            })
                        }
                        
                        let shouldCheckFutureCreator: Bool
                        if case let .channel(channel) = peer.peer, channel.flags.contains(.isCreator) {
                            shouldCheckFutureCreator = true
                        } else if case let .legacyGroup(group) = peer.peer, case .creator = group.role {
                            shouldCheckFutureCreator = true
                        } else {
                            shouldCheckFutureCreator = false
                        }
                                    
                        if let self, shouldCheckFutureCreator {
                            let _ = (self.context.engine.peers.getFutureCreatorAfterLeave(peerId: peer.peerId)
                            |> deliverOnMainQueue).start(next: { [weak self] nextCreator in
                                guard let self else {
                                    return
                                }
                                if let nextCreator, let peer = peer.peer {
                                    self.presentLeaveChatConfirmation(peer: peer, nextCreator: nextCreator, completion: { commit in
                                        if commit {
                                            proceed()
                                        }
                                    })
                                } else {
                                    proceed()
                                }
                            })
                        } else {
                            proceed()
                        }
                    }))
                    
                    let deleteForAllText: String
                    if case let .channel(channel) = mainPeer, case .broadcast = channel.info {
                        deleteForAllText = strongSelf.presentationData.strings.ChatList_DeleteForAllSubscribers
                    } else {
                        deleteForAllText = strongSelf.presentationData.strings.ChatList_DeleteForAllMembers
                    }
                    
                    actions.append(AlertScreen.Action(title: deleteForAllText, type: .destructive, action: {
                        guard let strongSelf = self else {
                            return
                        }
                        
                        let deleteForAllConfirmation: String
                        if case let .channel(channel) = mainPeer, case .broadcast = channel.info {
                            deleteForAllConfirmation = strongSelf.presentationData.strings.ChannelInfo_DeleteChannelConfirmation
                        } else {
                            deleteForAllConfirmation = strongSelf.presentationData.strings.ChannelInfo_DeleteGroupConfirmation
                        }
                        
                        strongSelf.present(textAlertController(context: strongSelf.context, title: strongSelf.presentationData.strings.ChatList_DeleteForEveryoneConfirmationTitle, text: deleteForAllConfirmation, actions: [
                            TextAlertAction(type: .genericAction, title: strongSelf.presentationData.strings.Common_Cancel, action: {
                            }),
                            TextAlertAction(type: .destructiveAction, title: strongSelf.presentationData.strings.ChatList_DeleteForEveryoneConfirmationAction, action: {
                                self?.schedulePeerChatRemoval(peer: peer, type: .forEveryone, deleteGloballyIfPossible: true, completion: {
                                })
                            })
                        ], parseMarkdown: true), in: .window(.root))
                    }))
                } else {
                    alertAction = .delete
                    
                    if canStop {
                        actions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.DialogList_DeleteBotConversationConfirmation, type: .destructive, action: {
                            if let strongSelf = self {
                                strongSelf.maybeAskForPeerChatRemoval(peer: peer, completion: { _ in
                                }, removed: {
                                    guard let strongSelf = self else {
                                        return
                                    }
                                    let _ = strongSelf.context.engine.privacy.requestUpdatePeerIsBlocked(peerId: peer.peerId, isBlocked: true).startStandalone()
                                })
                            }
                        }))
                    }
                    
                    if canClear {
                        let beginClear: (InteractiveHistoryClearingType) -> Void = { type in
                            guard let strongSelf = self else {
                                return
                            }
                            strongSelf.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                                var state = state
                                state.pendingClearHistoryPeerIds.insert(ChatListNodeState.ItemId(peerId: peer.peerId, threadId: nil))
                                return state
                            })
                            strongSelf.forEachController({ controller in
                                if let controller = controller as? UndoOverlayController {
                                    controller.dismissWithCommitActionAndReplacementAnimation()
                                }
                                return true
                            })
                            
                            strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .removedChat(context: strongSelf.context, title: NSAttributedString(string: strongSelf.presentationData.strings.Undo_ChatCleared), text: nil), elevatedLayout: false, animateInAsReplacement: true, action: { value in
                                guard let strongSelf = self else {
                                    return false
                                }
                                if value == .commit {
                                    let _ = strongSelf.context.engine.messages.clearHistoryInteractively(peerId: peerId, threadId: nil, type: type).startStandalone(completed: {
                                        guard let strongSelf = self else {
                                            return
                                        }
                                        strongSelf.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                                            var state = state
                                            state.pendingClearHistoryPeerIds.remove(ChatListNodeState.ItemId(peerId: peer.peerId, threadId: nil))
                                            return state
                                        })
                                    })
                                    return true
                                } else if value == .undo {
                                    strongSelf.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                                        var state = state
                                        state.pendingClearHistoryPeerIds.remove(ChatListNodeState.ItemId(peerId: peer.peerId, threadId: nil))
                                        return state
                                    })
                                    return true
                                }
                                return false
                            }), in: .current)
                        }
                        
                        actions.append(AlertScreen.Action(title: canStop ? strongSelf.presentationData.strings.DialogList_DeleteBotClearHistory : strongSelf.presentationData.strings.DialogList_ClearHistoryConfirmation, action: {
                            guard let strongSelf = self else {
                                return
                            }
                            
                            if case .secretChat = chatPeer {
                                beginClear(.forEveryone)
                            } else {
                                if canRemoveGlobally {
                                    var clearActions: [AlertScreen.Action] = []
                                    if joined || mainPeer.isDeleted {
                                        clearActions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.Common_Delete, type: .destructive, action: {
                                            beginClear(.forEveryone)
                                        }))
                                    } else {
                                        clearActions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.ChatList_DeleteForCurrentUser, type: .destructive, action: {
                                            beginClear(.forLocalPeer)
                                        }))
                                        clearActions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.ChatList_DeleteForEveryone(mainPeer.compactDisplayTitle).string, type: .destructive, action: {
                                            beginClear(.forEveryone)
                                        }))
                                    }
                                    clearActions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.Common_Cancel))
                                    
                                    strongSelf.present(deleteChatPeerAlertScreen(context: strongSelf.context, peer: mainPeer, chatPeer: chatPeer, action: .clearHistory(canClearCache: false), actions: clearActions), in: .window(.root))
                                } else {
                                    strongSelf.present(textAlertController(context: strongSelf.context, title: strongSelf.presentationData.strings.ChatList_DeleteSavedMessagesConfirmationTitle, text: strongSelf.presentationData.strings.ChatList_DeleteSavedMessagesConfirmationText, actions: [
                                        TextAlertAction(type: .genericAction, title: strongSelf.presentationData.strings.Common_Cancel, action: {
                                        }),
                                        TextAlertAction(type: .destructiveAction, title: strongSelf.presentationData.strings.ChatList_DeleteSavedMessagesConfirmationAction, action: {
                                            beginClear(.forLocalPeer)
                                        })
                                    ], parseMarkdown: true), in: .window(.root))
                                }
                            }
                        }))
                    }
                    
                    if case .secretChat = chatPeer {
                        actions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.ChatList_DeleteForEveryone(mainPeer.compactDisplayTitle).string, type: .destructive, action: {
                            guard let strongSelf = self else {
                                return
                            }
                            strongSelf.schedulePeerChatRemoval(peer: peer, type: .forEveryone, deleteGloballyIfPossible: true, completion: {
                            })
                        }))
                    } else if !canStop {
                        actions.append(AlertScreen.Action(title: deleteTitle, type: .destructive, action: {
                            guard let strongSelf = self else {
                                return
                            }
                            
                            var isGroupOrChannel = false
                            switch mainPeer {
                            case .legacyGroup, .channel:
                                isGroupOrChannel = true
                            default:
                                break
                            }
                            
                            if canRemoveGlobally && isGroupOrChannel {
                                var leaveActions: [AlertScreen.Action] = []
                                
                                leaveActions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.ChatList_DeleteForCurrentUser, type: .destructive, action: {
                                    self?.schedulePeerChatRemoval(peer: peer, type: .forLocalPeer, deleteGloballyIfPossible: false, completion: {
                                    })
                                }))
                                
                                let deleteForAllText: String
                                if case let .channel(channel) = mainPeer, case .broadcast = channel.info {
                                    deleteForAllText = strongSelf.presentationData.strings.ChatList_DeleteForAllSubscribers
                                } else {
                                    deleteForAllText = strongSelf.presentationData.strings.ChatList_DeleteForAllMembers
                                }
                                
                                leaveActions.append(AlertScreen.Action(title: deleteForAllText, type: .destructive, action: {
                                    guard let strongSelf = self else {
                                        return
                                    }
                                    
                                    let deleteForAllConfirmation: String
                                    if case let .channel(channel) = mainPeer, case .broadcast = channel.info {
                                        deleteForAllConfirmation = strongSelf.presentationData.strings.ChatList_DeleteForAllSubscribersConfirmationText
                                    } else {
                                        deleteForAllConfirmation = strongSelf.presentationData.strings.ChatList_DeleteForAllMembersConfirmationText
                                    }
                                    
                                    strongSelf.present(textAlertController(context: strongSelf.context, title: strongSelf.presentationData.strings.ChatList_DeleteForEveryoneConfirmationTitle, text: deleteForAllConfirmation, actions: [
                                        TextAlertAction(type: .genericAction, title: strongSelf.presentationData.strings.Common_Cancel, action: {
                                        }),
                                        TextAlertAction(type: .destructiveAction, title: strongSelf.presentationData.strings.ChatList_DeleteForEveryoneConfirmationAction, action: {
                                            self?.schedulePeerChatRemoval(peer: peer, type: .forEveryone, deleteGloballyIfPossible: true, completion: {
                                            })
                                        })
                                    ], parseMarkdown: true), in: .window(.root))
                                }))
                                
                                leaveActions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.Common_Cancel))
                                
                                strongSelf.present(deleteChatPeerAlertScreen(context: strongSelf.context, peer: mainPeer, chatPeer: chatPeer, action: .deleteAndLeave, title: alertTitle, actions: leaveActions), in: .window(.root))
                            } else {
                                strongSelf.maybeAskForPeerChatRemoval(peer: peer, completion: { _ in }, removed: {})
                            }
                        }))
                    }
                }
                
                actions.append(AlertScreen.Action(title: strongSelf.presentationData.strings.Common_Cancel))
                
                strongSelf.present(deleteChatPeerAlertScreen(context: strongSelf.context, peer: mainPeer, chatPeer: chatPeer, action: alertAction, title: alertTitle, actions: actions), in: .window(.root))
            }
        })
    }
    
    public func deletePeerThread(peerId: EnginePeer.Id, threadId: Int64) {
        let alertScreen = AlertScreen(
            context: self.context,
            text: self.presentationData.strings.ChatList_DeleteTopicConfirmationText,
            actions: [
                AlertScreen.Action(title: self.presentationData.strings.Common_Cancel),
                AlertScreen.Action(title: self.presentationData.strings.ChatList_DeleteTopicConfirmationAction, type: .defaultDestructive, action: { [weak self] in
                    self?.commitDeletePeerThread(peerId: peerId, threadId: threadId, completion: {})
                })
            ]
        )
        self.present(alertScreen, in: .window(.root))
    }
    
    /// The long-press menu of a row or a search hit of a sub-chat list, over a preview of the sub-chat
    /// (`parentPeerId`'s thread with `peerId`, at `messageId` for a message hit), which does not read it.
    func openSubChatContextMenu(parentPeerId: EnginePeer.Id, peerId: EnginePeer.Id, messageId: EngineMessage.Id?, actions: Signal<[ChatListSubChatAction], NoError>, node: ASDisplayNode, gesture: ContextGesture?, location: CGPoint?) {
        let isMonoforum = parentPeerId != self.context.account.peerId
        let threadId = peerId.toInt64()
        
        let source: ContextContentSource
        if let location {
            source = .location(ChatListV2ContextLocationContentSource(controller: self, location: location))
        } else {
            let subject: ChatControllerSubject? = messageId.flatMap { .message(id: .id($0), highlight: nil, timecode: nil, setupReply: false) }
            let chatController = self.context.sharedContext.makeChatController(context: self.context, chatLocation: .replyThread(message: ChatReplyThreadMessage(
                peerId: parentPeerId, threadId: threadId, channelMessageId: nil, isChannelPost: false, isForumPost: isMonoforum, isMonoforumPost: isMonoforum, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false
            )), subject: subject, botStart: nil, mode: .standard(.previewing), params: nil)
            chatController.canReadHistory.set(false)
            source = .controller(ChatListV2ContextControllerContentSource(controller: chatController, sourceNode: node, navigationController: self.navigationController as? NavigationController))
        }
        
        let context = self.context
        let items = actions
        |> deliverOnMainQueue
        |> map { [weak self] actions -> ContextController.Items in
            guard let self else {
                return ContextController.Items(content: .list([]))
            }
            return ContextController.Items(content: .list(chatListSubChatMenuItems(context: context, parentPeerId: parentPeerId, peerId: peerId, actions: actions, chatListController: self)))
        }
        let contextController = makeContextController(context: self.context, presentationData: self.presentationData, source: source, items: items, gesture: gesture)
        self.presentInGlobalOverlay(contextController)
    }
    
    /// Deletes a row of a sub-chat list: `peerId` is the sub-chat's peer, a sub-chat of `parentPeerId`.
    func deleteSubChat(parentPeerId: EnginePeer.Id, peerId: EnginePeer.Id, isSavedMessages: Bool) {
        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
            guard let self, let peer else {
                return
            }
            self.view.window?.endEditing(true)

            let actions: [AlertScreen.Action] = [
                AlertScreen.Action(title: self.presentationData.strings.Common_Delete, type: .destructive, action: { [weak self] in
                    self?.scheduleSubChatRemoval(parentPeerId: parentPeerId, peerId: peerId, isSavedMessages: isSavedMessages)
                }),
                AlertScreen.Action(title: self.presentationData.strings.Common_Cancel)
            ]
            // A channel's direct messages lose all their messages; `.delete` would word it by the peer's own chat
            // ("leave X?" for a user writing as their channel).
            self.present(deleteChatPeerAlertScreen(context: self.context, peer: peer, chatPeer: peer, action: isSavedMessages ? .deleteSavedPeer : .clearHistory(canClearCache: false), title: self.presentationData.strings.ChatList_DeleteChat, actions: actions), in: .window(.root))
        })
    }

    func scheduleSubChatRemoval(parentPeerId: EnginePeer.Id, peerId: EnginePeer.Id, isSavedMessages: Bool) {
        // Now, not when the toast commits: closing the side list commits it, from inside a tap that switches threads.
        self.subChatRemovalConfirmed?(parentPeerId, peerId.toInt64())
        
        self.forEachController({ controller in
            if let controller = controller as? UndoOverlayController {
                controller.dismissWithCommitActionAndReplacementAnimation()
            }
            return true
        })

        let itemId = ChatListNodeState.ItemId(peerId: peerId, threadId: nil)
        self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(itemId)
        self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
            var state = state
            state.pendingRemovalItemIds.insert(itemId)
            return state
        })
        self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)

        let statusText = isSavedMessages ? self.presentationData.strings.SavedMessages_SubChatDeleted : self.presentationData.strings.Undo_ChatDeleted

        self.present(UndoOverlayController(presentationData: self.context.sharedContext.currentPresentationData.with { $0 }, content: .removedChat(context: self.context, title: NSAttributedString(string: statusText), text: nil), elevatedLayout: false, animateInAsReplacement: true, action: { [weak self] value in
            guard let self else {
                return false
            }
            if value == .commit {
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(itemId)

                let removal: Signal<Never, NoError>
                if isSavedMessages {
                    // As the Saved Messages pane of the profile deletes a sub-chat (`PeerInfoChatListPaneNode`).
                    removal = self.context.engine.messages.clearHistoryInteractively(peerId: parentPeerId, threadId: peerId.toInt64(), type: .forLocalPeer)
                    |> ignoreValues
                } else {
                    // As the chat deletes a channel's direct messages with a user (`openDeleteMonoforumPeer`).
                    removal = self.context.engine.peers.removeForumChannelThread(id: parentPeerId, threadId: peerId.toInt64())
                }
                let _ = removal.startStandalone(completed: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                        var state = state
                        state.pendingRemovalItemIds.remove(itemId)
                        return state
                    })
                    self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                })

                self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                    var state = state
                    state.selectedPeerIds.remove(peerId)
                    return state
                })
                return true
            } else if value == .undo {
                self.subChatRemovalUndone?(parentPeerId, peerId.toInt64())
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(itemId)
                self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                    var state = state
                    state.pendingRemovalItemIds.remove(itemId)
                    return state
                })
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                return true
            }
            return false
        }), in: .current)
    }

    public func selectPeerThread(peerId: EnginePeer.Id, threadId: Int64) {
        self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
            var state = state
            state.selectedThreadIds.insert(threadId)
            return state
        })
        self.chatListDisplayNode.effectiveContainerNode.didBeginSelectingChats?()
    }
    
    func commitDeletePeerThread(peerId: EnginePeer.Id, threadId: Int64, completion: @escaping () -> Void) {
        self.forEachController({ controller in
            if let controller = controller as? UndoOverlayController {
                controller.dismissWithCommitActionAndReplacementAnimation()
            }
            return true
        })
        
        self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
        self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
            var state = state
            state.pendingRemovalItemIds.insert(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
            return state
        })
        
        let statusText = self.presentationData.strings.Undo_DeletedTopic
        
        self.present(UndoOverlayController(presentationData: self.context.sharedContext.currentPresentationData.with { $0 }, content: .removedChat(context: self.context, title: NSAttributedString(string: statusText), text: nil), elevatedLayout: false, animateInAsReplacement: true, action: { [weak self] value in
            guard let self else {
                return false
            }
            if value == .commit {
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
                
                let _ = self.context.engine.peers.removeForumChannelThread(id: peerId, threadId: threadId).startStandalone(completed: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                        var state = state
                        state.pendingRemovalItemIds.remove(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
                        return state
                    })
                    self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                })
                
                self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                    var state = state
                    state.selectedThreadIds.remove(threadId)
                    return state
                })
                
                completion()
                return true
            } else if value == .undo {
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
                self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                    var state = state
                    state.pendingRemovalItemIds.remove(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
                    return state
                })
                self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                return true
            }
            return false
        }), in: .current)
    }
    
    func setPeerThreadStopped(peerId: EnginePeer.Id, threadId: Int64, isStopped: Bool) {
        self.actionDisposables.add(self.context.engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: isStopped).startStrict())
    }
    
    func setPeerThreadPinned(peerId: EnginePeer.Id, threadId: Int64, isPinned: Bool) {
        self.actionDisposables.add(self.context.engine.peers.toggleForumChannelTopicPinned(id: peerId, threadId: threadId).startStrict())
    }
    
    func setPeerThreadHidden(peerId: EnginePeer.Id, threadId: Int64, isHidden: Bool) {
        self.actionDisposables.add((self.context.engine.peers.setForumChannelTopicHidden(id: peerId, threadId: threadId, isHidden: isHidden)
        |> deliverOnMainQueue).startStrict(completed: { [weak self] in
            if let strongSelf = self {
                strongSelf.chatListDisplayNode.effectiveContainerNode.updateState { state in
                    var state = state
                    state.hiddenItemShouldBeTemporaryRevealed = false
                    return state
                }
                
                if isHidden {
                    strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .hidArchive(title: strongSelf.presentationData.strings.ChatList_GeneralHidden, text: strongSelf.presentationData.strings.ChatList_GeneralHiddenInfo, undo: false), elevatedLayout: false, animateInAsReplacement: true, action: { [weak self] value in
                        guard let strongSelf = self else {
                            return false
                        }
                        if value == .undo {
                            strongSelf.setPeerThreadHidden(peerId: peerId, threadId: threadId, isHidden: false)
                            return true
                        }
                        return false
                    }), in: .current)
                } else {
                    strongSelf.present(UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .revealedArchive(title: strongSelf.presentationData.strings.ChatList_GeneralUnhidden, text: strongSelf.presentationData.strings.ChatList_GeneralUnhiddenInfo, undo: false), elevatedLayout: false, animateInAsReplacement: true, action: { _ in return false
                    }), in: .current)
                }
            }
        }))
    }
    
    public func maybeAskForPeerChatRemoval(peer: EngineRenderedPeer, joined: Bool = false, deleteGloballyIfPossible: Bool = false, completion: @escaping (Bool) -> Void, removed: @escaping () -> Void) {
        guard let chatPeer = peer.peers[peer.peerId], let mainPeer = peer.chatMainPeer else {
            completion(false)
            return
        }
        var canRemoveGlobally = false
        let limitsConfiguration = self.context.currentLimitsConfiguration.with { $0 }
        if peer.peerId.namespace == Namespaces.Peer.CloudUser && peer.peerId != self.context.account.peerId {
            if limitsConfiguration.maxMessageRevokeIntervalInPrivateChats == LimitsConfiguration.timeIntervalForever {
                canRemoveGlobally = true
            }
        }
        if case let .user(user) = chatPeer, user.botInfo != nil {
            canRemoveGlobally = false
        }
        if case .secretChat = chatPeer {
            canRemoveGlobally = true
        }
        
        if deleteGloballyIfPossible && self.canDeletePeerGloballyAsCreator(mainPeer) {
            self.schedulePeerChatRemoval(peer: peer, type: .forEveryone, deleteGloballyIfPossible: true, completion: {
                removed()
            })
            completion(true)
            return
        }
        
        if canRemoveGlobally {
            var actions: [AlertScreen.Action] = []
            if joined || mainPeer.isDeleted {
                actions.append(.init(title: self.presentationData.strings.Common_Delete, type: .defaultDestructive, action: { [weak self] in
                    self?.schedulePeerChatRemoval(peer: peer, type: .forEveryone, deleteGloballyIfPossible: deleteGloballyIfPossible, completion: {
                        removed()
                    })
                    completion(true)
                }))
            } else {
                actions.append(.init(title: self.presentationData.strings.ChatList_DeleteForCurrentUser, type: .destructive, action: { [weak self] in
                    self?.schedulePeerChatRemoval(peer: peer, type: .forLocalPeer, deleteGloballyIfPossible: deleteGloballyIfPossible, completion: {
                        removed()
                    })
                    completion(true)
                }))
                
                actions.append(.init(title: self.presentationData.strings.ChatList_DeleteForEveryone(mainPeer.compactDisplayTitle).string, type: .destructive, action: { [weak self] in
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.present(textAlertController(context: strongSelf.context, title: strongSelf.presentationData.strings.ChatList_DeleteForEveryoneConfirmationTitle, text: strongSelf.presentationData.strings.ChatList_DeleteForEveryoneConfirmationText, actions: [
                        TextAlertAction(type: .genericAction, title: strongSelf.presentationData.strings.Common_Cancel, action: {
                            completion(false)
                        }),
                        TextAlertAction(type: .destructiveAction, title: strongSelf.presentationData.strings.ChatList_DeleteForEveryoneConfirmationAction, action: {
                            self?.schedulePeerChatRemoval(peer: peer, type: .forEveryone, deleteGloballyIfPossible: deleteGloballyIfPossible, completion: {
                                removed()
                            })
                            completion(true)
                        })
                    ], parseMarkdown: true), in: .window(.root))
                }))
            }
            actions.append(.init(title: self.presentationData.strings.Common_Cancel))
            
            let title: String = self.presentationData.strings.ChatList_DeleteChat
            var text: String
            if mainPeer.id == self.context.account.peerId {
                text = self.presentationData.strings.ChatList_DeleteSavedMessagesConfirmation
            } else if case let .legacyGroup(chatPeer) = mainPeer {
                text = self.presentationData.strings.ChatList_LeaveGroupConfirmation("**\(chatPeer.title)**").string
            } else if case let .channel(chatPeer) = mainPeer {
                text = self.presentationData.strings.ChatList_LeaveGroupConfirmation("**\(chatPeer.title)**").string
            } else if case .secretChat = chatPeer {
                text = self.presentationData.strings.ChatList_DeleteSecretChatConfirmation("**\(chatPeer.displayTitle(strings: self.presentationData.strings, displayOrder: self.presentationData.nameDisplayOrder))**").string
            } else {
                text = self.presentationData.strings.ChatList_DeleteChatConfirmation("**\(chatPeer.displayTitle(strings: self.presentationData.strings, displayOrder: self.presentationData.nameDisplayOrder))**").string
            }
            
            let alertScreen = AlertScreen(
                context: self.context,
                configuration: AlertScreen.Configuration(actionAlignment: .vertical),
                content: [
                    AnyComponentWithIdentity(
                        id: "header",
                        component: AnyComponent(
                            AlertHeaderComponent(
                                component: AnyComponentWithIdentity(id: "user", component: AnyComponent(
                                    AvatarComponent(
                                        context: self.context,
                                        theme: self.presentationData.theme,
                                        peer: mainPeer
                                    )
                                ))
                            )
                        )
                    ),
                    AnyComponentWithIdentity(
                        id: "title",
                        component: AnyComponent(
                            AlertTitleComponent(title: title)
                        )
                    ),
                    AnyComponentWithIdentity(
                        id: "text",
                        component: AnyComponent(
                            AlertTextComponent(content: .plain(text))
                        )
                    )
                ],
                actions: actions
            )
            self.present(alertScreen, in: .window(.root))
        } else if peer.peerId == self.context.account.peerId {
            self.present(textAlertController(context: self.context, title: self.presentationData.strings.ChatList_DeleteSavedMessagesConfirmationTitle, text: self.presentationData.strings.ChatList_DeleteSavedMessagesConfirmationText, actions: [
                TextAlertAction(type: .genericAction, title: self.presentationData.strings.Common_Cancel, action: {
                    completion(false)
                }),
                TextAlertAction(type: .destructiveAction, title: self.presentationData.strings.ChatList_DeleteSavedMessagesConfirmationAction, action: { [weak self] in
                    self?.schedulePeerChatRemoval(peer: peer, type: .forEveryone, deleteGloballyIfPossible: deleteGloballyIfPossible, completion: {
                        removed()
                    })
                    completion(true)
                })
            ], parseMarkdown: true), in: .window(.root))
        } else {
            let proceed = {
                completion(true)
                self.schedulePeerChatRemoval(peer: peer, type: .forLocalPeer, deleteGloballyIfPossible: deleteGloballyIfPossible, completion: {
                    removed()
                })
            }
            
            let shouldCheckFutureCreator: Bool
            if case let .channel(channel) = peer.peer, channel.flags.contains(.isCreator) {
                shouldCheckFutureCreator = true
            } else if case let .legacyGroup(group) = peer.peer, case .creator = group.role {
                shouldCheckFutureCreator = true
            } else {
                shouldCheckFutureCreator = false
            }
            
            if shouldCheckFutureCreator {
                let _ = (self.context.engine.peers.getFutureCreatorAfterLeave(peerId: peer.peerId)
                |> deliverOnMainQueue).start(next: { [weak self] nextCreator in
                    guard let self else {
                        return
                    }
                    if let nextCreator, let peer = peer.peer {
                        self.presentLeaveChatConfirmation(peer: peer, nextCreator: nextCreator, completion: { commit in
                            if commit {
                                proceed()
                            } else {
                                completion(false)
                            }
                        })
                    } else {
                        proceed()
                    }
                })
            } else {
                proceed()
            }
        }
    }
    
    func canDeletePeerGloballyAsCreator(_ peer: EnginePeer) -> Bool {
        if case let .channel(channel) = peer {
            return !channel.isMonoForum && channel.flags.contains(.isCreator) && channel.addressName == nil
        } else if case let .legacyGroup(group) = peer, case .creator = group.role {
            return true
        } else {
            return false
        }
    }
    
    public func archiveChats(peerIds: [EnginePeer.Id]) {
        guard !peerIds.isEmpty else {
            return
        }
        let engine = self.context.engine
        
        let hasArchived = engine.messages.chatList(group: .archive, count: 10)
        |> take(1)
        |> map { list -> Bool in
            return !list.items.isEmpty
        }
        
        self.chatListDisplayNode.mainContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds[0], threadId: nil))
        let _ = (combineLatest(
            ApplicationSpecificNotice.incrementArchiveChatTips(accountManager: self.context.sharedContext.accountManager, count: 1),
            hasArchived
        )
        |> deliverOnMainQueue).startStandalone(next: { [weak self] previousHintCount, hasArchived in
            let _ = (engine.peers.updatePeersGroupIdInteractively(peerIds: peerIds, groupId: .archive)
            |> deliverOnMainQueue).startStandalone(completed: {
                guard let strongSelf = self else {
                    return
                }
                strongSelf.chatListDisplayNode.mainContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
        
                for peerId in peerIds {
                    deleteSendMessageIntents(peerId: peerId)
                }
                
                let action: (UndoOverlayAction) -> Bool = { value in
                    guard let strongSelf = self else {
                        return false
                    }
                    if value == .undo {
                        strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerIds[0], threadId: nil))
                        let _ = (engine.peers.updatePeersGroupIdInteractively(peerIds: peerIds, groupId: .root)
                        |> deliverOnMainQueue).startStandalone(completed: {
                            guard let strongSelf = self else {
                                return
                            }
                            strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                        })
                        return true
                    } else {
                        return false
                    }
                }
        
                strongSelf.forEachController({ controller in
                    if let controller = controller as? UndoOverlayController {
                        controller.dismissWithCommitActionAndReplacementAnimation()
                    }
                    return true
                })
        
                var title = peerIds.count == 1 ? strongSelf.presentationData.strings.ChatList_UndoArchiveTitle : strongSelf.presentationData.strings.ChatList_UndoArchiveMultipleTitle
                let text: String
                let undo: Bool
                if hasArchived || previousHintCount != 0 {
                    text = title
                    title = ""
                    undo = true
                } else {
                    text = strongSelf.presentationData.strings.ChatList_UndoArchiveText1
                    undo = false
                }
                let controller = UndoOverlayController(presentationData: strongSelf.context.sharedContext.currentPresentationData.with { $0 }, content: .archivedChat(peerId: peerIds[0].toInt64(), title: title, text: text, undo: undo), elevatedLayout: false, animateInAsReplacement: true, action: action)
                strongSelf.present(controller, in: .current)
                
                strongSelf.chatListDisplayNode.playArchiveAnimation()
            })
        })
    }
    
    func schedulePeerChatRemoval(peer: EngineRenderedPeer, type: InteractiveMessagesDeletionType, deleteGloballyIfPossible: Bool, completion: @escaping () -> Void) {
        guard let chatPeer = peer.peers[peer.peerId] else {
            return
        }
        
        var deleteGloballyIfPossible = deleteGloballyIfPossible
        if case .forEveryone = type {
            deleteGloballyIfPossible = true
        }
        
        let peerId = peer.peerId
        self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
        self.chatListDisplayNode.effectiveContainerNode.updateState({ state in
            var state = state
            state.pendingRemovalItemIds.insert(ChatListNodeState.ItemId(peerId: peer.peerId, threadId: nil))
            return state
        })
        self.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
        let statusText: String
        if case let .channel(channel) = chatPeer {
            if channel.isMonoForum {
                statusText = self.presentationData.strings.Undo_DeletedMonoforum
            } else if deleteGloballyIfPossible {
                if case .broadcast = channel.info {
                    statusText = self.presentationData.strings.Undo_DeletedChannel
                } else {
                    statusText = self.presentationData.strings.Undo_DeletedGroup
                }
            } else {
                if case .broadcast = channel.info {
                    statusText = self.presentationData.strings.Undo_LeftChannel
                } else {
                    statusText = self.presentationData.strings.Undo_LeftGroup
                }
            }
        } else if case .legacyGroup = chatPeer {
            if deleteGloballyIfPossible {
                statusText = self.presentationData.strings.Undo_DeletedGroup
            } else {
                statusText = self.presentationData.strings.Undo_LeftGroup
            }
        } else if case .secretChat = chatPeer {
            statusText = self.presentationData.strings.Undo_SecretChatDeleted
        } else {
            if case .forEveryone = type {
                statusText = self.presentationData.strings.Undo_ChatDeletedForBothSides
            } else {
                statusText = self.presentationData.strings.Undo_ChatDeleted
            }
        }
        
        let undoHost = chatListRemovalUndoHost(chatListController: self, context: self.context)
        undoHost.forEachController({ controller in
            if let controller = controller as? UndoOverlayController {
                controller.dismissWithCommitActionAndReplacementAnimation()
            }
            return true
        })
        
        undoHost.present(UndoOverlayController(presentationData: self.context.sharedContext.currentPresentationData.with { $0 }, content: .removedChat(context: self.context, title: NSAttributedString(string: statusText), text: nil), elevatedLayout: false, animateInAsReplacement: true, action: { [weak self] value in
            guard let strongSelf = self else {
                return false
            }
            if value == .commit {
                strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
                if case let .channel(channel) = chatPeer {
                    strongSelf.context.peerChannelMemberCategoriesContextsManager.externallyRemoved(peerId: channel.id, memberId: strongSelf.context.account.peerId)
                }
                let _ = strongSelf.context.engine.peers.removePeerChat(peerId: peerId, reportChatSpam: false, deleteGloballyIfPossible: deleteGloballyIfPossible).startStandalone(completed: {
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                        var state = state
                        state.pendingRemovalItemIds.remove(ChatListNodeState.ItemId(peerId: peer.peerId, threadId: nil))
                        return state
                    })
                    strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                    
                    deleteSendMessageIntents(peerId: peerId)
                })
                
                strongSelf.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                    var state = state
                    state.selectedPeerIds.remove(peerId)
                    return state
                })
                
                completion()
                return true
            } else if value == .undo {
                strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
                strongSelf.chatListDisplayNode.effectiveContainerNode.updateState({ state in
                    var state = state
                    state.pendingRemovalItemIds.remove(ChatListNodeState.ItemId(peerId: peer.peerId, threadId: nil))
                    return state
                })
                strongSelf.chatListDisplayNode.effectiveContainerNode.currentItemNode.setCurrentRemovingItemId(nil)
                return true
            }
            return false
        }), in: .current)
    }
    

}

extension ChatListV2Screen {
    func presentLeaveChatConfirmation(peer: EnginePeer, nextCreator: EnginePeer, completion: @escaping (Bool) -> Void) {
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }

            let accountPeer = await (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId))).get()
            
            guard let accountPeer else {
                completion(false)
                return
            }
            
            var content: [AnyComponentWithIdentity<AlertComponentEnvironment>] = []
            content.append(AnyComponentWithIdentity(
                id: "header",
                component: AnyComponent(
                    AlertTransferHeaderComponent(
                        fromComponent: AnyComponentWithIdentity(id: "account", component: AnyComponent(
                            AvatarComponent(
                                context: self.context,
                                theme: self.presentationData.theme,
                                peer: accountPeer
                            )
                        )),
                        toComponent: AnyComponentWithIdentity(id: "user", component: AnyComponent(
                            AvatarComponent(
                                context: self.context,
                                theme: self.presentationData.theme,
                                peer: nextCreator,
                                icon: AnyComponent(
                                    AvatarComponent(
                                        context: self.context,
                                        theme: self.presentationData.theme,
                                        peer: peer
                                    )
                                )
                            )
                        )),
                        type: .transfer
                    )
                )
            ))
            content.append(AnyComponentWithIdentity(
                id: "title",
                component: AnyComponent(
                    AlertTitleComponent(title: self.presentationData.strings.LeaveGroup_Title(peer.compactDisplayTitle).string)
                )
            ))
            
            let text: String
            if case .legacyGroup = peer {
                text = self.presentationData.strings.LeaveGroup_LegacyGroupText(nextCreator.displayTitle(strings: self.presentationData.strings, displayOrder: self.presentationData.nameDisplayOrder), peer.compactDisplayTitle).string
            } else {
                text = self.presentationData.strings.LeaveGroup_Text(nextCreator.displayTitle(strings: self.presentationData.strings, displayOrder: self.presentationData.nameDisplayOrder), peer.compactDisplayTitle).string
            }
            
            content.append(AnyComponentWithIdentity(
                id: "text",
                component: AnyComponent(
                    AlertTextComponent(content: .plain(text))
                )
            ))
            
            let alertController = AlertScreen(
                context: self.context,
                configuration: .init(actionAlignment: .vertical),
                content: content,
                actions: [
                    .init(title: self.presentationData.strings.LeaveGroup_AppointAnotherOwner, action: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.presentOwnershipTransfer(chatPeer: peer, leaveGroup: {
                            completion(true)
                        })
                    }),
                    .init(title: self.presentationData.strings.Common_Cancel, action: {
                        completion(false)
                    }),
                    .init(title: self.presentationData.strings.LeaveGroup_Proceed, type: .destructive, action: {
                        completion(true)
                    })
                ]
            )
            if let topController = self.removalNavigationController?.topViewController as? ViewController {
                topController.present(alertController, in: .window(.root))
            }
        }
    }
    
    func presentOwnershipTransfer(chatPeer: EnginePeer, leaveGroup: @escaping () -> Void) {
        let presentController: (ViewController) -> Void = { [weak self] c in
            if let topController = self?.removalNavigationController?.topViewController as? ViewController {
                topController.present(c, in: .window(.root))
            }
        }
        let pushController: (ViewController) -> Void = { [weak self] c in
            if let topController = self?.removalNavigationController?.topViewController as? ViewController {
                topController.push(c)
            }
        }
        
        var dismissController: (() -> Void)?
        let controller = ChannelMembersSearchControllerImpl(
            params: ChannelMembersSearchControllerParams(
                context: self.context,
                peerId: chatPeer.id,
                mode: .ownershipTransfer,
                filters: [.exclude([self.context.account.peerId])],
                openPeer: { [weak self] peer, participant in
                    guard let self else {
                        return
                    }
                    if peer.id == self.context.account.peerId {
                        return
                    }
                    if let participant {
                        switch participant.participant {
                        case .creator:
                            return
                        case let .member(_, _, adminInfo, _, _, _):
                            if adminInfo == nil {
                                let _ = self.context.engine.peers.updateChannelAdminRights(peerId: chatPeer.id, adminId: peer.id, rights: TelegramChatAdminRights(rights: .all), rank: nil).start()
                            }
                            
                            let _ = (self.context.engine.peers.checkOwnershipTranfserAvailability(memberId: peer.id) |> deliverOnMainQueue).start(error: { [weak self] error in
                                guard let self, case let .user(user) = peer else {
                                    return
                                }
                                let controller = channelOwnershipTransferController(
                                    context: self.context,
                                    updatedPresentationData: nil,
                                    peer: chatPeer,
                                    member: user,
                                    onLeave: true,
                                    initialError: error,
                                    present: { c, a in
                                        presentController(c)
                                    },
                                    push: { c in
                                        pushController(c)
                                    },
                                    completion: { _ in
                                        dismissController?()
                                        
                                        leaveGroup()
                                    }
                                )
                                presentController(controller)
                            })
                        }
                    }
                })
        )
        dismissController = { [weak controller] in
            controller?.dismiss()
        }
        pushController(controller)
    }
}
