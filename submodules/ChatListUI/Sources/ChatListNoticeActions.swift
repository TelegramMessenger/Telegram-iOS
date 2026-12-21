import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import UndoUI
import AvatarUploadToastScreen

// The chat list notices' actions, shared by both chat list screens (moved out of `ChatListControllerImpl`): `controller`
// is the chat list screen that shows the notice, and pushes or presents what the action opens.

/// The "add your birthday" notice: dismisses the suggestion and opens the birthday picker.
public func chatListOpenBirthdaySetup(context: AccountContext, controller: ViewController) {
    let _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.setupBirthday.id).startStandalone()

    let settingsPromise: Promise<AccountPrivacySettings?>
    if let rootController = context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface, let current = rootController.getPrivacySettings() {
        settingsPromise = current
    } else {
        settingsPromise = Promise()
        settingsPromise.set(.single(nil) |> then(context.engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)))
    }

    let birthdayController = context.sharedContext.makeBirthdayPickerScreen(
        context: context,
        settings: settingsPromise,
        openSettings: { [weak controller] in
            guard let controller else {
                return
            }
            context.sharedContext.makeBirthdayPrivacyController(context: context, settings: settingsPromise, openedFromBirthdayScreen: true, present: { [weak controller] c in
                controller?.push(c)
            })
        },
        completion: { [weak controller] value in
            guard let controller else {
                return
            }

            let _ = context.engine.accountData.updateBirthday(birthday: value).startStandalone()

            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            controller.present(UndoOverlayController(presentationData: presentationData, content: .actionSucceeded(title: nil, text: presentationData.strings.Birthday_Added, cancel: nil, destructive: false), elevatedLayout: false, action: { _ in
                return true
            }), in: .current)
        }
    )
    controller.push(birthdayController)
}

/// The low Stars balance notice: the Stars purchase screen, for `amount` when the notice names it.
public func chatListOpenStarsTopup(context: AccountContext, controller: ViewController, amount: Int64?) {
    guard let starsContext = context.starsContext else {
        return
    }
    let purchaseController = context.sharedContext.makeStarsPurchaseScreen(context: context, starsContext: starsContext, options: [], purpose: amount.flatMap({ .topUp(requiredStars: $0, purpose: "subs") }) ?? .generic, targetPeerId: nil, customTheme: nil, completion: { _ in })
    controller.push(purchaseController)
}

/// The "set a profile photo" notice: the photo setup, then a toast over the tab bar while the photo uploads.
public func chatListOpenPhotoSetup(context: AccountContext, controller: ViewController) {
    if let rootController = controller.navigationController as? TelegramRootControllerInterface {
        rootController.openPhotoSetup(completedWithUploadingImage: { [weak controller] image, uploadStatus in
            guard let controller else {
                return nil
            }

            let toastScreen = AvatarUploadToastScreen(
                context: context,
                image: image,
                uploadStatus: uploadStatus,
                arrowTarget: { [weak controller] in
                    guard let controller else {
                        return nil
                    }
                    guard let tabController = controller.parent as? TabBarController else {
                        return nil
                    }
                    guard let settingsController = tabController.controllers.first(where: { $0 is PeerInfoScreen }) as? PeerInfoScreen else {
                        return nil
                    }
                    guard let tabFrame = tabController.frameForControllerTab(controller: settingsController) else {
                        return nil
                    }
                    return (tabController.view, tabFrame)
                },
                viewUploadedAvatar: { [weak controller] in
                    guard let controller else {
                        return
                    }
                    if let rootController = controller.navigationController as? TelegramRootControllerInterface {
                        rootController.openAvatars()
                    }
                }
            )

            if let navigationController = controller.navigationController as? NavigationController {
                var viewControllers = navigationController.viewControllers
                if let index = viewControllers.firstIndex(where: { $0 is TabBarController }) {
                    viewControllers.insert(toastScreen, at: index + 1)
                } else {
                    viewControllers.append(toastScreen)
                }
                navigationController.setViewControllers(viewControllers, animated: true)
            } else {
                controller.push(toastScreen)
            }

            return toastScreen.targetAvatarView
        })
    }
}

/// The Premium grace period notice: the subscription management link.
public func chatListOpenPremiumManagement(context: AccountContext, controller: ViewController) {
    let premiumConfiguration = PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
    let url = premiumConfiguration.subscriptionManagementUrl
    guard !url.isEmpty else {
        return
    }
    context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: url, forceExternal: !url.hasPrefix("tg://") && !url.contains("?start="), presentationData: context.sharedContext.currentPresentationData.with({$0}), navigationController: controller.navigationController as? NavigationController, dismissInput: {})
}
