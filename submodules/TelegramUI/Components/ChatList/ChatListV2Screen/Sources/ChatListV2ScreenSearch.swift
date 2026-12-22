import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import UndoUI
import ChatListUI
import TelegramNotices
import ChatListHeaderComponent
import SearchUI
import AdsInfoScreen
import AdsReportScreen
import TelegramCallsUI

// Search (reference 13): the old screen's hosting of `ChatListSearchContainerNode` through a `SearchDisplayController`
// (CLC:4612-4754, CLCN:2199-2335), and its callbacks into the screen, copied from CLC (opening a message CLC:1578-1612,
// a peer CLC:1614-1654, adding a contact CLC:1662-1673, a result's context menu CLC:1880-1951, an ad's info CLC:6520-6653).
extension ChatListV2Screen {
    public func activateSearch(filter: ChatListSearchFilter, query: String?) {
        self.activateSearch(filter: filter, query: query, searchContentNode: self.componentView?.headerHost?.headerView?.searchContentNode)
    }

    public func activateSearch(query: String?) {
        var isForum = false
        if case .forum = self.effectiveLocation {
            isForum = true
        }
        self.activateSearch(filter: isForum ? .topics : .chats, query: query)
    }

    func activateSearch(filter: ChatListSearchFilter, query: String?, searchContentNode: NavigationBarSearchContentNode?, isFromTabBar: Bool = false) {
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            let currentTimestamp = CACurrentMediaTime()
            if let previous = self.previousSearchToggleTimestamp, currentTimestamp < previous + 0.6 {
                self.supportPendingSearchText = nil
                return
            }
            self.previousSearchToggleTimestamp = currentTimestamp

            if let storyTooltip = self.storyTooltip {
                storyTooltip.dismiss()
            }

            var filter = filter
            if case .forum = self.effectiveLocation {
                filter = .topics
            }
            if self.v2SearchDisplayController == nil {
                // The list's first rows (the old screen also waited for a root tail view; the rows are read from it).
                let _ = await (self.shared.currentPageData.dataReady.get() |> SwiftSignalKit.filter { $0 } |> take(1)).get()
                guard self.v2SearchDisplayController == nil, let layout = self.currentContainerLayout else {
                    self.supportPendingSearchText = nil
                    return
                }
                let displaySearchFilters = !self.isSideList
                var forumPeer: EnginePeer?
                if case let .forum(peerId) = self.effectiveLocation {
                    forumPeer = await self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)).get()
                }
                var peersFilter: ChatListNodePeersFilter = []
                if self.isSideList {
                    peersFilter.insert(.onlyLocationResults)
                    peersFilter.insert(.excludeRecent)
                    if case .savedMessagesChats = self.effectiveLocation {
                        peersFilter.insert(.removeSearchHeader)
                    }
                }
                var folder: (Int32, String)?
                if let filterId = self.shared.selectedFolder.filterId, let entry = self.shared.folders?.tabEntries.first(where: { $0.id == .filter(filterId) }), case let .filter(_, text, _) = entry {
                    folder = (filterId, text.text)
                }
                // Opened from a topic icon tag, the search shows its topics rather than ask for a query (the search's
                // node takes the pending tag as it is made).
                let focusesInput = filter != .downloads && self.sideListSelectedTopicIconFileId == nil
                let contentNode = ChatListSearchContainerNode(context: self.context, animationCache: self.context.animationCache, animationRenderer: self.context.animationRenderer, filter: peersFilter, requestPeerType: nil, location: self.effectiveLocation, folder: folder, displaySearchFilters: displaySearchFilters, initialTopicIconFileId: self.sideListSelectedTopicIconFileId, forumPeer: forumPeer, hasDownloads: self.lifecycle.hasDownloads, initialFilter: filter, openPeer: { [weak self] peer, _, threadId, dismissSearch in
                    self?.openPeerFromSearch(peer: peer, threadId: threadId, dismissSearch: dismissSearch)
                }, openDisabledPeer: { _, _, _ in
                }, openRecentPeerOptions: { _ in
                }, openMessage: { [weak self] peer, threadId, messageId, deactivateOnAction in
                    self?.openMessageFromSearch(peer: peer, threadId: threadId, messageId: messageId, deactivateOnAction: deactivateOnAction)
                }, addContact: { [weak self] phoneNumber in
                    self?.addContactFromSearch(phoneNumber: phoneNumber)
                }, peerContextAction: { [weak self] peer, source, node, gesture, location in
                    guard let self else {
                        gesture?.cancel()
                        return
                    }
                    self.searchPeerContextAction(peer: peer, source: source, node: node, gesture: gesture, location: location)
                }, present: { [weak self] c, a in
                    self?.present(c, in: .window(.root), with: a)
                }, presentInGlobalOverlay: { [weak self] c, a in
                    self?.presentInGlobalOverlay(c, with: a)
                }, navigationController: self.navigationController as? NavigationController, parentController: { [weak self] in
                    return self
                })
                contentNode.dismissSearch = { [weak self] in
                    self?.deactivateSearch(animated: true)
                }
                contentNode.dismissSearchImmediately = { [weak self] in
                    self?.deactivateSearch(animated: false)
                }
                contentNode.openAdInfo = { [weak self] node, adPeer in
                    self?.openAdInfo(node: node, adPeer: adPeer)
                }
                let searchTips = await ApplicationSpecificNotice.getGlobalPostsSearch(accountManager: self.context.sharedContext.accountManager).get()
                contentNode.displayGlobalPostsNewBadge = searchTips < 3

                let placeholderNode = searchContentNode?.placeholderNode
                if self.isSideList, case .forum = self.location, !self.sideListTopicIconFileIds.isEmpty, placeholderNode != nil {
                    // The tags stay under the field in the header; the first layout already makes room for them.
                    contentNode.additionalTopInset = ChatListTopicIconTagsComponent.slotHeight
                }
                let v2SearchDisplayController = SearchDisplayController(presentationData: self.presentationData, mode: .list, contentNode: contentNode, cancel: { [weak self] in
                    self?.deactivateSearch(animated: true)
                }, fieldStyle: placeholderNode?.fieldStyle ?? .modern, searchBarIsExternal: isFromTabBar)
                self.v2SearchDisplayController = v2SearchDisplayController
                self.supportUpdateSearchPresentation()
                self.componentView?.setPagesAccessibilityHidden(true)

                self.componentView?.activeSearch = ChatListNavigationBar.ActiveSearch(isExternal: placeholderNode == nil)
                v2SearchDisplayController.containerLayoutUpdated(layout, navigationBarHeight: chatListSearchNavigationBarHeight(context: self.context, layout: layout, cleanNavigationBarHeight: self.componentView?.headerHost?.height ?? 0.0), transition: .immediate)
                v2SearchDisplayController.activate(insertSubnode: { [weak self] subnode, isSearchBar in
                    guard let self else {
                        return
                    }
                    if isSearchBar {
                        self.componentView?.headerHost?.headerView?.searchContentNode?.addSubnode(subnode)
                    } else {
                        self.componentView?.insertSearchContent(subnode.view)
                    }
                }, placeholder: placeholderNode, focus: focusesInput)
                contentNode.search(filter: filter, query: query)
                self.headerContentUpdated(transition: .animated(duration: 0.5, curve: .spring))

                let transition: ContainedViewLayoutTransition = .animated(duration: 0.4, curve: .spring)
                if isFromTabBar {
                    self.supportActivateTabBarSearch(v2SearchDisplayController, transition: transition)
                } else {
                    (self.parent as? TabBarController)?.updateIsTabBarHidden(true, transition: transition)
                }
                self.supportPendingSearchText = nil
                self.isSearchActive = true
                self.updateVoiceChatOverlayVisibility()
            } else if self.isSearchActive {
                (self.v2SearchDisplayController?.contentNode as? ChatListSearchContainerNode)?.search(filter: filter, query: query)
            }
        }
    }

    public func deactivateSearch(animated: Bool) {
        guard let v2SearchDisplayController = self.v2SearchDisplayController else {
            return
        }
        let currentTimestamp = CACurrentMediaTime()
        if let previous = self.previousSearchToggleTimestamp, currentTimestamp < previous + 0.6 {
            return
        }
        self.previousSearchToggleTimestamp = currentTimestamp
        // The tags show no selection out of the search.
        self.sideListSelectedTopicIconFileId = nil

        self.v2SearchDisplayController = nil
        self.disappearingSearchController = v2SearchDisplayController
        self.componentView?.setPagesAccessibilityHidden(false)
        // The header leaves its search state first; the controller's morph reads the placeholder's frame from that layout
        // (reference 13, "Deactivation reverses it, in this order").
        self.componentView?.activeSearch = nil
        self.headerContentUpdated(transition: .animated(duration: 0.5, curve: .spring))
        let placeholderNode = self.componentView?.headerHost?.headerView?.searchContentNode?.placeholderNode
        v2SearchDisplayController.deactivate(placeholder: placeholderNode, animated: animated, completion: { [weak self, weak v2SearchDisplayController] in
            guard let self, let v2SearchDisplayController else {
                return
            }
            if self.disappearingSearchController === v2SearchDisplayController {
                self.disappearingSearchController = nil
            }
        })
        if let layout = self.currentContainerLayout {
            v2SearchDisplayController.containerLayoutUpdated(layout, navigationBarHeight: chatListSearchNavigationBarHeight(context: self.context, layout: layout, cleanNavigationBarHeight: self.componentView?.headerHost?.height ?? 0.0), transition: .animated(duration: 0.4, curve: .spring))
        }
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.4, curve: .spring) : .immediate
        if self.context.supportContext != nil {
            self.updateTabBarSearchState(ViewController.TabBarSearchState(isActive: false), transition: transition)
        }
        (self.parent as? TabBarController)?.updateIsTabBarHidden(false, transition: transition)
        self.isSearchActive = false
        self.updateVoiceChatOverlayVisibility()
    }

    /// The voice chat's overlay hides over the search (CLC:4688-4695, 4803-4810); it reads `isSearchActive`.
    private func updateVoiceChatOverlayVisibility() {
        if let navigationController = self.navigationController as? NavigationController {
            for controller in navigationController.globalOverlayControllers {
                if let controller = controller as? VoiceChatOverlayController {
                    controller.updateVisibility()
                    break
                }
            }
        }
    }

    func openMessageFromSearch(peer: EnginePeer, threadId: Int64?, messageId: EngineMessage.Id, deactivateOnAction: Bool) {
        do { let strongSelf = self
            if strongSelf.interceptsSelection(peer: peer, threadId: threadId, messageId: messageId, isListRow: false) {
                if deactivateOnAction {
                    strongSelf.deactivateSearch(animated: false)
                }
                return
            }
            strongSelf.openMessageFromSearchDisposable.set((strongSelf.context.engine.peers.ensurePeerIsLocallyAvailable(peer: peer)
            |> deliverOnMainQueue).startStrict(next: { [weak self] actualPeer in
                if let strongSelf = self {
                    if let navigationController = strongSelf.navigationController as? NavigationController {
                        var scrollToEndIfExists = false
                        if let layout = strongSelf.currentContainerLayout, case .regular = layout.metrics.widthClass {
                            scrollToEndIfExists = true
                        }
                        var navigationAnimationOptions: NavigationAnimationOptions = []
                        if case .chatList(.root) = strongSelf.location {
                            navigationAnimationOptions = .removeOnMasterDetails
                        }
                        if case let .channel(channel) = actualPeer, channel.isForumOrMonoForum, let threadId {
                            let _ = strongSelf.context.sharedContext.navigateToForumThread(context: strongSelf.context, peerId: peer.id, threadId: threadId, messageId: messageId, navigationController: navigationController, activateInput: nil, scrollToEndIfExists: false, keepStack: .never, animated: true).startStandalone()
                        } else {
                            strongSelf.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: strongSelf.context, chatLocation: .peer(actualPeer), subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false), purposefulAction: { [weak self] in
                                if deactivateOnAction, self?.context.supportContext == nil {
                                    self?.deactivateSearch(animated: false)
                                }
                            }, scrollToEndIfExists: scrollToEndIfExists, options: navigationAnimationOptions))
                        }
                        strongSelf.clearRowHighlight()
                    }
                }
            }))
        }
    }

    func openPeerFromSearch(peer: EnginePeer, threadId: Int64?, dismissSearch: Bool) {
        do { let strongSelf = self
            if strongSelf.interceptsSelection(peer: peer, threadId: threadId, messageId: nil, isListRow: false) {
                if dismissSearch {
                    strongSelf.deactivateSearch(animated: false)
                }
                return
            }
            let storedPeer = strongSelf.context.engine.peers.ensurePeerIsLocallyAvailable(peer: peer) |> map { _ -> Void in return Void() }
            strongSelf.openMessageFromSearchDisposable.set((storedPeer |> deliverOnMainQueue).startStrict(completed: { [weak self] in
                if let strongSelf = self {
                    if dismissSearch {
                        strongSelf.deactivateSearch(animated: true)
                    }
                    if case .community = peer {
                        strongSelf.openCommunityView(communityId: peer.id)
                        strongSelf.clearRowHighlight()
                        return
                    }
                    var scrollToEndIfExists = false
                    if let layout = strongSelf.currentContainerLayout, case .regular = layout.metrics.widthClass {
                        scrollToEndIfExists = true
                    }
                    if let navigationController = strongSelf.navigationController as? NavigationController {
                        var navigationAnimationOptions: NavigationAnimationOptions = []
                        if case .chatList(.root) = strongSelf.location {
                            navigationAnimationOptions = .removeOnMasterDetails
                        }
                        if case let .channel(channel) = peer, channel.isForumOrMonoForum, let threadId {
                            let _ = strongSelf.context.sharedContext.navigateToForumThread(context: strongSelf.context, peerId: peer.id, threadId: threadId, messageId: nil, navigationController: navigationController, activateInput: nil, scrollToEndIfExists: false, keepStack: .never, animated: true).startStandalone()
                        } else {
                            strongSelf.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: strongSelf.context, chatLocation: .peer(peer), purposefulAction: { [weak self] in
                                if self?.context.supportContext == nil {
                                    self?.deactivateSearch(animated: false)
                                }
                            }, scrollToEndIfExists: scrollToEndIfExists, options: navigationAnimationOptions))
                        }
                        strongSelf.clearRowHighlight()
                    }
                }
            }))
        }
    }

    func addContactFromSearch(phoneNumber: String) {
        do { let strongSelf = self
            strongSelf.view.endEditing(true)
            strongSelf.context.sharedContext.openAddContact(context: strongSelf.context, peer: nil, firstName: "", lastName: "", phoneNumber: phoneNumber, label: defaultContactLabel, present: { [weak self] controller, arguments in
                self?.present(controller, in: .window(.root), with: arguments)
            }, pushController: { [weak self] controller in
                (self?.navigationController as? NavigationController)?.pushViewController(controller)
            }, completed: { [weak self] in
                self?.deactivateSearch(animated: false)
            })
        }
    }

    func searchPeerContextAction(peer: EnginePeer, source: ChatListSearchContextActionSource, node: ASDisplayNode, gesture: ContextGesture?, location: CGPoint?) {
        let strongSelf = self

        if case let .savedMessagesChats(parentPeerId) = strongSelf.location, case let .search(messageId) = source {
            // A search hit in a sub-chat list is the parent's sub-chat with the peer, as its rows are. A hit whose
            // peer is the parent names no sub-chat: a message hit's sub-chat is not always resolved to its peer, so
            // even in Saved Messages it need not be "My Notes"; and the parent's own menu is not the list's.
            if peer.id == parentPeerId {
                gesture?.cancel()
                return
            }
            let context = strongSelf.context
            let threadId = peer.id.toInt64()
            let deletion = chatListRowDeletion(location: strongSelf.location, accountPeerId: context.account.peerId)
            let actions = combineLatest(
                context.engine.data.get(TelegramEngine.EngineData.Item.Peer.ThreadData(id: parentPeerId, threadId: threadId)),
                context.engine.peers.getForumChannelPinnedTopics(id: parentPeerId)
            )
            |> map { threadData, pinnedThreadIds -> [ChatListSubChatAction] in
                let isUnread = threadData.flatMap { $0.incomingUnreadCount != 0 || $0.isMarkedUnread } ?? false
                return chatListSubChatActions(deletion: deletion, isAllThreadsRow: false, isPinned: pinnedThreadIds.contains(threadId), isUnread: isUnread)?.menu ?? []
            }
            strongSelf.openSubChatContextMenu(parentPeerId: parentPeerId, peerId: peer.id, messageId: messageId, actions: actions, node: node, gesture: gesture, location: location)
            return
        }

        if case let .channel(channel) = peer, channel.isForumOrMonoForum {
            let chatListController = strongSelf.context.sharedContext.makeChatListController(context: strongSelf.context, location: .forum(peerId: channel.id), controlsHistoryPreload: false, hideNetworkActivityStatus: true, previewing: true, enableDebugActions: false, isSideList: false)
            chatListController.navigationPresentation = .master
            let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: .controller(ChatListV2ContextControllerContentSource(controller: chatListController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController)), items: chatContextMenuItems(context: strongSelf.context, peerId: peer.id, promoInfo: nil, source: .search(source), chatListController: strongSelf, joined: false) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
            strongSelf.presentInGlobalOverlay(contextController)
        } else if case .community = peer {
            let communityController = strongSelf.makeCommunityViewController(communityId: peer.id, mode: .preview)
            let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: .controller(ChatListV2ContextControllerContentSource(controller: communityController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController)), items: chatContextMenuItems(context: strongSelf.context, peerId: peer.id, promoInfo: nil, source: .search(source), chatListController: strongSelf, joined: false) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
            strongSelf.presentInGlobalOverlay(contextController)
        } else {
            var dismissPreviewingImpl: ((Bool) -> (() -> Void))?
            var subject: ChatControllerSubject?
            if case let .search(messageId) = source, let id = messageId {
                subject = .message(id: .id(id), highlight: nil, timecode: nil, setupReply: false)
            }
            let chatController = strongSelf.context.sharedContext.makeChatController(context: strongSelf.context, chatLocation: .peer(id: peer.id), subject: subject, botStart: nil, mode: .standard(.previewing), params: nil)
            chatController.customNavigationController = strongSelf.navigationController as? NavigationController
            chatController.canReadHistory.set(false)
            chatController.dismissPreviewing = { animateIn in
                return dismissPreviewingImpl?(animateIn) ?? {}
            }
            let contextContentSource: ContextContentSource = .controller(ChatListV2ContextControllerContentSource(controller: chatController, sourceNode: node, navigationController: strongSelf.navigationController as? NavigationController))

            let contextController = makeContextController(context: strongSelf.context, presentationData: strongSelf.presentationData, source: contextContentSource, items: chatContextMenuItems(context: strongSelf.context, peerId: peer.id, promoInfo: nil, source: .search(source), chatListController: strongSelf, joined: false) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
            strongSelf.presentInGlobalOverlay(contextController)

            dismissPreviewingImpl = { [weak self, weak contextController] animateIn in
                if let self, let contextController {
                    if animateIn {
                        contextController.statusBar.statusBarStyle = .Ignore
                        contextController.animateDismissalIfNeeded()
                        self.present(contextController, in: .window(.root))
                        return {
                            contextController.dismissNow()
                        }
                    } else {
                        contextController.dismiss()
                    }
                }
                return {}
            }
        }
    }

    func openAdInfo(node: ASDisplayNode, adPeer: AdPeer) {
        let controller = self
        let referenceView = node.view

        let context = self.context
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }

        var actions: [ContextMenuItem] = []
        if adPeer.sponsorInfo != nil || adPeer.additionalInfo != nil {
            actions.append(.action(ContextMenuActionItem(text: presentationData.strings.Chat_ContextMenu_AdSponsorInfo, textColor: .primary, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Channels"), color: theme.actionSheet.primaryTextColor)
            }, iconSource: nil, action: { [weak self] c, _ in
                let _ = self
                var subItems: [ContextMenuItem] = []

                subItems.append(.action(ContextMenuActionItem(text: presentationData.strings.Common_Back, textColor: .primary, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Back"), color: theme.actionSheet.primaryTextColor)
                }, iconSource: nil, iconPosition: .left, action: { c, _ in
                    c?.popItems()
                })))

                subItems.append(.separator)

                if let sponsorInfo = adPeer.sponsorInfo {
                    subItems.append(.action(ContextMenuActionItem(text: sponsorInfo, textColor: .primary, textLayout: .multiline, textFont: .custom(font: Font.regular(floor(presentationData.listsFontSize.baseDisplaySize * 0.8)), height: nil, verticalOffset: nil), badge: nil, icon: { theme in
                        return nil
                    }, iconSource: nil, action: { [weak self] c, _ in
                        c?.dismiss(completion: {
                            UIPasteboard.general.string = sponsorInfo

                            if let self {
                                self.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Chat_ContextMenu_AdSponsorInfoCopied), elevatedLayout: false, action: { _ in
                                    return true
                                }), in: .current)
                            }
                        })
                    })))
                }
                if let additionalInfo = adPeer.additionalInfo {
                    subItems.append(.action(ContextMenuActionItem(text: additionalInfo, textColor: .primary, textLayout: .multiline, textFont: .custom(font: Font.regular(floor(presentationData.listsFontSize.baseDisplaySize * 0.8)), height: nil, verticalOffset: nil), badge: nil, icon: { theme in
                        return nil
                    }, iconSource: nil, action: { [weak self] c, _ in
                        c?.dismiss(completion: {
                            UIPasteboard.general.string = additionalInfo

                            if let self {
                                self.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Chat_ContextMenu_AdSponsorInfoCopied), elevatedLayout: false, action: { _ in
                                    return true
                                }), in: .current)
                            }
                        })
                    })))
                }

                c?.pushItems(items: .single(ContextController.Items(content: .list(subItems))))
            })))
        }

        actions.append(.action(ContextMenuActionItem(text: presentationData.strings.Chat_ContextMenu_AboutAd, textColor: .primary, textLayout: .twoLinesMax, textFont: .custom(font: Font.regular(presentationData.listsFontSize.baseDisplaySize - 1.0), height: nil, verticalOffset: nil), badge: nil, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Info"), color: theme.actionSheet.primaryTextColor)
        }, iconSource: nil, action: { [weak self] _, f in
            f(.default)
            if let self {
                self.push(AdsInfoScreen(context: self.context, mode: .search))
            }
        })))

        actions.append(.action(ContextMenuActionItem(text: presentationData.strings.Chat_ContextMenu_ReportAd, textColor: .primary, textLayout: .twoLinesMax, textFont: .custom(font: Font.regular(presentationData.listsFontSize.baseDisplaySize - 1.0), height: nil, verticalOffset: nil), badge: nil, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Restrict"), color: theme.actionSheet.primaryTextColor)
        }, iconSource: nil, action: { [weak self] _, f in
            f(.default)

            guard let navigationController = self?.navigationController as? NavigationController else {
                return
            }

            let _ = (context.engine.messages.reportAdMessage(opaqueId: adPeer.opaqueId, option: nil)
                     |> deliverOnMainQueue).start(next: { [weak navigationController] result in
                if case let .options(title, options) = result {
                    Queue.mainQueue().after(0.2) {
                        navigationController?.pushViewController(
                            AdsReportScreen(
                                context: context,
                                opaqueId: adPeer.opaqueId,
                                title: title,
                                options: options,
                                completed: {
                                }
                            )
                        )
                    }
                }
            })
        })))

        actions.append(.separator)

        actions.append(.action(ContextMenuActionItem(text: presentationData.strings.Chat_ContextMenu_RemoveAd, textColor: .primary, textLayout: .twoLinesMax, textFont: .custom(font: Font.regular(presentationData.listsFontSize.baseDisplaySize - 1.0), height: nil, verticalOffset: nil), badge: nil, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Clear"), color: theme.actionSheet.primaryTextColor)
        }, iconSource: nil, action: { [weak self] c, _ in
            guard let navigationController = self?.navigationController as? NavigationController else {
                return
            }
            c?.dismiss(completion: { [weak self] in
                guard let self else {
                    return
                }
                if context.isPremium {
                    self.present(UndoOverlayController(presentationData: self.presentationData, content: .actionSucceeded(title: nil, text: self.presentationData.strings.ReportAd_Hidden, cancel: nil, destructive: false), elevatedLayout: false, action: { _ in
                        return true
                    }), in: .current)

                    let _ = self.context.engine.accountData.updateAdMessagesEnabled(enabled: false).start()

                    if let searchContentNode = self.v2SearchDisplayController?.contentNode as? ChatListSearchContainerNode {
                        searchContentNode.removeAds()
                    }
                } else {
                    var replaceImpl: ((ViewController) -> Void)?
                    let demoController = context.sharedContext.makePremiumDemoController(context: context, subject: .noAds, forceDark: false, action: {
                        let controller = context.sharedContext.makePremiumIntroController(context: context, source: .ads, forceDark: false, dismissed: nil)
                        replaceImpl?(controller)
                    }, dismissed: nil)
                    replaceImpl = { [weak demoController] c in
                        demoController?.replace(with: c)
                    }
                    navigationController.pushViewController(demoController)
                }
            })
        })))

        let contextController = makeContextController(presentationData: presentationData, source: .reference(AdsInfoContextReferenceContentSource(controller: controller, sourceView: referenceView, insets: .zero, contentInsets: .zero)), items: .single(ContextController.Items(content: .list(actions))), gesture: nil)
        controller.presentInGlobalOverlay(contextController)
    }
}

/// An ad's info menu anchor (CLC: `AdsInfoContextReferenceContentSource`).
private final class AdsInfoContextReferenceContentSource: ContextReferenceContentSource {
    let controller: ViewController
    let sourceView: UIView
    let insets: UIEdgeInsets
    let contentInsets: UIEdgeInsets

    init(controller: ViewController, sourceView: UIView, insets: UIEdgeInsets, contentInsets: UIEdgeInsets = UIEdgeInsets()) {
        self.controller = controller
        self.sourceView = sourceView
        self.insets = insets
        self.contentInsets = contentInsets
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds.inset(by: self.insets), insets: self.contentInsets)
    }
}

// A forum's side list: its top topic icons as tags under the search field (CLC:4578-4615, CLCN:1785-1800).
extension ChatListV2Screen {
    func updateSideListTopicIcons() {
        guard self.isSideList, case let .forum(peerId) = self.location else {
            return
        }
        // The first page without a query, filter or offset is the one that carries the forum's top icons.
        self.sideListTopicIconsDisposable.set((self.context.engine.messages.requestForumTopics(peerId: peerId, limit: 20)
        |> map { page -> [Int64] in
            return page.topIconEmojiIds ?? []
        }
        |> `catch` { _ -> Signal<[Int64], NoError> in
            return .single([])
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] fileIds in
            guard let self, self.sideListTopicIconFileIds != fileIds else {
                return
            }
            self.sideListTopicIconFileIds = fileIds
            self.headerContentUpdated(transition: .animated(duration: 0.3, curve: .spring))
        }))
    }

    /// A tag under the side list's search field. Closed, the search opens filtered by its icon, without the keyboard;
    /// open, the tap selects the icon, or shows all topics again if it was selected.
    func sideListTopicIconTagTapped(_ fileId: Int64) {
        if let searchContentNode = self.v2SearchDisplayController?.contentNode as? ChatListSearchContainerNode {
            self.sideListSelectedTopicIconFileId = self.sideListSelectedTopicIconFileId == fileId ? nil : fileId
            searchContentNode.setTopicIconFileId(self.sideListSelectedTopicIconFileId)
            self.headerContentUpdated(transition: .immediate)
            return
        }
        if self.isSearchActive {
            return
        }
        self.sideListSelectedTopicIconFileId = fileId
        self.activateSearch(filter: .topics, query: nil)
    }

    /// The tags row under the header's search field, in and out of the search (not while an external search is up).
    func sideListSearchAccessory() -> AnyComponent<Empty>? {
        guard self.isSideList, case .forum = self.location, !self.sideListTopicIconFileIds.isEmpty, self.componentView?.activeSearch?.isExternal != true else {
            return nil
        }
        return AnyComponent(ChatListTopicIconTagsComponent(
            context: self.context,
            theme: self.presentationData.theme,
            fileIds: self.sideListTopicIconFileIds,
            selectedFileId: self.componentView?.activeSearch != nil ? self.sideListSelectedTopicIconFileId : nil,
            sideInset: 0.0,
            action: { [weak self] fileId in
                self?.sideListTopicIconTagTapped(fileId)
            }
        ))
    }
}
