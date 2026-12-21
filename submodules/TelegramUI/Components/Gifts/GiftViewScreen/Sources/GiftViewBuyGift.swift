import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PresentationDataUtils
import TelegramStringFormatting
import GiftSetupScreen

public func buyStarGiftImpl(
    context: AccountContext,
    recipientPeerId: EnginePeer.Id,
    uniqueGift: StarGift.UniqueGift,
    showAttributes: Bool,
    acceptedPrice: CurrencyAmount? = nil,
    skipConfirmation: Bool = false,
    /// Goes straight to the confirmation, with no message screen before it (buying for oneself in the Gift Market).
    skipMessage: Bool = false,
    message: GiftMessageScreen.Result? = nil,
    starsTopUpOptions: Signal<[StarsTopUpOption]?, NoError>,
    buyGift: ((String, EnginePeer.Id, CurrencyAmount?, Bool, String?, [MessageTextEntity]?) -> Signal<Never, BuyStarGiftError>)?,
    getController: @escaping () -> ViewController?,
    updateProgress: @escaping (Bool) -> Void,
    updateIsBalanceVisible: @escaping (Bool) -> Void,
    purchaseSentFromWallet: (() -> Void)? = nil,
    completion: @escaping () -> Void
) {
    if uniqueGift.flags.contains(.isOnchainSale) {
        // An on-chain lot cannot go through the resale invoice; it is paid from the user's wallet, and the gift goes
        // to the recipient's address.
        buyStarGiftOnchainImpl(
            context: context,
            uniqueGift: uniqueGift,
            recipientPeerId: recipientPeerId == context.account.peerId ? nil : recipientPeerId,
            acceptedPrice: acceptedPrice.flatMap { $0.currency == .ton ? $0.amount.value : nil },
            skipConfirmation: skipConfirmation,
            message: message,
            getController: getController,
            updateProgress: updateProgress,
            updateIsBalanceVisible: updateIsBalanceVisible,
            completion: completion
        )
        return
    }
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                    
    let action: (CurrencyAmount.Currency, GiftMessageScreen.Result, @escaping () -> Void) -> Void = { currency, message, beforeCompletion in
        guard let resellAmount = uniqueGift.resellAmounts?.first(where: { $0.currency == currency }) else {
            guard let controller = getController() else {
                return
            }
            let alertController = textAlertController(
                context: context,
                title: nil,
                text: presentationData.strings.Gift_Buy_ErrorUnknown,
                actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})],
                parseMarkdown: true
            )
            controller.present(alertController, in: .window(.root))
            
            beforeCompletion()
            return
        }
        
        let finalPrice: CurrencyAmount
        if let acceptedPrice, acceptedPrice.currency == currency {
            finalPrice = acceptedPrice
        } else {
            finalPrice = resellAmount
        }
        
        let proceed: () -> Void = {
            updateProgress(true)
            
            let buyGiftImpl: ((String, EnginePeer.Id, CurrencyAmount?, Bool, String?, [MessageTextEntity]?) -> Signal<Never, BuyStarGiftError>)
            if let buyGift {
                buyGiftImpl = { slug, peerId, price, hideName, text, entities in
                    return buyGift(slug, peerId, price, hideName, text, entities)
                }
            } else {
                buyGiftImpl = { slug, peerId, price, hideName, text, entities in
                    return context.engine.payments.buyStarGift(slug: slug, peerId: peerId, price: price, hideName: hideName, text: text, entities: entities)
                }
            }
            
            let _ = (buyGiftImpl(uniqueGift.slug, recipientPeerId, finalPrice, message.hideName, message.text, message.entities)
            |> deliverOnMainQueue).start(error: { error in
                guard let controller = getController() else {
                    return
                }
                beforeCompletion()
                updateProgress(false)
                
                HapticFeedback().error()
                
                switch error {
                case .serverProvided:
                    return
                case let .priceChanged(newPrice):
                    let errorTitle = presentationData.strings.Gift_Buy_ErrorPriceChanged_Title
                    let originalPriceString: String
                    switch finalPrice.currency {
                    case .stars:
                        originalPriceString = presentationData.strings.Gift_Buy_ErrorPriceChanged_Text_Stars(Int32(clamping: finalPrice.amount.value))
                    case .ton:
                        originalPriceString = formatTonAmountText(finalPrice.amount.value, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil, formatString: presentationData.strings.Currency_Grams)
                    }
                    
                    let newPriceString: String
                    let buttonText: String
                    switch newPrice.currency {
                    case .stars:
                        newPriceString = presentationData.strings.Gift_Buy_ErrorPriceChanged_Text_Stars(Int32(clamping: newPrice.amount.value))
                        buttonText = presentationData.strings.Gift_Buy_Confirm_BuyFor(Int32(clamping: newPrice.amount.value))
                    case .ton:
                        let tonValueString = formatTonAmountText(newPrice.amount.value, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil)
                        newPriceString = formatTonAmountText(newPrice.amount.value, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil, formatString: presentationData.strings.Currency_Grams)
                        buttonText = presentationData.strings.Gift_Buy_Confirm_BuyForTon(tonValueString).string
                    }
                    let errorText = presentationData.strings.Gift_Buy_ErrorPriceChanged_Text(originalPriceString, newPriceString).string
                    
                    let alertController = textAlertController(
                        context: context,
                        title: errorTitle,
                        text: errorText,
                        actions: [
                            TextAlertAction(type: .defaultAction, title: buttonText, action: {
                                buyStarGiftImpl(
                                    context: context,
                                    recipientPeerId: recipientPeerId,
                                    uniqueGift: uniqueGift,
                                    showAttributes: showAttributes,
                                    acceptedPrice: newPrice,
                                    skipConfirmation: true,
                                    message: message,
                                    starsTopUpOptions: starsTopUpOptions,
                                    buyGift: buyGift,
                                    getController: getController,
                                    updateProgress: updateProgress,
                                    updateIsBalanceVisible: updateIsBalanceVisible,
                                    purchaseSentFromWallet: purchaseSentFromWallet,
                                    completion: completion
                                )
                            }),
                            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {})
                        ],
                        actionLayout: .vertical,
                        parseMarkdown: true
                    )
                    controller.present(alertController, in: .window(.root))
                default:
                    let alertController = textAlertController(context: context, title: nil, text: presentationData.strings.Gift_Buy_ErrorUnknown, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})], parseMarkdown: true)
                    controller.present(alertController, in: .window(.root))
                }
            },
            completed: {
                beforeCompletion()
                completion()

                Queue.mainQueue().after(2.5) {
                    switch finalPrice.currency {
                    case .stars:
                        context.starsContext?.load(force: true)
                    case .ton:
                        context.tonContext?.load(force: true)
                    }
                }
            })
        }
        
        if finalPrice.currency == .stars, let starsContext = context.starsContext, let starsState = context.starsContext?.currentState, starsState.balance < finalPrice.amount {
            let buyStars: () -> Void = {
                let _ = (starsTopUpOptions
                 |> filter { $0 != nil }
                 |> take(1)
                 |> deliverOnMainQueue).startStandalone(next: { options in
                    guard let controller = getController() else {
                        return
                    }
                    let purchaseController = context.sharedContext.makeStarsPurchaseScreen(
                        context: context,
                        starsContext: starsContext,
                        options: options ?? [],
                        purpose: .buyStarGift(requiredStars: finalPrice.amount.value),
                        targetPeerId: nil,
                        customTheme: nil,
                        completion: { stars in
                            guard let starsContext = context.starsContext else {
                                return
                            }
                            updateProgress(true)
                        
                            starsContext.add(balance: StarsAmount(value: stars, nanos: 0))
                            let _ = (starsContext.onUpdate
                            |> deliverOnMainQueue).start(next: {
                                Queue.mainQueue().after(0.1, {
                                    guard let starsContext = context.starsContext, let starsState = starsContext.currentState else {
                                        return
                                    }
                                    if starsState.balance < finalPrice.amount {
                                        updateProgress(false)
                                    
                                        buyStarGiftImpl(
                                            context: context,
                                            recipientPeerId: recipientPeerId,
                                            uniqueGift: uniqueGift,
                                            showAttributes: showAttributes,
                                            acceptedPrice: acceptedPrice,
                                            skipConfirmation: true,
                                            message: message,
                                            starsTopUpOptions: starsTopUpOptions,
                                            buyGift: buyGift,
                                            getController: getController,
                                            updateProgress: updateProgress,
                                            updateIsBalanceVisible: updateIsBalanceVisible,
                                            purchaseSentFromWallet: purchaseSentFromWallet,
                                            completion: completion
                                        )
                                    } else {
                                        proceed()
                                    }
                                });
                            })
                        }
                    )
                    controller.push(purchaseController)
                })
            }
            if canPayStarsResaleWithWalletGrams(context: context, gift: uniqueGift, recipientPeerId: recipientPeerId) {
                // Not enough Stars: the listing can also be paid with Grams from the wallet, which the server turns
                // into exactly the Stars it costs.
                offerStarsResaleWalletGramsPayment(
                    context: context,
                    uniqueGift: uniqueGift,
                    starsPrice: finalPrice.amount.value,
                    recipientPeerId: recipientPeerId,
                    message: message,
                    getController: getController,
                    updateProgress: updateProgress,
                    buyStars: buyStars,
                    completion: {
                        beforeCompletion()
                        purchaseSentFromWallet?()
                        completion()
                    }
                )
            } else {
                buyStars()
            }
        } else if finalPrice.currency == .ton, let tonState = context.tonContext?.currentState, tonState.balance < finalPrice.amount {
            guard let controller = getController() else {
                return
            }
            presentGiftInsufficientGramsAlert(context: context, required: finalPrice.amount.value, controller: controller)

            beforeCompletion()
        } else {
            proceed()
        }
    }
    
    if skipConfirmation {
        action(acceptedPrice?.currency ?? .stars, message ?? GiftMessageScreen.Result(hideName: true, text: nil, entities: nil), {})
    } else {
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: recipientPeerId))
        |> deliverOnMainQueue).start(next: { peer in
            guard let peer, let controller = getController() else {
                return
            }
            let presentConfirmation: (GiftMessageScreen.Result, GiftMessageScreen?) -> Void = { message, messageController in
                var dismissImpl: (() -> Void)?

                // A Stars listing paid in Grams is paid from the wallet (`stars_resale_ton_topup_enabled`): the
                // confirmation shows the wallet's balance and the server's quote, asked for once Grams are chosen.
                let paysGramsFromWallet = canPayStarsResaleWithWalletGrams(context: context, gift: uniqueGift, recipientPeerId: recipientPeerId)
                let walletQuote = Atomic<Int64?>(value: nil)
                var tonPrice: Signal<Int64?, NoError>?
                if paysGramsFromWallet {
                    let quotePromise = Promise<Int64?>()
                    let quoteRequested = Atomic<Bool>(value: false)
                    tonPrice = deferred { () -> Signal<Int64?, NoError> in
                        if !quoteRequested.swap(true) {
                            quotePromise.set(starsResaleWalletGramsQuote(context: context, uniqueGift: uniqueGift, recipientPeerId: recipientPeerId, message: message)
                            |> afterNext { value in
                                let _ = walletQuote.swap(value)
                            })
                        }
                        return quotePromise.get()
                    }
                }
                let commitAction: (CurrencyAmount.Currency) -> Void = { currency in
                    if currency == .ton && paysGramsFromWallet {
                        offerStarsResaleWalletGramsPayment(
                            context: context,
                            uniqueGift: uniqueGift,
                            starsPrice: uniqueGift.resellAmounts?.first(where: { $0.currency == .stars })?.amount.value ?? 0,
                            recipientPeerId: recipientPeerId,
                            message: message,
                            confirmedAmount: walletQuote.with { $0 },
                            getController: getController,
                            updateProgress: updateProgress,
                            buyStars: nil,
                            completion: {
                                purchaseSentFromWallet?()
                                completion()
                            }
                        )
                    } else {
                        action(currency, message, {})
                    }
                }

                let alertController = giftPurchaseAlertController(
                    context: context,
                    gift: uniqueGift,
                    showAttributes: showAttributes,
                    peer: peer,
                    animateBalanceOverlay: showAttributes,
                    tonBalance: paysGramsFromWallet ? giftGramsBalance(context: context) : nil,
                    tonPrice: tonPrice,
                    autoDismissOnCommit: false,
                    navigationController: controller.navigationController as? NavigationController,
                    commit: { currency in
                        dismissImpl?()
                        if let messageController {
                            messageController.dismiss(completion: {
                                commitAction(currency)
                            })
                        } else {
                            commitAction(currency)
                        }
                    },
                    dismissed: {
                        updateIsBalanceVisible(true)
                    }
                )
                controller.present(alertController, in: .window(.root))

                dismissImpl = { [weak alertController] in
                    alertController?.dismiss(completion: nil)
                }

                updateIsBalanceVisible(false)
            }

            if skipMessage {
                presentConfirmation(GiftMessageScreen.Result(hideName: true, text: nil, entities: nil), nil)
                return
            }

            weak var messageController: GiftMessageScreen?
            let messageScreen = GiftMessageScreen(
                context: context,
                peer: peer,
                gift: uniqueGift,
                dismissOnCompletion: false,
                completion: { message in
                    guard let messageController else {
                        return
                    }
                    presentConfirmation(message, messageController)
                }
            )
            messageController = messageScreen
            controller.push(messageScreen)
        })
    }
}
