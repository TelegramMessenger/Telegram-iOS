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
import PasscodeCore
import WalletAuthorizationUI
import StarsWithdrawalScreen
import StatisticsUI
import GiftSetupScreen

/// A Fragment on-chain sale step failed either at the server (the RPC that returns the transaction) or in the wallet
/// (preparing, signing or sending it).
public indirect enum GiftOnchainSaleFlowError {
    case server(StarGiftOnchainSaleError)
    case wallet(WalletContext.WalletError)
    /// Changing the price: the old listing was cancelled, but it did not leave the catalog in time to list again.
    case cancellationPending
    /// Changing the price: the old listing was cancelled, then listing at the new price failed.
    case relistFailed(GiftOnchainSaleFlowError)
}

private let giftWalletSigningAccessDisposable = MetaDisposable()

/// Makes the wallet's key usable on this device before a gift action that signs a wallet transaction (listing,
/// unlisting, buying, offering, accepting or withdrawing an offer, moving a gift out of the wallet): a wallet whose
/// phrase is in the server backup asks for the 2FA password, any other one opens recovery-phrase entry. `action` runs
/// once the key is usable (at once when it already is, or when there is no wallet to restore), and never when the user
/// cancels. A newer request replaces a pending one.
public func requestGiftWalletSigningAccess(context: AccountContext, getController: @escaping () -> ViewController?, action: @escaping () -> Void) {
    guard let walletContext = context.walletContext else {
        action()
        return
    }
    giftWalletSigningAccessDisposable.set(requestWalletSigningAccess(
        context: context,
        walletContext: walletContext,
        present: { [weak context] controller in
            if let current = getController() {
                current.present(controller, in: .window(.root))
            } else {
                context?.sharedContext.presentGlobalController(controller, nil)
            }
        },
        push: { [weak context] controller in
            let navigationController = getController()?.navigationController as? NavigationController ?? context?.sharedContext.mainWindow?.viewController as? NavigationController
            navigationController?.pushViewController(controller)
        },
        completion: { granted in
            if granted {
                action()
            }
        }
    ))
}

/// The gift as it is once its on-chain sale is cancelled: no price, no `my_sale`, back in the user's wallet.
public func starGiftUnlistedLocally(context: AccountContext, gift: StarGift.UniqueGift) -> StarGift.UniqueGift {
    var flags = gift.flags
    flags.remove(.isMySale)
    var updatedGift = gift.withResellAmounts(nil).withResellForTonOnly(false).withFlags(flags)
    if let walletAddress = context.walletContext?.stateValue.walletAddress {
        updatedGift = updatedGift.withOwner(.address(walletAddress))
    }
    return updatedGift
}

/// Lists a gift held in the user's wallet on Fragment, or re-prices it when it is the user's listed lot (a TON price),
/// from outside the gift page (the wallet's collectible screen): the key check, the price screen, then the
/// transaction. `completion` runs once the transaction is sent, with the gift as it is now (TON price, `my_sale`; or
/// unlisted, when a re-pricing cancelled the old listing but could not list again), for the caller to show before the
/// network confirms it.
public func openStarGiftOnchainListing(context: AccountContext, gift: StarGift.UniqueGift, getController: @escaping () -> ViewController?, completion: @escaping (StarGift.UniqueGift) -> Void) {
    // A gift in the user's wallet with a TON price is their lot on sale; the server does not always set `my_sale` on it.
    let isListed = gift.flags.contains(.isMySale) || gift.resellAmounts?.contains(where: { $0.currency == .ton && $0.amount.value > 0 }) == true
    requestGiftWalletSigningAccess(context: context, getController: getController, action: {
        guard let controller = getController() else {
            return
        }
        var resellControllerImpl: (() -> StarsWithdrawScreen?)?
        let resellController = context.sharedContext.makeStarGiftResellScreen(context: context, gift: gift, update: isListed, completion: { price in
            guard price.currency == .ton else {
                // Fragment sells for TON only.
                return
            }
            // The price screen stays with progress on its button until the transaction is sent.
            resellControllerImpl?()?.setInProgress(true)
            let signal = isListed
                ? changeStarGiftOnchainPrice(context: context, gift: gift, amount: price.amount.value)
                : listStarGiftOnchain(context: context, gift: gift, amount: price.amount.value)
            let _ = (signal
            |> deliverOnMainQueue).start(error: { error in
                if error.leftGiftUnlisted {
                    // Re-pricing cancelled the old listing: the gift is off sale now, whatever the price screen does.
                    resellControllerImpl?()?.dismissAnimated()
                    if let controller = getController() {
                        presentGiftOnchainSaleError(context: context, error: error, controller: controller)
                    }
                    completion(starGiftUnlistedLocally(context: context, gift: gift))
                    return
                }
                resellControllerImpl?()?.setInProgress(false)
                if let controller = resellControllerImpl?() ?? getController() {
                    presentGiftOnchainSaleError(context: context, error: error, controller: controller)
                }
            }, completed: {
                resellControllerImpl?()?.dismissAnimated()
                var flags = gift.flags
                flags.insert(.isOnchainSale)
                flags.insert(.isMySale)
                completion(gift.withResellAmounts([price]).withResellForTonOnly(true).withFlags(flags))
            })
        })
        resellControllerImpl = { [weak resellController] in
            return resellController as? StarsWithdrawScreen
        }
        controller.push(resellController)
    })
}

/// Takes the user's listed lot (`my_sale`) off sale from outside the gift page (the wallet's collectible screen): the
/// key check, then `cancelStarGiftOnchainSale`. `updateProgress` brackets the request; `completion` runs once it is
/// sent, with the gift as it is now (unlisted, back in the wallet).
public func unlistStarGiftOnchainWithSigningAccess(context: AccountContext, gift: StarGift.UniqueGift, getController: @escaping () -> ViewController?, updateProgress: @escaping (Bool) -> Void, completion: @escaping (StarGift.UniqueGift) -> Void) {
    requestGiftWalletSigningAccess(context: context, getController: getController, action: {
        updateProgress(true)
        let _ = (unlistStarGiftOnchain(context: context, gift: gift)
        |> deliverOnMainQueue).start(error: { error in
            updateProgress(false)
            if let controller = getController() {
                presentGiftOnchainSaleError(context: context, error: error, controller: controller)
            }
        }, completed: {
            updateProgress(false)
            completion(starGiftUnlistedLocally(context: context, gift: gift))
        })
    })
}

/// The user's Grams as the gift screens show them: the built-in wallet's balance plus the Gram earnings available to
/// withdraw, in nanotons. The earnings are requested on subscription, not when the signal is made.
public func giftGramsBalance(context: AccountContext) -> Signal<Int64, NoError> {
    return deferred {
        let earningsContext = context.engine.payments.peerStarsRevenueContext(peerId: context.account.peerId, ton: true)
        let earnings: Signal<Int64, NoError> = earningsContext.state
        |> map { state -> Int64 in
            if let balance = state.stats?.balances.availableBalance, balance.currency == .ton {
                return max(0, balance.amount.value)
            }
            return 0
        }
        let wallet: Signal<Int64, NoError> = context.walletContext.flatMap { walletContext in
            walletContext.state
            |> map { $0.balance.currentValue ?? 0 }
        } ?? .single(0)
        return combineLatest(wallet, earnings)
        |> map { wallet, earnings -> Int64 in
            // Keeps the earnings context, which loads and updates the earnings, alive while the balance is observed.
            let _ = earningsContext
            return wallet + earnings
        }
        |> distinctUntilChanged
    }
}

private enum StarGiftOnchainSaleStep {
    /// `maxTotal`: the most the wallet may send for a fixed sale, in nanotons (the price with its royalty, plus the
    /// gas allowance): the server's transaction is refused above it.
    /// `message`: the name choice and text for the recipient's gift card, nil for a gift bought for oneself.
    case buy(expectedAmount: Int64, recipientPeerId: EnginePeer.Id?, message: GiftMessageScreen.Result?, maxTotal: Int64)
    case list(amount: Int64)
    /// Re-prices a listed lot in place. Only a fixed sale can: the step fails with `.saleInactive` for a Fragment lot,
    /// whose transaction is never sent.
    case changePrice(amount: Int64)
    case cancel
}

/// What a fixed-sale purchase may carry above the price and its royalty for the sale contract's gas, in nanotons.
private let onchainSaleBuyGasAllowance: Int64 = 1_000_000_000

/// The sum of the messages' values, nil when it is not a valid amount.
private func onchainSaleMessagesTotal(_ messages: [StarGiftOnchainSalePayload.FixedSale.Message]) -> Int64? {
    var total: Int64 = 0
    for message in messages {
        guard message.value >= 0 else {
            return nil
        }
        let (sum, overflow) = total.addingReportingOverflow(message.value)
        guard !overflow else {
            return nil
        }
        total = sum
    }
    return total
}

/// Requests the step's transaction from the server and sends it from the user's wallet. Completes once the wallet has
/// submitted it; the chain confirms it later.
private func performStarGiftOnchainSaleStep(
    context: AccountContext,
    gift: StarGift.UniqueGift,
    step: StarGiftOnchainSaleStep,
    session: PasscodeSession? = nil
) -> Signal<WalletContext.PendingTransfer, GiftOnchainSaleFlowError> {
    guard let walletContext = context.walletContext else {
        return .fail(.server(.walletUnavailable))
    }
    let action: StarGiftOnchainSaleAction
    switch step {
    case let .buy(expectedAmount, recipientPeerId, message, _):
        // Without a message screen (a gift for oneself) the name stays hidden, as for a gift bought inside Telegram.
        action = .buy(expectedAmount: expectedAmount, peerId: recipientPeerId, hideName: message?.hideName ?? true, text: message?.text, entities: message?.entities)
    case let .list(amount):
        action = .list(amount: amount)
    case let .changePrice(amount):
        action = .changePrice(amount: amount)
    case .cancel:
        action = .cancel
    }
    return context.engine.payments.requestStarGiftOnchainSalePayload(slug: gift.slug, action: action)
    |> mapError { GiftOnchainSaleFlowError.server($0) }
    |> mapToSignal { payload -> Signal<WalletContext.PendingTransfer, GiftOnchainSaleFlowError> in
        // The buyer confirmed the price with its royalty: a fixed-sale transaction that carries more than that and
        // the gas allowance (in either delivery form) is not signed; the caller asks again with the fresh price.
        if case let .buy(_, _, _, maxTotal) = step, case let .fixedSale(sale) = payload {
            for messages in [sale.messages, sale.gaslessMessages ?? []] {
                guard let total = onchainSaleMessagesTotal(messages), total <= maxTotal else {
                    return .fail(.server(.priceChanged))
                }
            }
        }
        // Every step is resolved by its message hash rather than by an outgoing collectible in the history. A Fragment
        // step never moves the NFT out of the wallet (its lot lives in the NFT itself); a fixed-sale listing does, to
        // the sale contract, but the lot only becomes active once the contract confirms the escrow.
        // A flow session (a purchase for crafting) signs the step whichever form the server answers in: it gives
        // fixed-sale lots in the single-message form (`starGiftOnchainSalePayload`) too.
        let boundSession = session
        let prepare: Signal<WalletContext.PreparedTransfer, WalletContext.WalletError> = walletContext.whenIdle {
            switch payload {
            case let .telemint(payload):
                let allowsGasless: Bool
                if case .buy = step {
                    allowsGasless = payload.gaslessAvailable
                } else {
                    allowsGasless = false
                }
                return walletContext.prepareGiftOnchainSaleTransfer(
                    collectible: nil,
                    address: payload.nftAddress,
                    payload: payload.payload,
                    amount: payload.amount,
                    allowsGasless: allowsGasless,
                    session: boundSession
                )
            case let .fixedSale(sale):
                return walletContext.prepareGiftOnchainFixedSaleTransfer(sale, session: boundSession)
            }
        }
        return prepare
        |> mapToSignal { prepared in
            return walletContext.submitTransfer(prepared, session: boundSession)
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

/// A fixed-sale lot changes its price in place, with one transaction. A Fragment lot's price change is cancelling it and
/// listing it again; the new listing is requested only after the cancellation is confirmed, as the server refuses it
/// while the old sale is active. Errors after that cancellation was sent are `.cancellationPending` or
/// `.relistFailed`: the gift is then unlisted.
public func changeStarGiftOnchainPrice(context: AccountContext, gift: StarGift.UniqueGift, amount: Int64) -> Signal<Never, GiftOnchainSaleFlowError> {
    // The in-place change is tried first whatever the gift's flags say: a copy updated locally after a listing does
    // not know the lot's protocol (`fixed_sale` comes with the server's data), and the server does. A Fragment lot
    // answers with `.saleInactive` (its own transaction is never sent for this step) or `.saleActive`.
    let inPlace: Signal<Never, GiftOnchainSaleFlowError> = performStarGiftOnchainSaleStep(context: context, gift: gift, step: .changePrice(amount: amount))
    |> ignoreValues
    if gift.flags.contains(.isFixedSale) {
        return inPlace
    }
    let relist: Signal<Never, GiftOnchainSaleFlowError> = performStarGiftOnchainSaleStep(context: context, gift: gift, step: .cancel)
    |> mapToSignal { _ -> Signal<Never, GiftOnchainSaleFlowError> in
        return waitForOnchainSaleEnded(context: context, gift: gift)
        |> then(
            listStarGiftOnchainRetryingWhileActive(context: context, gift: gift, amount: amount, attempts: 5)
            |> mapError { GiftOnchainSaleFlowError.relistFailed($0) }
        )
    }
    return inPlace
    |> `catch` { error -> Signal<Never, GiftOnchainSaleFlowError> in
        switch error {
        case .server(.saleInactive), .server(.saleActive):
            return relist
        default:
            return .fail(error)
        }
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
            return (nil, strings.Gift_Onchain_WalletRequired_Text, false)
        case .walletCreating:
            return (nil, strings.Gift_Onchain_WalletCreating_Text, true)
        case let .serverProvided(text):
            return (nil, text, false)
        case .priceChanged, .transactionCreationFailed, .disallowedStarGift, .paidMessageRequired, .generic:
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
            return (nil, strings.Gift_Onchain_WalletRequired_Text, false)
        case .walletKeyMismatch, .recoveryPhraseOutdated:
            return (strings.Wallet_Transfer_KeyChangedTitle, strings.Wallet_Transfer_KeyChangedText, true)
        case let .insufficientBalance(required):
            return (nil, strings.Gift_Onchain_InsufficientBalance_Text(formatTonAmountText(required, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil, formatString: strings.Currency_Grams)).string, true)
        default:
            return (strings.Wallet_Transfer_ErrorTitle, strings.Wallet_Transfer_ErrorText, false)
        }
    }
}

/// Not enough Grams to buy a gift for `required` nanotons: the on-chain purchase's alert, which offers the wallet.
/// Also shown by the TON purchase paths that do not go on-chain, so that none of them offers a Fragment top-up.
public func presentGiftInsufficientGramsAlert(context: AccountContext, required: Int64, controller: ViewController) {
    presentGiftOnchainSaleError(context: context, error: .wallet(.insufficientBalance(required: required)), controller: controller)
}

public func presentGiftOnchainSaleError(context: AccountContext, error: GiftOnchainSaleFlowError, controller: ViewController) {
    guard let alert = giftOnchainSaleErrorAlert(context: context, error: error) else {
        return
    }
    let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
    var actions: [TextAlertAction] = []
    var title = alert.title
    if case .wallet(.insufficientBalance) = error, let address = context.walletContext?.stateValue.walletAddress {
        // Not enough Grams: Top Up opens the wallet's address to receive them.
        title = title ?? strings.Wallet_Backup_InsufficientFundsTitle
        actions.append(TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}))
        actions.append(TextAlertAction(type: .defaultAction, title: strings.Wallet_Backup_TopUp, action: { [weak controller] in
            controller?.push(context.sharedContext.makeWalletReceiveScreen(context: context, address: address))
        }))
        controller.present(textAlertController(context: context, title: title, text: alert.text, actions: actions, parseMarkdown: true), in: .window(.root))
        return
    }
    if alert.opensWallet {
        actions.append(TextAlertAction(type: .defaultAction, title: strings.Gift_Onchain_OpenWallet, action: { [weak controller] in
            (controller?.navigationController as? NavigationController)?.pushViewController(context.sharedContext.makeWalletScreen(context: context), animated: true)
        }))
        actions.append(TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}))
    } else {
        actions.append(TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {}))
    }
    controller.present(textAlertController(context: context, title: alert.title, text: alert.text, actions: actions, actionLayout: actions.count > 1 ? .vertical : .horizontal, parseMarkdown: true), in: .window(.root))
}

/// The toast after an on-chain purchase is sent: the gift's own sticker, as the toast of a purchase inside Telegram.
private func presentGiftOnchainSaleToast(context: AccountContext, controller: ViewController, gift: StarGift.UniqueGift, text: String) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    var animationFile: TelegramMediaFile?
    for attribute in gift.attributes {
        if case let .model(_, file, _, _) = attribute {
            animationFile = file
            break
        }
    }
    let content: UndoOverlayContent
    if let animationFile {
        content = .sticker(context: context, file: animationFile, loop: false, title: nil, text: text, undoText: nil, customAction: nil)
    } else {
        content = .info(title: nil, text: text, timeout: 5.0, customUndoText: nil)
    }
    controller.present(UndoOverlayController(
        presentationData: presentationData,
        content: content,
        elevatedLayout: false,
        animateInAsReplacement: false,
        action: { _ in return false }
    ), in: .window(.root))
}

/// A purchase made for crafting: the gift is moved from the wallet to the user's profile once it arrives, and both
/// transfers sign under one flow session (`GiftCraftOnchainPurchaseManager`).
public struct GiftOnchainBuyAutoDeposit {
    public init(reserve: Int64, purchaseConfirmed: @escaping () -> Void = {}, purchaseSent: @escaping (PasscodeSession) -> Void) {
        self.reserve = reserve
        self.purchaseConfirmed = purchaseConfirmed
        self.purchaseSent = purchaseSent
    }

    /// What the wallet must keep beyond the price for the deposit that follows, in nanotons.
    let reserve: Int64
    /// The user confirmed the purchase (again on a changed price): the wallet's prompt and the purchase follow.
    let purchaseConfirmed: () -> Void
    /// The purchase is sent; the session (still valid) is handed over for the deposit.
    let purchaseSent: (PasscodeSession) -> Void
}

/// Buys an on-chain lot (`StarGift.UniqueGift.Flags.isOnchainSale`) from the user's wallet: such lots are never bought
/// through the resale invoice. The gift goes to `recipientPeerId`'s address, or the user's own when it is nil. `price` is the lot's base price; a fixed sale
/// charges its royalty on top, and the wallet pays whatever total the server's transaction carries. `completion` runs once the wallet has sent the transaction.
public func buyStarGiftOnchainImpl(
    context: AccountContext,
    uniqueGift: StarGift.UniqueGift,
    recipientPeerId: EnginePeer.Id? = nil,
    acceptedPrice: Int64? = nil,
    skipConfirmation: Bool = false,
    message: GiftMessageScreen.Result? = nil,
    autoDeposit: GiftOnchainBuyAutoDeposit? = nil,
    getController: @escaping () -> ViewController?,
    updateProgress: @escaping (Bool) -> Void,
    updateIsBalanceVisible: @escaping (Bool) -> Void,
    completion: @escaping () -> Void
) {
    requestGiftWalletSigningAccess(context: context, getController: getController, action: {
        buyStarGiftOnchainWithSigningAccess(context: context, uniqueGift: uniqueGift, recipientPeerId: recipientPeerId, acceptedPrice: acceptedPrice, skipConfirmation: skipConfirmation, message: message, autoDeposit: autoDeposit, getController: getController, updateProgress: updateProgress, updateIsBalanceVisible: updateIsBalanceVisible, completion: completion)
    })
}

private func buyStarGiftOnchainWithSigningAccess(
    context: AccountContext,
    uniqueGift: StarGift.UniqueGift,
    recipientPeerId: EnginePeer.Id? = nil,
    acceptedPrice: Int64? = nil,
    skipConfirmation: Bool = false,
    message: GiftMessageScreen.Result? = nil,
    autoDeposit: GiftOnchainBuyAutoDeposit? = nil,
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
    // What the wallet pays: a fixed sale's royalty comes on top of the base price. The balance is checked against it
    // and the server's transaction may add only the gas allowance to it; the confirmation shows the base price.
    let payAmount = onchainSalePayAmount(gift: uniqueGift, price: price)
    let (maxTotal, maxTotalOverflow) = payAmount.addingReportingOverflow(onchainSaleBuyGasAllowance)
    // A purchase for crafting also keeps the deposit's cost in the wallet: paying and then being unable to move the
    // gift would strand it there.
    let (requiredBalance, requiredBalanceOverflow) = payAmount.addingReportingOverflow(autoDeposit?.reserve ?? 0)
    let balanceRequirement = requiredBalanceOverflow ? Int64.max : requiredBalance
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
    switch walletContext.stateValue.phase {
    case .wallet:
        break
    case .failed:
        if let controller = getController() {
            presentGiftOnchainSaleError(context: context, error: .wallet(.unavailable), controller: controller)
        }
        return
    case .empty, .creating, .restoring:
        // No wallet yet: the purchase request itself makes the server create one (only asked when there is none:
        // one being created or loaded at launch is waited for). Once it is here the purchase starts over, so a new
        // wallet's empty balance ends in the not-enough-Grams alert, with its Top Up.
        activateWalletForOnchainPurchase(context: context, walletContext: walletContext, uniqueGift: uniqueGift, price: price, requestsCreation: walletContext.stateValue.phase == .empty, getController: getController, updateProgress: updateProgress, completion: {
            buyStarGiftOnchainImpl(context: context, uniqueGift: uniqueGift, recipientPeerId: recipientPeerId, acceptedPrice: acceptedPrice, skipConfirmation: skipConfirmation, message: message, autoDeposit: autoDeposit, getController: getController, updateProgress: updateProgress, updateIsBalanceVisible: updateIsBalanceVisible, completion: completion)
        })
        return
    }
    let performBuy: (GiftMessageScreen.Result?) -> Void = { message in
        updateProgress(true)
        // A purchase for crafting opens the flow session first: its one prompt covers the deposit that follows.
        let session: Signal<PasscodeSession?, GiftOnchainSaleFlowError>
        if autoDeposit != nil {
            session = walletContext.beginWalletFlow(reason: "Buy gift for crafting")
            |> map(Optional.init)
            |> mapError { GiftOnchainSaleFlowError.wallet($0) }
        } else {
            session = .single(nil)
        }
        var flowSession: PasscodeSession?
        let _ = (session
        |> take(1)
        |> mapToSignal { session -> Signal<WalletContext.PendingTransfer, GiftOnchainSaleFlowError> in
            flowSession = session
            return performStarGiftOnchainSaleStep(context: context, gift: uniqueGift, step: .buy(expectedAmount: price, recipientPeerId: recipientPeerId, message: message, maxTotal: maxTotalOverflow ? Int64.max : maxTotal), session: session)
        }
        |> deliverOnMainQueue).start(next: { _ in
            updateProgress(false)
            if let autoDeposit, let session = flowSession {
                // The gift goes on to the profile: no "will appear in your wallet" toast. The move starts first, so
                // that the screen the gift is shown on already sees it in progress.
                flowSession = nil
                autoDeposit.purchaseSent(session)
                completion()
                return
            }
            // `completion` usually closes the screen the purchase was made from (the gift's page): the toast belongs to
            // the screen that stays under it (the store, a profile), so it is shown there once the page is gone.
            let sourceController = getController()
            let navigationController = sourceController?.navigationController as? NavigationController
            completion()
            let presentToast: (String) -> Void = { [weak navigationController, weak sourceController] text in
                if let navigationController {
                    Queue.mainQueue().after(0.5, { [weak navigationController, weak sourceController] in
                        if let lastController = navigationController?.viewControllers.last as? ViewController {
                            presentGiftOnchainSaleToast(context: context, controller: lastController, gift: uniqueGift, text: text)
                        } else if let sourceController {
                            presentGiftOnchainSaleToast(context: context, controller: sourceController, gift: uniqueGift, text: text)
                        }
                    })
                } else if let sourceController {
                    presentGiftOnchainSaleToast(context: context, controller: sourceController, gift: uniqueGift, text: text)
                }
            }
            if let recipientPeerId, recipientPeerId != context.account.peerId {
                // A gift for someone else goes to them, not to the user's wallet: the toast names the recipient.
                let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: recipientPeerId))
                |> deliverOnMainQueue).start(next: { peer in
                    if let name = peer?.compactDisplayTitle, !name.isEmpty {
                        presentToast(strings.Gift_Onchain_Buy_SentGift(giftTitle, name).string)
                    } else {
                        presentToast(strings.Gift_Onchain_Buy_SentGiftNoName(giftTitle).string)
                    }
                })
            } else {
                presentToast(strings.Gift_Onchain_Buy_Sent(giftTitle).string)
            }
        }, error: { error in
            flowSession?.invalidate()
            flowSession = nil
            updateProgress(false)
            HapticFeedback().error()
            guard let controller = getController() else {
                return
            }
            if case .server(.priceChanged) = error, acceptedPrice != nil {
                // The price was already refreshed and accepted once: do not ask in a loop.
                presentGiftOnchainSaleError(context: context, error: .server(.generic), controller: controller)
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
                    // The texts name the listed prices, as the confirmation and the Buy button do; whether anything
                    // changed is decided by what the wallet pays, royalty included.
                    let newPayAmount = onchainSalePayAmount(gift: updatedGift, price: newPrice)
                    guard newPayAmount != payAmount else {
                        // Nothing to accept: the price is the same, so the transaction itself was refused.
                        presentGiftOnchainSaleError(context: context, error: .server(.generic), controller: controller)
                        return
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
                                    recipientPeerId: recipientPeerId,
                                    acceptedPrice: newPrice,
                                    skipConfirmation: true,
                                    message: message,
                                    autoDeposit: autoDeposit,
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

    /// `earningsToUse`: the Gram earnings to move to the wallet first, when the wallet alone cannot pay.
    let confirmAndBuy: (Int64?) -> Void = { earningsToUse in
        let proceed: (GiftMessageScreen.Result?) -> Void = { message in
            autoDeposit?.purchaseConfirmed()
            if let earningsToUse {
                useGramEarningsForOnchainPurchase(context: context, walletContext: walletContext, amount: earningsToUse, price: balanceRequirement, getController: getController, updateProgress: updateProgress, completion: {
                    performBuy(message)
                })
            } else {
                performBuy(message)
            }
        }
        if skipConfirmation {
            // The message was entered before the first attempt (a changed price asks again without the screens).
            proceed(message)
            return
        }
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: recipientPeerId ?? context.account.peerId))
        |> deliverOnMainQueue).start(next: { peer in
            guard let peer, let controller = getController() else {
                return
            }
            let presentConfirmation: (GiftMessageScreen.Result?, GiftMessageScreen?) -> Void = { message, messageController in
                let alertController = giftPurchaseAlertController(
                    context: context,
                    gift: uniqueGift,
                    showAttributes: false,
                    peer: peer,
                    tonBalance: giftGramsBalance(context: context),
                    navigationController: controller.navigationController as? NavigationController,
                    commit: { _ in
                        if let messageController {
                            messageController.dismiss(completion: {
                                proceed(message)
                            })
                        } else {
                            proceed(message)
                        }
                    },
                    dismissed: {
                        updateIsBalanceVisible(true)
                    }
                )
                controller.present(alertController, in: .window(.root))
                updateIsBalanceVisible(false)
            }
            if let recipientPeerId, recipientPeerId != context.account.peerId {
                // A gift for someone else: the message screen first, as for a gift bought inside Telegram. Its text
                // and name choice go with `payments.buyStarGiftOnchain` to the recipient's gift card.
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
            } else {
                presentConfirmation(message, nil)
            }
        })
    }

    // The lot is paid from the built-in wallet, not the account's TON balance: compare against it before asking the
    // server for the transaction. Fees are checked again when the transaction is prepared.
    guard let balance = walletContext.stateValue.balance.currentValue, balance < balanceRequirement else {
        confirmAndBuy(nil)
        return
    }
    // The wallet alone is short: the Gram earnings available to withdraw can make up the difference.
    updateProgress(true)
    let earningsContext = context.engine.payments.peerStarsRevenueContext(peerId: context.account.peerId, ton: true)
    let _ = (earningsContext.state
    |> map { state -> Int64? in
        guard let stats = state.stats else {
            return nil
        }
        let available = stats.balances.availableBalance
        return available.currency == .ton ? max(0, available.amount.value) : 0
    }
    |> filter { $0 != nil }
    |> take(1)
    |> timeout(10.0, queue: Queue.mainQueue(), alternate: .single(nil))
    |> deliverOnMainQueue).start(next: { earnings in
        let _ = earningsContext
        updateProgress(false)
        if let earnings, earnings > 0, balance + earnings >= balanceRequirement {
            confirmAndBuy(earnings)
        } else if let controller = getController() {
            presentGiftOnchainSaleError(context: context, error: .wallet(.insufficientBalance(required: balanceRequirement)), controller: controller)
        }
    })
}

/// Has the server create the user's wallet for an on-chain purchase: `payments.buyStarGiftOnchain` creates one for an
/// account that has none (answering `WALLET_CREATING`, or with a transaction, which is not signed here). `completion`
/// runs once the wallet and its balance are here; a wallet that does not come in 30 s leaves the "still being created"
/// alert, and any other refusal (a sold lot, sales off, no wallet for this account) its own alert.
private func activateWalletForOnchainPurchase(
    context: AccountContext,
    walletContext: WalletContext,
    uniqueGift: StarGift.UniqueGift,
    price: Int64,
    requestsCreation: Bool,
    getController: @escaping () -> ViewController?,
    updateProgress: @escaping (Bool) -> Void,
    completion: @escaping () -> Void
) {
    updateProgress(true)
    let balanceDemand = walletContext.refreshBalance()
    let walletReady: Signal<Bool, NoError> = walletContext.state
    |> map { state -> Bool in
        guard case .wallet = state.phase else {
            return false
        }
        return state.balance.currentValue != nil
    }
    |> filter { $0 }
    |> take(1)
    |> timeout(30.0, queue: Queue.mainQueue(), alternate: .single(false))
    let creation: Signal<StarGiftOnchainSaleError?, NoError>
    if requestsCreation {
        creation = context.engine.payments.requestStarGiftOnchainSalePayload(slug: uniqueGift.slug, action: .buy(expectedAmount: price, peerId: nil, hideName: true, text: nil, entities: nil))
        |> map { _ -> StarGiftOnchainSaleError? in
            return nil
        }
        |> `catch` { error -> Signal<StarGiftOnchainSaleError?, NoError> in
            return .single(error)
        }
    } else {
        creation = .single(nil)
    }
    let _ = (creation
    |> mapToSignal { error -> Signal<GiftOnchainSaleFlowError?, NoError> in
        if let error {
            switch error {
            case .walletCreating, .priceChanged:
                break
            default:
                return .single(.server(error))
            }
        }
        return walletReady
        |> map { ready -> GiftOnchainSaleFlowError? in
            return ready ? nil : .server(.walletCreating)
        }
    }
    |> deliverOnMainQueue).start(next: { error in
        balanceDemand.dispose()
        updateProgress(false)
        if let error {
            HapticFeedback().error()
            if let controller = getController() {
                presentGiftOnchainSaleError(context: context, error: error, controller: controller)
            }
        } else {
            completion()
        }
    })
}

/// The amount the buyer's wallet sends for an on-chain lot of base price `price` (nanotons): a fixed sale adds its
/// royalty (`feeBps`, 200 when the server gave none) on top; a Fragment listing is paid at its price.
func onchainSalePayAmount(gift: StarGift.UniqueGift, price: Int64) -> Int64 {
    guard gift.flags.contains(.isFixedSale) else {
        return price
    }
    let feeBps = Int64(max(0, gift.feeBps ?? 200))
    let (product, overflow) = price.multipliedReportingOverflow(by: feeBps)
    let fee = overflow ? (price / 10_000) * feeBps : product / 10_000
    let (total, totalOverflow) = price.addingReportingOverflow(fee)
    return totalOverflow ? Int64.max : total
}

/// Moves the Gram earnings available to withdraw (`amount`, in nanotons) to the built-in wallet, as Gram Earnings'
/// Withdraw does, once the user agrees to use them for an on-chain purchase of `price`. `completion` runs once the
/// wallet's balance covers the price.
func useGramEarningsForOnchainPurchase(
    context: AccountContext,
    walletContext: WalletContext,
    amount: Int64,
    price: Int64,
    getController: @escaping () -> ViewController?,
    updateProgress: @escaping (Bool) -> Void,
    completion: @escaping () -> Void
) {
    guard let controller = getController() else {
        return
    }
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings
    let amountText = formatTonAmountText(amount, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil, formatString: strings.Currency_Grams)

    let withdraw: () -> Void = {
        // The same steps as Gram Earnings' Withdraw after its confirmation, which the alert above replaces: the
        // availability check leads to the 2-Step Verification password, then the withdrawal itself.
        let _ = (context.engine.peers.checkStarsRevenueWithdrawalAvailability()
        |> deliverOnMainQueue).start(error: { error in
            guard let controller = getController() else {
                return
            }
            let withdrawalController = tonRevenueWalletWithdrawalController(context: context, initialError: error, present: { c, a in
                getController()?.present(c, in: .window(.root), with: a)
            }, completion: { result in
                switch result {
                case .sent, .outcomeUnknown:
                    context.tonContext?.load(force: true)
                    // The withdrawal reaches the wallet once the network confirms it.
                    updateProgress(true)
                    let _ = (walletContext.state
                    |> map { $0.balance.currentValue ?? 0 }
                    |> filter { $0 >= price }
                    |> take(1)
                    |> map { _ -> Bool in true }
                    |> timeout(120.0, queue: Queue.mainQueue(), alternate: .single(false))
                    |> deliverOnMainQueue).start(next: { arrived in
                        if arrived {
                            completion()
                        } else {
                            updateProgress(false)
                            getController()?.present(textAlertController(context: context, title: nil, text: strings.Gift_Onchain_UseEarnings_Pending, actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]), in: .window(.root))
                        }
                    })
                case .unavailable:
                    // Direct withdrawal to the wallet is not enabled for this user, so the earnings cannot pay here.
                    if let controller = getController() {
                        presentGiftOnchainSaleError(context: context, error: .wallet(.insufficientBalance(required: price)), controller: controller)
                    }
                }
            })
            controller.present(withdrawalController, in: .window(.root))
        })
    }

    controller.present(textAlertController(
        context: context,
        title: strings.Gift_Onchain_UseEarnings_Title,
        text: strings.Gift_Onchain_UseEarnings_Text(amountText).string,
        actions: [
            TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: strings.Gift_Onchain_UseEarnings_Proceed, action: {
                withdraw()
            })
        ],
        parseMarkdown: true
    ), in: .window(.root))
}
