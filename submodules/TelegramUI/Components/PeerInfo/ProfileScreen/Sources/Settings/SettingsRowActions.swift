import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import PresentationDataUtils
import AccountContext
import ContextUI
import SettingsUI
import WebUI
import AttachmentUI
import UndoUI

/// The Settings rows' own actions beside the destinations (`openSettings`): the other accounts (switch, menu, log out),
/// a suggestion's dismissal, the bot apps. Today's `PeerInfoSettingsTabActions.swift` and `PeerInfoScreen.openBotApp`.
extension SettingsScreen {
    func performRowAction(_ action: SettingsRowAction) {
        switch action {
        case let .open(destination):
            self.openSettings(destination)
        case let .switchAccount(id):
            #if DEBUG
            if settingsV2DebugFakeRows && id == self.context.account.id {
                NSLog("SETTINGS-V2 fake account: switch")
                return
            }
            #endif
            self.switchToAccount(id: id)
        case let .dismissSuggestion(suggestion):
            #if DEBUG
            if settingsV2DebugFakeRows {
                NSLog("SETTINGS-V2 fake suggestion: dismiss")
                return
            }
            #endif
            let _ = self.context.engine.notices.dismissServerProvidedSuggestion(suggestion: suggestion.id).startStandalone()
        case let .openBot(bot):
            self.openBotApp(bot)
        }
    }

    /// Today's: stops the accounts' updates (the tab is about to be rebuilt for the other account) and switches.
    func switchToAccount(id: AccountRecordId) {
        self.accountsAndPeers.set(.never())
        self.context.sharedContext.switchToAccount(id: id, fromSettingsController: nil, withChatListController: nil)
    }

    /// Today's account menu: that account's chat list as the preview; Mark All As Read while it has unread chats, Log Out.
    func openAccountMenu(id: AccountRecordId, sourceView: UIView, gesture: ContextGesture?) {
        var selectedAccount: Account?
        let _ = (self.accountsAndPeers.get()
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { accountsAndPeers in
            for (account, _, _) in accountsAndPeers.1 where account.account.id == id {
                selectedAccount = account.account
                break
            }
        })
        guard let selectedAccount else {
            gesture?.cancel()
            return
        }
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        let accountContext = self.context.sharedContext.makeTempAccountContext(account: selectedAccount)
        let chatListController = accountContext.sharedContext.makeChatListController(context: accountContext, location: .chatList(groupId: EngineChatList.Group(.root)), controlsHistoryPreload: false, hideNetworkActivityStatus: true, previewing: true, enableDebugActions: false, isSideList: false)
        let items = settingsAccountMenuItems(context: accountContext, logout: { [weak self] in
            self?.logoutAccount(id: id)
        })
        let contextController = makeContextController(presentationData: presentationData, source: .controller(ProfilePreviewContentSource(controller: chatListController, sourceView: sourceView)), items: items |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
        self.presentInGlobalOverlay(contextController)
    }

    /// Today's confirmation (its text from `logoutConfirmationText`), then the log out.
    func logoutAccount(id: AccountRecordId) {
        #if DEBUG
        if settingsV2DebugFakeRows && id == self.context.account.id {
            NSLog("SETTINGS-V2 fake account: log out")
            return
        }
        #endif
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        self.logoutConfirmationDisposable.set((self.context.sharedContext.activeAccountContexts
        |> take(1)
        |> mapToSignal { primary, accounts, _ -> Signal<String, NoError> in
            let accountContext: AccountContext?
            if let primary, primary.account.id == id {
                accountContext = primary
            } else {
                accountContext = accounts.first(where: { $0.0 == id })?.1
            }
            guard let accountContext else {
                return .complete()
            }
            return logoutConfirmationText(context: accountContext, presentationData: presentationData)
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] text in
            guard let self else {
                return
            }
            let controller = textAlertController(
                context: self.context,
                updatedPresentationData: nil,
                title: presentationData.strings.Settings_LogoutConfirmationTitle,
                text: text,
                actions: [
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {
                    }),
                    TextAlertAction(type: .defaultDestructiveAction, title: presentationData.strings.Settings_Logout, action: { [weak self] in
                        guard let self else {
                            return
                        }
                        let _ = logoutFromAccount(id: id, accountManager: self.context.sharedContext.accountManager, alreadyLoggedOutRemotely: false).startStandalone()
                    })
                ],
                parseMarkdown: true
            )
            self.present(controller, in: .window(.root))
        }))
    }

    /// Today's `openBotApp` (`PeerInfoScreen.swift`): a minimized copy is brought back; else the terms first for a bot
    /// not activated or showing its disclaimer, then the app full size from Settings.
    func openBotApp(_ bot: AttachMenuBot) {
        if let navigationController = self.navigationController as? NavigationController, let minimizedContainer = navigationController.minimizedContainer {
            for controller in minimizedContainer.controllers {
                if let controller = controller as? AttachmentController, let mainController = controller.mainController as? WebAppController, mainController.botId == bot.peer.id && mainController.source == .settings {
                    navigationController.maximizeViewController(controller, animated: true)
                    return
                }
            }
        }

        // A `let`: the closure below captures it (Swift 6.4 miscompiles a `[weak]` local closure capturing a `var`).
        let appSettings: BotAppSettings? = (self.currentData?.cachedData as? CachedUserData)?.botInfo?.appSettings

        let context = self.context
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let proceed: (Bool) -> Void = { [weak self] installed in
            guard let self else {
                return
            }
            let peerId = self.peerId
            let params = WebAppParameters(source: .settings, peerId: context.account.peerId, botId: bot.peer.id, botName: bot.peer.compactDisplayTitle, botVerified: bot.peer.isVerified, botAddress: bot.peer.addressName ?? "", appName: "", url: nil, queryId: nil, payload: nil, buttonText: nil, keepAliveSignal: nil, forceHasSettings: bot.flags.contains(.hasSettings), fullSize: true, appSettings: appSettings)

            var openUrlImpl: ((String, Bool, Bool, @escaping () -> Void) -> Void)?
            var presentImpl: ((ViewController, Any?) -> Void)?

            let controller = standaloneWebAppController(context: context, updatedPresentationData: nil, params: params, threadId: nil, openUrl: { url, concealed, forceUpdate, commit in
                openUrlImpl?(url, concealed, forceUpdate, commit)
            }, requestSwitchInline: { _, _, _ in
            }, getNavigationController: { [weak self] in
                return (self?.navigationController as? NavigationController) ?? context.sharedContext.mainWindow?.viewController as? NavigationController
            })
            controller.navigationPresentation = .flatModal
            self.push(controller)

            openUrlImpl = { [weak self, weak controller] url, concealed, forceUpdate, commit in
                let _ = context.sharedContext.openUserGeneratedUrl(context: context, peerId: peerId, url: url, webpage: nil, concealed: concealed, forceConcealed: false, skipUrlAuth: false, skipConcealedAlert: false, forceDark: false, present: { [weak self] c in
                    self?.present(c, in: .window(.root))
                }, openResolved: { result in
                    var navigationController: NavigationController?
                    if let current = self?.navigationController as? NavigationController {
                        navigationController = current
                    } else if let current = controller?.navigationController as? NavigationController {
                        navigationController = current
                    }
                    context.sharedContext.openResolvedUrl(result, context: context, urlContext: .generic, navigationController: navigationController, forceExternal: false, forceUpdate: forceUpdate, openPeer: { peer, navigation in
                        if let navigationController {
                            settingsOpenPeer(context: context, peerId: peer.id, navigation: navigation, navigationController: navigationController)
                        }
                        commit()
                    }, sendFile: nil,
                    sendSticker: nil,
                    sendEmoji: nil,
                    requestMessageActionUrlAuth: nil,
                    joinVoiceChat: { _, _, _ in
                    },
                    present: { c, a in
                        presentImpl?(c, a)
                    }, dismissInput: {
                        context.sharedContext.mainWindow?.viewController?.view.endEditing(false)
                    }, contentContext: nil, progress: nil, completion: nil)
                }, progress: nil, alertDisplayUpdated: nil, concealedAlertOption: nil)
            }
            presentImpl = { [weak controller] c, a in
                controller?.present(c, in: .window(.root), with: a)
            }

            if installed {
                Queue.mainQueue().after(0.3, {
                    let text: String
                    if bot.flags.contains(.showInSettings) {
                        text = presentationData.strings.WebApp_ShortcutsSettingsAdded(bot.peer.compactDisplayTitle).string
                    } else {
                        text = presentationData.strings.WebApp_ShortcutsAdded(bot.peer.compactDisplayTitle).string
                    }
                    controller.present(
                        UndoOverlayController(presentationData: presentationData, content: .succeed(text: text, timeout: 5.0, customUndoText: nil), elevatedLayout: false, position: .top, action: { _ in return false }),
                        in: .current
                    )
                })
            }
        }

        if bot.flags.contains(.notActivated) || bot.flags.contains(.showInSettingsDisclaimer) {
            let alertController = webAppTermsAlertController(context: context, updatedPresentationData: nil, completion: { allowWrite in
                let showInstalledTooltip = !bot.flags.contains(.showInSettingsDisclaimer)
                if bot.flags.contains(.showInSettingsDisclaimer) {
                    let _ = context.engine.messages.acceptAttachMenuBotDisclaimer(botId: bot.peer.id).startStandalone()
                }
                if bot.flags.contains(.notActivated) {
                    let _ = (context.engine.messages.addBotToAttachMenu(botId: bot.peer.id, allowWrite: allowWrite)
                    |> deliverOnMainQueue).startStandalone(error: { _ in
                    }, completed: {
                        proceed(showInstalledTooltip)
                    })
                } else {
                    proceed(false)
                }
            })
            self.present(alertController, in: .window(.root))
        } else {
            proceed(false)
        }
    }
}

/// Today's account menu items (`accountContextMenuItems`).
private func settingsAccountMenuItems(context: AccountContext, logout: @escaping () -> Void) -> Signal<[ContextMenuItem], NoError> {
    let strings = context.sharedContext.currentPresentationData.with({ $0 }).strings
    return context.engine.messages.unreadChatListPeerIds(groupId: .root, filterPredicate: nil)
    |> map { unreadChatListPeerIds -> [ContextMenuItem] in
        var items: [ContextMenuItem] = []
        if !unreadChatListPeerIds.isEmpty {
            items.append(.action(ContextMenuActionItem(text: strings.ChatList_Context_MarkAllAsRead, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/MarkAsRead"), color: theme.contextMenu.primaryColor) }, action: { _, f in
                let _ = (context.engine.messages.markAllChatsAsReadInteractively(items: [(groupId: .root, filterPredicate: nil)])
                |> deliverOnMainQueue).startStandalone(completed: {
                    f(.default)
                })
            })))
        }
        items.append(.action(ContextMenuActionItem(text: strings.Settings_Context_Logout, textColor: .destructive, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Logout"), color: theme.contextMenu.destructiveColor) }, action: { _, f in
            logout()
            f(.default)
        })))
        return items
    }
}

/// Today's `PeerInfoScreenImpl.openPeer`, for a link opened from a bot app.
func settingsOpenPeer(context: AccountContext, peerId: EnginePeer.Id, navigation: ChatControllerInteractionNavigateToPeer, navigationController: NavigationController) {
    let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
    |> deliverOnMainQueue).startStandalone(next: { peer in
        guard let peer else {
            return
        }
        switch navigation {
        case .default:
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .always))
        case let .chat(_, subject, peekData):
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), subject: subject, keepStack: .always, peekData: peekData))
        case .info:
            if peer.restrictionText(platform: "ios", contentSettings: context.currentContentSettings.with { $0 }) == nil {
                // A strong capture, as the enclosing closure's: the task lives only until the local read finishes.
                Task { @MainActor in
                    context.sharedContext.pushPeerInfoController(context: context, peer: peer, push: { infoController in
                        navigationController.pushViewController(infoController)
                    })
                }
            }
        case let .withBotStartPayload(startPayload):
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), botStart: startPayload))
        case let .withAttachBot(attachBotStart):
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), attachBotStart: attachBotStart))
        case let .withBotApp(botAppStart):
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), botAppStart: botAppStart))
        }
    })
}
