import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import PresentationDataUtils
import ActionSheetPeerItem
import LocalizedPeerData
import PhoneNumberFormat
import SettingsUI
import SimBindingModel
import SimBindingCore

/// The block shown while the server keeps this account's session restricted (SIM binding, India;
/// `docs/superpowers/specs/2026-12-18-sim-binding-part2-design.md`, section B). The caller presents it in the main
/// window's top layer: `presentedOverCoveringView` keeps the alerts and sheets of the controllers inside it in it, while
/// everything the hidden app presents goes under it. Devices opens the reduced Active Sessions, Switch Account the
/// other logged-in accounts, Log Out logs out after a confirmation. VoiceOver: the window hides what is under an opaque
/// controller of the top layer (`isOpaqueWhenInOverlay`, true for a navigation controller), as under the passcode lock;
/// `accessibilityViewIsModal` would also hide the passcode lock above the block, a sibling view.
public func makeSimBindingBlockController(context: AccountContext) -> NavigationController {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let navigationController = NavigationController(mode: .single, theme: NavigationControllerTheme(presentationTheme: presentationData.theme))
    navigationController.presentedOverCoveringView = true
    navigationController.isOpaqueWhenInOverlay = true

    let screen = SimBindingScreen(
        context: context,
        openVerification: { [weak navigationController] in
            // Inside the block: its presentations stay in it (Part 3, J); the screen starts its main action.
            navigationController?.pushViewController(SimVerificationScreen(context: context, startsMainAction: true))
        },
        openDevices: { [weak navigationController] in
            guard let navigationController else {
                return
            }
            let controller = recentSessionsController(
                context: context,
                activeSessionsContext: context.engine.privacy.activeSessions(),
                webSessionsContext: context.engine.privacy.webSessions(),
                websitesOnly: false,
                simBindRestricted: true
            )
            navigationController.pushViewController(controller)
        },
        switchAccount: { [weak navigationController] in
            guard let navigationController else {
                return
            }
            presentSimBindingAccountSwitch(context: context, navigationController: navigationController)
        },
        logOut: { [weak navigationController] in
            guard let navigationController else {
                return
            }
            presentSimBindingLogOutConfirmation(context: context, navigationController: navigationController)
        }
    )
    navigationController.setViewControllers([screen], animated: false)
    return navigationController
}

/// The other logged-in accounts (avatar, name and number); choosing one switches to it, which replaces the app's
/// context and with it this block.
private func presentSimBindingAccountSwitch(context: AccountContext, navigationController: NavigationController) {
    let _ = (context.sharedContext.activeAccountsWithInfo
    |> take(1)
    |> deliverOnMainQueue).startStandalone(next: { [weak navigationController] accounts in
        guard let navigationController, let presenter = navigationController.topViewController as? ViewController else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let texts = SimBindingTexts(strings: presentationData.strings)
        let contentSettings = context.currentContentSettings.with { $0 }

        let controller = ActionSheetController(presentationData: presentationData)
        let dismissAction: () -> Void = { [weak controller] in
            controller?.dismissAnimated()
        }
        var items: [ActionSheetItem] = []
        for info in accounts.accounts {
            if info.account.id == context.account.id {
                continue
            }
            let accountId = info.account.id
            var title = info.peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
            if case let .user(user) = info.peer, let phone = user.phone, !phone.isEmpty {
                title += " · " + formatPhoneNumber(context: context, number: phone)
            }
            items.append(ActionSheetPeerItem(
                accountPeerId: info.account.peerId,
                stateManager: info.account.stateManager,
                contentSettings: contentSettings,
                peer: info.peer,
                title: title,
                isSelected: false,
                strings: presentationData.strings,
                theme: presentationData.theme,
                action: {
                    dismissAction()
                    context.sharedContext.switchToAccount(id: accountId, fromSettingsController: nil, withChatListController: nil)
                }
            ))
        }
        if items.isEmpty {
            return
        }
        controller.setItemGroups([
            ActionSheetItemGroup(items: items),
            ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: texts.string(.cancel), action: {
                    dismissAction()
                })
            ])
        ])
        presenter.present(controller, in: .window(.root))
    })
}

/// Log Out: never without this confirmation; then the logout the Settings screen uses.
private func presentSimBindingLogOutConfirmation(context: AccountContext, navigationController: NavigationController) {
    guard let presenter = navigationController.topViewController as? ViewController else {
        return
    }
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let texts = SimBindingTexts(strings: presentationData.strings)
    let alertController = textAlertController(
        context: context,
        title: texts.string(.logOutConfirmationTitle),
        text: texts.string(.logOutConfirmationText),
        actions: [
            TextAlertAction(type: .genericAction, title: texts.string(.cancel), action: {
            }),
            TextAlertAction(type: .destructiveAction, title: texts.string(.logOut), action: {
                Logger.shared.log("SimBind", "logging out from the frozen screen")
                let _ = logoutFromAccount(id: context.account.id, accountManager: context.sharedContext.accountManager, alreadyLoggedOutRemotely: false).startStandalone()
            })
        ]
    )
    presenter.present(alertController, in: .window(.root))
}
