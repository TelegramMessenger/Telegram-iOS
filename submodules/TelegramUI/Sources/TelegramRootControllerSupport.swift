import Foundation
import UIKit
import AccountContext
import ContactListUI
import Display
import TabBarUI
import TelegramCore

struct SupportChatListBesideState {
    let hidesTabBarItems: Bool
    let hidesTabBar: Bool
    let showsListOnly: Bool
    let narrowListPeerId: EnginePeer.Id?
}

extension TelegramRootController {
    private static let supportChatListWidthKey = "supportChatListColumnWidth"

    static func supportStoredChatListWidth() -> CGFloat? {
        return (UserDefaults.standard.object(forKey: TelegramRootController.supportChatListWidthKey) as? Double).map { CGFloat($0) }
    }

    func supportMasterWidth(for layout: ContainerViewLayout) -> CGFloat? {
        let narrowListPeerId = self.supportPendingBesideState != nil ? self.supportPendingBesideState?.narrowListPeerId : (self.chatListController as? ChatListSupportHost)?.supportNarrowListPeerId
        guard narrowListPeerId != nil else {
            return nil
        }
        return layout.safeInsets.left + 72.0
    }

    private func supportChatListWidthLimits(layout: ContainerViewLayout) -> ClosedRange<CGFloat>? {
        let maxWidth = min(540.0, layout.size.width - 380.0)
        guard maxWidth >= 260.0 else {
            return nil
        }
        return 260.0 ... maxWidth
    }

    func supportResizableMasterWidth(for layout: ContainerViewLayout) -> CGFloat? {
        guard self.context.supportContext != nil, layout.deviceMetrics.type == .tablet, let limits = self.supportChatListWidthLimits(layout: layout) else {
            return nil
        }
        self.supportChatListWidthLayout = layout
        let width = self.supportChatListWidth ?? splitMasterWidth(containerSize: layout.size, division: layout.division)
        return floor(min(max(width, limits.lowerBound), limits.upperBound))
    }

    func supportMasterWidthDragged(to width: CGFloat, isFinal: Bool) {
        guard let layout = self.supportChatListWidthLayout, let limits = self.supportChatListWidthLimits(layout: layout) else {
            return
        }
        let width = floor(min(max(width, limits.lowerBound), limits.upperBound))
        self.supportChatListWidth = width
        if isFinal {
            UserDefaults.standard.set(Double(width), forKey: TelegramRootController.supportChatListWidthKey)
        }
    }

    func supportRootMetrics(for layout: ContainerViewLayout) -> LayoutMetrics {
        guard let supportContext = self.context.supportContext, case .compact = layout.metrics.widthClass else {
            return layout.metrics
        }
        let isLandscape = layout.size.width > layout.size.height
        let chatListBeside = supportContext.currentChatListBeside
        var openChatPeerId: EnginePeer.Id?
        if supportChatListBesideUsesSplitView(chatListBeside, isLandscape: isLandscape), self.rootTabController?.currentController === self.chatListController {
            for controller in self.viewControllers.reversed() {
                if let controller = controller as? ChatControllerImpl, let peerId = controller.chatLocation.peerId {
                    openChatPeerId = peerId
                    break
                }
            }
        }
        let showsListBesideChat = openChatPeerId != nil
        let narrowsList = showsListBesideChat && supportChatListBesideNarrowsList(chatListBeside, isLandscape: isLandscape)
        self.supportPendingBesideState = SupportChatListBesideState(hidesTabBarItems: showsListBesideChat && !narrowsList, hidesTabBar: narrowsList, showsListOnly: showsListBesideChat, narrowListPeerId: narrowsList ? openChatPeerId : nil)
        if showsListBesideChat {
            return LayoutMetrics(widthClass: .regular, heightClass: .regular, orientation: layout.metrics.orientation, windowSize: layout.metrics.windowSize)
        }
        return layout.metrics
    }

    func supportApplyBesideState() {
        guard let state = self.supportPendingBesideState else {
            return
        }
        self.supportPendingBesideState = nil
        (self.rootTabController as? TabBarControllerImpl)?.hidesTabBarItems = state.hidesTabBarItems
        (self.rootTabController as? TabBarControllerImpl)?.hidesTabBar = state.hidesTabBar
        (self.chatListController as? ChatListSupportHost)?.supportShowsListOnly = state.showsListOnly
        (self.chatListController as? ChatListSupportHost)?.supportNarrowListPeerId = state.narrowListPeerId
    }

    public func openAddContact() {
        let contactsController = self.contactsController ?? ContactsController(context: self.context)
        self.supportAddContactController = contactsController
        contactsController.addPressed()
    }
}
