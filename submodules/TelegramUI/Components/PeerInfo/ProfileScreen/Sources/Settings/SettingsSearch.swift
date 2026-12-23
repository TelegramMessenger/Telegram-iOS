import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import SearchBarNode
import SearchUI
import SettingsUI
import UndoUI

/// Settings' search (today's `activateSearch` for Settings, `PeerInfoScreen.swift:5143-5226`): today's
/// `SettingsSearchContainerNode` with its eight inputs (the FAQ preloaded), its four presentation modes and the results'
/// Copy Link menu, in the page's search hosts (as profile v2's `ProfileSearch`). The tab bar hides while it is open.
final class SettingsSearch {
    private weak var controller: SettingsScreen?
    private var searchDisplayController: SearchDisplayController?
    private var navigationHeight: CGFloat = 0.0
    /// The field is the tab bar's (a support account's search button there), not one in the page's bar host.
    private(set) var usesTabBarField = false

    /// The page's hosts: the search bar goes into the bar host (`true`), the results into the content host.
    var insertSubnode: ((ASDisplayNode, Bool) -> Void)?
    /// The page lays out again (the hosts, the search's layout).
    var layoutUpdated: ((ContainedViewLayoutTransition) -> Void)?

    init(controller: SettingsScreen) {
        self.controller = controller
    }

    var isActive: Bool {
        return self.searchDisplayController != nil
    }

    func activate(isFromTabBar: Bool = false) {
        guard !self.isActive, let controller = self.controller, let layout = controller.currentlyAppliedLayout, let settings = controller.currentData?.globalSettings else {
            return
        }
        let context = controller.context
        let usesTabBarField = isFromTabBar && context.supportContext != nil
        self.usesTabBarField = usesTabBarField
        controller.setupFaqIfNeeded()
        controller.navigationBar?.setRowHiddenByScreen(true, transition: .animated(duration: 0.3, curve: .easeInOut))
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let contentNode = SettingsSearchContainerNode(
            context: context,
            openResult: { [weak self] result in
                guard let self, let controller = self.controller, let navigationController = controller.navigationController as? NavigationController else {
                    return
                }
                result.present(context, navigationController, { [weak self] mode, resultController in
                    guard let self, let controller = self.controller else {
                        return
                    }
                    switch mode {
                    case .push:
                        if let resultController {
                            controller.push(resultController)
                        }
                    case .modal:
                        if let resultController {
                            controller.present(resultController, in: .window(.root), with: ViewControllerPresentationArguments(presentationAnimation: .modalSheet, completion: { [weak self] in
                                self?.deactivate()
                            }))
                        }
                    case .immediate:
                        if let resultController {
                            controller.present(resultController, in: .window(.root), with: nil)
                        }
                    case .dismiss:
                        self.deactivate()
                    }
                })
            },
            openContextMenu: { [weak self] item, sourceNode, _, gesture in
                guard let self, let controller = self.controller else {
                    return
                }
                // Today's "Copy Link" (English, as today's).
                let link = "tg://settings/\(item.id)"
                let items: [ContextMenuItem] = [
                    .action(ContextMenuActionItem(
                        text: "Copy Link",
                        icon: { theme in
                            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Link"), color: theme.contextMenu.primaryColor)
                        },
                        action: { [weak controller] _, f in
                            f(.default)
                            UIPasteboard.general.string = link
                            guard let controller else {
                                return
                            }
                            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                            controller.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                        }
                    ))
                ]
                let contextController = makeContextController(
                    presentationData: presentationData,
                    source: .extracted(ProfileNodeExtractedContentSource(sourceNode: sourceNode)),
                    items: .single(ContextController.Items(content: .list(items))),
                    recognizer: nil,
                    gesture: gesture as? ContextGesture
                )
                context.sharedContext.mainWindow?.presentInGlobalOverlay(contextController)
            },
            resolvedFaqUrl: controller.cachedFaq.get(),
            exceptionsList: .single(settings.notificationExceptions),
            archivedStickerPacks: .single(settings.archivedStickerPacks),
            privacySettings: .single(settings.privacySettings),
            hasTwoStepAuth: controller.hasTwoStepAuth.get(),
            twoStepAuthData: controller.twoStepAccessConfiguration.get(),
            activeSessionsContext: controller.activeSessionsContextAndCount.get() |> map { $0?.0 },
            webSessionsContext: controller.activeSessionsContextAndCount.get() |> map { $0?.2 }
        )
        let searchDisplayController = SearchDisplayController(presentationData: presentationData, mode: .navigation, placeholder: presentationData.strings.Settings_Search, hasBackground: false, contentNode: contentNode, cancel: { [weak self] in
            self?.deactivate()
        }, fieldStyle: .glass, searchBarIsExternal: usesTabBarField)
        self.searchDisplayController = searchDisplayController
        // The close comes in where the slot's search fades out with the row, when the slot is the row's rightmost key.
        if !usesTabBarField, let barKeys = controller.barKeys, barKeys.slotIsRightmost {
            searchDisplayController.closeReplacesScreenButton = true
            barKeys.setSlotIconHiddenBySearch(true)
        }
        searchDisplayController.containerLayoutUpdated(layout, navigationBarHeight: self.navigationHeight + 10.0, transition: .immediate)
        searchDisplayController.activate(insertSubnode: { [weak self] subnode, isSearchBar in
            self?.insertSubnode?(subnode, isSearchBar)
        }, placeholder: nil)
        if usesTabBarField {
            controller.updateTabBarSearchState(ViewController.TabBarSearchState(isActive: true), transition: .animated(duration: 0.4, curve: .spring))
            if let searchBarNode = controller.currentTabBarSearchNode?() as? SearchBarNode {
                searchDisplayController.setSearchBar(searchBarNode)
                searchBarNode.activate()
            }
        } else {
            (controller.parent as? TabBarController)?.updateIsTabBarHidden(true, transition: .animated(duration: 0.4, curve: .spring))
        }
        self.layoutUpdated?(.immediate)
    }

    func deactivate() {
        guard let searchDisplayController = self.searchDisplayController else {
            return
        }
        self.controller?.barKeys?.setSlotIconHiddenBySearch(false)
        self.searchDisplayController = nil
        searchDisplayController.deactivate(placeholder: nil)
        self.controller?.dismissAllTooltips()
        self.controller?.navigationBar?.setRowHiddenByScreen(false, transition: .animated(duration: 0.4, curve: .spring))
        if self.usesTabBarField {
            self.usesTabBarField = false
            self.controller?.updateTabBarSearchState(ViewController.TabBarSearchState(isActive: false), transition: .animated(duration: 0.4, curve: .spring))
        } else {
            (self.controller?.parent as? TabBarController)?.updateIsTabBarHidden(false, transition: .animated(duration: 0.4, curve: .spring))
        }
        self.layoutUpdated?(.animated(duration: 0.4, curve: .spring))
    }

    /// Every page layout: today's `containerLayoutUpdated(layout, navigationBarHeight: navigationHeight + 10)`.
    func containerLayoutUpdated(layout: ContainerViewLayout, navigationHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        self.navigationHeight = navigationHeight
        self.searchDisplayController?.containerLayoutUpdated(layout, navigationBarHeight: navigationHeight + 10.0, transition: transition)
    }
}
