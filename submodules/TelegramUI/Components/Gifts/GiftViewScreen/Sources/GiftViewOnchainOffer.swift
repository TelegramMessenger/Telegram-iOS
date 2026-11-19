import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import PresentationDataUtils
import TelegramStringFormatting
import UndoUI
import WalletContext
import GiftItemComponent
import MultilineTextComponent
import MultilineTextWithEntitiesComponent
import TextFormat
import AlertComponent
import TableComponent
import TooltipUI

// Direct on-chain offers for a gift held in a wallet (layer 234). The buyer funds an offer escrow from the built-in
// wallet; the current owner accepts (signing the NFT transfer the server prepares) or declines. Each step's RPC returns
// the operation for the wallet to sign as is; a signed transaction is not the result: both sides' cards from 777000
// change once the chain has executed it.

/// A step failed at the server (the RPC returning the operation) or in the wallet (preparing, signing or sending it).
public enum GiftOnchainOfferFlowError {
    case server(TonApiRequestError)
    case wallet(WalletContext.WalletError)
    case walletUnavailable
}

/// The early-withdrawal fine of `amount` (nanotons): 0.5% of it, but at least 0.5 Gram. An estimate, used only when
/// the server's cancellation carries no `fine`; the fine the chain takes is in the card after the cancellation executes.
func starGiftOnchainOfferWithdrawalFine(amount: Int64) -> Int64 {
    let percentage = Int64((Double(amount) * 0.005).rounded())
    return max(percentage, 500_000_000)
}

/// Prepares the server's operation for the wallet: the message is signed with the fields as the server gave them.
private func prepareStarGiftOnchainOfferTransfer(context: AccountContext, transaction: StarGiftOnchainOfferTransaction) -> Signal<WalletContext.PreparedTransfer, GiftOnchainOfferFlowError> {
    guard let walletContext = context.walletContext, let walletAddress = walletContext.stateValue.walletAddress else {
        return .fail(.walletUnavailable)
    }
    return walletContext.whenIdle {
        return walletContext.prepareStarGiftOnchainOfferTransfer(transaction, walletAddress: walletAddress)
    }
    |> mapError { GiftOnchainOfferFlowError.wallet($0) }
}

private func submitStarGiftOnchainOfferTransfer(context: AccountContext, prepared: WalletContext.PreparedTransfer) -> Signal<Never, GiftOnchainOfferFlowError> {
    guard let walletContext = context.walletContext else {
        return .fail(.walletUnavailable)
    }
    return walletContext.submitTransfer(prepared)
    |> take(1)
    |> ignoreValues
    |> mapError { GiftOnchainOfferFlowError.wallet($0) }
}

private func discardStarGiftOnchainOfferTransfer(context: AccountContext, prepared: WalletContext.PreparedTransfer) {
    let _ = context.walletContext?.discardPreparedTransfer(prepared).startStandalone()
}

private func giftOnchainOfferErrorAlert(context: AccountContext, error: GiftOnchainOfferFlowError) -> (title: String?, text: String, opensWallet: Bool)? {
    let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
    switch error {
    case .walletUnavailable:
        return giftOnchainSaleErrorAlert(context: context, error: .server(.walletUnavailable))
    case let .wallet(error):
        return giftOnchainSaleErrorAlert(context: context, error: .wallet(error))
    case let .server(error):
        let description = error.description
        if description.hasPrefix("WALLET_") || description.contains("WALLET_REQUIRED") || description.contains("WALLET_NOT_FOUND") {
            return (nil, strings.Gift_Onchain_WalletRequired_Text, true)
        } else if description.contains("OFFER_ALREADY_ACTIVE") {
            return (nil, strings.Gift_OnchainOffer_Error_AlreadyActive, false)
        } else if description.contains("OFFER_INTENT_CONFLICT") {
            return (nil, strings.Gift_OnchainOffer_Error_InProgress, false)
        } else if description.contains("NOT_MINTED") {
            return (nil, strings.Gift_Onchain_Error_NotMinted, false)
        } else if description.contains("SELF") {
            return (nil, strings.Gift_Onchain_Error_SelfPurchase, false)
        } else if description.contains("ON_SALE") || description.contains("SALE_ACTIVE") || description.contains("RESALE") {
            return (nil, strings.Gift_OnchainOffer_Error_OnSale, false)
        } else if description.contains("NOT_OWNER") || description.contains("OWNER_INVALID") {
            return (nil, strings.Gift_OnchainOffer_Error_NotOwner, false)
        } else if description.contains("AMOUNT") || description.contains("PRICE") {
            return (nil, strings.Gift_Onchain_Error_PriceInvalid, false)
        } else {
            return (nil, strings.Gift_Buy_ErrorUnknown, false)
        }
    }
}

private func presentGiftOnchainOfferError(context: AccountContext, error: GiftOnchainOfferFlowError, controller: ViewController?) {
    guard let controller, let alert = giftOnchainOfferErrorAlert(context: context, error: error) else {
        return
    }
    HapticFeedback().error()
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

private func presentGiftOnchainOfferToast(context: AccountContext, controller: ViewController?, title: String?, text: String) {
    guard let controller else {
        return
    }
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    controller.present(UndoOverlayController(
        presentationData: presentationData,
        content: .actionSucceeded(title: title, text: text, cancel: nil, destructive: false),
        elevatedLayout: false,
        animateInAsReplacement: false,
        action: { _ in return false }
    // In a chat the toast belongs to the chat, where it sits above the input field; over the gift's sheet it goes to the window.
    ), in: controller is ChatController ? .current : .window(.root))
}

private func giftOnchainOfferTitle(_ gift: StarGift.UniqueGift, dateTimeFormat: PresentationDateTimeFormat) -> String {
    return "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: dateTimeFormat))"
}


/// A Gram amount for a table row: the Gram icon, the amount and, optionally, a secondary suffix ("($1,030)", "(2%)").
private func giftOnchainOfferTonValue(context: AccountContext, _ value: Int64, suffix: String?, presentationData: PresentationData) -> AnyComponent<Empty> {
    let font = Font.regular(15.0)
    let string = NSMutableAttributedString(string: "💎 ", font: font, textColor: presentationData.theme.list.itemPrimaryTextColor)
    string.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 1, file: nil, custom: .ton(tinted: false)), range: NSRange(location: 0, length: ("💎" as NSString).length))
    string.addAttribute(.baselineOffset, value: 1.0, range: NSRange(location: 0, length: ("💎" as NSString).length))
    string.append(NSAttributedString(string: formatTonAmountText(value, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: 2), font: font, textColor: presentationData.theme.list.itemPrimaryTextColor))
    if let suffix {
        string.append(NSAttributedString(string: " \(suffix)", font: font, textColor: presentationData.theme.list.itemSecondaryTextColor))
    }
    return AnyComponent(MultilineTextWithEntitiesComponent(
        context: context,
        animationCache: context.animationCache,
        animationRenderer: context.animationRenderer,
        placeholderColor: presentationData.theme.list.mediaPlaceholderColor,
        text: .plain(string),
        maximumNumberOfLines: 0
    ))
}

private func giftOnchainOfferTextValue(_ text: String, presentationData: PresentationData) -> AnyComponent<Empty> {
    return AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: text, font: Font.regular(15.0), textColor: presentationData.theme.list.itemPrimaryTextColor)), maximumNumberOfLines: 0))
}


private func giftOnchainOfferUsdSuffix(context: AccountContext, amount: Int64, presentationData: PresentationData) -> String? {
    let tonUsdRate = StarsSubscriptionConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 }).tonUsdRate
    guard tonUsdRate > 0.0 else {
        return nil
    }
    return "(\(formatTonUsdValue(amount, rate: tonUsdRate, maxDecimalPositions: 0, dateTimeFormat: presentationData.dateTimeFormat)))"
}

// MARK: - Creating an offer

/// Whether the user can offer to buy `gift` directly: it is held in a wallet other than the user's own, is not listed
/// for sale, and the user has the built-in wallet.
public func canMakeStarGiftOnchainOffer(context: AccountContext, gift: StarGift.UniqueGift) -> Bool {
    guard case .address = gift.owner, context.walletContext != nil else {
        return false
    }
    if isUniqueGiftOwnedByMyWallet(context: context, gift: gift) {
        return false
    }
    // The user's own gift also when the wallet check cannot tell: the wallet's address is not loaded yet, or the gift
    // is held by another wallet of theirs and shown on their profile.
    if gift.flags.contains(.isMySale) || gift.hostPeerId == context.account.peerId {
        return false
    }
    // Listed means it has a price. `onchain_sale` does not: the server sets it on every gift held in a wallet, as the
    // way it would be sold, whether or not it is on sale.
    if gift.resellAmounts?.contains(where: { $0.amount.value > 0 }) == true {
        return false
    }
    return true
}

/// "Offer to Buy" for a gift held in a wallet: the amount and duration screen, then the confirmation, then the wallet.
public func openStarGiftOnchainOfferScreen(context: AccountContext, gift: StarGift.UniqueGift, getController: @escaping () -> ViewController?, completion: @escaping () -> Void = {}) {
    guard let controller = getController() else {
        return
    }
    guard context.walletContext != nil else {
        presentGiftOnchainOfferError(context: context, error: .walletUnavailable, controller: controller)
        return
    }
    // The key must be usable before the offer is requested from the server, not only when it is signed.
    requestGiftWalletSigningAccess(context: context, getController: getController, action: {
        openStarGiftOnchainOfferScreenWithSigningAccess(context: context, gift: gift, getController: getController, completion: completion)
    })
}

private func openStarGiftOnchainOfferScreenWithSigningAccess(context: AccountContext, gift: StarGift.UniqueGift, getController: @escaping () -> ViewController?, completion: @escaping () -> Void) {
    guard let controller = getController() else {
        return
    }
    var offerControllerImpl: (() -> ViewController?)?
    let offerController = context.sharedContext.makeStarsWithdrawalScreen(context: context, subject: .starGiftOnchainOffer(gift: gift, completion: { amount, duration, done in
        // The offer screen shows progress while the deployment is requested and prepared; it closes and "Confirm
        // Offer" opens only once the confirmation has all its data.
        prepareStarGiftOnchainOfferConfirmation(context: context, gift: gift, amount: amount, duration: duration, isCancelled: {
            return offerControllerImpl?()?.view.window == nil
        }, result: { prepared in
            switch prepared {
            case let .success(prepared):
                done(true)
                presentStarGiftOnchainOfferConfirmation(context: context, gift: gift, amount: amount, duration: duration, prepared: prepared, getController: getController, completion: completion)
            case let .failure(error):
                done(false)
                presentGiftOnchainOfferError(context: context, error: error, controller: offerControllerImpl?() ?? getController())
            }
        })
    }))
    offerControllerImpl = { [weak offerController] in
        return offerController
    }
    if let navigationController = controller.navigationController as? NavigationController {
        navigationController.pushViewController(offerController, animated: true)
    } else {
        controller.present(offerController, in: .window(.root))
    }
}

/// The `random_id` of each offer intent this app has opened, by gift, amount and duration. The server keeps an intent
/// until it expires, and a request with another `random_id` for the same gift fails with
/// `STARGIFT_ONCHAIN_OFFER_ALREADY_ACTIVE`; the same `random_id` returns the same deployment. Forgotten once the offer
/// is sent, or when the server rejects the request.
private let starGiftOnchainOfferRandomIds = Atomic<[String: Int64]>(value: [:])

private func starGiftOnchainOfferRandomIdKey(slug: String, amount: Int64, duration: Int32) -> String {
    return "\(slug)|\(amount)|\(duration)"
}

private func starGiftOnchainOfferRandomId(slug: String, amount: Int64, duration: Int32) -> Int64 {
    let key = starGiftOnchainOfferRandomIdKey(slug: slug, amount: amount, duration: duration)
    return starGiftOnchainOfferRandomIds.modify { current in
        var updated = current
        if updated[key] == nil {
            updated[key] = Int64.random(in: Int64.min ... Int64.max)
        }
        return updated
    }[key]!
}

private func forgetStarGiftOnchainOfferRandomId(slug: String, amount: Int64, duration: Int32) {
    let key = starGiftOnchainOfferRandomIdKey(slug: slug, amount: amount, duration: duration)
    let _ = starGiftOnchainOfferRandomIds.modify { current in
        var updated = current
        updated.removeValue(forKey: key)
        return updated
    }
}

/// Requests the offer's deployment with the remembered `random_id`. An intent the server let expire is forgotten and
/// requested once more with a new `random_id`; any other error forgets it too, so the next attempt starts afresh.
private func sendStarGiftOnchainOfferRemembered(context: AccountContext, slug: String, amount: Int64, duration: Int32, retryExpired: Bool = true) -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError> {
    let randomId = starGiftOnchainOfferRandomId(slug: slug, amount: amount, duration: duration)
    return context.engine.payments.sendStarGiftOnchainOffer(slug: slug, amount: amount, duration: duration, randomId: randomId)
    |> `catch` { error -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError> in
        forgetStarGiftOnchainOfferRandomId(slug: slug, amount: amount, duration: duration)
        if retryExpired && error.description.contains("INTENT_EXPIRED") {
            return sendStarGiftOnchainOfferRemembered(context: context, slug: slug, amount: amount, duration: duration, retryExpired: false)
        }
        return .fail(error)
    }
}

/// The network fee to show for an operation: none while a server-given gasless variant may be relayed, that is unless
/// the wallet's gasless quota is known to be out (unknown or stale info hides it, as on the send screen).
private func giftOnchainOfferVisibleNetworkFee(_ fee: Int64?, hasGaslessVariant: Bool, gaslessInfo: WalletContext.Resource<WalletGaslessInfo>) -> Int64? {
    guard let fee, hasGaslessVariant else {
        return fee
    }
    if case .stale = gaslessInfo {
        return nil
    }
    guard let info = gaslessInfo.currentValue else {
        return nil
    }
    if info.available && info.left > 0 {
        return nil
    }
    return fee
}

private struct PreparedStarGiftOnchainOffer {
    let transaction: StarGiftOnchainOfferTransaction
    let prepared: WalletContext.PreparedTransfer
}

private enum PreparedStarGiftOnchainOfferResult {
    case success(PreparedStarGiftOnchainOffer)
    case failure(GiftOnchainOfferFlowError)
}

/// Requests the offer's deployment (the same `random_id` returns the same operation while the intent is valid) and
/// prepares it to read the network fee. A result that arrives after `isCancelled` turned true is discarded.
private func prepareStarGiftOnchainOfferConfirmation(context: AccountContext, gift: StarGift.UniqueGift, amount: Int64, duration: Int32, isCancelled: @escaping () -> Bool, result: @escaping (PreparedStarGiftOnchainOfferResult) -> Void) {
    let _ = (sendStarGiftOnchainOfferRemembered(context: context, slug: gift.slug, amount: amount, duration: duration)
    |> mapError { GiftOnchainOfferFlowError.server($0) }
    |> mapToSignal { transaction -> Signal<PreparedStarGiftOnchainOffer, GiftOnchainOfferFlowError> in
        return prepareStarGiftOnchainOfferTransfer(context: context, transaction: transaction)
        |> map { prepared in
            return PreparedStarGiftOnchainOffer(transaction: transaction, prepared: prepared)
        }
    }
    |> take(1)
    |> deliverOnMainQueue).startStandalone(next: { prepared in
        if isCancelled() {
            discardStarGiftOnchainOfferTransfer(context: context, prepared: prepared.prepared)
            return
        }
        result(.success(prepared))
    }, error: { error in
        if isCancelled() {
            return
        }
        result(.failure(error))
    })
}

/// "Confirm Offer" for a prepared deployment: shows its fees, then signs and sends it on Confirm.
private func presentStarGiftOnchainOfferConfirmation(context: AccountContext, gift: StarGift.UniqueGift, amount: Int64, duration: Int32, prepared initialPrepared: PreparedStarGiftOnchainOffer, getController: @escaping () -> ViewController?, completion: @escaping () -> Void) {
    guard let controller = getController() else {
        discardStarGiftOnchainOfferTransfer(context: context, prepared: initialPrepared.prepared)
        return
    }
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings
    let giftTitle = giftOnchainOfferTitle(gift, dateTimeFormat: presentationData.dateTimeFormat)
    let amountString = formatTonAmountText(amount, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil, formatString: strings.Currency_Grams)
    let expiresAt = Int32(Date().timeIntervalSince1970) + duration
    let expiresString = stringForFullDate(timestamp: expiresAt, strings: strings, dateTimeFormat: presentationData.dateTimeFormat)
    
    let preparedPromise = Promise<PreparedStarGiftOnchainOffer?>(initialPrepared)
    let preparedValue = Atomic<PreparedStarGiftOnchainOffer?>(value: initialPrepared)
    var isSubmitted = false
    var preparedIsStale = false
    var screenImpl: (() -> GiftOnchainOfferConfirmScreen?)?
    
    let contentSignal = preparedPromise.get()
    |> map { prepared -> GiftOnchainOfferConfirmScreen.Content in
        // The amounts shown are the offer the user entered. The funding message carries, on top of it, the escrow's
        // execution allowance and rent (about 0.02 Gram), which the wallet sends as the server gave it; the network
        // fee line below is the only technical cost the sheet names.
        // The platform's fee is the gift's `fee_bps` of the offer, taken from what the owner gets (the amount screen
        // shows the same "the owner will receive").
        let feeBps = min(10_000, Int64(max(0, gift.feeBps ?? 200)))
        let (feeProduct, feeOverflow) = amount.multipliedReportingOverflow(by: feeBps)
        let fees = feeOverflow ? (amount / 10_000) * feeBps : feeProduct / 10_000
        
        // The rows read as a deal: what the buyer pays (the offer), the fee, and what is left for the owner.
        var tableItems: [TableComponent.Item] = []
        tableItems.append(.init(id: "offer", title: strings.Gift_OnchainOffer_Confirm_YouPay, component: giftOnchainOfferTonValue(context: context, amount, suffix: nil, presentationData: presentationData)))
        if fees > 0 {
            let percentString: String
            if feeBps % 100 == 0 {
                percentString = "(\(feeBps / 100)%)"
            } else {
                percentString = "(\(String(format: "%.2g", Double(feeBps) / 100.0))%)"
            }
            tableItems.append(.init(id: "fee", title: strings.Gift_OnchainOffer_Confirm_PlatformFee, component: giftOnchainOfferTonValue(context: context, fees, suffix: percentString, presentationData: presentationData)))
        }
        tableItems.append(.init(id: "pay", title: strings.Gift_OnchainOffer_Confirm_OwnerReceives, component: giftOnchainOfferTonValue(context: context, max(0, amount - fees), suffix: nil, presentationData: presentationData)))
        tableItems.append(.init(id: "receive", title: strings.Gift_OnchainOffer_Confirm_YouReceive, component: giftOnchainOfferTextValue(giftTitle, presentationData: presentationData)))
        tableItems.append(.init(id: "expires", title: strings.Gift_OnchainOffer_Confirm_Expires, component: giftOnchainOfferTextValue(expiresString, presentationData: presentationData)))
        
        let refundString = formatTonAmountText(amount, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: 2, formatString: strings.Currency_Grams)
        return GiftOnchainOfferConfirmScreen.Content(
            tableItems: tableItems,
            note: strings.Gift_OnchainOffer_Confirm_Refund(refundString).string,
            networkFee: prepared?.prepared.fee,
            isActionEnabled: prepared != nil
        )
    }
    
    let screen = GiftOnchainOfferConfirmScreen(
        context: context,
        gift: gift,
        title: strings.Gift_OnchainOffer_Confirm_Title,
        text: strings.Gift_OnchainOffer_Confirm_Text(amountString, giftTitle).string,
        content: contentSignal,
        secondaryTitle: strings.Common_Cancel,
        actionTitle: strings.Gift_OnchainOffer_Confirm_Confirm,
        secondaryAction: {
            screenImpl?()?.dismissAnimated()
        },
        action: {
            guard !isSubmitted, let current = preparedValue.with({ $0 }) else {
                return
            }
            isSubmitted = true
            screenImpl?()?.setInProgress(true)
            // The wallet drops a prepared transfer once a submission of it fails, and every prepared transfer expires:
            // either way, prepare the same deployment again (no new server request) before signing it.
            let preparedSignal: Signal<PreparedStarGiftOnchainOffer, GiftOnchainOfferFlowError>
            if !preparedIsStale && current.prepared.expiresAt > Int32(Date().timeIntervalSince1970) + 5 {
                preparedSignal = .single(current)
            } else {
                preparedSignal = prepareStarGiftOnchainOfferTransfer(context: context, transaction: current.transaction)
                |> take(1)
                |> map { prepared in
                    return PreparedStarGiftOnchainOffer(transaction: current.transaction, prepared: prepared)
                }
                |> deliverOnMainQueue
                |> afterNext { refreshed in
                    preparedIsStale = false
                    let _ = preparedValue.swap(refreshed)
                    preparedPromise.set(.single(refreshed))
                }
            }
            let _ = (preparedSignal
            |> mapToSignal { prepared -> Signal<Never, GiftOnchainOfferFlowError> in
                return submitStarGiftOnchainOfferTransfer(context: context, prepared: prepared.prepared)
            }
            |> deliverOnMainQueue).startStandalone(error: { error in
                isSubmitted = false
                preparedIsStale = true
                screenImpl?()?.setInProgress(false)
                presentGiftOnchainOfferError(context: context, error: error, controller: screenImpl?() ?? getController())
            }, completed: {
                forgetStarGiftOnchainOfferRandomId(slug: gift.slug, amount: amount, duration: duration)
                screenImpl?()?.setInProgress(false)
                screenImpl?()?.dismissAnimated()
                completion()
                // The Gram icon and the offer's amount, then the day and time it is held until, without the year.
                let heldString = "\(UndoOverlayContent.gramIconPlaceholder)**\(formatTonAmountText(amount, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: 2))**"
                var expiresTime: time_t = Int(expiresAt)
                var expiresTimeinfo = tm()
                localtime_r(&expiresTime, &expiresTimeinfo)
                let heldUntilString = "\(stringForDateWithoutYear(date: Date(timeIntervalSince1970: Double(expiresAt)), timeZone: .current, strings: strings)), \(stringForShortTimestamp(hours: Int32(expiresTimeinfo.tm_hour), minutes: Int32(expiresTimeinfo.tm_min), dateTimeFormat: presentationData.dateTimeFormat))"
                presentGiftOnchainOfferToast(context: context, controller: getController(), title: strings.Gift_OnchainOffer_Sent_Title, text: strings.Gift_OnchainOffer_Sent_Text(heldString, heldUntilString).string)
            })
        }
    )
    screen.dismissed = {
        if !isSubmitted, !preparedIsStale, let prepared = preparedValue.with({ $0 }) {
            discardStarGiftOnchainOfferTransfer(context: context, prepared: prepared.prepared)
        }
    }
    screenImpl = { [weak screen] in
        return screen
    }
    presentGiftOnchainOfferSheet(screen, on: controller)
}

private func presentGiftOnchainOfferSheet(_ screen: ViewController, on controller: ViewController) {
    if let navigationController = controller.navigationController as? NavigationController {
        navigationController.pushViewController(screen, animated: true)
    } else {
        controller.present(screen, in: .window(.root))
    }
}

// MARK: - The owner: accepting or declining

/// "Review" on the owner's card: "Confirm Sale" with the gift's details. The accept operation is requested and prepared
/// at once to show the network fee; Sell signs and sends it, Decline declines the offer (no transaction to sign).
public func presentStarGiftOnchainOfferSale(context: AccountContext, messageId: EngineMessage.Id, offer: StarGiftOnchainOffer, getController: @escaping () -> ViewController?) {
    guard let controller = getController(), case let .unique(gift) = offer.gift else {
        return
    }
    guard context.walletContext != nil else {
        presentGiftOnchainOfferError(context: context, error: .walletUnavailable, controller: controller)
        return
    }
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings
    let giftTitle = giftOnchainOfferTitle(gift, dateTimeFormat: presentationData.dateTimeFormat)
    // The owner is shown what they get: the offer less the platform's fee, which the offer's message carries
    // (`fee_bps`).
    let saleAmount = offer.ownerAmount
    let amountString = formatTonAmountText(saleAmount, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil, formatString: strings.Currency_Grams)
    
    let preparedPromise = Promise<WalletContext.PreparedTransfer?>(nil)
    let preparedValue = Atomic<WalletContext.PreparedTransfer?>(value: nil)
    let transactionValue = Atomic<StarGiftOnchainOfferTransaction?>(value: nil)
    var isSubmitted = false
    var preparedIsStale = false
    var screenImpl: (() -> GiftOnchainOfferConfirmScreen?)?
    var showAttributeInfoImpl: ((Any, String) -> Void)?
    
    let prepareDisposable = (context.engine.payments.acceptStarGiftOnchainOffer(offerMessageId: messageId.id)
    |> mapError { GiftOnchainOfferFlowError.server($0) }
    |> mapToSignal { transaction in
        let _ = transactionValue.swap(transaction)
        return prepareStarGiftOnchainOfferTransfer(context: context, transaction: transaction)
    }
    |> take(1)
    |> deliverOnMainQueue).startStandalone(next: { prepared in
        let _ = preparedValue.swap(prepared)
        preparedPromise.set(.single(prepared))
    }, error: { error in
        screenImpl?()?.dismissAnimated()
        presentGiftOnchainOfferError(context: context, error: error, controller: getController())
    })
    
    let tableFont = Font.regular(15.0)
    let tableTextColor = presentationData.theme.list.itemPrimaryTextColor
    let modelButtonTag = GenericComponentViewTag()
    let backdropButtonTag = GenericComponentViewTag()
    let symbolButtonTag = GenericComponentViewTag()
    
    var tableItems: [TableComponent.Item] = []
    tableItems.append(.init(id: "price", title: strings.Gift_OnchainOffer_Sale_Price, component: giftOnchainOfferTonValue(context: context, saleAmount, suffix: giftOnchainOfferUsdSuffix(context: context, amount: saleAmount, presentationData: presentationData), presentationData: presentationData)))
    
    var attributeMap: [StarGift.UniqueGift.Attribute.AttributeType: StarGift.UniqueGift.Attribute] = [:]
    for attribute in gift.attributes {
        attributeMap[attribute.attributeType] = attribute
    }
    for type in [StarGift.UniqueGift.Attribute.AttributeType.model, .pattern, .backdrop] {
        guard let attribute = attributeMap[type] else {
            continue
        }
        let id: String
        let title: String
        let name: String
        let rarity: StarGift.UniqueGift.Attribute.Rarity
        let tag: AnyObject
        switch attribute {
        case let .model(nameValue, _, rarityValue, _):
            id = "model"
            title = strings.Gift_Unique_Model
            name = nameValue
            rarity = rarityValue
            tag = modelButtonTag
        case let .backdrop(nameValue, _, _, _, _, _, rarityValue):
            id = "backdrop"
            title = strings.Gift_Unique_Backdrop
            name = nameValue
            rarity = rarityValue
            tag = backdropButtonTag
        case let .pattern(nameValue, _, rarityValue):
            id = "pattern"
            title = strings.Gift_Unique_Symbol
            name = nameValue
            rarity = rarityValue
            tag = symbolButtonTag
        case .originalInfo:
            continue
        }
        let badge = giftAttributeRarityBadge(rarity: rarity, strings: strings, accentColor: presentationData.theme.list.itemAccentColor)
        let items: [AnyComponentWithIdentity<Empty>] = [
            AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: name, font: tableFont, textColor: tableTextColor))))),
            AnyComponentWithIdentity(id: AnyHashable(1), component: AnyComponent(Button(
                content: AnyComponent(ButtonContentComponent(
                    context: context,
                    text: badge.text,
                    color: badge.color
                )),
                action: {
                    if let description = badge.description {
                        showAttributeInfoImpl?(tag, description)
                    }
                }
            ).tagged(tag)))
        ]
        tableItems.append(.init(id: id, title: title, hasBackground: false, component: AnyComponent(HStack(items, spacing: 4.0))))
    }
    let issuedString = presentationStringsFormattedNumber(gift.availability.issued, presentationData.dateTimeFormat.groupingSeparator)
    let totalString = presentationStringsFormattedNumber(gift.availability.total, presentationData.dateTimeFormat.groupingSeparator)
    tableItems.append(.init(id: "availability", title: strings.Gift_Unique_Availability, component: giftOnchainOfferTextValue(strings.Gift_Unique_Issued("\(issuedString)/\(totalString)").string, presentationData: presentationData)))
    
    // With a gasless variant the relayer pays the gas whenever the wallet has gasless quota left (the server picks the
    // route), so the fee is shown only once the quota is known to be out, as on the send screen.
    let gaslessInfoSignal: Signal<WalletContext.Resource<WalletGaslessInfo>, NoError>
    if let walletContext = context.walletContext {
        walletContext.ensureGaslessInfo()
        gaslessInfoSignal = walletContext.state
        |> map { $0.gaslessInfo }
    } else {
        gaslessInfoSignal = .single(.idle)
    }
    let gaslessInfoDisposable = context.walletContext?.beginGaslessInfoUpdates()
    let saleTableItems: [TableComponent.Item] = tableItems
    let mapSaleContent: (WalletContext.PreparedTransfer?, WalletContext.Resource<WalletGaslessInfo>) -> GiftOnchainOfferConfirmScreen.Content = { prepared, gaslessInfo in
        let hasGaslessVariant: Bool = transactionValue.with({ $0 })?.gaslessMessage != nil
        let networkFee: Int64? = giftOnchainOfferVisibleNetworkFee(prepared?.fee, hasGaslessVariant: hasGaslessVariant, gaslessInfo: gaslessInfo)
        return GiftOnchainOfferConfirmScreen.Content(
            tableItems: saleTableItems,
            note: nil,
            networkFee: networkFee,
            isActionEnabled: prepared != nil
        )
    }
    let combinedSaleState: Signal<(WalletContext.PreparedTransfer?, WalletContext.Resource<WalletGaslessInfo>), NoError> = combineLatest(preparedPromise.get(), gaslessInfoSignal)
    let mappedSaleContent: Signal<GiftOnchainOfferConfirmScreen.Content, NoError> = combinedSaleState |> map(mapSaleContent)
    let contentSignal: Signal<GiftOnchainOfferConfirmScreen.Content, NoError> = mappedSaleContent |> distinctUntilChanged(isEqual: { (lhs: GiftOnchainOfferConfirmScreen.Content, rhs: GiftOnchainOfferConfirmScreen.Content) -> Bool in
        return lhs.networkFee == rhs.networkFee && lhs.isActionEnabled == rhs.isActionEnabled
    })
    
    let screen = GiftOnchainOfferConfirmScreen(
        context: context,
        gift: gift,
        title: strings.Gift_OnchainOffer_Sale_Title,
        text: strings.Gift_OnchainOffer_Sale_Text(giftTitle, amountString).string,
        content: contentSignal,
        secondaryTitle: strings.Gift_OnchainOffer_Sale_Decline,
        actionTitle: strings.Gift_OnchainOffer_Sale_Sell,
        secondaryAction: {
            guard !isSubmitted else {
                return
            }
            presentStarGiftOnchainOfferDecline(context: context, messageId: messageId, offer: offer, getController: {
                return screenImpl?() ?? getController()
            }, declined: {
                screenImpl?()?.dismissAnimated()
            })
        },
        action: {
            guard !isSubmitted, let current = preparedValue.with({ $0 }), let transaction = transactionValue.with({ $0 }) else {
                return
            }
            isSubmitted = true
            screenImpl?()?.setInProgress(true)
            // A failed submission drops the prepared transfer, and it expires: prepare the same operation again then.
            let preparedSignal: Signal<WalletContext.PreparedTransfer, GiftOnchainOfferFlowError>
            if !preparedIsStale && current.expiresAt > Int32(Date().timeIntervalSince1970) + 5 {
                preparedSignal = .single(current)
            } else {
                preparedSignal = prepareStarGiftOnchainOfferTransfer(context: context, transaction: transaction)
                |> take(1)
                |> deliverOnMainQueue
                |> afterNext { refreshed in
                    preparedIsStale = false
                    let _ = preparedValue.swap(refreshed)
                    preparedPromise.set(.single(refreshed))
                }
            }
            let _ = (preparedSignal
            |> mapToSignal { prepared -> Signal<Never, GiftOnchainOfferFlowError> in
                return submitStarGiftOnchainOfferTransfer(context: context, prepared: prepared)
            }
            |> deliverOnMainQueue).startStandalone(error: { error in
                isSubmitted = false
                preparedIsStale = true
                screenImpl?()?.setInProgress(false)
                presentGiftOnchainOfferError(context: context, error: error, controller: screenImpl?() ?? getController())
            }, completed: {
                let _ = context.engine.payments.markStarGiftOnchainOfferLocally(messageId: messageId, flags: .accepted).startStandalone()
                screenImpl?()?.setInProgress(false)
                screenImpl?()?.dismissAnimated()
                // As the buyer's "Offer sent": a title, then the Gram icon and the amount the owner gets.
                let saleSentAmount = "\(UndoOverlayContent.gramIconPlaceholder)**\(formatTonAmountText(saleAmount, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil))**"
                presentGiftOnchainOfferToast(context: context, controller: getController(), title: strings.Gift_OnchainOffer_Sale_Sent_Title, text: strings.Gift_OnchainOffer_Sale_Sent(saleSentAmount).string)
            })
        }
    )
    screen.dismissed = {
        prepareDisposable.dispose()
        gaslessInfoDisposable?.dispose()
        if !isSubmitted, !preparedIsStale, let prepared = preparedValue.with({ $0 }) {
            discardStarGiftOnchainOfferTransfer(context: context, prepared: prepared)
        }
    }
    screenImpl = { [weak screen] in
        return screen
    }
    showAttributeInfoImpl = { [weak screen] tag, text in
        guard let screen, let sourceView = screen.node.hostView.findTaggedView(tag: tag), let absoluteLocation = sourceView.superview?.convert(sourceView.center, to: screen.view) else {
            return
        }
        screen.forEachController({ controller in
            if let controller = controller as? TooltipScreen {
                controller.dismiss(inPlace: false)
            }
            return true
        })
        let location = CGRect(origin: CGPoint(x: absoluteLocation.x, y: absoluteLocation.y - 12.0), size: CGSize())
        let tooltipController = TooltipScreen(account: context.account, sharedContext: context.sharedContext, text: .plain(text: text), style: .wide, location: .point(location, .bottom), displayDuration: .default, inset: 16.0, shouldDismissOnTouch: { _, _ in
            return .dismiss(consume: false)
        })
        screen.present(tooltipController, in: .current)
    }
    presentGiftOnchainOfferSheet(screen, on: controller)
}

/// Declining needs no signature: the server cancels the escrow, and the cards show `declined` once it has executed.
private func presentStarGiftOnchainOfferDecline(context: AccountContext, messageId: EngineMessage.Id, offer: StarGiftOnchainOffer, getController: @escaping () -> ViewController?, declined: @escaping () -> Void) {
    guard let controller = getController() else {
        return
    }
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings
    let amountString = formatTonAmountText(offer.amount, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil, formatString: strings.Currency_Grams)
    let alertController = AlertScreen(
        context: context,
        configuration: AlertScreen.Configuration(actionAlignment: .default, dismissOnOutsideTap: true, allowInputInset: false),
        content: [
            AnyComponentWithIdentity(id: "title", component: AnyComponent(AlertTitleComponent(title: strings.Gift_OnchainOffer_Decline_Title))),
            AnyComponentWithIdentity(id: "text", component: AnyComponent(AlertTextComponent(content: .plain(strings.Gift_OnchainOffer_Decline_Text(amountString).string))))
        ],
        actions: [
            .init(title: strings.Common_Cancel),
            .init(title: strings.Gift_OnchainOffer_Decline_Action, type: .destructive, action: {
                declined()
                let _ = (context.engine.payments.declineStarGiftOnchainOffer(offerMessageId: messageId.id)
                |> deliverOnMainQueue).startStandalone(error: { error in
                    presentGiftOnchainOfferError(context: context, error: .server(error), controller: getController())
                }, completed: {
                    let _ = context.engine.payments.markStarGiftOnchainOfferLocally(messageId: messageId, flags: .declined).startStandalone()
                })
            })
        ]
    )
    controller.present(alertController, in: .window(.root))
}

// MARK: - The buyer: withdrawing

/// Offers whose withdrawal is being requested, so a second tap on the card does not request it again. Main queue only.
private var starGiftOnchainOfferWithdrawalsInProgress = Set<EngineMessage.Id>()

/// "Withdraw" on the buyer's card. The cancellation is requested from the server and prepared in the wallet first
/// (`updateProgress` brackets that, for the card's button), so the alert states the fine the server charges rather than
/// an estimate; the alert's action then signs and sends that transaction. The message's value is sent as the server
/// gave it; it can exceed what remains in the escrow.
public func presentStarGiftOnchainOfferWithdraw(context: AccountContext, messageId: EngineMessage.Id, offer: StarGiftOnchainOffer, getController: @escaping () -> ViewController?, updateProgress: @escaping (Bool) -> Void = { _ in }) {
    guard let controller = getController() else {
        return
    }
    guard context.walletContext != nil else {
        presentGiftOnchainOfferError(context: context, error: .walletUnavailable, controller: controller)
        return
    }
    guard starGiftOnchainOfferWithdrawalsInProgress.insert(messageId).inserted else {
        return
    }
    updateProgress(true)
    let _ = (context.engine.payments.cancelStarGiftOnchainOffer(offerMessageId: messageId.id)
    |> mapError { GiftOnchainOfferFlowError.server($0) }
    |> mapToSignal { transaction -> Signal<PreparedStarGiftOnchainOffer, GiftOnchainOfferFlowError> in
        return prepareStarGiftOnchainOfferTransfer(context: context, transaction: transaction)
        |> map { prepared in
            return PreparedStarGiftOnchainOffer(transaction: transaction, prepared: prepared)
        }
    }
    |> take(1)
    |> deliverOnMainQueue).startStandalone(next: { prepared in
        starGiftOnchainOfferWithdrawalsInProgress.remove(messageId)
        updateProgress(false)
        guard let controller = getController() else {
            discardStarGiftOnchainOfferTransfer(context: context, prepared: prepared.prepared)
            return
        }
        presentStarGiftOnchainOfferWithdrawAlert(context: context, messageId: messageId, offer: offer, prepared: prepared, controller: controller, getController: getController)
    }, error: { error in
        starGiftOnchainOfferWithdrawalsInProgress.remove(messageId)
        updateProgress(false)
        presentGiftOnchainOfferError(context: context, error: error, controller: getController())
    })
}

/// The withdrawal's confirmation for a prepared cancellation: the server's fine (the estimate only when the server
/// gave none), then the signature.
private func presentStarGiftOnchainOfferWithdrawAlert(context: AccountContext, messageId: EngineMessage.Id, offer: StarGiftOnchainOffer, prepared initialPrepared: PreparedStarGiftOnchainOffer, controller: ViewController, getController: @escaping () -> ViewController?) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings
    let currentTimestamp = Int32(Date().timeIntervalSince1970)
    let fine: Int64
    if let serverFine = initialPrepared.transaction.fine {
        fine = max(0, serverFine)
    } else {
        fine = offer.expiresAt > currentTimestamp ? starGiftOnchainOfferWithdrawalFine(amount: offer.amount) : 0
    }
    let refund = max(0, offer.amount - fine)
    let format: (Int64) -> String = { value in
        return formatTonAmountText(value, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil, formatString: strings.Currency_Grams)
    }

    let text: String
    let actionTitle: String
    if fine > 0 {
        text = strings.Gift_OnchainOffer_Withdraw_Text(format(fine), format(refund)).string
        actionTitle = strings.Gift_OnchainOffer_Withdraw_Action(format(fine)).string
    } else {
        text = strings.Gift_OnchainOffer_Withdraw_TextFree(format(refund)).string
        actionTitle = strings.Gift_OnchainOffer_Withdraw_ActionFree
    }

    var current = initialPrepared
    var isSubmitting = false
    var isSubmitted = false
    var preparedIsStale = false
    var dismissImpl: (() -> Void)?
    let progressPromise = ValuePromise<Bool>(false)
    let alertController = AlertScreen(
        configuration: AlertScreen.Configuration(actionAlignment: .vertical, dismissOnOutsideTap: true, allowInputInset: false),
        contentSignal: .single([
            AnyComponentWithIdentity(id: "title", component: AnyComponent(AlertTitleComponent(title: strings.Gift_OnchainOffer_Withdraw_Title))),
            AnyComponentWithIdentity(id: "text", component: AnyComponent(AlertTextComponent(content: .plain(text))))
        ]),
        actionsSignal: .single([
            .init(title: actionTitle, type: .default, action: {
                guard !isSubmitting else {
                    return
                }
                isSubmitting = true
                progressPromise.set(true)
                // The wallet drops a prepared transfer once a submission of it fails, and every prepared transfer
                // expires: either way, prepare the same cancellation again (no new server request) before signing it.
                let preparedSignal: Signal<PreparedStarGiftOnchainOffer, GiftOnchainOfferFlowError>
                if !preparedIsStale && current.prepared.expiresAt > Int32(Date().timeIntervalSince1970) + 5 {
                    preparedSignal = .single(current)
                } else {
                    let transaction = current.transaction
                    preparedSignal = prepareStarGiftOnchainOfferTransfer(context: context, transaction: transaction)
                    |> take(1)
                    |> map { prepared in
                        return PreparedStarGiftOnchainOffer(transaction: transaction, prepared: prepared)
                    }
                    |> deliverOnMainQueue
                    |> afterNext { refreshed in
                        preparedIsStale = false
                        current = refreshed
                    }
                }
                let _ = (preparedSignal
                |> mapToSignal { prepared -> Signal<Never, GiftOnchainOfferFlowError> in
                    return submitStarGiftOnchainOfferTransfer(context: context, prepared: prepared.prepared)
                }
                |> deliverOnMainQueue).startStandalone(error: { error in
                    isSubmitting = false
                    preparedIsStale = true
                    progressPromise.set(false)
                    dismissImpl?()
                    presentGiftOnchainOfferError(context: context, error: error, controller: getController())
                }, completed: {
                    isSubmitted = true
                    let _ = context.engine.payments.markStarGiftOnchainOfferLocally(messageId: messageId, flags: .cancelled).startStandalone()
                    dismissImpl?()
                    presentGiftOnchainOfferToast(context: context, controller: getController(), title: nil, text: strings.Gift_OnchainOffer_Withdraw_Sent)
                })
            }, autoDismiss: false, progress: progressPromise.get()),
            .init(title: strings.Common_Cancel)
        ]),
        updatedPresentationData: (presentationData, context.sharedContext.presentationData)
    )
    alertController.dismissed = { _ in
        // Closed without sending: the wallet still holds the prepared cancellation.
        if !isSubmitting, !isSubmitted, !preparedIsStale {
            discardStarGiftOnchainOfferTransfer(context: context, prepared: current.prepared)
        }
    }
    dismissImpl = { [weak alertController] in
        alertController?.dismiss(completion: nil)
    }
    controller.present(alertController, in: .window(.root))
}

/// Opens the action of an on-chain offer card: the owner reviews an active offer, the buyer withdraws it. Returns false
/// when the card has no action (the offer is settled, finished or being cancelled, or has run out locally).
/// `updateProgress` reports the withdrawal being requested, before its alert opens.
public func openStarGiftOnchainOfferAction(context: AccountContext, messageId: EngineMessage.Id, offer: StarGiftOnchainOffer, getController: @escaping () -> ViewController?, updateProgress: @escaping (Bool) -> Void = { _ in }) -> Bool {
    let finishedFlags: StarGiftOnchainOffer.Flags = [.accepted, .declined, .cancelled, .expired, .settled, .cancelling]
    if !offer.flags.intersection(finishedFlags).isEmpty {
        return false
    }
    let currentTimestamp = Int32(Date().timeIntervalSince1970)
    if offer.expiresAt <= currentTimestamp {
        return false
    }
    // Both withdrawing and accepting sign a wallet transaction (the sale sheet accepts and prepares as it opens).
    requestGiftWalletSigningAccess(context: context, getController: getController, action: {
        if offer.flags.contains(.buyer) {
            presentStarGiftOnchainOfferWithdraw(context: context, messageId: messageId, offer: offer, getController: getController, updateProgress: updateProgress)
        } else {
            presentStarGiftOnchainOfferSale(context: context, messageId: messageId, offer: offer, getController: getController)
        }
    })
    return true
}
