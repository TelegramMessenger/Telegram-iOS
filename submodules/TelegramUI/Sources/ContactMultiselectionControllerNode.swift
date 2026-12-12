import Display
import UIKit
import AsyncDisplayKit
import TelegramCore
import TelegramStringFormatting
import SwiftSignalKit
import TelegramPresentationData
import MergeLists
import AccountContext
import ContactListUI
import NavigationBarNode
import ChatListUI
import AnimationCache
import MultiAnimationRenderer
import EditableTokenListNode
import ContextUI
import ComponentFlow
import MultilineTextComponent
import CheckComponent
import ButtonComponent
import EdgeEffect

private struct SearchResultEntry: Identifiable {
    let index: Int
    let peer: EnginePeer

    var stableId: Int64 {
        return self.peer.id.toInt64()
    }

    static func ==(lhs: SearchResultEntry, rhs: SearchResultEntry) -> Bool {
        return lhs.index == rhs.index && lhs.peer == rhs.peer
    }

    static func <(lhs: SearchResultEntry, rhs: SearchResultEntry) -> Bool {
        return lhs.index < rhs.index
    }
}

enum ContactMultiselectionContentNode {
    case contacts(ContactListNode)
    case chats(ChatListNode)
    
    var node: ASDisplayNode {
        switch self {
        case let .contacts(contacts):
            return contacts
        case let .chats(chats):
            return chats
        }
    }
}

final class ContactMultiselectionControllerNode: ASDisplayNode {
    private let navigationBar: NavigationBar?
    let contentNode: ContactMultiselectionContentNode
    let tokenListNode: EditableTokenListNode
    var searchResultsNode: ContactListNode?
    
    private let context: AccountContext
    private let mode: ContactMultiselectionControllerMode
    
    private var containerLayout: (ContainerViewLayout, CGFloat, CGFloat)?
    
    var requestDeactivateSearch: (() -> Void)?
    var requestOpenPeerFromSearch: ((ContactListPeerId) -> Void)?
    var openPeer: ((ContactListPeer) -> Void)?
    var openPeerMore: ((ContactListPeer, ASDisplayNode?, ContextGesture?) -> Void)?
    var openDisabledPeer: ((EnginePeer, ChatListDisabledPeerReason) -> Void)?
    var removeSelectedPeer: ((ContactListPeerId) -> Void)?
    var removeSelectedCategory: ((Int) -> Void)?
    var additionalCategorySelected: ((Int) -> Void)?
    var complete: (() -> Void)?
    
    var editableTokens: [EditableTokenListToken] = []
    
    private let searchResultsReadyDisposable = MetaDisposable()
    var dismiss: (() -> Void)?
    
    private var presentationData: PresentationData
    
    private let animationCache: AnimationCache
    private let animationRenderer: MultiAnimationRenderer
    
    private let footerPanelNode: FooterPanelNode?
    
    private let isPeerEnabled: ((EnginePeer) -> Bool)?
    private let onlyWriteable: Bool
    private let isGroupInvitation: Bool

    var isCallVideoOptionSelected: Bool {
        return self.footerPanelNode?.isCheckOptionSelected ?? false
    }
    
    init(navigationBar: NavigationBar?, context: AccountContext, presentationData: PresentationData, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, mode: ContactMultiselectionControllerMode, isPeerEnabled: ((EnginePeer) -> Bool)?, attemptDisabledItemSelection: ((EnginePeer, ChatListDisabledPeerReason) -> Void)?, options: Signal<[ContactListAdditionalOption], NoError>, filters: [ContactListFilter], onlyWriteable: Bool, isGroupInvitation: Bool, limit: Int32?, reachedSelectionLimit: ((Int32) -> Void)?, present: @escaping (ViewController, Any?) -> Void) {
        self.navigationBar = navigationBar
        
        self.context = context
        self.presentationData = presentationData
        self.mode = mode
        
        self.animationCache = context.animationCache
        self.animationRenderer = context.animationRenderer
        
        self.isPeerEnabled = isPeerEnabled
        self.onlyWriteable = onlyWriteable
        self.isGroupInvitation = isGroupInvitation
        
        var proceedImpl: (() -> Void)?
        
        var placeholder: String
        var shortPlaceholder: String?
        var includeChatList = false
        switch mode {
        case let .peerSelection(_, searchGroups, searchChannels):
            includeChatList = searchGroups || searchChannels
            if searchGroups {
                placeholder = self.presentationData.strings.Contacts_SearchUsersAndGroupsLabel
            } else {
                placeholder = self.presentationData.strings.Contacts_SearchLabel
            }
            self.footerPanelNode = nil
        case .premiumGifting:
            placeholder = self.presentationData.strings.Premium_Gift_ContactSelection_Placeholder
            shortPlaceholder = self.presentationData.strings.Common_Search
            self.footerPanelNode = FooterPanelNode(theme: self.presentationData.theme, strings: self.presentationData.strings, action: {
                proceedImpl?()
            }, checkOptionTitle: nil)
        case .requestedUsersSelection:
            placeholder = self.presentationData.strings.RequestPeer_SelectUsers_SearchPlaceholder
            self.footerPanelNode = FooterPanelNode(theme: self.presentationData.theme, strings: self.presentationData.strings, action: {
                proceedImpl?()
            }, checkOptionTitle: nil)
        case let .groupCreation(isCall):
            if isCall {
                placeholder = self.presentationData.strings.NewCall_SearchPlaceholder
                self.footerPanelNode = FooterPanelNode(theme: self.presentationData.theme, strings: self.presentationData.strings, action: {
                    proceedImpl?()
                }, checkOptionTitle: self.presentationData.strings.NewCall_VideoOption)
            } else {
                placeholder = self.presentationData.strings.Compose_TokenListPlaceholder    
                self.footerPanelNode = nil
            }
        default:
            placeholder = self.presentationData.strings.Compose_TokenListPlaceholder
            self.footerPanelNode = nil
        }
        
        if case let .chatSelection(chatSelection) = mode {
            let placeholderValue = chatSelection.searchPlaceholder
            let selectedChats = chatSelection.selectedChats
            let additionalCategories = chatSelection.additionalCategories
            let chatListFilters = chatSelection.chatListFilters
            
            var chatListFilter: ChatListFilter?
            if chatSelection.onlyUsers {
                chatListFilter = .filter(id: Int32.max, title: ChatFolderTitle(text: "", entities: [], enableAnimations: true), emoticon: nil, data: ChatListFilterData(
                    isShared: false,
                    hasSharedLinks: false,
                    categories: [.contacts, .nonContacts],
                    excludeMuted: false,
                    excludeRead: false,
                    excludeArchived: false,
                    includePeers: ChatListFilterIncludePeers(),
                    excludePeers: [],
                    color: nil
                ))
            } else if chatSelection.disableChannels || chatSelection.disableBots {
                var categories: ChatListFilterPeerCategories = [.contacts, .nonContacts, .groups, .bots, .channels]
                if chatSelection.disableContacts {
                    categories.remove(.contacts)
                }
                if chatSelection.disableChannels {
                    categories.remove(.channels)
                }
                if chatSelection.disableChannels {
                    categories.remove(.bots)
                }
                
                chatListFilter = .filter(id: Int32.max, title: ChatFolderTitle(text: "", entities: [], enableAnimations: true), emoticon: nil, data: ChatListFilterData(
                    isShared: false,
                    hasSharedLinks: false,
                    categories: categories,
                    excludeMuted: false,
                    excludeRead: false,
                    excludeArchived: false,
                    includePeers: ChatListFilterIncludePeers(),
                    excludePeers: [],
                    color: nil
                ))
            }
            
            placeholder = placeholderValue
            let chatListNode = ChatListNode(context: context, location: .chatList(groupId: .root), chatListFilter: chatListFilter, previewing: false, fillPreloadItems: false, mode: .peers(filter: [.excludeSecretChats], isSelecting: true, additionalCategories: additionalCategories?.categories ?? [], topPeers: [], chatListFilters: chatListFilters, displayAutoremoveTimeout: chatSelection.displayAutoremoveTimeout, displayPresence: chatSelection.displayPresence), isPeerEnabled: isPeerEnabled, theme: self.presentationData.theme, fontSize: self.presentationData.listsFontSize, strings: self.presentationData.strings, dateTimeFormat: self.presentationData.dateTimeFormat, nameSortOrder: self.presentationData.nameSortOrder, nameDisplayOrder: self.presentationData.nameDisplayOrder, animationCache: self.animationCache, animationRenderer: self.animationRenderer, disableAnimations: true, isInlineMode: false, autoSetReady: true, isMainTab: false)
            chatListNode.passthroughPeerSelection = true
            chatListNode.disabledPeerSelected = { peer, _, reason in
                attemptDisabledItemSelection?(peer, reason)
            }
            if let limit = limit {
                chatListNode.selectionLimit = limit
                chatListNode.reachedSelectionLimit = reachedSelectionLimit
            }
            chatListNode.accessibilityPageScrolledString = { row, count in
                return presentationData.strings.VoiceOver_ScrollStatus(row, count).string
            }
            chatListNode.updateState { state in
                var state = state
                for peerId in selectedChats {
                    state.selectedPeerIds.insert(peerId)
                }
                if let additionalCategories = additionalCategories {
                    for id in additionalCategories.selectedCategories {
                        state.selectedAdditionalCategoryIds.insert(id)
                    }
                }
                return state
            }
            self.contentNode = .chats(chatListNode)
        } else {
            let displayTopPeers: ContactListPresentation.TopPeers
            var selectedPeers: [EnginePeer.Id] = []
            if case let .premiumGifting(birthdays, selectToday, hasActions) = mode {
                if let birthdays {
                    let currentDate = Date()
                    let currentTimeZone = TimeZone.current
                    var sections: [(String, [EnginePeer.Id], Bool)] = []
                    var todayPeers: [EnginePeer.Id] = []
                    var yesterdayPeers: [EnginePeer.Id] = []
                    var tomorrowPeers: [EnginePeer.Id] = []
                    
                    for (peerId, birthday) in birthdays {
                        switch relativeDateForBirthday(birthday, relativeTo: currentDate, timeZone: currentTimeZone) {
                        case .today:
                            todayPeers.append(peerId)
                            if selectToday {
                                selectedPeers.append(peerId)
                            }
                        case .yesterday:
                            yesterdayPeers.append(peerId)
                        case .tomorrow:
                            tomorrowPeers.append(peerId)
                        case nil:
                            break
                        }
                    }
                    
                    if !todayPeers.isEmpty {
                        sections.append((presentationData.strings.Premium_Gift_ContactSelection_BirthdayToday, todayPeers, hasActions))
                    }
                    if !yesterdayPeers.isEmpty {
                        sections.append((presentationData.strings.Premium_Gift_ContactSelection_BirthdayYesterday, yesterdayPeers, hasActions))
                    }
                    if !tomorrowPeers.isEmpty {
                        sections.append((presentationData.strings.Premium_Gift_ContactSelection_BirthdayTomorrow, tomorrowPeers, hasActions))
                    }
                    
                    displayTopPeers = .custom(showSelf: false, selfSubtitle: nil, sections: sections)
                } else {
                    displayTopPeers = .recent
                }
            } else if case .requestedUsersSelection = mode {
                displayTopPeers = .recent
            } else {
                displayTopPeers = .none
            }
            
            let presentation: Signal<ContactListPresentation, NoError> = options
            |> map { options in
                return .natural(options: options, includeChatList: includeChatList, topPeers: displayTopPeers)
            }
            
            let contactListNode = ContactListNode(context: context, updatedPresentationData: updatedPresentationData, presentation: presentation, filters: filters, onlyWriteable: onlyWriteable, isGroupInvitation: isGroupInvitation, isPeerEnabled: isPeerEnabled, selectionState: ContactListNodeGroupSelectionState())
            self.contentNode = .contacts(contactListNode)
            
            if !selectedPeers.isEmpty {
                contactListNode.updateSelectionState { state in
                    var state = state ?? ContactListNodeGroupSelectionState()
                    for peerId in selectedPeers {
                        state = state.withToggledPeerId(.peer(peerId))
                    }
                    return state
                }
            }
        }
        
        self.tokenListNode = EditableTokenListNode(context: self.context, theme: self.presentationData.theme, placeholder: placeholder, shortPlaceholder: shortPlaceholder)
        
        super.init()
        
        self.setViewBlock({
            return UITracingLayerView()
        })
        
        self.backgroundColor = self.presentationData.theme.chatList.backgroundColor
        
        self.addSubnode(self.contentNode.node)
        self.navigationBar?.additionalContentNode.addSubnode(self.tokenListNode)
        // The token field under the bar is read by VoiceOver after the bar's buttons.
        (self.navigationBar as? NavigationBarNode)?.exposesAdditionalContentToAccessibility = true
        
        switch self.contentNode {
        case let .contacts(contactsNode):
            contactsNode.openPeer = { [weak self] peer, action, sourceNode, gesture in
                if case .more = action {
                    self?.openPeerMore?(peer, sourceNode, gesture)
                } else {
                    self?.openPeer?(peer)
                }
            }
            contactsNode.openDisabledPeer = { [weak self] peer, reason in
                guard let self else {
                    return
                }
                self.openDisabledPeer?(peer, reason)
            }
            contactsNode.suppressPermissionWarning = { [weak self] in
                if let strongSelf = self {
                    strongSelf.context.sharedContext.presentContactsWarningSuppression(context: strongSelf.context, present: { c, a in
                        present(c, a)
                    })
                }
            }
        case let .chats(chatsNode):
            chatsNode.peerSelected = { [weak self] peer, _, _, _, _ in
                self?.openPeer?(.peer(peer: peer, isGlobal: false, participantCount: nil))
            }
            chatsNode.additionalCategorySelected = { [weak self] id in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.additionalCategorySelected?(id)
            }
        }
        
        let searchText = ValuePromise<String>()
        
        self.tokenListNode.deleteToken = { [weak self] id in
            if let id = id as? EnginePeer.Id {
                self?.removeSelectedPeer?(ContactListPeerId.peer(id))
            } else if let id = id as? Int {
                self?.removeSelectedCategory?(id)
            }
        }
        
        self.tokenListNode.textUpdated = { [weak self] text in
            if let strongSelf = self {
                searchText.set(text)
                if text.isEmpty {
                    if let searchResultsNode = strongSelf.searchResultsNode {
                        searchResultsNode.removeFromSupernode()
                        strongSelf.searchResultsNode = nil
                    }
                    // VoiceOver: the list under the search results is read again once they are gone.
                    strongSelf.contentNode.node.accessibilityElementsHidden = false
                } else {
                    if strongSelf.searchResultsNode == nil {
                        var selectionState: ContactListNodeGroupSelectionState?
                        switch strongSelf.contentNode {
                        case let .contacts(contactsNode):
                            contactsNode.updateSelectionState { state in
                                selectionState = state
                                return state
                            }
                        case let .chats(chatsNode):
                            selectionState = ContactListNodeGroupSelectionState()
                            for peerId in chatsNode.currentState.selectedPeerIds {
                                selectionState = selectionState?.withToggledPeerId(.peer(peerId))
                            }
                        }
                        var searchChatList = false
                        var searchGroups = false
                        var searchChannels = false
                        var globalSearch = false
                        var displaySavedMessages = true
                        var filters = filters
                        switch mode {
                        case .groupCreation, .channelCreation:
                            globalSearch = true
                        case let .peerSelection(searchChatListValue, searchGroupsValue, searchChannelsValue):
                            searchChatList = searchChatListValue
                            searchGroups = searchGroupsValue
                            searchChannels = searchChannelsValue
                            globalSearch = true
                        case let .chatSelection(chatSelection):
                            if chatSelection.onlyUsers {
                                searchChatList = true
                                searchGroups = false
                                searchChannels = false
                                displaySavedMessages = false
                                filters.append(.excludeSelf)
                            } else {
                                searchChatList = true
                                searchGroups = true
                                searchChannels = !chatSelection.disableChannels
                            }
                            globalSearch = false
                        case .premiumGifting, .requestedUsersSelection:
                            searchChatList = true
                        }
                        let searchResultsNode = ContactListNode(context: context, updatedPresentationData: updatedPresentationData, presentation: .single(.search(ContactListPresentation.Search(
                                signal: searchText.get(),
                                searchChatList: searchChatList,
                                searchDeviceContacts: false,
                                searchGroups: searchGroups,
                                searchChannels: searchChannels,
                                globalSearch: globalSearch,
                                displaySavedMessages: displaySavedMessages
                        ))), filters: filters, onlyWriteable: strongSelf.onlyWriteable, isGroupInvitation: strongSelf.isGroupInvitation, isPeerEnabled: strongSelf.isPeerEnabled, selectionState: selectionState, isSearch: true)
                        searchResultsNode.openPeer = { peer, _, _, _ in
                            self?.tokenListNode.setText("")
                            self?.openPeer?(peer)
                        }
                        searchResultsNode.openDisabledPeer = { peer, reason in
                            guard let self else {
                                return
                            }
                            self.openDisabledPeer?(peer, reason)
                        }
                        strongSelf.searchResultsNode = searchResultsNode
                        searchResultsNode.enableUpdates = true
                        searchResultsNode.backgroundColor = strongSelf.presentationData.theme.chatList.backgroundColor
                        if let (layout, navigationBarHeight, actualNavigationBarHeight) = strongSelf.containerLayout {
                            var insets = layout.insets(options: [.input])
                            insets.top += navigationBarHeight
                            insets.top += strongSelf.tokenListNode.bounds.size.height
                            insets.top += 10.0 + 10.0
                            
                            var headerInsets = layout.insets(options: [.input])
                            headerInsets.top += actualNavigationBarHeight
                            headerInsets.top += strongSelf.tokenListNode.bounds.size.height
                            searchResultsNode.containerLayoutUpdated(ContainerViewLayout(size: layout.size, metrics: layout.metrics, deviceMetrics: layout.deviceMetrics, intrinsicInsets: insets, safeInsets: layout.safeInsets, reservedCorners: layout.reservedCorners, division: layout.division, additionalInsets: layout.additionalInsets, statusBarHeight: layout.statusBarHeight, inputHeight: layout.inputHeight, inputHeightIsInteractivellyChanging: layout.inputHeightIsInteractivellyChanging, inVoiceOver: layout.inVoiceOver, presentedInFormSheet: layout.presentedInFormSheet), headerInsets: headerInsets, storiesInset: 0.0, transition: .immediate)
                            searchResultsNode.frame = CGRect(origin: CGPoint(), size: layout.size)
                        }
                        
                        strongSelf.searchResultsReadyDisposable.set((searchResultsNode.ready |> deliverOnMainQueue).startStrict(next: { _ in
                            if let strongSelf = self, let searchResultsNode = strongSelf.searchResultsNode {
                                strongSelf.insertSubnode(searchResultsNode, aboveSubnode: strongSelf.contentNode.node)
                                // VoiceOver: the opaque results cover the list; only the results are read.
                                strongSelf.contentNode.node.accessibilityElementsHidden = true
                            }
                        }))
                    }
                }
            }
        }
        self.tokenListNode.textReturned = { [weak self] in
            self?.complete?()
        }
        
        if let footerPanelNode = self.footerPanelNode {
            proceedImpl = { [weak self] in
                self?.complete?()
            }
            self.addSubnode(footerPanelNode)
        }
    }
    
    deinit {
        self.searchResultsReadyDisposable.dispose()
    }
    
    func updatePresentationData(_ presentationData: PresentationData) {
        self.presentationData = presentationData
        self.backgroundColor = presentationData.theme.chatList.backgroundColor
        if case let .chats(chatListNode) = self.contentNode {
            chatListNode.accessibilityPageScrolledString = { row, count in
                return presentationData.strings.VoiceOver_ScrollStatus(row, count).string
            }
        }
    }
    
    func scrollToTop() {
        switch self.contentNode {
        case let .contacts(contactsNode):
            contactsNode.scrollToTop()
        case let .chats(chatsNode):
            chatsNode.scrollToPosition(.top(adjustForTempInset: false))
        }
    }
    
    func containerLayoutUpdated(_ layout: ContainerViewLayout, navigationBarHeight: CGFloat, actualNavigationBarHeight: CGFloat, transition: ContainedViewLayoutTransition) -> CGFloat {
        self.containerLayout = (layout, navigationBarHeight, actualNavigationBarHeight)
        
        var insets = layout.insets(options: [.input])
        insets.top += navigationBarHeight
        insets.top += 10.0
                
        // Per side: on iPhone Duo the right inset is the side strip, beside the status corner.
        let tokenListWidth = layout.size.width - 16.0 * 2.0 - layout.safeInsets.left - layout.safeInsets.right
        let tokenListHeight = self.tokenListNode.updateLayout(tokens: self.editableTokens, width: tokenListWidth, leftInset: 0.0, rightInset: 0.0, transition: transition)
        
        transition.updateFrame(node: self.tokenListNode, frame: CGRect(origin: CGPoint(x: 16.0 + layout.safeInsets.left, y: insets.top), size: CGSize(width: tokenListWidth, height: tokenListHeight)))
        
        var headerInsets = layout.insets(options: [.input])
        headerInsets.top += actualNavigationBarHeight
        
        headerInsets.top += 10.0 + tokenListHeight + 8.0
        insets = headerInsets
        
        if let footerPanelNode = self.footerPanelNode {
            var count = 0
            if case let .contacts(contactListNode) = self.contentNode {
                count = contactListNode.selectionState?.selectedPeerIndices.count ?? 0
            }
            if case let .groupCreation(isCall) = self.mode, isCall {
                if count == 0 {
                    // Don't set anything to prevent state update
                } else if count <= 1 {
                    let callTitle: String
                    if case let .contacts(contactListNode) = self.contentNode, let peer = contactListNode.selectedPeers.first, case let .peer(peer, _, _) = peer {
                        callTitle = self.presentationData.strings.NewCall_ActionCallSingle(peer.compactDisplayTitle).string
                    } else {
                        callTitle = self.presentationData.strings.NewCall_ActionCallMultiple
                    }
                    footerPanelNode.content = FooterPanelNode.Content(title: callTitle, badge: 0)
                } else {
                    footerPanelNode.content = FooterPanelNode.Content(title: self.presentationData.strings.NewCall_ActionCallMultiple, badge: count)
                }
            } else {
                footerPanelNode.content = FooterPanelNode.Content(title: self.presentationData.strings.Premium_Gift_ContactSelection_Proceed, badge: count)
            }
            // The bottom button spans iPhone Duo's side strip; it keeps clear only of a corner block at the bottom.
            // The panel node's frame covers the edge effect above the button too: the list scrolls under it, and only
            // `panelHeight` (the button, the check option row and the bottom inset) is added to the list's inset.
            let bottomInsets = layout.bottomEdgeSideInsets()
            let (panelHeight, panelFrameHeight) = footerPanelNode.updateLayout(width: layout.size.width, leftInset: bottomInsets.left, rightInset: bottomInsets.right, bottomInset: headerInsets.bottom, transition: transition)
            if count == 0 {
                transition.updateFrame(node: footerPanelNode, frame: CGRect(origin: CGPoint(x: 0.0, y: layout.size.height), size: CGSize(width: layout.size.width, height: panelFrameHeight)))
            } else {
                insets.bottom = panelHeight + 8.0
                transition.updateFrame(node: footerPanelNode, frame: CGRect(origin: CGPoint(x: 0.0, y: layout.size.height - panelFrameHeight), size: CGSize(width: layout.size.width, height: panelFrameHeight)))
            }
        }
        
        switch self.contentNode {
        case let .contacts(contactsNode):
            contactsNode.containerLayoutUpdated(ContainerViewLayout(size: layout.size, metrics: layout.metrics, deviceMetrics: layout.deviceMetrics, intrinsicInsets: insets, safeInsets: layout.safeInsets, reservedCorners: layout.reservedCorners, division: layout.division, additionalInsets: layout.additionalInsets, statusBarHeight: layout.statusBarHeight, inputHeight: layout.inputHeight, inputHeightIsInteractivellyChanging: layout.inputHeightIsInteractivellyChanging, inVoiceOver: layout.inVoiceOver, presentedInFormSheet: layout.presentedInFormSheet), headerInsets: headerInsets, storiesInset: 0.0, transition: transition)
        case let .chats(chatsNode):
            var combinedInsets = insets
            combinedInsets.left += layout.safeInsets.left
            combinedInsets.right += layout.safeInsets.right
            let (duration, curve) = listViewAnimationDurationAndCurve(transition: transition)
            let updateSizeAndInsets = ListViewUpdateSizeAndInsets(size: layout.size, insets: combinedInsets, headerInsets: headerInsets, duration: duration, curve: curve)
            chatsNode.updateLayout(transition: transition, updateSizeAndInsets: updateSizeAndInsets, visibleTopInset: updateSizeAndInsets.insets.top, originalTopInset: updateSizeAndInsets.insets.top, storiesInset: 0.0, inlineNavigationLocation: nil, inlineNavigationTransitionFraction: 0.0)
        }
        self.contentNode.node.frame = CGRect(origin: CGPoint(), size: layout.size)
        
        if let searchResultsNode = self.searchResultsNode {
            searchResultsNode.containerLayoutUpdated(ContainerViewLayout(size: layout.size, metrics: layout.metrics, deviceMetrics: layout.deviceMetrics, intrinsicInsets: insets, safeInsets: layout.safeInsets, reservedCorners: layout.reservedCorners, division: layout.division, additionalInsets: layout.additionalInsets, statusBarHeight: layout.statusBarHeight, inputHeight: layout.inputHeight, inputHeightIsInteractivellyChanging: layout.inputHeightIsInteractivellyChanging, inVoiceOver: layout.inVoiceOver, presentedInFormSheet: layout.presentedInFormSheet), headerInsets: headerInsets, storiesInset: 0.0, transition: transition)
            searchResultsNode.frame = CGRect(origin: CGPoint(), size: layout.size)
        }

        return tokenListHeight
    }
    
    func animateIn() {
        self.layer.animatePosition(from: CGPoint(x: self.layer.position.x, y: self.layer.position.y + self.layer.bounds.size.height), to: self.layer.position, duration: 0.5, timingFunction: kCAMediaTimingFunctionSpring)
    }
    
    func animateOut(completion: (() -> Void)?) {
        self.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: self.layer.bounds.size.height), duration: 0.2, timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, removeOnCompletion: false, additive: true, completion: { [weak self] _ in
            if let strongSelf = self {
                strongSelf.dismiss?()
                completion?()
            }
        })
    }
}


private final class FooterPanelNode: ASDisplayNode {
    struct Content: Equatable {
        let title: String
        let badge: Int

        init(title: String, badge: Int) {
            self.title = title
            self.badge = badge
        }
    }
    
    private let theme: PresentationTheme
    private let strings: PresentationStrings
    private let action: () -> Void

    private let checkOptionTitle: String?
    private var checkOptionButton: HighlightTrackingButton?
    private var checkOptionText: ComponentView<Empty>?
    private var checkOptionControl: ComponentView<Empty>?
    
    private let edgeEffectView: EdgeEffectView
    /// Under the edge effect when it is raised above the check option row: the row's height, filled solid (as the share
    /// sheet's `bottomEdgeEffectExtension` does).
    private let edgeEffectFillView: UIView
    private let button = ComponentView<Empty>()

    private(set) var isCheckOptionSelected: Bool = false
    
    private var validLayout: (CGFloat, CGFloat, CGFloat, CGFloat)?
    // The top of the interactive part (check option row or button), in this node's coordinates; above it is the
    // edge effect, which passes touches through to the list.
    private var interactiveMinY: CGFloat = 0.0
    
    var content: Content {
        didSet {
            if self.content != oldValue {
                if let (width, leftInset, rightInset, bottomInset) = self.validLayout {
                    let _ = self.updateLayout(width: width, leftInset: leftInset, rightInset: rightInset, bottomInset: bottomInset, transition: .immediate)
                }
            }
        }
    }
    
    init(theme: PresentationTheme, strings: PresentationStrings, action: @escaping () -> Void, checkOptionTitle: String?) {
        self.theme = theme
        self.strings = strings
        self.action = action
        self.checkOptionTitle = checkOptionTitle

        self.edgeEffectView = EdgeEffectView()
        self.edgeEffectView.isUserInteractionEnabled = false
        self.edgeEffectFillView = UIView()
        self.edgeEffectFillView.isUserInteractionEnabled = false

        self.content = Content(title: self.strings.Premium_Gift_ContactSelection_Proceed, badge: 0)
        
        super.init()
    }
    
    override func didLoad() {
        super.didLoad()
        self.view.insertSubview(self.edgeEffectView, at: 0)
        self.view.insertSubview(self.edgeEffectFillView, at: 0)
    }

    @objc private func checkOptionButtonPressed() {
        self.isCheckOptionSelected = !self.isCheckOptionSelected
        if let validLayout = self.validLayout {
            let _ = self.updateLayout(width: validLayout.0, leftInset: validLayout.1, rightInset: validLayout.2, bottomInset: validLayout.3, transition: .animated(duration: 0.2, curve: .easeInOut))
        }
    }
    
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        return point.y >= self.interactiveMinY && self.bounds.contains(point)
    }
    
    /// Returns the height the panel occupies above the screen's bottom edge (`panelHeight`, for the list's bottom
    /// inset) and the height of this node's frame (`frameHeight`), which adds the edge effect's fade above it.
    func updateLayout(width: CGFloat, leftInset: CGFloat, rightInset: CGFloat, bottomInset: CGFloat, transition: ContainedViewLayoutTransition) -> (panelHeight: CGFloat, frameHeight: CGFloat) {
        let hadLayout = self.validLayout != nil
        self.validLayout = (width, leftInset, rightInset, bottomInset)

        let buttonHeight: CGFloat = 52.0
        let edgeEffectSpacing: CGFloat = 36.0
        let buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: bottomInset, innerDiameter: buttonHeight, sideInset: 30.0)
        
        var height = buttonHeight + buttonInsets.bottom

        var buttonOffset: CGFloat = 0.0
        if let checkOptionTitle = self.checkOptionTitle {
            let checkSpacing: CGFloat = 10.0

            let checkOptionButton: HighlightTrackingButton
            if let current = self.checkOptionButton {
                checkOptionButton = current
            } else {
                checkOptionButton = HighlightTrackingButton()
                self.checkOptionButton = checkOptionButton
                self.view.addSubview(checkOptionButton)
                checkOptionButton.addTarget(self, action: #selector(self.checkOptionButtonPressed), for: .touchUpInside)
            }
            
            let checkOptionText: ComponentView<Empty>
            if let current = self.checkOptionText {
                checkOptionText = current
            } else {
                checkOptionText = ComponentView()
                self.checkOptionText = checkOptionText
            }

            let checkOptionControl: ComponentView<Empty>
            if let current = self.checkOptionControl {
                checkOptionControl = current
            } else {
                checkOptionControl = ComponentView()
                self.checkOptionControl = checkOptionControl
            }

            let checkOptionTextSize = checkOptionText.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: checkOptionTitle, font: Font.regular(13.0), textColor: theme.rootController.navigationBar.primaryTextColor))
                )),
                environment: {},
                containerSize: CGSize(width: width - leftInset - rightInset - checkSpacing - 20.0, height: 100.0)
            )

            let checkTheme = CheckComponent.Theme(
                backgroundColor: self.theme.list.itemCheckColors.fillColor,
                strokeColor: self.theme.list.itemCheckColors.foregroundColor,
                borderColor: self.theme.list.itemCheckColors.strokeColor,
                overlayBorder: false,
                hasInset: false,
                hasShadow: false
            )
            let checkOptionControlSize = checkOptionControl.update(
                transition: transition.isAnimated ? .easeInOut(duration: 0.2) : .immediate,
                component: AnyComponent(CheckComponent(
                    theme: checkTheme,
                    size: CGSize(width: 18.0, height: 18.0),
                    selected: self.isCheckOptionSelected
                )),
                environment: {},
                containerSize: CGSize(width: 18.0, height: 18.0)
            )

            let checkContentWidth = checkOptionControlSize.width + checkSpacing + checkOptionTextSize.width
            let checkContentHeight = 49.0

            let checkOptionControlFrame = CGRect(origin: CGPoint(x: leftInset + floor((width - leftInset - rightInset - checkContentWidth) * 0.5), y: floor(checkContentHeight - checkOptionControlSize.height) * 0.5), size: checkOptionControlSize)
            let checkOptionTextFrame = CGRect(origin: CGPoint(x: checkOptionControlFrame.maxX + checkSpacing, y: floor((checkContentHeight - checkOptionTextSize.height) * 0.5)), size: checkOptionTextSize)

            if let checkOptionControlView = checkOptionControl.view {
                if checkOptionControlView.superview == nil {
                    checkOptionControlView.isUserInteractionEnabled = false
                    checkOptionButton.addSubview(checkOptionControlView)
                }
                checkOptionControlView.frame = checkOptionControlFrame
            }

            if let checkOptionTextView = checkOptionText.view {
                if checkOptionTextView.superview == nil {
                    checkOptionTextView.isUserInteractionEnabled = false
                    checkOptionButton.addSubview(checkOptionTextView)
                }
                checkOptionTextView.frame = checkOptionTextFrame
            }

            checkOptionButton.frame = CGRect(origin: CGPoint(x: 0.0, y: edgeEffectSpacing), size: CGSize(width: width, height: checkContentHeight))

            height += checkContentHeight
            buttonOffset += checkContentHeight
        } else {
            if let checkOptionButton = self.checkOptionButton {
                self.checkOptionButton = nil
                checkOptionButton.removeFromSuperview()
            }
        }

        let frameHeight = edgeEffectSpacing + height
        
        let fillColor = self.theme.list.itemCheckColors.fillColor
        let foregroundColor = self.theme.list.itemCheckColors.foregroundColor
        let buttonWidth = width - leftInset - rightInset - buttonInsets.left - buttonInsets.right
        let buttonSize = self.button.update(
            transition: hadLayout ? .easeInOut(duration: 0.2) : .immediate,
            component: AnyComponent(ButtonComponent(
                background: ButtonComponent.Background(
                    style: .glass,
                    color: fillColor,
                    foreground: foregroundColor,
                    pressedColor: fillColor.withMultipliedAlpha(0.9)
                ),
                content: AnyComponentWithIdentity(
                    id: AnyHashable(self.content.title),
                    component: AnyComponent(ButtonTextContentComponent(
                        text: self.content.title,
                        badge: self.content.badge,
                        textColor: foregroundColor,
                        badgeBackground: foregroundColor,
                        badgeForeground: fillColor
                    ))
                ),
                isEnabled: true,
                action: { [weak self] in
                    self?.action()
                }
            )),
            environment: {},
            containerSize: CGSize(width: buttonWidth, height: buttonHeight)
        )
        let buttonFrame = CGRect(origin: CGPoint(x: leftInset + buttonInsets.left, y: edgeEffectSpacing + buttonOffset), size: buttonSize)
        if let buttonView = self.button.view {
            if buttonView.superview == nil {
                self.view.addSubview(buttonView)
            }
            transition.updateFrame(view: buttonView, frame: buttonFrame)
        }
        
        self.interactiveMinY = edgeEffectSpacing
        
        // The edge effect is the button's (its height plus the spacing above it), raised by the check option row so it
        // starts above the row; the row's height under it is filled solid.
        let edgeEffectExtension = buttonOffset
        let edgeEffectFrame = CGRect(origin: CGPoint(), size: CGSize(width: width, height: frameHeight - edgeEffectExtension))
        transition.updateFrame(view: self.edgeEffectView, frame: edgeEffectFrame)
        self.edgeEffectView.update(
            content: self.theme.chatList.backgroundColor,
            blur: true,
            alpha: 1.0,
            rect: edgeEffectFrame,
            edge: .bottom,
            edgeSize: buttonHeight + edgeEffectSpacing,
            transition: ComponentTransition(transition)
        )
        transition.updateFrame(view: self.edgeEffectFillView, frame: CGRect(origin: CGPoint(x: 0.0, y: edgeEffectFrame.maxY), size: CGSize(width: width, height: edgeEffectExtension)))
        self.edgeEffectFillView.backgroundColor = self.theme.chatList.backgroundColor

        return (height, frameHeight)
    }
}
