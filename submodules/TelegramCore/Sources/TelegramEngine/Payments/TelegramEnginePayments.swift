import Foundation
import SwiftSignalKit
import Postbox

public extension TelegramEngine {
    final class Payments {
        private let account: Account
        
        init(account: Account) {
            self.account = account
        }
        
        public func getBankCardInfo(cardNumber: String) -> Signal<BankCardInfo?, NoError> {
            return _internal_getBankCardInfo(account: self.account, cardNumber: cardNumber)
        }

        public func currencyRates() -> Signal<[CurrencyRate]?, NoError> {
            return _internal_currencyRates(account: self.account)
        }

        public func getOnrampProviders(cryptoCurrency: String? = nil) -> Signal<[OnrampProviderInfo], OnrampError> {
            return _internal_getOnrampProviders(account: self.account, cryptoCurrency: cryptoCurrency)
        }

        public func getOnrampBaseCurrencies(provider: String, cryptoCurrency: String) -> Signal<[String], OnrampError> {
            return _internal_getOnrampBaseCurrencies(account: self.account, provider: provider, cryptoCurrency: cryptoCurrency)
        }

        public func getOnrampAvailability(provider: String, cryptoCurrency: String, baseCurrency: String? = nil) -> Signal<OnrampAvailability, OnrampError> {
            return _internal_getOnrampAvailability(account: self.account, provider: provider, cryptoCurrency: cryptoCurrency, baseCurrency: baseCurrency)
        }

        public func getOnrampLimits(provider: String, cryptoCurrency: String, baseCurrency: String, paymentMethod: String? = nil) -> Signal<OnrampLimits, OnrampError> {
            return _internal_getOnrampLimits(account: self.account, provider: provider, cryptoCurrency: cryptoCurrency, baseCurrency: baseCurrency, paymentMethod: paymentMethod)
        }

        public func getOnrampQuote(provider: String, cryptoCurrency: String, baseCurrency: String, amount: OnrampQuoteAmount, paymentMethod: String? = nil) -> Signal<OnrampQuote, OnrampError> {
            return _internal_getOnrampQuote(account: self.account, provider: provider, cryptoCurrency: cryptoCurrency, baseCurrency: baseCurrency, amount: amount, paymentMethod: paymentMethod)
        }

        public func createOnrampSession(
            provider: String,
            cryptoCurrency: String,
            address: String,
            paymentMethod: String? = nil,
            baseCurrency: String? = nil,
            baseAmount: String? = nil,
            memo: String? = nil,
            theme: String? = nil,
            successReturnUrl: String? = nil,
            failReturnUrl: String? = nil
        ) -> Signal<OnrampSession, OnrampError> {
            return _internal_createOnrampSession(
                account: self.account,
                provider: provider,
                cryptoCurrency: cryptoCurrency,
                address: address,
                paymentMethod: paymentMethod,
                baseCurrency: baseCurrency,
                baseAmount: baseAmount,
                memo: memo,
                theme: theme,
                successReturnUrl: successReturnUrl,
                failReturnUrl: failReturnUrl
            )
        }
        
        public func fetchBotPaymentInvoice(source: BotPaymentInvoiceSource) -> Signal<TelegramMediaInvoice, BotPaymentFormRequestError> {
            return _internal_fetchBotPaymentInvoice(postbox: self.account.postbox, network: self.account.network, source: source)
        }
        
        public func fetchBotPaymentForm(source: BotPaymentInvoiceSource, themeParams: [String: Any]?) -> Signal<BotPaymentForm, BotPaymentFormRequestError> {
            let account = self.account
            return _internal_fetchBotPaymentForm(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, source: source, themeParams: themeParams)
            |> `catch` { error -> Signal<BotPaymentForm, BotPaymentFormRequestError> in
                if case .alreadyPaid = error, case let .story(peerId, id) = source {
                    account.storyPurchaseContext.purchased(StoryId(peerId: peerId, id: id))
                }
                return .fail(error)
            }
        }
        
        public func validateBotPaymentForm(saveInfo: Bool, source: BotPaymentInvoiceSource, formInfo: BotPaymentRequestedInfo) -> Signal<BotPaymentValidatedFormInfo, ValidateBotPaymentFormError> {
            return _internal_validateBotPaymentForm(account: self.account, saveInfo: saveInfo, source: source, formInfo: formInfo)
        }
        
        public func sendBotPaymentForm(source: BotPaymentInvoiceSource, formId: Int64, validatedInfoId: String?, shippingOptionId: String?, tipAmount: Int64?, credentials: BotPaymentCredentials) -> Signal<SendBotPaymentResult, SendBotPaymentFormError> {
            return _internal_sendBotPaymentForm(account: self.account, formId: formId, source: source, validatedInfoId: validatedInfoId, shippingOptionId: shippingOptionId, tipAmount: tipAmount, credentials: credentials)
        }
        
        public func requestBotPaymentReceipt(messageId: MessageId) -> Signal<BotPaymentReceipt, RequestBotPaymentReceiptError> {
            return _internal_requestBotPaymentReceipt(account: self.account, messageId: messageId)
        }
        
        public func clearBotPaymentInfo(info: BotPaymentInfo) -> Signal<Void, NoError> {
            return _internal_clearBotPaymentInfo(network: self.account.network, info: info)
        }
        
        public func sendAppStoreReceipt(receipt: Data, purpose: AppStoreTransactionPurpose) -> Signal<Never, AssignAppStoreTransactionError> {
            return _internal_sendAppStoreReceipt(postbox: self.account.postbox, network: self.account.network, stateManager: self.account.stateManager, receipt: receipt, purpose: purpose)
        }
        
        public func canPurchasePremium(purpose: AppStoreTransactionPurpose) -> Signal<Bool, NoError> {
            return _internal_canPurchasePremium(postbox: self.account.postbox, network: self.account.network, purpose: purpose)
        }
        
        public func checkPremiumGiftCode(slug: String) -> Signal<PremiumGiftCodeInfo?, NoError> {
            return _internal_checkPremiumGiftCode(account: self.account, slug: slug)
        }
        
        public func applyPremiumGiftCode(slug: String) -> Signal<Never, ApplyPremiumGiftCodeError> {
            return _internal_applyPremiumGiftCode(account: self.account, slug: slug)
        }
        
        public func premiumGiftCodeOptions(peerId: EnginePeer.Id?, onlyCached: Bool = false) -> Signal<[PremiumGiftCodeOption], NoError> {
            return _internal_premiumGiftCodeOptions(account: self.account, peerId: peerId, onlyCached: onlyCached)
        }
        
        public func premiumGiveawayInfo(peerId: EnginePeer.Id, messageId: EngineMessage.Id) -> Signal<PremiumGiveawayInfo?, NoError> {
            return _internal_getPremiumGiveawayInfo(account: self.account, peerId: peerId, messageId: messageId)
        }
        
        public func launchPrepaidGiveaway(peerId: EnginePeer.Id, id: Int64, purpose: LaunchGiveawayPurpose, additionalPeerIds: [EnginePeer.Id], countries: [String], onlyNewSubscribers: Bool, showWinners: Bool, prizeDescription: String?, randomId: Int64, untilDate: Int32) -> Signal<Never, LaunchPrepaidGiveawayError> {
            return _internal_launchPrepaidGiveaway(account: self.account, peerId: peerId, purpose: purpose, id: id, additionalPeerIds: additionalPeerIds, countries: countries, onlyNewSubscribers: onlyNewSubscribers, showWinners: showWinners, prizeDescription: prizeDescription, randomId: randomId, untilDate: untilDate)
        }
        
        public func starsTopUpOptions() -> Signal<[StarsTopUpOption], NoError> {
            return _internal_starsTopUpOptions(account: self.account)
        }
        
        public func starsGiftOptions(peerId: EnginePeer.Id?) -> Signal<[StarsGiftOption], NoError> {
            return _internal_starsGiftOptions(account: self.account, peerId: peerId)
        }
        
        public func starsGiveawayOptions() -> Signal<[StarsGiveawayOption], NoError> {
            return _internal_starsGiveawayOptions(account: self.account)
        }
        
        public func peerStarsContext() -> StarsContext {
            return StarsContext(account: self.account, ton: false)
        }
        
        public func peerTonContext() -> StarsContext {
            return StarsContext(account: self.account, ton: true)
        }
        
        public func withdrawTonRevenueToWallet(password: String, amount: Int64? = nil) -> Signal<Void, WithdrawTonRevenueToWalletError> {
            return _internal_withdrawTonRevenueToWallet(account: self.account, password: password, amount: amount)
        }

        public func peerStarsRevenueContext(peerId: EnginePeer.Id, ton: Bool) -> StarsRevenueStatsContext {
            return StarsRevenueStatsContext(account: self.account, peerId: peerId, ton: ton)
        }
        
        public func peerStarsTransactionsContext(subject: StarsTransactionsContext.Subject, mode: StarsTransactionsContext.Mode) -> StarsTransactionsContext {
            return StarsTransactionsContext(account: self.account, subject: subject, mode: mode)
        }
        
        public func peerStarsSubscriptionsContext(starsContext: StarsContext?, missingBalance: Bool = false) -> StarsSubscriptionsContext {
            return StarsSubscriptionsContext(account: self.account, starsContext: starsContext, missingBalance: missingBalance)
        }
        
        public func sendStarsPaymentForm(formId: Int64, source: BotPaymentInvoiceSource) -> Signal<SendBotPaymentResult, SendBotPaymentFormError> {
            return _internal_sendStarsPaymentForm(account: self.account, formId: formId, source: source)
        }
        
        public func fulfillStarsSubscription(peerId: EnginePeer.Id, subscriptionId: String) -> Signal<Never, FulfillStarsSubsciptionError> {
            return _internal_fulfillStarsSubscription(account: self.account, peerId: peerId, subscriptionId: subscriptionId)
        }
        
        public func cachedStarGifts() -> Signal<[StarGift]?, NoError> {
            return _internal_cachedStarGifts(postbox: self.account.postbox)
            |> map { starGiftsList in
                return starGiftsList?.items
            }
        }
        
        public func keepStarGiftsUpdated() -> Signal<Never, NoError> {
            return _internal_keepCachedStarGiftsUpdated(postbox: self.account.postbox, network: self.account.network, accountPeerId: self.account.peerId)
        }
        
        public func convertStarGift(reference: StarGiftReference) -> Signal<Never, NoError> {
            return _internal_convertStarGift(account: self.account, reference: reference)
        }
        
        public func deleteStarGift(reference: StarGiftReference) -> Signal<Never, NoError> {
            return _internal_deleteStarGift(account: self.account, reference: reference)
        }
        
        public func updateStarGiftAddedToProfile(reference: StarGiftReference, added: Bool) -> Signal<Never, NoError> {
            return _internal_updateStarGiftAddedToProfile(account: self.account, reference: reference, added: added)
        }
        
        public func acceptOnchainStarGift(messageId: MessageId) -> Signal<Bool, NoError> {
            return _internal_acceptOnchainStarGift(account: self.account, messageId: messageId)
        }

        public func dropStarGiftOriginalDetails(reference: StarGiftReference) -> Signal<Never, DropStarGiftOriginalDetailsError> {
            return _internal_dropStarGiftOriginalDetails(account: self.account, reference: reference)
        }
        
        public func transferStarGift(prepaid: Bool, reference: StarGiftReference, peerId: EnginePeer.Id) -> Signal<Never, TransferStarGiftError> {
            return _internal_transferStarGift(account: self.account, prepaid: prepaid, reference: reference, peerId: peerId)
        }
        
        public func withdrawStarGift(reference: StarGiftReference, keepOnProfile: Bool, password: String?) -> Signal<Never, WithdrawStarGiftError> {
            return _internal_withdrawStarGift(account: self.account, reference: reference, keepOnProfile: keepOnProfile, password: password)
        }

        public func depositStarGift(peerId: EnginePeer.Id, slug: String, hideSender: Bool) -> Signal<StarGiftDepositPayload, DepositStarGiftError> {
            return _internal_depositStarGift(account: self.account, peerId: peerId, slug: slug, hideSender: hideSender)
        }

        public func displayStarGift(peerId: EnginePeer.Id?, slug: String) -> Signal<Never, DisplayStarGiftError> {
            return _internal_displayStarGift(account: self.account, peerId: peerId, slug: slug)
        }

        public func buyStarGift(slug: String, peerId: EnginePeer.Id, price: CurrencyAmount?, hideName: Bool = true, text: String? = nil, entities: [MessageTextEntity]? = nil) -> Signal<Never, BuyStarGiftError> {
            return _internal_buyStarGift(account: self.account, slug: slug, peerId: peerId, price: price, hideName: hideName, text: text, entities: entities)
        }
        
        public func upgradeStarGift(formId: Int64?, reference: StarGiftReference, keepOriginalInfo: Bool) -> Signal<ProfileGiftsContext.State.StarGift, UpgradeStarGiftError> {
            return _internal_upgradeStarGift(account: self.account, formId: formId, reference: reference, keepOriginalInfo: keepOriginalInfo)
        }
        
        public func starGiftUpgradePreview(giftId: Int64) -> Signal<StarGiftUpgradePreview?, NoError> {
            return _internal_starGiftUpgradePreview(account: self.account, giftId: giftId)
        }
        
        public func checkCanSendStarGift(giftId: Int64) -> Signal<CanSendGiftResult, NoError> {
            return _internal_checkCanSendStarGift(account: self.account, giftId: giftId)
        }
        
        /// The gifts under the market's filters that are not on sale, a page at a time.
        public func getUnlistedStarGifts(giftIds: [Int64], attributes: [ResaleGiftsContext.Attribute], offerable: Bool, offset: String, limit: Int32) -> Signal<UnlistedStarGiftsPage?, NoError> {
            return _internal_getUnlistedStarGifts(account: self.account, giftIds: giftIds, attributes: attributes, offerable: offerable, offset: offset, limit: limit)
        }

        public func getUniqueStarGift(slug: String) -> Signal<StarGift.UniqueGift, GetUniqueStarGiftError> {
            return _internal_getUniqueStarGift(account: self.account, slug: slug)
        }
        
        public func requestStarGiftOnchainSalePayload(slug: String, action: StarGiftOnchainSaleAction) -> Signal<StarGiftOnchainSalePayload, StarGiftOnchainSaleError> {
            return _internal_requestStarGiftOnchainSalePayload(account: self.account, slug: slug, action: action)
        }

        public func sendStarGiftOnchainOffer(slug: String, amount: Int64, duration: Int32, randomId: Int64) -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError> {
            return _internal_sendStarGiftOnchainOffer(account: self.account, slug: slug, amount: amount, duration: duration, randomId: randomId)
        }

        public func acceptStarGiftOnchainOffer(offerMessageId: Int32) -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError> {
            return _internal_acceptStarGiftOnchainOffer(account: self.account, offerMessageId: offerMessageId)
        }

        public func declineStarGiftOnchainOffer(offerMessageId: Int32) -> Signal<Never, TonApiRequestError> {
            return _internal_declineStarGiftOnchainOffer(account: self.account, offerMessageId: offerMessageId)
        }

        public func cancelStarGiftOnchainOffer(offerMessageId: Int32) -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError> {
            return _internal_cancelStarGiftOnchainOffer(account: self.account, offerMessageId: offerMessageId)
        }

        public func markStarGiftOnchainOfferLocally(messageId: EngineMessage.Id, offerId: Int64? = nil, flags: StarGiftOnchainOffer.Flags) -> Signal<Never, NoError> {
            return _internal_markStarGiftOnchainOfferLocally(account: self.account, messageId: messageId, offerId: offerId, flags: flags)
        }

        public func cachedUniqueStarGift(slug: String) -> Signal<StarGift.UniqueGift?, NoError> {
            return _internal_cachedUniqueStarGift(account: self.account, slug: slug)
        }
        
        public func getUniqueStarGiftValueInfo(slug: String) -> Signal<StarGift.UniqueGift.ValueInfo?, NoError> {
            return _internal_getUniqueStarGiftValueInfo(account: self.account, slug: slug)
        }
                
        public func checkStarGiftWithdrawalAvailability(reference: StarGiftReference) -> Signal<Never, RequestStarGiftWithdrawalError> {
            return _internal_checkStarGiftWithdrawalAvailability(account: self.account, reference: reference)
        }
        
        public func requestStarGiftWithdrawalUrl(reference: StarGiftReference, password: String?) -> Signal<String, RequestStarGiftWithdrawalError> {
            return _internal_requestStarGiftWithdrawalUrl(account: account, reference: reference, password: password)
        }
        
        public func toggleStarGiftsNotifications(peerId: EnginePeer.Id, enabled: Bool) -> Signal<Never, NoError> {
            return _internal_toggleStarGiftsNotifications(account: self.account, peerId: peerId, enabled: enabled)
        }
        
        public func updateStarGiftResalePrice(reference: StarGiftReference, price: CurrencyAmount?) -> Signal<Never, UpdateStarGiftPriceError> {
            return _internal_updateStarGiftResalePrice(account: self.account, reference: reference, price: price)
        }
        
        public func getGiftAuctionAcquiredGifts(giftId: Int64) -> Signal<[GiftAuctionAcquiredGift], NoError> {
            return _internal_getGiftAuctionAcquiredGifts(account: self.account, giftId: giftId)
        }
        
        public func getStarsTransaction(reference: StarsTransactionReference) -> Signal<StarsContext.State.Transaction?, NoError> {
            return _internal_getStarsTransaction(accountPeerId: self.account.peerId, postbox: self.account.postbox, network: self.account.network, transactionReference: reference)
        }
        
        public func resolveStarGiftOffer(messageId: EngineMessage.Id, accept: Bool) -> Signal<Never, ResolveStarGiftOfferError> {
            return _internal_resolveStarGiftOffer(account: self.account, messageId: messageId, accept: accept)
        }
 
        public func sendStarGiftOffer(peerId: EnginePeer.Id, slug: String, amount: CurrencyAmount, duration: Int32, allowPaidStars: Int64?) -> Signal<Never, SendStarGiftOfferError> {
            return _internal_sendStarGiftOffer(account: self.account, peerId: peerId, slug: slug, amount: amount, duration: duration, allowPaidStars: allowPaidStars)
        }
        
        public func getStarGiftUpgradeAttributes(giftId: Int64) -> Signal<[StarGift.UniqueGift.Attribute]?, NoError> {
            return _internal_getStarGiftUpgradeAttributes(account: self.account, giftId: giftId)
        }
    }
}

public extension TelegramEngineUnauthorized {
    final class Payments {
        private let account: UnauthorizedAccount

        init(account: UnauthorizedAccount) {
            self.account = account
        }

        public func canPurchasePremium(purpose: AppStoreTransactionPurpose) -> Signal<Bool, NoError> {
            return _internal_canPurchasePremium(postbox: self.account.postbox, network: self.account.network, purpose: purpose)
        }
        
        public func sendAppStoreReceipt(receipt: Data, purpose: AppStoreTransactionPurpose) -> Signal<Never, AssignAppStoreTransactionError> {
            return _internal_sendAppStoreReceipt(postbox: self.account.postbox, network: self.account.network, stateManager: self.account.stateManager, receipt: receipt, purpose: purpose)
        }
    }
}
