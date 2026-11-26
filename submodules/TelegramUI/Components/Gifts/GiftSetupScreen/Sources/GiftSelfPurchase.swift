import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramNotices
import TelegramPresentationData
import AccountContext
import PresentationDataUtils
import BotPaymentsUI
import UndoUI

/// Buys a star gift for the current account without the setup screen: a gift to oneself carries no message, so there
/// is nothing to set up. The name is hidden, as the setup screen defaulted to for a self gift, and an upgrade is
/// included only when the gift can only be sent upgraded (`forceUnique == true`), since the setup screen offered no
/// upgrade toggle for a self gift. An auction gift goes straight to the bid screen; any other asks to confirm the
/// payment, then pays and opens Saved Messages.
public func buyStarGiftForSelf(
    context: AccountContext,
    gift: StarGift.Gift,
    forceUnique: Bool?,
    auctionAcquiredGifts: Signal<[GiftAuctionAcquiredGift], NoError>? = nil,
    controller: ViewController,
    completion: (() -> Void)? = nil
) {
    let peerId = context.account.peerId

    if gift.flags.contains(.isAuction) {
        guard let giftAuctionsManager = context.giftAuctionsManager else {
            return
        }
        let _ = (giftAuctionsManager.auctionContext(for: .giftId(gift.id))
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak controller] auctionContext in
            guard let controller, let auctionContext, let navigationController = controller.navigationController as? NavigationController else {
                return
            }
            let bidController = context.sharedContext.makeGiftAuctionBidScreen(
                context: context,
                toPeerId: peerId,
                text: "",
                entities: [],
                hideName: true,
                auctionContext: auctionContext,
                acquiredGifts: auctionAcquiredGifts
            )
            navigationController.pushViewController(bidController)
        })
        return
    }

    guard let starsContext = context.starsContext else {
        return
    }

    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings

    let includeUpgrade = forceUnique == true && gift.upgradeStars != nil
    var finalPrice = gift.price
    if includeUpgrade, let upgradeStars = gift.upgradeStars {
        finalPrice += upgradeStars
    }
    let source: BotPaymentInvoiceSource = .starGift(hideName: true, includeUpgrade: includeUpgrade, peerId: peerId, giftId: gift.id, text: "", entities: [])

    let send: () -> Void = { [weak controller] in
        let signal = BotCheckoutController.InputData.fetch(context: context, source: source)
        |> `catch` { error -> Signal<BotCheckoutController.InputData, SendBotPaymentFormError> in
            switch error {
            case .disallowedStarGifts:
                return .fail(.disallowedStarGift)
            case .starGiftsUserLimit:
                return .fail(.starGiftUserLimit)
            default:
                return .fail(.generic)
            }
        }
        |> mapToSignal { inputData -> Signal<SendBotPaymentResult, SendBotPaymentFormError> in
            return context.engine.payments.sendStarsPaymentForm(formId: inputData.form.id, source: source)
        }
        |> deliverOnMainQueue

        let _ = signal.startStandalone(next: { [weak controller] _ in
            Queue.mainQueue().after(2.5) {
                starsContext.load(force: true)
            }
            completion?()

            guard let navigationController = controller?.navigationController as? NavigationController else {
                return
            }
            var controllers = navigationController.viewControllers
            controllers = controllers.filter { !($0 is GiftSetupScreen) && !($0 is GiftOptionsScreenProtocol) && !($0 is PeerInfoScreen) && !($0 is ContactSelectionController) }
            var foundController = false
            for controller in controllers.reversed() {
                if let chatController = controller as? ChatController, case .peer(id: peerId) = chatController.chatLocation {
                    chatController.hintPlayNextOutgoingGift()
                    foundController = true
                    break
                }
            }
            if !foundController {
                let chatController = context.sharedContext.makeChatController(context: context, chatLocation: .peer(id: peerId), subject: nil, botStart: nil, mode: .standard(.default), params: nil)
                chatController.hintPlayNextOutgoingGift()
                controllers.append(chatController)
            }
            navigationController.setViewControllers(controllers, animated: true)

            if let perUserLimit = gift.perUserLimit {
                Queue.mainQueue().after(0.5) {
                    let remains = max(0, perUserLimit.remains - 1)
                    let text: String
                    if remains == 0 {
                        text = strings.Gift_Send_Limited_Success_Text_None
                    } else {
                        text = strings.Gift_Send_Limited_Success_Text(remains)
                    }
                    let tooltipController = UndoOverlayController(
                        presentationData: presentationData,
                        content: .sticker(
                            context: context,
                            file: gift.file,
                            loop: true,
                            title: strings.Gift_Send_Limited_Success_Title,
                            text: text,
                            undoText: nil,
                            customAction: nil
                        ),
                        position: .top,
                        action: { _ in return true }
                    )
                    (navigationController.viewControllers.last as? ViewController)?.present(tooltipController, in: .current)
                }
            }
        }, error: { [weak controller] error in
            guard let controller else {
                return
            }
            let errorText: String
            switch error {
            case .starGiftUserLimit:
                if let perUserLimit = gift.perUserLimit {
                    let undoController = UndoOverlayController(
                        presentationData: presentationData,
                        content: .sticker(context: context, file: gift.file, loop: true, title: nil, text: strings.Gift_Options_Gift_BuyLimitReached(perUserLimit.total), undoText: nil, customAction: nil),
                        elevatedLayout: true,
                        action: { _ in return false }
                    )
                    controller.present(undoController, in: .current)
                }
                return
            case .starGiftOutOfStock:
                errorText = strings.Gift_Send_ErrorOutOfStock
            default:
                errorText = strings.Gift_Send_ErrorUnknown
            }
            let alertController = textAlertController(context: context, title: nil, text: errorText, actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})], parseMarkdown: true)
            controller.present(alertController, in: .window(.root))
        })
    }

    let confirmed: () -> Void = { [weak controller] in
        if let balance = starsContext.currentState?.balance, !(balance < StarsAmount(value: finalPrice, nanos: 0)) {
            send()
            return
        }
        let _ = (context.engine.payments.starsTopUpOptions()
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak controller] options in
            guard let controller else {
                return
            }
            let purchaseController = context.sharedContext.makeStarsPurchaseScreen(
                context: context,
                starsContext: starsContext,
                options: options,
                purpose: .starGift(peerId: peerId, requiredStars: finalPrice),
                targetPeerId: nil,
                customTheme: nil,
                completion: { [weak starsContext] stars in
                    guard let starsContext else {
                        return
                    }
                    starsContext.add(balance: StarsAmount(value: stars, nanos: 0))
                    let _ = (starsContext.onUpdate
                    |> take(1)
                    |> deliverOnMainQueue).startStandalone(next: {
                        send()
                    })
                }
            )
            controller.push(purchaseController)
        })
    }

    let giftTitle = gift.title ?? strings.Notification_StarGift_TitleShort
    let alertController = textAlertController(
        context: context,
        title: strings.Gift_Buy_Confirm_Title,
        text: strings.Gift_Buy_Confirm_Text(giftTitle, strings.Gift_Buy_Confirm_Text_Stars(Int32(clamping: finalPrice))).string,
        actions: [
            TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: strings.Gift_Buy_Confirm_BuyFor(Int32(clamping: finalPrice)), action: {
                confirmed()
            })
        ],
        parseMarkdown: true
    )
    controller.present(alertController, in: .window(.root))
}
