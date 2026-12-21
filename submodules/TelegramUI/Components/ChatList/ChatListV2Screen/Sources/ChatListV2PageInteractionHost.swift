import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import ContextUI
import PremiumUI
import UndoUI
import NewSessionInfoScreen
import ChatFolderLinkPreviewScreen
import ChatListUI

/// One page's `ChatListNodeInteraction` and `ChatListNodeState` (design section 4: copied from `ChatListNode.init`, whose
/// handlers live in the list subclass that also runs the pickers). The members keep `ChatListNode`'s names, so the
/// copied handlers read as they do there; the screen sets the callbacks as `ChatListControllerImpl` sets the node's.
final class ChatListV2PageInteractionHost {
    let context: AccountContext
    let location: ChatListControllerLocation
    var chatListFilter: ChatListFilter?
    let mode: ChatListNodeMode = .chatList(appendContacts: true)
    let passthroughPeerSelection = false
    let selectionLimit: Int = 100
    /// An inline forum's list draws compact rows (`ChatListNode`'s `isInlineMode`); set before its first rows.
    var isInlineMode: Bool = false {
        didSet {
            self.interaction?.isInlineMode = self.isInlineMode
        }
    }
    /// Hosted by the chat side list (`ChatListControllerImpl.isSideList`): compact inline rows, an "All Messages" row,
    /// a rounded highlight.
    let isSideList: Bool

    private(set) var interaction: ChatListNodeInteraction?

    /// The page's state; every change republishes into the page's pipeline (`statePromise`).
    private(set) var currentState: ChatListNodeState
    let statePromise: ValuePromise<ChatListNodeState>
    /// The row a user action names while its change animates (reference 11.3), read by the page's pipeline on its queue.
    let removingItemId = Atomic<ChatListNodeState.ItemId?>(value: nil)
    private var removingItemIdGeneration = 0
    let chatFolderUpdates = Promise<ChatFolderUpdates?>()

    var peerSelected: ((EnginePeer, Int64?, Bool, Bool, ChatListNodeEntryPromoInfo?) -> Void)?
    var sideListAllThreadsSelected: (() -> Void)?
    var disabledPeerSelected: ((EnginePeer, Int64?, ChatListDisabledPeerReason) -> Void)?
    var additionalCategorySelected: ((Int) -> Void)?
    var groupSelected: ((EngineChatList.Group) -> Void)?
    var activateSearch: (() -> Void)?
    var deletePeerChat: ((EnginePeer.Id, Bool) -> Void)?
    var deletePeerThread: ((EnginePeer.Id, Int64) -> Void)?
    var setPeerThreadStopped: ((EnginePeer.Id, Int64, Bool) -> Void)?
    var setPeerThreadPinned: ((EnginePeer.Id, Int64, Bool) -> Void)?
    var setPeerThreadHidden: ((EnginePeer.Id, Int64, Bool) -> Void)?
    var updatePeerGrouping: ((EnginePeer.Id, Bool) -> Void)?
    var present: ((ViewController) -> Void)?
    var push: ((ViewController) -> Void)?
    var toggleArchivedFolderHiddenByDefault: (() -> Void)?
    var hidePsa: ((EnginePeer.Id) -> Void)?
    var activateChatPreview: ((ChatListItem, Int64?, ASDisplayNode, ContextGesture?, CGPoint?) -> Void)?
    var openStories: ((ChatListNode.OpenStoriesSubject, ASDisplayNode?) -> Void)?
    var openCommunity: ((EnginePeer.Id) -> Void)?
    var ungroupCommunity: ((EnginePeer.Id) -> Void)?
    var openBirthdaySetup: (() -> Void)?
    var openPremiumManagement: (() -> Void)?
    var openStarsTopup: ((Int64?) -> Void)?
    var openWebApp: ((TelegramUser) -> Void)?
    var openPhotoSetup: (() -> Void)?
    var openAdInfo: ((ASDisplayNode, AdPeer) -> Void)?
    var openAccountFreezeInfo: (() -> Void)?
    var didBeginSelectingChats: (() -> Void)?
    var reachedSelectionLimit: ((Int32) -> Void)?

    /// The callbacks the screen leaves nil. No row of the main chat list calls the pickers' and the search's (a
    /// disabled or additional-category row, a sponsored search result; the old screen leaves these unset too) or
    /// `activateSearch` (wired by the old screen, but no row of either list calls it). `reachedSelectionLimit` is
    /// called, by selecting a 101st chat in edit mode, but the old screen leaves it unset too: on both screens that
    /// selection does nothing. Every other one is assigned by `setupPageHost`, which asserts it
    /// (`chatListV2UnassignedCallbacks`).
    static let callbacksUnsetOnTheChatList: Set<String> = [
        "disabledPeerSelected",
        "additionalCategorySelected",
        "activateSearch",
        "openAdInfo",
        "reachedSelectionLimit"
    ]

    init(context: AccountContext, location: ChatListControllerLocation, chatListFilter: ChatListFilter?, presentationData: ChatListPresentationData, isSideList: Bool) {
        self.context = context
        self.location = location
        self.chatListFilter = chatListFilter
        self.isSideList = isSideList
        // `ChatListContainerNode(isInlineMode: controller.isSideList)`: the side list's rows are inline rows.
        self.isInlineMode = isSideList
        let state = ChatListNodeState(presentationData: presentationData, editing: false, peerIdWithRevealedOptions: nil, selectedPeerIds: Set(), foundPeers: [], selectedPeerMap: [:], selectedAdditionalCategoryIds: Set(), peerInputActivities: nil, pendingRemovalItemIds: Set(), pendingClearHistoryPeerIds: Set(), hiddenItemShouldBeTemporaryRevealed: false, hiddenPsaPeerId: nil, selectedThreadIds: Set(), archiveStoryState: nil)
        self.currentState = state
        self.statePromise = ValuePromise(state, ignoreRepeated: true)
        self.interaction = self.makeInteraction()
        self.startInputActivities()
    }

    private var activityStatusesDisposable: Disposable?

    deinit {
        self.activityStatusesDisposable?.dispose()
    }

    /// Typing, as `ChatListNode` subscribes to it (CLN:2966-3124): every peer's input activities but emoji interaction
    /// and group-call speaking, a forum's own threads', into the state.
    private func startInputActivities() {
        let context = self.context
        let location = self.location
        let engine = context.engine
        let previousPeerCache = Atomic<[EnginePeer.Id: EnginePeer]>(value: [:])
        let previousActivities = Atomic<ChatListNodePeerInputActivities?>(value: nil)
        self.activityStatusesDisposable = (context.account.allPeerInputActivities()
        |> mapToSignal { activitiesByPeerId -> Signal<[ChatListNodePeerInputActivities.ItemId: [(EnginePeer, PeerInputActivity)]], NoError> in
            var activitiesByPeerId = activitiesByPeerId
            for key in activitiesByPeerId.keys {
                activitiesByPeerId[key]?.removeAll(where: { _, activity in
                    switch activity {
                    case .interactingWithEmoji:
                        return true
                    case .speakingInGroupCall:
                        return true
                    default:
                        return false
                    }
                })
            }
            
            var foundAllPeers = true
            var cachedResult: [ChatListNodePeerInputActivities.ItemId: [(EnginePeer, PeerInputActivity)]] = [:]
            previousPeerCache.with { dict -> Void in
                for (chatPeerId, activities) in activitiesByPeerId {
                    var threadId: Int64?
                    switch location {
                    case .chatList:
                        guard case .global = chatPeerId.category else {
                            continue
                        }
                    case let .forum(peerId):
                        if chatPeerId.peerId != peerId {
                            continue
                        }
                        guard case let .thread(threadIdValue) = chatPeerId.category else {
                            continue
                        }
                        threadId = threadIdValue
                    case .savedMessagesChats:
                        return
                    }
                    var cachedChatResult: [(EnginePeer, PeerInputActivity)] = []
                    for (peerId, activity) in activities {
                        if let peer = dict[peerId] {
                            cachedChatResult.append((peer, activity))
                        } else {
                            foundAllPeers = false
                            break
                        }
                        cachedResult[ChatListNodePeerInputActivities.ItemId(peerId: chatPeerId.peerId, threadId: threadId)] = cachedChatResult
                    }
                }
            }
            if foundAllPeers {
                return .single(cachedResult)
            } else {
                var dataKeys: [EnginePeer.Id] = []
                for (peerId, activities) in activitiesByPeerId {
                    dataKeys.append(peerId.peerId)
                    for activity in activities {
                        dataKeys.append(activity.0)
                    }
                }
                return engine.data.get(EngineDataMap(
                    Set(dataKeys).map {
                        TelegramEngine.EngineData.Item.Peer.Peer(id: $0)
                    }
                ))
                |> map { peerMap -> [ChatListNodePeerInputActivities.ItemId: [(EnginePeer, PeerInputActivity)]] in
                    var result: [ChatListNodePeerInputActivities.ItemId: [(EnginePeer, PeerInputActivity)]] = [:]
                    var peerCache: [EnginePeer.Id: EnginePeer] = [:]
                    for (chatPeerId, activities) in activitiesByPeerId {
                        let itemId: ChatListNodePeerInputActivities.ItemId
                        switch location {
                        case .chatList:
                            guard case .global = chatPeerId.category else {
                                continue
                            }
                            if case let .channel(channel) = peerMap[chatPeerId.peerId], channel.isForumOrMonoForum {
                                continue
                            }
                            itemId = ChatListNodePeerInputActivities.ItemId(peerId: chatPeerId.peerId, threadId: nil)
                        case let .forum(peerId):
                            if chatPeerId.peerId != peerId {
                                continue
                            }
                            guard case let .thread(threadIdValue) = chatPeerId.category else {
                                continue
                            }
                            itemId = ChatListNodePeerInputActivities.ItemId(peerId: chatPeerId.peerId, threadId: threadIdValue)
                        case .savedMessagesChats:
                            return [:]
                        }
                        
                        var chatResult: [(EnginePeer, PeerInputActivity)] = []
                        
                        for (peerId, activity) in activities {
                            if let maybePeer = peerMap[peerId], let peer = maybePeer {
                                chatResult.append((peer, activity))
                                peerCache[peerId] = peer
                            }
                        }
                        
                        result[itemId] = chatResult
                    }
                    let _ = previousPeerCache.swap(peerCache)
                    return result
                }
            }
        }
        |> map { activities -> ChatListNodePeerInputActivities? in
            return previousActivities.modify { current in
                var updated = false
                let currentList: [ChatListNodePeerInputActivities.ItemId: [(EnginePeer, PeerInputActivity)]] = current?.activities ?? [:]
                if currentList.count != activities.count {
                    updated = true
                } else {
                    outer: for (peerId, currentValue) in currentList {
                        if let value = activities[peerId] {
                            if currentValue.count != value.count {
                                updated = true
                                break outer
                            } else {
                                for i in 0 ..< currentValue.count {
                                    if currentValue[i].0 != value[i].0 {
                                        updated = true
                                        break outer
                                    }
                                    if currentValue[i].1 != value[i].1 {
                                        updated = true
                                        break outer
                                    }
                                }
                            }
                        } else {
                            updated = true
                            break outer
                        }
                    }
                }
                if updated {
                    if activities.isEmpty {
                        return nil
                    } else {
                        return ChatListNodePeerInputActivities(activities: activities)
                    }
                } else {
                    return current
                }
            }
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] activities in
            if let strongSelf = self {
                strongSelf.updateState { state in
                    var state = state
                    state.peerInputActivities = activities
                    return state
                }
            }
        })

    }

    func updateState(_ f: (ChatListNodeState) -> ChatListNodeState) {
        let state = f(self.currentState)
        if state != self.currentState {
            self.currentState = state
            self.statePromise.set(state)
        }
    }

    /// Brackets a user action's data change (CLN:1499-1517): while set, that row's coming or going animates
    /// (`chatListV2AnimatesUpdate`). Cleared 0.5 s late, generation-checked: the action's completion and the view
    /// showing its change arrive in either order.
    func setCurrentRemovingItemId(_ itemId: ChatListNodeState.ItemId?) {
        self.removingItemIdGeneration += 1
        guard itemId == nil else {
            let _ = self.removingItemId.swap(itemId)
            return
        }
        let generation = self.removingItemIdGeneration
        Queue.mainQueue().after(0.5) { [weak self] in
            guard let self, self.removingItemIdGeneration == generation else {
                return
            }
            let _ = self.removingItemId.swap(nil)
        }
    }

    /// Chats in or out of the selection (CLN:1640-1667); selecting starts edit mode.
    func togglePeersSelection(_ peers: [ChatListNodeInteraction.PeerEntry], selected: Bool) {
        self.updateState { state in
            var state = state
            if selected {
                for peerEntry in peers {
                    switch peerEntry {
                        case let .peer(peer):
                            state.selectedPeerIds.insert(peer.id)
                            state.selectedPeerMap[peer.id] = peer
                        case let .peerId(peerId):
                            state.selectedPeerIds.insert(peerId)
                    }
                }
            } else {
                for peerEntry in peers {
                    switch peerEntry {
                        case let .peer(peer):
                            state.selectedPeerIds.remove(peer.id)
                        case let .peerId(peerId):
                            state.selectedPeerIds.remove(peerId)
                    }
                }
            }
            return state
        }
        if selected && !peers.isEmpty {
            self.didBeginSelectingChats?()
        }
    }

    /// Topics in or out of the selection; selecting starts edit mode.
    func toggleThreadsSelection(_ threadIds: [Int64], selected: Bool) {
        self.updateState { state in
            var state = state
            if selected {
                for threadId in threadIds {
                    state.selectedThreadIds.insert(threadId)
                }
            } else {
                for threadId in threadIds {
                    state.selectedThreadIds.remove(threadId)
                }
            }
            return state
        }
        if selected && !threadIds.isEmpty {
            self.didBeginSelectingChats?()
        }
    }

    private func makeInteraction() -> ChatListNodeInteraction {
        let context = self.context
        let location = self.location
        let chatListFilter = self.chatListFilter
        let nodeInteraction = ChatListNodeInteraction(context: context, animationCache: context.animationCache, animationRenderer: context.animationRenderer, activateSearch: { [weak self] in
            if let strongSelf = self, let activateSearch = strongSelf.activateSearch {
                activateSearch()
            }
        }, peerSelected: { [weak self] peer, _, threadId, promoInfo, _ in
            if let strongSelf = self, let peerSelected = strongSelf.peerSelected {
                peerSelected(peer, threadId, true, true, promoInfo)
            }
        }, disabledPeerSelected: { [weak self] peer, threadId, reason in
            if let strongSelf = self, let disabledPeerSelected = strongSelf.disabledPeerSelected {
                disabledPeerSelected(peer, threadId, reason)
            }
        }, togglePeerSelected: { [weak self] peer, _ in
            guard let strongSelf = self else {
                return
            }
            if case .peers = strongSelf.mode, strongSelf.passthroughPeerSelection {
                if let strongSelf = self, let peerSelected = strongSelf.peerSelected {
                    peerSelected(peer, nil, true, true, nil)
                }
                return
            }
            var didBeginSelecting = false
            strongSelf.updateState { [weak self] state in
                var state = state
                if state.selectedPeerIds.contains(peer.id) {
                    state.selectedPeerIds.remove(peer.id)
                } else {
                    if state.selectedPeerIds.count < strongSelf.selectionLimit {
                        if state.selectedPeerIds.isEmpty {
                            didBeginSelecting = true
                        }
                        state.selectedPeerIds.insert(peer.id)
                        state.selectedPeerMap[peer.id] = peer
                    } else {
                        self?.reachedSelectionLimit?(Int32(state.selectedPeerIds.count))
                    }
                }
                return state
            }
            if didBeginSelecting {
                strongSelf.didBeginSelectingChats?()
            }
        }, togglePeersSelection: { [weak self] peers, selected in
            self?.togglePeersSelection(peers, selected: selected)
        }, additionalCategorySelected: { [weak self] id in
            self?.additionalCategorySelected?(id)
        }, messageSelected: { [weak self] peer, threadId, message, promoInfo in
            if let strongSelf = self, let peerSelected = strongSelf.peerSelected {
                var activateInput = false
                for media in message.media {
                    if let action = media as? TelegramMediaAction {
                        switch action.action {
                            case .peerJoined, .groupCreated, .channelMigratedFromGroup, .historyCleared:
                                activateInput = true
                            default:
                                break
                        }
                    }
                }
                peerSelected(peer, threadId, true, activateInput, promoInfo)
            }
        }, groupSelected: { [weak self] groupId in
            if let strongSelf = self, let groupSelected = strongSelf.groupSelected {
                groupSelected(groupId)
            }
        }, addContact: { _ in
        }, setPeerIdWithRevealedOptions: { [weak self] peerId, fromPeerId in
            if let strongSelf = self {
                strongSelf.updateState { state in
                    if (peerId == nil && fromPeerId == state.peerIdWithRevealedOptions?.peerId) || (peerId != nil && fromPeerId == nil) || (peerId == nil && fromPeerId == nil) {
                        var state = state
                        if let peerId = peerId {
                            state.peerIdWithRevealedOptions = ChatListNodeState.ItemId(peerId: peerId, threadId: nil)
                        } else {
                            state.peerIdWithRevealedOptions = nil
                        }
                        return state
                    } else {
                        return state
                    }
                }
            }
        }, setItemPinned: { [weak self] itemId, _ in
            if case let .savedMessagesChats(peerId) = location {
                if case let .peer(itemPeerId) = itemId {
                    let _ = (context.engine.peers.toggleForumChannelTopicPinned(id: peerId, threadId: itemPeerId.toInt64())
                    |> deliverOnMainQueue).start(error: { error in
                        guard let self else {
                            return
                        }
                        switch error {
                        case let .limitReached(count):
                            var replaceImpl: ((ViewController) -> Void)?
                            let controller = PremiumLimitScreen(context: context, subject: .pinnedSavedPeers, count: Int32(count), action: {
                                let premiumScreen = PremiumIntroScreen(context: context, source: .pinnedChats)
                                replaceImpl?(premiumScreen)
                                return true
                            })
                            self.push?(controller)
                            replaceImpl = { [weak controller] c in
                                controller?.replace(with: c)
                            }
                        default:
                            break
                        }
                    })
                }
            } else {
                let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
                |> deliverOnMainQueue).startStandalone(next: { peer in
                    guard let strongSelf = self else {
                        return
                    }
                    guard case let .chatList(groupId) = strongSelf.location else {
                        return
                    }
                    
                    let isPremium = peer?.isPremium ?? false
                    let location: TogglePeerChatPinnedLocation
                    if let chatListFilter = chatListFilter {
                        location = .filter(chatListFilter.id)
                    } else {
                        location = .group(groupId._asGroup())
                    }
                    let _ = (context.engine.peers.toggleItemPinned(location: location, itemId: itemId)
                    |> deliverOnMainQueue).startStandalone(next: { result in
                        if let strongSelf = self {
                            switch result {
                            case .done:
                                break
                            case let .limitExceeded(count, _):
                                if isPremium {
                                    if case .filter = location {
                                        let controller = PremiumLimitScreen(context: context, subject: .chatsPerFolder, count: Int32(count), action: {
                                            return true
                                        })
                                        strongSelf.push?(controller)
                                    } else {
                                        let controller = PremiumLimitScreen(context: context, subject: .pins, count: Int32(count), action: {
                                            return true
                                        })
                                        strongSelf.push?(controller)
                                    }
                                } else {
                                    if case .filter = location {
                                        var replaceImpl: ((ViewController) -> Void)?
                                        let controller = PremiumLimitScreen(context: context, subject: .chatsPerFolder, count: Int32(count), action: {
                                            let premiumScreen = PremiumIntroScreen(context: context, source: .pinnedChats)
                                            replaceImpl?(premiumScreen)
                                            return true
                                        })
                                        strongSelf.push?(controller)
                                        replaceImpl = { [weak controller] c in
                                            controller?.replace(with: c)
                                        }
                                    } else {
                                        var replaceImpl: ((ViewController) -> Void)?
                                        let controller = PremiumLimitScreen(context: context, subject: .pins, count: Int32(count), action: {
                                            let premiumScreen = PremiumIntroScreen(context: context, source: .pinnedChats)
                                            replaceImpl?(premiumScreen)
                                            return true
                                        })
                                        strongSelf.push?(controller)
                                        replaceImpl = { [weak controller] c in
                                            controller?.replace(with: c)
                                        }
                                    }
                                }
                            }
                        }
                    })
                })
            }
        }, setPeerMuted: { [weak self] peerId, _ in
            guard let strongSelf = self else {
                return
            }
            strongSelf.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
            let _ = (context.engine.peers.togglePeerMuted(peerId: peerId, threadId: nil)
            |> deliverOnMainQueue).startStandalone(completed: {
                self?.updateState { state in
                    var state = state
                    state.peerIdWithRevealedOptions = nil
                    return state
                }
                self?.setCurrentRemovingItemId(nil)
            })
        }, setPeerThreadMuted: { [weak self] peerId, threadId, value in
            self?.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: threadId))
            let _ = (context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: threadId, muteInterval: value ? Int32.max : 0)
            |> deliverOnMainQueue).startStandalone(completed: {
                self?.updateState { state in
                    var state = state
                    state.peerIdWithRevealedOptions = nil
                    return state
                }
                self?.setCurrentRemovingItemId(nil)
            })
        }, deletePeer: { [weak self] peerId, joined in
            self?.deletePeerChat?(peerId, joined)
        }, deletePeerThread: { [weak self] peerId, threadId in
            self?.deletePeerThread?(peerId, threadId)
        }, setPeerThreadStopped: { [weak self] peerId, threadId, isStopped in
            self?.setPeerThreadStopped?(peerId, threadId, isStopped)
        }, setPeerThreadPinned: { [weak self] peerId, threadId, isPinned in
            self?.setPeerThreadPinned?(peerId, threadId, isPinned)
        }, setPeerThreadHidden: { [weak self] peerId, threadId, isHidden in
            self?.setPeerThreadHidden?(peerId, threadId, isHidden)
        }, updatePeerGrouping: { [weak self] peerId, group in
            self?.updatePeerGrouping?(peerId, group)
        }, togglePeerMarkedUnread: { [weak self, weak context] peerId, animated in
            guard let context = context else {
                return
            }
            self?.setCurrentRemovingItemId(ChatListNodeState.ItemId(peerId: peerId, threadId: nil))
            let signal: Signal<Never, NoError>
            if case let .savedMessagesChats(parentPeerId) = location {
                // A row here is the parent's sub-chat with the peer, not the peer's own chat.
                signal = context.engine.messages.togglePeerUnreadMarkInteractively(peerId: parentPeerId, threadId: peerId.toInt64(), setToValue: nil)
            } else {
                signal = context.engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: nil)
            }
            let _ = (signal
            |> deliverOnMainQueue).startStandalone(completed: {
                self?.updateState { state in
                    var state = state
                    state.peerIdWithRevealedOptions = nil
                    return state
                }
                self?.setCurrentRemovingItemId(nil)
            })
        }, toggleArchivedFolderHiddenByDefault: { [weak self] in
            self?.toggleArchivedFolderHiddenByDefault?()
        }, toggleThreadsSelection: { [weak self] threadIds, selected in
            self?.toggleThreadsSelection(threadIds, selected: selected)
        }, hidePsa: { [weak self] id in
            self?.hidePsa?(id)
        }, activateChatPreview: { [weak self] item, threadId, node, gesture, location in
            guard let strongSelf = self else {
                return
            }
            if let activateChatPreview = strongSelf.activateChatPreview {
                activateChatPreview(item, threadId, node, gesture, location)
            } else {
                gesture?.cancel()
            }
        }, present: { [weak self] c in
            self?.present?(c)
        }, openForumThread: { [weak self] peerId, threadId in
            guard let self else {
                return
            }
            let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                guard let self, let peer else {
                    return
                }
                self.peerSelected?(peer, threadId, true, true, nil)
            })
        }, openStorageManagement: { [weak self] in
            guard let self else {
                return
            }
            let controller = self.context.sharedContext.makeStorageManagementController(context: self.context)
            self.push?(controller)
        }, openPasswordSetup: { [weak self] in
            guard let self else {
                return
            }
            Queue.mainQueue().after(0.6) { [weak self] in
                if let self {
                    let _ = self.context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.setupPassword.id).startStandalone()
                }
            }
            let controller = self.context.sharedContext.makeSetupTwoFactorAuthController(context: self.context)
            self.push?(controller)
        }, openPremiumIntro: { [weak self] in
            guard let self else {
                return
            }
            Queue.mainQueue().after(0.6) { [weak self] in
                if let self {
                    let _ = self.context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.annualPremium.id).startStandalone()
                    let _ = self.context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.upgradePremium.id).startStandalone()
                    let _ = self.context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.restorePremium.id).startStandalone()
                }
            }
            let controller = self.context.sharedContext.makePremiumIntroController(context: self.context, source: .ads, forceDark: false, dismissed: nil)
            self.push?(controller)
        }, openPremiumGift: { [weak self] peers, birthdays in
            guard let self else {
                return
            }
            if peers.count == 1, let peerId = peers.first?.id {
                let _ = (self.context.engine.payments.premiumGiftCodeOptions(peerId: nil, onlyCached: true)
                |> filter { !$0.isEmpty }
                |> deliverOnMainQueue).start(next: { giftOptions in
                    let premiumOptions = giftOptions.filter { $0.users == 1 }.map { CachedPremiumGiftOption(months: $0.months, currency: $0.currency, amount: $0.amount, botUrl: "", storeProductId: $0.storeProductId) }
                    let controller = self.context.sharedContext.makeGiftOptionsController(context: self.context, peerId: peerId, premiumOptions: premiumOptions, hasBirthday: true, completion: nil)
                    controller.navigationPresentation = .modal
                    self.push?(controller)
                })
            } else {
                let controller = self.context.sharedContext.makePremiumGiftController(context: self.context, source: .chatList(birthdays), completion: nil)
                controller.navigationPresentation = .modal
                self.push?(controller)
            }
        }, openPremiumManagement: { [weak self] in
            guard let self else {
                return
            }
            self.openPremiumManagement?()
        }, openActiveSessions: { [weak self] in
            guard let self else {
                return
            }
            
            let activeSessionsContext = self.context.engine.privacy.activeSessions()
            let _ = (activeSessionsContext.state
            |> filter { state in
                return !state.sessions.isEmpty
            }
            |> take(1)
            |> deliverOnMainQueue).startStandalone(completed: { [weak self] in
                guard let self else {
                    return
                }
                
                let recentSessionsController = self.context.sharedContext.makeRecentSessionsController(context: self.context, activeSessionsContext: activeSessionsContext)
                self.push?(recentSessionsController)
            })
        }, openBirthdaySetup: { [weak self] in
            guard let self else {
                return
            }
            self.openBirthdaySetup?()
        }, performActiveSessionAction: { [weak self] newSessionReview, isPositive in
            guard let self else {
                return
            }
            
            if isPositive {
                let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                
                let animationBackgroundColor: UIColor
                if presentationData.theme.overallDarkAppearance {
                    animationBackgroundColor = presentationData.theme.rootController.tabBar.backgroundColor
                } else {
                    animationBackgroundColor = UIColor(rgb: 0x474747)
                }
                self.present?(UndoOverlayController(presentationData: presentationData, content: .universal(animation: "anim_success", scale: 1.0, colors: ["info1.info1.stroke": animationBackgroundColor, "info2.info2.Fill": animationBackgroundColor], title: presentationData.strings.ChatList_SessionReview_ConfirmToastTitle, text: presentationData.strings.ChatList_SessionReview_ConfirmToastText, customUndoText: nil, timeout: 5), elevatedLayout: false, action: { [weak self] action in
                    switch action {
                    case .info:
                        self?.interaction?.openActiveSessions()
                    default:
                        break
                    }
                    
                    return true
                }))
                
                let _ = self.context.engine.privacy.confirmNewSessionReview(id: newSessionReview.id).startStandalone()
            } else {
                self.push?(NewSessionInfoScreen(context: self.context, newSessionReview: newSessionReview))
                
                #if DEBUG
                #else
                let _ = self.context.engine.privacy.terminateAnotherSession(id: newSessionReview.id).startStandalone()
                #endif
            }
        }, performBotConnectionReviewAction: { [weak self] newBotConnectionReview, isPositive in
            guard let self else {
                return
            }
            
            if isPositive {
                let _ = self.context.engine.accountData.confirmBotConnectionReview(botId: newBotConnectionReview.botId).startStandalone()
            } else {
                chatListDismissNewBotConnectionReview(context: self.context, botId: newBotConnectionReview.botId)
            }
        }, openChatFolderUpdates: { [weak self] in
            guard let self else {
                return
            }
            let _ = (self.chatFolderUpdates.get()
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] result in
                guard let self, let result else {
                    return
                }
                
                self.push?(ChatFolderLinkPreviewScreen(context: self.context, subject: .updates(result), contents: result.chatFolderLinkContents))
            })
        }, hideChatFolderUpdates: { [weak self] in
            guard let self else {
                return
            }
            let _ = (self.chatFolderUpdates.get()
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] result in
                guard let self, let result else {
                    return
                }
                
                if let localFilterId = result.chatFolderLinkContents.localFilterId {
                    let _ = self.context.engine.peers.hideChatFolderUpdates(folderId: localFilterId).startStandalone()
                }
            })
        }, openStories: { [weak self] subject, itemNode in
            guard let self else {
                return
            }
            self.openStories?(subject, itemNode)
        }, openCommunity: { [weak self] communityId in
            guard let self else {
                return
            }
            self.openCommunity?(communityId)
        }, ungroupCommunity: { [weak self] communityId in
            guard let self else {
                return
            }
            self.ungroupCommunity?(communityId)
        }, openStarsTopup: { [weak self] amount in
            guard let self else {
                return
            }
            self.openStarsTopup?(amount)
        }, editPeer: { _ in
        }, openWebApp: { [weak self] user in
            guard let self else {
                return
            }
            self.openWebApp?(user)
        }, openPhotoSetup: { [weak self] in
            guard let self else {
                return
            }
            self.openPhotoSetup?()
        }, openAdInfo: { [weak self] node, adPeer in
            self?.openAdInfo?(node, adPeer)
        }, openAccountFreezeInfo: { [weak self] in
            self?.openAccountFreezeInfo?()
        }, openUrl: { [weak self] url in
            guard let self else {
                return
            }
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            context.sharedContext.openExternalUrl(context: self.context, urlContext: .generic, url: url, forceExternal: false, presentationData: presentationData, navigationController: self.context.sharedContext.mainWindow?.viewController as? NavigationController, dismissInput: {})
        })
        nodeInteraction.isInlineMode = isInlineMode
        nodeInteraction.isSideListMode = isSideList
        nodeInteraction.openSideListAllThreads = { [weak self] in
            self?.sideListAllThreadsSelected?()
        }
        return nodeInteraction
    }
}
