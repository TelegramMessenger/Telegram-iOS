import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PresentationDataUtils
import TelegramStringFormatting
import UndoUI
import WalletContext

/// A Fragment on-chain sale step failed either at the server (the RPC that returns the transaction) or in the wallet
/// (preparing, signing or sending it).
public indirect enum GiftOnchainSaleFlowError {
    case server(StarGiftOnchainSaleError)
    case wallet(WalletContext.WalletError)
    /// A Fragment lot goes to the buyer's own wallet; it cannot be bought for someone else.
    case onlyForSelf
    /// Changing the price: the old listing was cancelled, but it did not leave the catalog in time to list again.
    case cancellationPending
    /// Changing the price: the old listing was cancelled, then listing at the new price failed.
    case relistFailed(GiftOnchainSaleFlowError)
}

private enum StarGiftOnchainSaleStep {
    case buy(expectedAmount: Int64)
    case list(amount: Int64)
    case cancel
}

/// Requests the step's transaction from the server and sends it from the user's wallet. Completes once the wallet has
/// submitted it; the chain confirms it later.
private func performStarGiftOnchainSaleStep(
    context: AccountContext,
    gift: StarGift.UniqueGift,
    step: StarGiftOnchainSaleStep
) -> Signal<WalletContext.PendingTransfer, GiftOnchainSaleFlowError> {
    guard let walletContext = context.walletContext else {
        return .fail(.server(.walletUnavailable))
    }
    let action: StarGiftOnchainSaleAction
    switch step {
    case let .buy(expectedAmount):
        action = .buy(expectedAmount: expectedAmount)
    case let .list(amount):
        action = .list(amount: amount)
    case .cancel:
        action = .cancel
    }
    return context.engine.payments.requestStarGiftOnchainSalePayload(slug: gift.slug, action: action)
    |> mapError { GiftOnchainSaleFlowError.server($0) }
    |> mapToSignal { payload -> Signal<WalletContext.PendingTransfer, GiftOnchainSaleFlowError> in
        // No step moves the NFT out of the wallet: buying brings it in once the sale executes, and the lot of a listing
        // lives in the NFT itself (`nftAddress` is the NFT), which stays the seller's. So none is a collectible leaving,
        // and each is resolved by its message hash rather than waiting for an outgoing collectible in the history.
        let allowsGasless: Bool
        if case .buy = step {
            allowsGasless = payload.gaslessAvailable
        } else {
            allowsGasless = false
        }
        let preparation: Signal<WalletContext.PreparedTransfer, WalletContext.WalletError>
        switch payload {
        case let .fragment(address, amount, body, _):
            preparation = walletContext.prepareGiftOnchainSaleTransfer(
                collectible: nil, address: address, payload: body, amount: amount, allowsGasless: allowsGasless
            )
        case .fixedSale:
            guard let walletAddress = walletContext.stateValue.walletAddress else { return .fail(.server(.walletUnavailable)) }
            preparation = walletContext.prepareStarGiftOnchainSaleTransfer(payload, walletAddress: walletAddress)
        }
        return preparation
        |> mapToSignal { prepared in
            return walletContext.submitTransfer(prepared)
        }
        |> mapError { GiftOnchainSaleFlowError.wallet($0) }
    }
    |> take(1)
}

/// Completes once the server no longer lists `gift` for sale, polling every 3 s; fails with `.cancellationPending`
/// after 120 s. The wallet confirming its own transaction is not enough: the lot's contract and the server's index
/// follow it, and the server refuses a new listing while the old one is active.
private func waitForOnchainSaleEnded(context: AccountContext, gift: StarGift.UniqueGift) -> Signal<Never, GiftOnchainSaleFlowError> {
    let isListed: Signal<Bool, NoError> = context.engine.payments.getUniqueStarGift(slug: gift.slug)
    |> map { gift -> Bool? in
        return gift.resellAmounts?.contains(where: { $0.amount.value > 0 }) == true
    }
    |> `catch` { _ -> Signal<Bool?, NoError> in
        return .single(nil)
    }
    |> map { $0 ?? true }
    let poll: Signal<Bool, NoError> = (isListed |> then(Signal<Bool, NoError>.complete() |> delay(3.0, queue: .mainQueue()))) |> restart
    return poll
    |> filter { !$0 }
    |> take(1)
    |> castError(GiftOnchainSaleFlowError.self)
    |> timeout(120.0, queue: .mainQueue(), alternate: .fail(.cancellationPending))
    |> ignoreValues
}

/// Lists, retrying while the server still reports the previous sale as active (it trails the chain).
private func listStarGiftOnchainRetryingWhileActive(context: AccountContext, gift: StarGift.UniqueGift, amount: Int64, attempts: Int) -> Signal<Never, GiftOnchainSaleFlowError> {
    return listStarGiftOnchain(context: context, gift: gift, amount: amount)
    |> `catch` { error -> Signal<Never, GiftOnchainSaleFlowError> in
        if case .server(.saleActive) = error, attempts > 1 {
            return Signal<Never, GiftOnchainSaleFlowError>.complete()
            |> delay(3.0, queue: .mainQueue())
            |> then(listStarGiftOnchainRetryingWhileActive(context: context, gift: gift, amount: amount, attempts: attempts - 1))
        }
        return .fail(error)
    }
}

public func listStarGiftOnchain(context: AccountContext, gift: StarGift.UniqueGift, amount: Int64) -> Signal<Never, GiftOnchainSaleFlowError> {
    return performStarGiftOnchainSaleStep(context: context, gift: gift, step: .list(amount: amount))
    |> ignoreValues
}

public func unlistStarGiftOnchain(context: AccountContext, gift: StarGift.UniqueGift) -> Signal<Never, GiftOnchainSaleFlowError> {
    return performStarGiftOnchainSaleStep(context: context, gift: gift, step: .cancel)
    |> ignoreValues
}

/// Changing an active lot's price is cancelling it and listing it again; the new listing is requested only after the
/// cancellation is confirmed, as the server refuses it while the old sale is active.
/// Errors after the cancellation was sent are `.cancellationPending` or `.relistFailed`: the gift is then unlisted.
public func changeStarGiftOnchainPrice(context: AccountContext, gift: StarGift.UniqueGift, amount: Int64) -> Signal<Never, GiftOnchainSaleFlowError> {
    return performStarGiftOnchainSaleStep(context: context, gift: gift, step: .cancel)
    |> mapToSignal { _ -> Signal<Never, GiftOnchainSaleFlowError> in
        return waitForOnchainSaleEnded(context: context, gift: gift)
        |> then(
            listStarGiftOnchainRetryingWhileActive(context: context, gift: gift, amount: amount, attempts: 5)
            |> mapError { GiftOnchainSaleFlowError.relistFailed($0) }
        )
    }
}

extension GiftOnchainSaleFlowError {
    /// Whether the flow got past cancelling the old listing, so the gift is no longer for sale.
    public var leftGiftUnlisted: Bool {
        switch self {
        case .cancellationPending, .relistFailed:
            return true
        default:
            return false
        }
    }
}

/// The alert for a failed step: `nil` when the user cancelled it (dismissed the passcode), so nothing is shown.
public func giftOnchainSaleErrorAlert(context: AccountContext, error: GiftOnchainSaleFlowError) -> (title: String?, text: String, opensWallet: Bool)? {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings
    switch error {
    case .onlyForSelf:
        return (nil, strings.Gift_Onchain_Error_OnlyForSelf, false)
    case .cancellationPending:
        return (nil, strings.Gift_Onchain_Error_CancellationPending, false)
    case let .relistFailed(underlying):
        guard let alert = giftOnchainSaleErrorAlert(context: context, error: underlying) else {
            return (nil, strings.Gift_Onchain_Error_RelistFailed(strings.Gift_Buy_ErrorUnknown).string, false)
        }
        return (alert.title, strings.Gift_Onchain_Error_RelistFailed(alert.text).string, alert.opensWallet)
    case let .server(error):
        switch error {
        case .saleDisabled:
            return (nil, strings.Gift_Onchain_Error_SaleDisabled, false)
        case .notForSale, .itemNotFound:
            return (nil, strings.Gift_Onchain_Error_NotForSale, false)
        case .selfPurchase:
            return (nil, strings.Gift_Onchain_Error_SelfPurchase, false)
        case .priceInvalid:
            return (nil, strings.Gift_Onchain_Error_PriceInvalid, false)
        case .notMinted:
            return (nil, strings.Gift_Onchain_Error_NotMinted, false)
        case .notOwner:
            return (nil, strings.Gift_Onchain_Error_NotOwner, false)
        case .saleActive:
            return (nil, strings.Gift_Onchain_Error_SaleActive, false)
        case .saleInactive:
            return (nil, strings.Gift_Onchain_Error_SaleInactive, false)
        case .walletUnavailable:
            return (nil, strings.Gift_Onchain_WalletRequired_Text, true)
        case .walletCreating:
            return (nil, strings.Gift_Onchain_WalletCreating_Text, true)
        case .priceChanged, .transactionCreationFailed, .generic:
            return (nil, strings.Gift_Buy_ErrorUnknown, false)
        }
    case let .wallet(error):
        switch error {
        case .authorizationCancelled:
            return nil
        case .unavailable, .noWallet:
            if case let .wallet(info)? = context.walletContext?.stateValue.phase, !info.canSign {
                // The wallet exists but cannot sign on this device.
                return (nil, strings.Gift_Onchain_WalletCannotSign_Text, true)
            }
            return (nil, strings.Gift_Onchain_WalletRequired_Text, true)
        case .walletKeyMismatch, .recoveryPhraseOutdated:
            return (strings.Wallet_Transfer_KeyChangedTitle, strings.Wallet_Transfer_KeyChangedText, true)
        case let .insufficientBalance(required):
            return (nil, strings.Gift_Onchain_InsufficientBalance_Text(formatTonAmountText(required, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil, formatString: strings.Currency_Grams)).string, true)
        default:
            return (strings.Wallet_Transfer_ErrorTitle, strings.Wallet_Transfer_ErrorText, false)
        }
    }
}

public func presentGiftOnchainSaleError(context: AccountContext, error: GiftOnchainSaleFlowError, controller: ViewController) {
    guard let alert = giftOnchainSaleErrorAlert(context: context, error: error) else {
        return
    }
    let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
    var actions: [TextAlertAction] = []
    if alert.opensWallet {
        actions.append(TextAlertAction(type: .defaultAction, title: strings.Gift_Onchain_OpenWallet, action: { [weak controller] in
            (controller?.navigationController as? NavigationController)?.pushViewController(context.sharedContext.makeWalletScreen(context: context, opensCollectibles: false), animated: true)
        }))
        actions.append(TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}))
    } else {
        actions.append(TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {}))
    }
    controller.present(textAlertController(context: context, title: alert.title, text: alert.text, actions: actions, actionLayout: actions.count > 1 ? .vertical : .horizontal, parseMarkdown: true), in: .window(.root))
}

private func presentGiftOnchainSaleToast(context: AccountContext, controller: ViewController, text: String) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    controller.present(UndoOverlayController(
        presentationData: presentationData,
        content: .universal(animation: "anim_infotip", scale: 0.05, colors: [:], title: nil, text: text, customUndoText: nil, timeout: 5.0),
        elevatedLayout: false,
        animateInAsReplacement: false,
        action: { _ in return false }
    ), in: .window(.root))
}

/// Buys a Fragment on-chain lot (`StarGift.UniqueGift.Flags.isOnchainSale`) for the user's own wallet: such lots are
/// never bought through the resale invoice. `completion` runs once the wallet has sent the transaction.
public func buyStarGiftOnchainImpl(
    context: AccountContext,
    uniqueGift: StarGift.UniqueGift,
    acceptedPrice: Int64? = nil,
    skipConfirmation: Bool = false,
    getController: @escaping () -> ViewController?,
    updateProgress: @escaping (Bool) -> Void,
    updateIsBalanceVisible: @escaping (Bool) -> Void,
    completion: @escaping () -> Void
) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings
    let giftTitle = "\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: presentationData.dateTimeFormat))"

    guard let price = acceptedPrice ?? uniqueGift.resellAmounts?.first(where: { $0.currency == .ton })?.amount.value else {
        if let controller = getController() {
            presentGiftOnchainSaleError(context: context, error: .server(.notForSale), controller: controller)
        }
        return
    }
    if isUniqueGiftOwnedByMyWallet(context: context, gift: uniqueGift) {
        if let controller = getController() {
            presentGiftOnchainSaleError(context: context, error: .server(.selfPurchase), controller: controller)
        }
        return
    }
    guard let walletContext = context.walletContext else {
        if let controller = getController() {
            presentGiftOnchainSaleError(context: context, error: .server(.walletUnavailable), controller: controller)
        }
        return
    }
    // The lot is paid from the built-in wallet, not the account's TON balance: compare against it before asking the
    // server for the transaction. Fees are checked again when the transaction is prepared.
    if let balance = walletContext.stateValue.balance.currentValue, balance < price {
        if let controller = getController() {
            presentGiftOnchainSaleError(context: context, error: .wallet(.insufficientBalance(required: price)), controller: controller)
        }
        return
    }

    let proceed: () -> Void = {
        updateProgress(true)
        let _ = (performStarGiftOnchainSaleStep(context: context, gift: uniqueGift, step: .buy(expectedAmount: price))
        |> deliverOnMainQueue).start(next: { _ in
            updateProgress(false)
            completion()
            if let controller = getController() {
                presentGiftOnchainSaleToast(context: context, controller: controller, text: strings.Gift_Onchain_Buy_Sent(giftTitle).string)
            }
        }, error: { error in
            updateProgress(false)
            HapticFeedback().error()
            guard let controller = getController() else {
                return
            }
            if case .server(.priceChanged) = error {
                let _ = (context.engine.payments.getUniqueStarGift(slug: uniqueGift.slug)
                |> deliverOnMainQueue).start(next: { updatedGift in
                    guard let controller = getController() else {
                        return
                    }
                    guard updatedGift.flags.contains(.isOnchainSale), let newPrice = updatedGift.resellAmounts?.first(where: { $0.currency == .ton })?.amount.value else {
                        presentGiftOnchainSaleError(context: context, error: .server(.notForSale), controller: controller)
                        return
                    }
                    let format: (Int64) -> String = { value in
                        return formatTonAmountText(value, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil, formatString: strings.Currency_Grams)
                    }
                    let tonValueString = formatTonAmountText(newPrice, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil)
                    controller.present(textAlertController(
                        context: context,
                        title: strings.Gift_Buy_ErrorPriceChanged_Title,
                        text: strings.Gift_Buy_ErrorPriceChanged_Text(format(price), format(newPrice)).string,
                        actions: [
                            TextAlertAction(type: .defaultAction, title: strings.Gift_Buy_Confirm_BuyForTon(tonValueString).string, action: {
                                buyStarGiftOnchainImpl(
                                    context: context,
                                    uniqueGift: updatedGift,
                                    acceptedPrice: newPrice,
                                    skipConfirmation: true,
                                    getController: getController,
                                    updateProgress: updateProgress,
                                    updateIsBalanceVisible: updateIsBalanceVisible,
                                    completion: completion
                                )
                            }),
                            TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {})
                        ],
                        actionLayout: .vertical,
                        parseMarkdown: true
                    ), in: .window(.root))
                }, error: { _ in
                    guard let controller = getController() else {
                        return
                    }
                    presentGiftOnchainSaleError(context: context, error: .server(.notForSale), controller: controller)
                })
                return
            }
            presentGiftOnchainSaleError(context: context, error: error, controller: controller)
        })
    }

    if skipConfirmation {
        proceed()
        return
    }
    let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
    |> deliverOnMainQueue).start(next: { peer in
        guard let peer, let controller = getController() else {
            return
        }
        let alertController = giftPurchaseAlertController(
            context: context,
            gift: uniqueGift,
            showAttributes: false,
            peer: peer,
            navigationController: controller.navigationController as? NavigationController,
            commit: { _ in
                proceed()
            },
            dismissed: {
                updateIsBalanceVisible(true)
            }
        )
        controller.present(alertController, in: .window(.root))
        updateIsBalanceVisible(false)
    })
}
