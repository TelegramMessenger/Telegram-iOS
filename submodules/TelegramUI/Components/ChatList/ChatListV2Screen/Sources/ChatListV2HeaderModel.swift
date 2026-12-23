import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import ComponentFlow
import NavigationBarComponent
import ChatListHeaderComponent
import ChatListTitleView
import TooltipUI
import ChatListUI
import ChatTitleView
import AvatarNode

/// The header's per-location state (design section 4: `ChatListLocationContext` rewritten for v2, from the same
/// signals): the title with the network status, proxy, lock and emoji status; the buttons (Edit/Done, Compose, the story
/// camera, the proxy shield; the archive's menu); the selection toolbar's state; a forum's and Saved Messages' headers, and
/// the chat side list's.
final class ChatListV2HeaderModel {
    let context: AccountContext
    let location: ChatListControllerLocation
    weak var screen: ChatListV2Screen?

    private var proxyUnavailableTooltipController: TooltipController?
    private var didShowProxyUnavailableTooltipController = false

    private var networkStatusAnnouncementTimer: Foundation.Timer?
    private var pendingNetworkStatusAnnouncement: String?
    private var announcedNetworkStatus: String?

    private var titleDisposable: Disposable?
    private var stateDisposable: Disposable?

    private(set) var chatListTitle: NetworkStatusTitle?
    /// A forum's title (`ChatListLocationContext.chatTitleComponent`).
    private(set) var chatTitleComponent: ChatTitleComponent?
    var leftButton: NavigationBarComponent.Button?
    var rightButton: NavigationBarComponent.Button?
    var proxyButton: NavigationBarComponent.Button?
    var storyButton: NavigationBarComponent.Button?
    private(set) var toolbar: Toolbar?

    var rightButtons: [NavigationBarComponent.Button] {
        var result: [NavigationBarComponent.Button] = []
        if let rightButton = self.rightButton {
            result.append(rightButton)
        }
        // No story button on Mac Catalyst, as on the old screen (`ChatListLocationContext.rightButtons`).
        #if !targetEnvironment(macCatalyst)
        if let storyButton = self.storyButton {
            result.append(storyButton)
        }
        #endif
        if let proxyButton = self.proxyButton {
            result.append(proxyButton)
        }
        return result
    }

    private let previousEditingAndNetworkStateValue = Atomic<(Bool, AccountNetworkState)?>(value: nil)
    private var didSetReady: Bool = false
    let ready = Promise<Bool>()

    private var parentIsShown: Bool {
        guard let screen = self.screen, screen.isViewLoaded else {
            return false
        }
        return screen.view.window != nil
    }

    init(context: AccountContext, location: ChatListControllerLocation, screen: ChatListV2Screen, hideNetworkActivityStatus: Bool, currentHost: Signal<ChatListV2PageInteractionHost, NoError>, isReorderingTabs: Signal<Bool, NoError>) {
        self.context = context
        self.location = location
        self.screen = screen

        let hasProxy = context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.proxySettings])
        |> map { sharedData -> (Bool, Bool) in
            if let settings = sharedData.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) {
                return (!settings.servers.isEmpty, settings.enabled)
            } else {
                return (false, false)
            }
        }
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            return lhs == rhs
        })

        let passcode = context.sharedContext.accountManager.accessChallengeData()
        |> map { view -> (Bool, Bool) in
            let data = view.data
            return (data.isLockable, false)
        }

        let peerStatus: Signal<NetworkStatusTitle.Status?, NoError>
        switch location {
        case .chatList(.root):
            peerStatus = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
            |> map { peer -> NetworkStatusTitle.Status? in
                guard case let .user(user) = peer else {
                    return nil
                }
                if let emojiStatus = user.emojiStatus {
                    return .emoji(emojiStatus)
                } else if user.showsPremiumStar {
                    return .premium
                } else {
                    return nil
                }
            }
            |> distinctUntilChanged
        default:
            peerStatus = .single(nil)
        }

        let realNetworkState = context.account.networkState
        let networkState: Signal<AccountNetworkState, NoError> = Signal { subscriber in
            let currentValue = Atomic<AccountNetworkState?>(value: nil)
            let disposable = (realNetworkState
            |> mapToSignal { value -> Signal<AccountNetworkState, NoError> in
                let previousValue = currentValue.swap(value)
                if let previousValue {
                    switch value {
                    case .waitingForNetwork, .connecting, .updating:
                        if case .online = previousValue {
                            return .single(value) |> delay(0.3, queue: .mainQueue())
                        } else {
                            return .single(value)
                        }
                    default:
                        return .single(value)
                    }
                } else {
                    return .single(value)
                }
            }
            |> deliverOnMainQueue).start(next: { value in
                subscriber.putNext(value)
            })
            return ActionDisposable {
                disposable.dispose()
            }
        }

        let storyPostingAvailable = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.appConfiguration))
        |> map { view -> Bool in
            let appConfiguration: AppConfiguration = view?.get(AppConfiguration.self) ?? AppConfiguration.defaultValue
            switch StoriesConfiguration.with(appConfiguration: appConfiguration).posting {
            case .enabled, .premium:
                return true
            default:
                return false
            }
        }
        |> distinctUntilChanged

        let presentationDataSignal = context.sharedContext.presentationData
        // The current page's state (`ChatListContainerNode.currentItemState`), with its folder.
        let stateAndFilterId = currentHost
        |> mapToSignal { host -> Signal<(state: ChatListNodeState, filterId: Int32?), NoError> in
            let filterId = host.chatListFilter?.id
            return host.statePromise.get()
            |> map { state -> (state: ChatListNodeState, filterId: Int32?) in
                return (state, filterId)
            }
        }

        switch location {
        case .chatList:
            if !hideNetworkActivityStatus {
                self.titleDisposable = combineLatest(queue: .mainQueue(),
                    networkState,
                    hasProxy,
                    passcode,
                    stateAndFilterId,
                    isReorderingTabs,
                    peerStatus,
                    presentationDataSignal,
                    storyPostingAvailable
                ).startStrict(next: { [weak self] networkState, proxy, passcode, stateAndFilterId, isReorderingTabs, peerStatus, presentationData, storyPostingAvailable in
                    guard let self else {
                        return
                    }
                    self.updateChatList(
                        networkState: networkState,
                        proxy: proxy,
                        passcode: passcode,
                        stateAndFilterId: stateAndFilterId,
                        isReorderingTabs: isReorderingTabs,
                        peerStatus: peerStatus,
                        presentationData: presentationData,
                        storyPostingAvailable: storyPostingAvailable
                    )
                })
            } else {
                self.didSetReady = true
                self.ready.set(.single(true))
            }
        case let .forum(peerId):
            let peerView = Promise<EngineRawPeerView>()
            peerView.set(context.account.viewTracker.peerView(peerId))

            var onlineMemberCount: Signal<(total: Int32?, recent: Int32?), NoError> = .single((nil, nil))

            let recentOnlineSignal: Signal<(total: Int32?, recent: Int32?), NoError> = peerView.get()
            |> map { view -> Bool? in
                if let cachedData = view.cachedData as? CachedChannelData, let peer = peerViewMainPeer(view) as? TelegramChannel {
                    if case .broadcast = peer.info {
                        return nil
                    } else if let memberCount = cachedData.participantsSummary.memberCount, memberCount > 50 {
                        return true
                    } else {
                        return false
                    }
                } else {
                    return false
                }
            }
            |> distinctUntilChanged
            |> mapToSignal { isLarge -> Signal<(total: Int32?, recent: Int32?), NoError> in
                if let isLarge = isLarge {
                    if isLarge {
                        return context.peerChannelMemberCategoriesContextsManager.recentOnline(account: context.account, accountPeerId: context.account.peerId, peerId: peerId)
                        |> map { value -> (total: Int32?, recent: Int32?) in
                            return (nil, value)
                        }
                    } else {
                        return context.peerChannelMemberCategoriesContextsManager.recentOnlineSmall(engine: context.engine, accountPeerId: context.account.peerId, peerId: peerId)
                        |> map { value -> (total: Int32?, recent: Int32?) in
                            return (value.total, value.recent)
                        }
                    }
                } else {
                    return .single((nil, nil))
                }
            }
            onlineMemberCount = recentOnlineSignal

            self.titleDisposable = (combineLatest(queue: Queue.mainQueue(),
                peerView.get(),
                onlineMemberCount,
                stateAndFilterId,
                presentationDataSignal
            )
            |> deliverOnMainQueue).startStrict(next: { [weak self] peerView, onlineMemberCount, stateAndFilterId, presentationData in
                guard let self else {
                    return
                }
                self.updateForum(
                    peerId: peerId,
                    peerView: peerView,
                    onlineMemberCount: onlineMemberCount,
                    stateAndFilterId: stateAndFilterId,
                    presentationData: presentationData
                )
            })
        case let .savedMessagesChats(peerId):
            // Pushed screens show this list inside the profile; the chat side list hosts it bare, so it titles itself
            // (CLC:7301-7344).
            self.titleDisposable = (combineLatest(queue: Queue.mainQueue(),
                context.account.viewTracker.peerView(peerId),
                presentationDataSignal
            )
            |> deliverOnMainQueue).startStrict(next: { [weak self] peerView, presentationData in
                guard let self else {
                    return
                }
                let isSavedMessages = peerId == self.context.account.peerId
                // A channel's direct messages show as the channel: its avatar and its title.
                var mainPeer = peerView.peers[peerId].flatMap(EnginePeer.init)
                if let channel = peerView.peers[peerId] as? TelegramChannel, channel.isMonoForum, let linkedMonoforumId = channel.linkedMonoforumId, let linkedPeer = peerView.peers[linkedMonoforumId] {
                    mainPeer = EnginePeer(linkedPeer)
                }
                if let mainPeer {
                    self.updateSideListAvatarButton(peer: mainPeer, isSavedMessages: isSavedMessages, theme: presentationData.theme)
                }
                if !isSavedMessages {
                    self.leftButton = self.sideListMoreButton()
                }
                let customTitle: String? = isSavedMessages ? presentationData.strings.Conversation_SavedMessages : (mainPeer?.id != peerId ? mainPeer?.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder) : nil)
                self.chatTitleComponent = ChatTitleComponent(
                    context: self.context,
                    theme: presentationData.theme,
                    preferClearGlass: false,
                    strings: presentationData.strings,
                    dateTimeFormat: presentationData.dateTimeFormat,
                    nameDisplayOrder: presentationData.nameDisplayOrder,
                    displayBackground: self.screen?.isSideList ?? false,
                    content: .peer(peerView: ChatTitleContent.PeerData(peerView: peerView), customTitle: customTitle, customSubtitle: isSavedMessages ? nil : presentationData.strings.Chat_SideList_DirectMessages, onlineMemberCount: (nil, nil), isScheduledMessages: false, isMuted: nil, customMessageCount: nil, hidePeerStatus: isSavedMessages, isEnabled: true),
                    activities: nil,
                    networkState: nil,
                    tapped: { [weak self] in
                        self?.openSideListProfile()
                    },
                    longTapped: { [weak self] in
                        self?.screen?.activateSearch(query: nil)
                    }
                )
                self.screen?.headerContentUpdated(transition: .immediate)
            })
            self.didSetReady = true
            self.ready.set(.single(true))
        }

        // The selection toolbar (CLC:7349-7492): Read (All), Archive, Delete while chats are selected.
        let peerIdsAndOptions: Signal<(ChatListSelectionOptions, Set<EnginePeer.Id>, Set<Int64>)?, NoError> = stateAndFilterId
        |> map { state, filterId -> (Set<EnginePeer.Id>, Set<Int64>, Int32?)? in
            if !state.editing {
                return nil
            }
            return (state.selectedPeerIds, state.selectedThreadIds, filterId)
        }
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            return lhs?.0 == rhs?.0 && lhs?.1 == rhs?.1 && lhs?.2 == rhs?.2
        })
        |> mapToSignal { selected -> Signal<(ChatListSelectionOptions, Set<EnginePeer.Id>, Set<Int64>)?, NoError> in
            guard let (selectedPeerIds, selectedThreadIds, filterId) = selected else {
                return .single(nil)
            }
            switch location {
            case .chatList:
                return chatListSelectionOptions(context: context, peerIds: selectedPeerIds, filterId: filterId)
                |> map { options -> (ChatListSelectionOptions, Set<EnginePeer.Id>, Set<Int64>)? in
                    return (options, selectedPeerIds, selectedThreadIds)
                }
            case let .forum(peerId):
                return forumSelectionOptions(context: context, peerId: peerId, threadIds: selectedThreadIds)
                |> map { options -> (ChatListSelectionOptions, Set<EnginePeer.Id>, Set<Int64>)? in
                    return (options, selectedPeerIds, selectedThreadIds)
                }
            case .savedMessagesChats:
                return .single(nil)
            }
        }
        let previousToolbarValue = Atomic<Toolbar?>(value: nil)
        self.stateDisposable = combineLatest(queue: .mainQueue(),
            presentationDataSignal,
            peerIdsAndOptions
        ).startStrict(next: { [weak self] presentationData, peerIdsAndOptions in
            guard let self, let screen = self.screen else {
                return
            }
            let pageHost = screen.shared.currentPageData.interactionHost
            var toolbar: Toolbar?
            if let (options, peerIds, _) = peerIdsAndOptions {
                if case .chatList(.root) = location {
                    let leftAction: ToolbarAction
                    switch options.read {
                    case let .all(enabled):
                        leftAction = ToolbarAction(title: presentationData.strings.ChatList_ReadAll, isEnabled: enabled)
                    case let .selective(enabled):
                        leftAction = ToolbarAction(title: presentationData.strings.ChatList_Read, isEnabled: enabled)
                    }
                    var archiveEnabled = options.delete
                    var displayArchive = true
                    if let filter = pageHost.chatListFilter, case let .filter(_, _, _, data) = filter {
                        if !data.excludeArchived {
                            displayArchive = false
                        }
                    }
                    if archiveEnabled {
                        for peerId in peerIds {
                            if peerId == EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(777000)) {
                                archiveEnabled = false
                                break
                            } else if peerId == self.context.account.peerId {
                                archiveEnabled = false
                                break
                            }
                        }
                    }
                    toolbar = Toolbar(leftAction: leftAction, rightAction: ToolbarAction(title: presentationData.strings.Common_Delete, isEnabled: options.delete, color: .custom(presentationData.theme.actionSheet.destructiveActionTextColor)), middleAction: displayArchive ? ToolbarAction(title: presentationData.strings.ChatList_ArchiveAction, isEnabled: archiveEnabled) : nil)
                } else if case .forum = location {
                    let leftAction: ToolbarAction
                    switch options.read {
                    case .all:
                        leftAction = ToolbarAction(title: presentationData.strings.ChatList_Read, isEnabled: false)
                    case let .selective(enabled):
                        leftAction = ToolbarAction(title: presentationData.strings.ChatList_Read, isEnabled: enabled)
                    }
                    toolbar = Toolbar(leftAction: leftAction, rightAction: ToolbarAction(title: presentationData.strings.Common_Delete, isEnabled: options.delete, color: .custom(presentationData.theme.actionSheet.destructiveActionTextColor)), middleAction: nil)
                } else {
                    let middleAction = ToolbarAction(title: presentationData.strings.ChatList_UnarchiveAction, isEnabled: !peerIds.isEmpty)
                    let leftAction: ToolbarAction
                    switch options.read {
                    case .all:
                        leftAction = ToolbarAction(title: presentationData.strings.ChatList_Read, isEnabled: false)
                    case let .selective(enabled):
                        leftAction = ToolbarAction(title: presentationData.strings.ChatList_Read, isEnabled: enabled)
                    }
                    toolbar = Toolbar(leftAction: leftAction, rightAction: ToolbarAction(title: presentationData.strings.Common_Delete, isEnabled: options.delete, color: .custom(presentationData.theme.actionSheet.destructiveActionTextColor)), middleAction: middleAction)
                }
            }
            var transition: ContainedViewLayoutTransition = .immediate
            let previousToolbar = previousToolbarValue.swap(toolbar)
            if (previousToolbar == nil) != (toolbar == nil) {
                transition = .animated(duration: 0.4, curve: .spring)
            }
            if self.toolbar != toolbar {
                self.toolbar = toolbar
                transition = .animated(duration: 0.4, curve: .spring)
                // Only the header on screen sets the toolbar: the inline forum's while it is open (CLC:7486).
                if screen.effectiveHeaderModel === self {
                    screen.setToolbar(toolbar, transition: transition)
                }
            }
        })
    }

    // The forum's header (`ChatListLocationContext.updateForum`, CLC:7787-7910): the forum's title, avatar and members
    // online, Done in edit mode, the "…" menu; a channel that stopped being a forum opens as a chat.
    private func updateForum(
        peerId: EnginePeer.Id,
        peerView: EngineRawPeerView,
        onlineMemberCount: (total: Int32?, recent: Int32?),
        stateAndFilterId: (state: ChatListNodeState, filterId: Int32?),
        presentationData: PresentationData
    ) {
        if stateAndFilterId.state.editing && stateAndFilterId.state.selectedThreadIds.count > 0 {
            self.chatTitleComponent = ChatTitleComponent(
                context: self.context,
                theme: presentationData.theme,
                preferClearGlass: false,
                strings: presentationData.strings,
                dateTimeFormat: presentationData.dateTimeFormat,
                nameDisplayOrder: presentationData.nameDisplayOrder,
                displayBackground: false,
                content: .custom(title: [ChatTitleContent.TitleTextItem(id: AnyHashable(0), content: .text(presentationData.strings.ChatList_SelectedTopics(Int32(stateAndFilterId.state.selectedThreadIds.count))))], subtitle: nil, isEnabled: false),
                activities: nil,
                networkState: nil,
                tapped: {
                },
                longTapped: {
                }
            )
        } else {
            self.chatTitleComponent = ChatTitleComponent(
                context: self.context,
                theme: presentationData.theme,
                preferClearGlass: false,
                strings: presentationData.strings,
                dateTimeFormat: presentationData.dateTimeFormat,
                nameDisplayOrder: presentationData.nameDisplayOrder,
                displayBackground: self.screen?.isSideList ?? false,
                content: .peer(peerView: ChatTitleContent.PeerData(peerView: peerView), customTitle: nil, customSubtitle: nil, onlineMemberCount: onlineMemberCount, isScheduledMessages: false, isMuted: nil, customMessageCount: nil, hidePeerStatus: false, isEnabled: true),
                activities: nil,
                networkState: nil,
                tapped: { [weak self] in
                    guard let self else {
                        return
                    }
                    if self.screen?.isSideList == true {
                        self.openSideListProfile()
                        return
                    }
                    let _ = (self.context.engine.data.get(
                        TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                    )
                    |> deliverOnMainQueue).startStandalone(next: { [weak self] peer in
                        guard let self, let peer = peer else {
                            return
                        }
                        let context = self.context
                        let parentController = self.screen
                        Task { @MainActor [weak parentController] in
                            context.sharedContext.pushPeerInfoController(context: context, peer: peer, source: parentController, push: { controller in
                                (parentController?.navigationController as? NavigationController)?.pushViewController(controller)
                            })
                        }
                    })
                },
                longTapped: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.screen?.activateSearch(query: nil)
                }
            )
        }

        if stateAndFilterId.state.editing {
            self.rightButton = NavigationBarComponent.Button(id: "done",
                content: .text(title: presentationData.strings.Common_Done, isBold: true),
                action: { [weak self] _ in
                    self?.screen?.donePressed()
                }
            )
        } else {
            self.rightButton = NavigationBarComponent.Button(id: "more",
                content: .more,
                action: { [weak self] sourceView in
                    guard let self, let screen = self.screen else {
                        return
                    }
                    ChatListControllerImpl.openMoreMenu(context: self.context, peerId: peerId, sourceController: screen, isViewingAsTopics: true, sourceView: screen.headerMenuSourceView(sourceView), gesture: nil)
                },
                contextAction: { [weak self] sourceView, gesture in
                    guard let self, let screen = self.screen else {
                        return
                    }
                    ChatListControllerImpl.openMoreMenu(context: self.context, peerId: peerId, sourceController: screen, isViewingAsTopics: true, sourceView: screen.headerMenuSourceView(sourceView), gesture: gesture)
                }
            )
        }

        if self.screen?.isSideList == true, !stateAndFilterId.state.editing {
            // The side list's header: the menu on the left, the parent's avatar on the right.
            self.leftButton = self.sideListMoreButton() ?? self.rightButton
            self.rightButton = nil
            if let peer = peerView.peers[peerId].flatMap(EnginePeer.init) {
                self.updateSideListAvatarButton(peer: peer, isSavedMessages: false, theme: presentationData.theme)
            }
        }

        let isFirstUpdate = !self.didSetReady
        if let channel = peerView.peers[peerView.peerId] as? TelegramChannel, !channel.isForumOrMonoForum {
            if isFirstUpdate {
                self.didSetReady = true
                self.ready.set(.single(true))
            }
            if let parentController = self.screen, let navigationController = parentController.navigationController as? NavigationController {
                let chatController = self.context.sharedContext.makeChatController(context: self.context, chatLocation: .peer(id: peerId), subject: nil, botStart: nil, mode: .standard(.default), params: nil)
                navigationController.replaceController(parentController, with: chatController, animated: true)
            }
        } else {
            // As in `updateChatList`: the header takes the forum's title and buttons before ready lets a push lift it.
            self.screen?.headerContentUpdated(transition: self.parentIsShown ? .animated(duration: 0.45, curve: .spring) : .immediate)
            if isFirstUpdate {
                self.didSetReady = true
                self.ready.set(.single(true))
            }
        }
    }

    deinit {
        self.titleDisposable?.dispose()
        self.stateDisposable?.dispose()
        self.networkStatusAnnouncementTimer?.invalidate()
    }

    // MARK: The chat side list's header (CLC:7912-7986)

    private var sideListAvatarNode: ChatListSideListAvatarButtonNode?
    private var sideListProfilePeer: EnginePeer?

    /// The side list header's More button, when its host chat offers a menu.
    private func sideListMoreButton() -> NavigationBarComponent.Button? {
        guard let screen = self.screen, screen.isSideList, screen.sideListMoreAction != nil else {
            return nil
        }
        return NavigationBarComponent.Button(id: "more",
            content: .more,
            action: { [weak screen] sourceView in
                guard let screen else {
                    return
                }
                screen.sideListMoreAction?(screen.headerMenuSourceView(sourceView), nil)
            },
            contextAction: { [weak screen] sourceView, gesture in
                guard let screen else {
                    return
                }
                screen.sideListMoreAction?(screen.headerMenuSourceView(sourceView), gesture)
            }
        )
    }

    /// The side list header's right button: the parent's avatar, opening its profile.
    private func updateSideListAvatarButton(peer: EnginePeer, isSavedMessages: Bool, theme: PresentationTheme) {
        let avatarNode: ChatListSideListAvatarButtonNode
        if let current = self.sideListAvatarNode {
            avatarNode = current
        } else {
            avatarNode = ChatListSideListAvatarButtonNode()
            self.sideListAvatarNode = avatarNode
        }
        // A forum's avatar is a rounded square, as everywhere forums show.
        var clipStyle: AvatarNodeClipStyle = .round
        if case let .channel(channel) = peer, channel.isForum {
            clipStyle = .roundedRect
        }
        avatarNode.avatarNode.setPeer(context: self.context, theme: theme, peer: peer, overrideImage: isSavedMessages ? .savedMessagesIcon : nil, emptyColor: theme.list.mediaPlaceholderColor, clipStyle: clipStyle)
        self.rightButton = NavigationBarComponent.Button(id: "sideListAvatar",
            content: .node(avatarNode),
            // A forum's square avatar sits on square glass, its corners concentric with the avatar's.
            glassCornerRadius: clipStyle == .roundedRect ? ChatListSideListAvatarButtonNode.roundedRectGlassCornerRadius : nil,
            action: { [weak self] _ in
                self?.openSideListProfile()
            }
        )
        self.sideListProfilePeer = peer
    }

    /// The side list header's avatar or title was tapped: the profile opens out of them, as out of the chat's header.
    private func openSideListProfile() {
        guard let peer = self.sideListProfilePeer, let screen = self.screen, screen.navigationController is NavigationController else {
            return
        }
        let context = self.context
        Task { @MainActor [weak screen] in
            // The expansion target is set with the push, in one turn.
            context.sharedContext.pushPeerInfoController(context: context, peer: peer, mode: .chatSideList, fromChat: true, source: screen, push: { controller in
                guard let screen, let navigationController = screen.navigationController as? NavigationController else {
                    return
                }
                // Saved Messages' profile has no avatar to fly to, and slides, as from its chat.
                if peer.id != context.account.peerId {
                    screen.sideListExpansionProfileToPush = controller
                }
                navigationController.pushViewController(controller)
            })
        }
    }

    var sideListAvatarButtonNodes: (button: ASDisplayNode, avatar: UIView)? {
        guard let node = self.sideListAvatarNode, node.isNodeLoaded else {
            return nil
        }
        return (node, node.avatarNode.view)
    }

    private func updateChatList(
        networkState: AccountNetworkState,
        proxy: (Bool, Bool),
        passcode: (Bool, Bool),
        stateAndFilterId: (state: ChatListNodeState, filterId: Int32?),
        isReorderingTabs: Bool,
        peerStatus: NetworkStatusTitle.Status?,
        presentationData: PresentationData,
        storyPostingAvailable: Bool
    ) {
        let defaultTitle: String
        switch location {
        case let .chatList(groupId):
            if groupId == .root {
                defaultTitle = presentationData.strings.DialogList_Title
            } else {
                defaultTitle = presentationData.strings.ChatList_ArchivedChatsTitle
            }
        case .forum:
            defaultTitle = ""
        case .savedMessagesChats:
            defaultTitle = ""
        }
        let previousEditingAndNetworkState = self.previousEditingAndNetworkStateValue.swap((stateAndFilterId.state.editing, networkState))
        
        var titleContent: NetworkStatusTitle
        
        if stateAndFilterId.state.editing {
            if case .chatList(.root) = self.location {
                self.rightButton = nil
                self.storyButton = nil
                self.proxyButton = nil
            }
            let title = !stateAndFilterId.state.selectedPeerIds.isEmpty ? presentationData.strings.ChatList_SelectedChats(Int32(stateAndFilterId.state.selectedPeerIds.count)) : defaultTitle
            
            var animated = false
            if let (previousEditing, previousNetworkState) = previousEditingAndNetworkState {
                if previousEditing != stateAndFilterId.state.editing, previousNetworkState == networkState, case .online = networkState {
                    animated = true
                }
            }
            titleContent = NetworkStatusTitle(text: title, activity: false, hasProxy: false, connectsViaProxy: false, isPasscodeSet: false, isManuallyLocked: false, peerStatus: peerStatus)
            let _ = animated
        } else if isReorderingTabs {
            if case .chatList(.root) = self.location {
                self.rightButton = nil
                self.storyButton = nil
                self.proxyButton = nil
            }
            self.leftButton = NavigationBarComponent.Button(id: "done",
                content: .text(title: presentationData.strings.Common_Done, isBold: true),
                action: { [weak self] _ in
                    let _ = self?.screen?.reorderingDonePressed()
                }
            )
            
            let (_, connectsViaProxy) = proxy
            
            switch networkState {
            case .waitingForNetwork:
                titleContent = NetworkStatusTitle(text: presentationData.strings.State_WaitingForNetwork, activity: true, hasProxy: false, connectsViaProxy: connectsViaProxy, isPasscodeSet: false, isManuallyLocked: false, peerStatus: peerStatus)
            case let .connecting(proxy):
                let text = presentationData.strings.State_Connecting
                let _ = proxy
                /*if let layout = strongSelf.validLayout, proxy != nil && layout.metrics.widthClass != .regular && layout.size.width > 320.0 {
                    text = self.presentationData.strings.State_ConnectingToProxy
                }*/
                titleContent = NetworkStatusTitle(text: text, activity: true, hasProxy: false, connectsViaProxy: connectsViaProxy, isPasscodeSet: false, isManuallyLocked: false, peerStatus: peerStatus)
            case .updating:
                titleContent = NetworkStatusTitle(text: presentationData.strings.State_Updating, activity: true, hasProxy: false, connectsViaProxy: connectsViaProxy, isPasscodeSet: false, isManuallyLocked: false, peerStatus: peerStatus)
            case .online:
                titleContent = NetworkStatusTitle(text: defaultTitle, activity: false, hasProxy: false, connectsViaProxy: connectsViaProxy, isPasscodeSet: false, isManuallyLocked: false, peerStatus: peerStatus)
            }
        } else {
            var isRoot = false
            if case .chatList(.root) = self.location {
                isRoot = true
                
                if isReorderingTabs {
                    self.rightButton = NavigationBarComponent.Button(id: "done",
                        content: .text(title: presentationData.strings.Common_Done, isBold: true),
                        action: { [weak self] _ in
                            self?.screen?.editPressed()
                        }
                    )
                } else if self.context.supportContext != nil {
                    self.rightButton = nil
                } else {
                    self.rightButton = NavigationBarComponent.Button(id: "compose",
                        content: .icon(imageName: "Chat List/ComposeIcon"),
                        tint: .accent,
                        action: { [weak self] _ in
                            self?.screen?.composePressed()
                        }
                    )
                }
                
                if isReorderingTabs {
                    self.leftButton = NavigationBarComponent.Button(id: "done",
                        content: .text(title: presentationData.strings.Common_Done, isBold: true),
                        action: { [weak self] _ in
                            let _ = self?.screen?.reorderingDonePressed()
                        }
                    )
                } else {
                    if stateAndFilterId.state.editing {
                        self.leftButton = NavigationBarComponent.Button(id: "done",
                            content: .text(title: presentationData.strings.Common_Done, isBold: true),
                            action: { [weak self] _ in
                                self?.screen?.donePressed()
                            }
                        )
                    } else {
                        self.leftButton = NavigationBarComponent.Button(id: "edit",
                            content: .text(title: presentationData.strings.Common_Edit, isBold: false),
                            action: { [weak self] _ in
                                self?.screen?.editPressed()
                            }
                        )
                    }
                }
                
                if self.context.supportContext != nil {
                    self.storyButton = NavigationBarComponent.Button(id: "abuseBot",
                        content: .icon(imageName: "Chat/Input/Accessory Panels/MessageSelectionReport"),
                        action: { [weak self] _ in
                            self?.screen?.openSupportAbuseBot()
                        }
                    )
                } else if storyPostingAvailable {
                    self.storyButton = NavigationBarComponent.Button(id: "story",
                        content: .icon(imageName: "Chat List/AddStoryIcon"),
                        action: { [weak self] sourceView in
                            guard let self, let screen = self.screen else {
                                return
                            }
                            
                            if let componentView = screen.chatListHeaderView(), let storyPeerListView = componentView.storyPeerListView(), storyPeerListView.isLiveStreaming {
                                screen.displayContinueLiveStream()
                            } else {
                                screen.openStoryCamera(fromList: false, sourceView: sourceView)
                            }
                        }
                    )
                } else {
                    self.storyButton = nil
                }
            } else {
                let screen = self.screen
                self.rightButton = NavigationBarComponent.Button(id: "more",
                    content: .more,
                    action: { [weak screen] sourceView in
                        screen?.performArchiveMoreAction(sourceView: sourceView)
                    },
                    contextAction: { [weak self] sourceView, gesture in
                        guard let self, let screen = self.screen else {
                            return
                        }
                        screen.openArchiveMoreMenu(sourceView: sourceView, gesture: gesture)
                    }
                )
            }
            
            let (hasProxy, connectsViaProxy) = proxy
            let (isPasscodeSet, isManuallyLocked) = passcode
            var checkProxy = false
            switch networkState {
            case .waitingForNetwork:
                titleContent = NetworkStatusTitle(text: presentationData.strings.State_WaitingForNetwork, activity: true, hasProxy: false, connectsViaProxy: connectsViaProxy, isPasscodeSet: isRoot && isPasscodeSet, isManuallyLocked: isRoot && isManuallyLocked, peerStatus: peerStatus)
            case let .connecting(proxy):
                let text = presentationData.strings.State_Connecting
                if let proxy = proxy, proxy.hasConnectionIssues {
                    checkProxy = true
                }
                titleContent = NetworkStatusTitle(text: text, activity: true, hasProxy: isRoot && hasProxy, connectsViaProxy: connectsViaProxy, isPasscodeSet: isRoot && isPasscodeSet, isManuallyLocked: isRoot && isManuallyLocked, peerStatus: peerStatus)
            case .updating:
                titleContent = NetworkStatusTitle(text: presentationData.strings.State_Updating, activity: true, hasProxy: isRoot && hasProxy, connectsViaProxy: connectsViaProxy, isPasscodeSet: isRoot && isPasscodeSet, isManuallyLocked: isRoot && isManuallyLocked, peerStatus: peerStatus)
            case .online:
                titleContent = NetworkStatusTitle(text: defaultTitle, activity: false, hasProxy: isRoot && hasProxy, connectsViaProxy: connectsViaProxy, isPasscodeSet: isRoot && isPasscodeSet, isManuallyLocked: isRoot && isManuallyLocked, peerStatus: peerStatus)
            }
            
            if titleContent.hasProxy {
                let proxyStatus: ChatTitleProxyStatus
                if titleContent.connectsViaProxy {
                    proxyStatus = titleContent.activity ? .connecting : .connected
                } else {
                    proxyStatus = .available
                }
                
                // The shield's state for VoiceOver, in the proxy list's own status words.
                let proxyAccessibilityValue: String
                switch proxyStatus {
                case .connecting:
                    proxyAccessibilityValue = presentationData.strings.SocksProxySetup_ProxyStatusConnecting
                case .connected:
                    proxyAccessibilityValue = presentationData.strings.SocksProxySetup_ProxyStatusConnected
                case .available:
                    proxyAccessibilityValue = presentationData.strings.SocksProxySetup_TypeNone
                }
                self.proxyButton = NavigationBarComponent.Button(id: "proxy",
                    content: .custom(AnyComponent(ChatListProxyButtonComponent(theme: presentationData.theme, status: proxyStatus))),
                    action: { [weak self] _ in
                        guard let self, let screen = self.screen else {
                            return
                        }
                        (screen.navigationController as? NavigationController)?.pushViewController(self.context.sharedContext.makeProxySettingsController(context: self.context))
                    },
                    accessibilityValue: proxyAccessibilityValue
                )
                
                titleContent.hasProxy = false
                titleContent.connectsViaProxy = false
            } else {
                self.proxyButton = nil
            }
            
            self.chatListTitle = titleContent
            if isRoot {
                self.updateNetworkStatusAnnouncement(status: titleContent.activity ? titleContent.text : nil)
            }
            
            if case .chatList(.root) = self.location, checkProxy {
                if self.proxyUnavailableTooltipController == nil, !self.didShowProxyUnavailableTooltipController, let screen = self.screen, screen.isNodeLoaded, screen.displayNode.view.window != nil, screen.navigationController?.topViewController == nil {
                    self.didShowProxyUnavailableTooltipController = true
                    let tooltipController = TooltipController(content: .text(presentationData.strings.Proxy_TooltipUnavailable), baseFontSize: presentationData.listsFontSize.baseDisplaySize, timeout: 60.0, dismissByTapOutside: true)
                    self.proxyUnavailableTooltipController = tooltipController
                    tooltipController.dismissed = { [weak self, weak tooltipController] _ in
                        if let strongSelf = self, let tooltipController = tooltipController, strongSelf.proxyUnavailableTooltipController === tooltipController {
                            strongSelf.proxyUnavailableTooltipController = nil
                        }
                    }
                    self.screen?.present(tooltipController, in: .window(.root), with: TooltipControllerPresentationArguments(sourceViewAndRect: { [weak self] in
                        // The proxy shield is a header button in v2: the tooltip points at the header's trailing buttons.
                        if let headerView = self?.screen?.chatListHeaderView() {
                            let bounds = headerView.bounds
                            return (headerView, CGRect(x: bounds.width - 140.0, y: 0.0, width: 44.0, height: bounds.height))
                        }
                        return nil
                    }))
                }
            } else {
                self.didShowProxyUnavailableTooltipController = false
                if let proxyUnavailableTooltipController = self.proxyUnavailableTooltipController {
                    self.proxyUnavailableTooltipController = nil
                    proxyUnavailableTooltipController.dismiss()
                }
            }
        }
        
        // The header takes this content before ready lets a push start: a push lifts the header as it is then and holds
        // it until the push ends. Content for a screen not shown yet is laid out at once.
        let isFirstUpdate = !self.didSetReady
        self.screen?.headerContentUpdated(transition: self.parentIsShown ? .animated(duration: 0.45, curve: .spring) : .immediate)
        
        if isFirstUpdate {
            self.didSetReady = true
            self.ready.set(.single(true))
        }
        
        Queue.mainQueue().after(1.0, { [weak self] in
            guard let self else {
                return
            }
            self.screen?.maybeDisplayStoryTooltip()
        })
    }
    
    /// VoiceOver: the connection status the title shows ("Connecting...", "Updating...", "Waiting for network...") is
    /// announced once it has lasted two seconds, so the short "Updating..." after every return to the app stays quiet;
    /// the same status is not announced twice in a row until the app is back online. The title reads it too.
    private func updateNetworkStatusAnnouncement(status: String?) {
        if status == self.pendingNetworkStatusAnnouncement {
            return
        }
        self.pendingNetworkStatusAnnouncement = status
        self.networkStatusAnnouncementTimer?.invalidate()
        self.networkStatusAnnouncementTimer = nil
        guard let status else {
            self.announcedNetworkStatus = nil
            return
        }
        guard UIAccessibility.isVoiceOverRunning else {
            return
        }
        self.networkStatusAnnouncementTimer = Foundation.Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false, block: { [weak self] _ in
            guard let self else {
                return
            }
            self.networkStatusAnnouncementTimer = nil
            guard UIAccessibility.isVoiceOverRunning, self.announcedNetworkStatus != status, let screen = self.screen, screen.isNodeLoaded, screen.displayNode.view.window != nil else {
                return
            }
            self.announcedNetworkStatus = status
            UIAccessibility.post(notification: .announcement, argument: status)
        })
    }
}
