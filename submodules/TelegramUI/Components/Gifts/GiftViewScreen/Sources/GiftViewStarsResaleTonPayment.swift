import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PresentationDataUtils
import TelegramStringFormatting
import WalletContext
import GiftSetupScreen

/// Whether a Stars resale listing can be paid with Grams from the user's wallet (`stars_resale_ton_topup_enabled`):
/// a listing priced in Stars that is not an on-chain lot, bought for oneself or another user (not a channel), by a
/// user whose wallet is set up.
func canPayStarsResaleWithWalletGrams(context: AccountContext, gift: StarGift.UniqueGift, recipientPeerId: EnginePeer.Id) -> Bool {
    guard let data = context.currentAppConfiguration.with({ $0 }).data, let enabled = data["stars_resale_ton_topup_enabled"] as? Bool, enabled else {
        return false
    }
    guard !gift.flags.contains(.isOnchainSale), !gift.flags.contains(.isFixedSale), !gift.resellForTonOnly else {
        return false
    }
    guard gift.resellAmounts?.contains(where: { $0.currency == .stars && $0.amount.value > 0 }) == true else {
        return false
    }
    guard recipientPeerId.namespace == Namespaces.Peer.CloudUser else {
        return false
    }
    guard let walletContext = context.walletContext, case .wallet = walletContext.stateValue.phase else {
        return false
    }
    return true
}

/// The Gram earnings available to withdraw, in nanotons, once they load: what can make up for a wallet that is short,
/// as for an on-chain lot. nil when they did not load within 10 s.
private func availableGramEarnings(context: AccountContext) -> Signal<Int64?, NoError> {
    let earningsContext = context.engine.payments.peerStarsRevenueContext(peerId: context.account.peerId, ton: true)
    return earningsContext.state
    |> map { state -> Int64? in
        // Keeps the earnings context, which loads the earnings, alive until they are here.
        let _ = earningsContext
        guard let stats = state.stats else {
            return nil
        }
        let available = stats.balances.availableBalance
        return available.currency == .ton ? max(0, available.amount.value) : 0
    }
    |> filter { $0 != nil }
    |> take(1)
    |> timeout(10.0, queue: Queue.mainQueue(), alternate: .single(nil))
}

/// What paying a Stars resale listing from the wallet costs now, in nanotons: `payments.buyStarGiftOnchain` without
/// `expected_amount`. nil while it loads, 0 when the server gave no quote.
func starsResaleWalletGramsQuote(context: AccountContext, uniqueGift: StarGift.UniqueGift, recipientPeerId: EnginePeer.Id, message: GiftMessageScreen.Result) -> Signal<Int64?, NoError> {
    let peerId: EnginePeer.Id? = recipientPeerId == context.account.peerId ? nil : recipientPeerId
    return .single(nil)
    |> then(
        context.engine.payments.requestStarGiftOnchainSalePayload(slug: uniqueGift.slug, action: .buyStarsListing(expectedAmount: 0, peerId: peerId, hideName: message.hideName, text: message.text, entities: message.entities))
        |> map { payload -> Int64? in
            if case let .telemint(payload) = payload {
                return payload.amount
            }
            return 0
        }
        |> `catch` { _ -> Signal<Int64?, NoError> in
            return .single(0)
        }
    )
}

/// Pays a Stars resale listing with Grams from the wallet. With `confirmedAmount` (the quote the user accepted on the
/// purchase confirmation) the payment goes ahead at once; without it, asks the server how many Grams the listing costs
/// now (`payments.buyStarGiftOnchain` without `expected_amount`) and offers to pay them, or to buy Stars (`buyStars`,
/// when there not being enough Stars is what led here). Paying sends one transaction of exactly the quoted amount with the server's payload; the server then
/// credits the Stars and buys the gift with them. The outcome comes later through the usual updates (the gift's service
/// message, or the Stars left on the balance when the listing is gone), so `completion` runs once the transaction is
/// sent.
func offerStarsResaleWalletGramsPayment(
    context: AccountContext,
    uniqueGift: StarGift.UniqueGift,
    starsPrice: Int64,
    recipientPeerId: EnginePeer.Id,
    message: GiftMessageScreen.Result,
    confirmedAmount: Int64? = nil,
    getController: @escaping () -> ViewController?,
    updateProgress: @escaping (Bool) -> Void,
    buyStars: (() -> Void)?,
    completion: @escaping () -> Void
) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let strings = presentationData.strings
    let peerId: EnginePeer.Id? = recipientPeerId == context.account.peerId ? nil : recipientPeerId

    let action: (Int64) -> StarGiftOnchainSaleAction = { expectedAmount in
        return .buyStarsListing(expectedAmount: expectedAmount, peerId: peerId, hideName: message.hideName, text: message.text, entities: message.entities)
    }
    let presentError: (StarGiftOnchainSaleError) -> Void = { error in
        guard let controller = getController() else {
            return
        }
        HapticFeedback().error()
        if case .disallowedStarGift = error {
            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: recipientPeerId))
            |> deliverOnMainQueue).start(next: { peer in
                guard let controller = getController() else {
                    return
                }
                controller.present(textAlertController(context: context, title: nil, text: strings.Gift_Send_ErrorDisallowed(peer?.compactDisplayTitle ?? "").string, actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})], parseMarkdown: true), in: .window(.root))
            })
            return
        }
        presentGiftOnchainSaleError(context: context, error: .server(error), controller: controller)
    }

    let giftTitle = "\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: presentationData.dateTimeFormat))"

    let pay: (Int64) -> Void = { amount in
        requestGiftWalletSigningAccess(context: context, getController: getController, action: {
            payStarsResaleWithWalletGrams(context: context, uniqueGift: uniqueGift, amount: amount, action: action(amount), getController: getController, updateProgress: updateProgress, presentError: presentError, requote: {
                offerStarsResaleWalletGramsPayment(context: context, uniqueGift: uniqueGift, starsPrice: starsPrice, recipientPeerId: recipientPeerId, message: message, getController: getController, updateProgress: updateProgress, buyStars: buyStars, completion: completion)
            }, completion: completion)
        })
    }
    if let confirmedAmount, confirmedAmount > 0 {
        pay(confirmedAmount)
        return
    }

    updateProgress(true)
    let _ = (context.engine.payments.requestStarGiftOnchainSalePayload(slug: uniqueGift.slug, action: action(0))
    |> mapToSignal { quote -> Signal<(StarGiftOnchainSalePayload, Bool), StarGiftOnchainSaleError> in
        // Whether the wallet, with the Gram earnings it can be topped up from, covers the quote.
        guard case let .telemint(telemint) = quote, let balance = context.walletContext?.stateValue.balance.currentValue, balance < telemint.amount else {
            return .single((quote, true))
        }
        return availableGramEarnings(context: context)
        |> map { earnings -> (StarGiftOnchainSalePayload, Bool) in
            return (quote, balance + (earnings ?? 0) >= telemint.amount)
        }
        |> castError(StarGiftOnchainSaleError.self)
    }
    |> deliverOnMainQueue).start(next: { quote, isCovered in
        updateProgress(false)
        guard case let .telemint(quote) = quote, let controller = getController() else {
            return
        }
        let amount = quote.amount
        if let buyStars, !isCovered {
            // Not enough Stars and not enough Grams in the wallet and the earnings either: Stars are the only way,
            // as without the wallet.
            buyStars()
            return
        }
        let gramsText = formatTonAmountText(amount, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil, formatString: strings.Currency_Grams)

        var actions: [TextAlertAction] = []
        actions.append(TextAlertAction(type: .defaultAction, title: formatTonAmountText(amount, dateTimeFormat: presentationData.dateTimeFormat, maxDecimalPositions: nil, formatString: strings.Gift_StarsResaleTon_Pay), action: {
            pay(amount)
        }))
        if let buyStars {
            actions.append(TextAlertAction(type: .genericAction, title: strings.Gift_StarsResaleTon_BuyStars, action: {
                buyStars()
            }))
        }
        actions.append(TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}))
        controller.present(textAlertController(
            context: context,
            title: buyStars != nil ? strings.Gift_StarsResaleTon_Title : strings.Gift_Buy_Confirm_Title,
            text: strings.Gift_StarsResaleTon_Text(gramsText, giftTitle, strings.Gift_Buy_Confirm_Text_Stars(Int32(clamping: starsPrice))).string,
            actions: actions,
            actionLayout: .vertical,
            parseMarkdown: true
        ), in: .window(.root))
    }, error: { error in
        updateProgress(false)
        switch error {
        case .saleDisabled, .walletUnavailable, .walletCreating:
            if let buyStars {
                // Not available for this user right now: Stars are the only way.
                buyStars()
            } else {
                presentError(error)
            }
        default:
            presentError(error)
        }
    })
}

/// Confirms the quote with the server (`expected_amount`) and sends its transaction from the wallet: one message of
/// exactly `amount` to the top-up address with the server's payload as its body. A changed quote asks again
/// (`requote`) with the new amount.
private func payStarsResaleWithWalletGrams(
    context: AccountContext,
    uniqueGift: StarGift.UniqueGift,
    amount: Int64,
    action: StarGiftOnchainSaleAction,
    getController: @escaping () -> ViewController?,
    updateProgress: @escaping (Bool) -> Void,
    presentError: @escaping (StarGiftOnchainSaleError) -> Void,
    requote: @escaping () -> Void,
    completion: @escaping () -> Void
) {
    guard let walletContext = context.walletContext else {
        presentError(.walletUnavailable)
        return
    }
    if let balance = walletContext.stateValue.balance.currentValue, balance < amount {
        // The wallet alone is short: the Gram earnings available to withdraw can make up the difference, moved to the
        // wallet first as for an on-chain lot.
        updateProgress(true)
        let _ = (availableGramEarnings(context: context)
        |> deliverOnMainQueue).start(next: { earnings in
            updateProgress(false)
            if let earnings, earnings > 0, balance + earnings >= amount {
                useGramEarningsForOnchainPurchase(context: context, walletContext: walletContext, amount: earnings, price: amount, getController: getController, updateProgress: updateProgress, completion: {
                    updateProgress(false)
                    payStarsResaleWithWalletGrams(context: context, uniqueGift: uniqueGift, amount: amount, action: action, getController: getController, updateProgress: updateProgress, presentError: presentError, requote: requote, completion: completion)
                })
            } else if let controller = getController() {
                presentGiftOnchainSaleError(context: context, error: .wallet(.insufficientBalance(required: amount)), controller: controller)
            }
        })
        return
    }
    updateProgress(true)
    let _ = (context.engine.payments.requestStarGiftOnchainSalePayload(slug: uniqueGift.slug, action: action)
    |> mapError { GiftOnchainSaleFlowError.server($0) }
    |> mapToSignal { payload -> Signal<WalletContext.PendingTransfer, GiftOnchainSaleFlowError> in
        guard case let .telemint(payload) = payload, payload.amount == amount else {
            return .fail(.server(.priceChanged))
        }
        // Partial, split or repeated payments are never credited: exactly one message of exactly the quoted amount,
        // never in the gasless form (whose relayer takes its fee out of the transfer).
        return walletContext.whenIdle {
            return walletContext.prepareGiftOnchainSaleTransfer(
                collectible: nil,
                address: payload.nftAddress,
                payload: payload.payload,
                amount: payload.amount,
                allowsGasless: false
            )
        }
        |> mapToSignal { prepared in
            return walletContext.submitTransfer(prepared)
        }
        |> mapError { GiftOnchainSaleFlowError.wallet($0) }
    }
    |> take(1)
    |> deliverOnMainQueue).start(next: { _ in
        updateProgress(false)
        // The caller announces the purchase, as for one paid with Stars.
        completion()
    }, error: { error in
        updateProgress(false)
        switch error {
        case .server(.priceChanged):
            // The rate moved: show the new amount and ask again.
            requote()
        case let .server(serverError):
            presentError(serverError)
        default:
            HapticFeedback().error()
            if let controller = getController() {
                presentGiftOnchainSaleError(context: context, error: error, controller: controller)
            }
        }
    })
}
