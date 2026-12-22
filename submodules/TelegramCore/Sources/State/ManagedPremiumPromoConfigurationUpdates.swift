import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit

public func updatePremiumPromoConfigurationOnce(account: Account) -> Signal<Void, NoError> {
    return updatePremiumPromoConfigurationOnce(accountPeerId: account.peerId, postbox: account.postbox, network: account.network)
}

/// One refresh of the premium promo (launch sync time, Part 4b): `help.getPremiumPromo`, its users and configuration
/// stored, then the outcome; an error stores nothing.
func synchronizePremiumPromoOnce(accountPeerId: PeerId, postbox: Postbox, network: Network) -> Signal<RefreshOutcome, NoError> {
    return refreshAnswer(network.request(Api.functions.help.getPremiumPromo()))
    |> mapToSignal { answer -> Signal<RefreshOutcome, NoError> in
        switch answer {
        case let .error(error):
            return .single(refreshOutcome(failure: error))
        case let .value(result):
            return postbox.transaction { transaction -> RefreshOutcome in
                if case let .premiumPromo(premiumPromoData) = result {
                    let apiUsers = premiumPromoData.users
                    let parsedPeers = AccumulatedPeers(transaction: transaction, chats: [], users: apiUsers)
                    updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)
                }
                
                updatePremiumPromoConfiguration(transaction: transaction, { configuration -> PremiumPromoConfiguration in
                    return PremiumPromoConfiguration(apiPremiumPromo: result)
                })
                supportRefreshPremiumFromStatus(transaction: transaction, accountPeerId: accountPeerId)
                return .answered(nextMillis: nil)
            }
        }
    }
}

func updatePremiumPromoConfigurationOnce(accountPeerId: PeerId, postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    return synchronizePremiumPromoOnce(accountPeerId: accountPeerId, postbox: postbox, network: network)
    |> mapToSignal { outcome -> Signal<Void, NoError> in
        if case .answered = outcome {
            return .single(Void())
        } else {
            return .complete()
        }
    }
}

func managedPremiumPromoConfigurationUpdates(accountPeerId: PeerId, postbox: Postbox, network: Network) -> Signal<Void, NoError> {
    let poll = Signal<Void, NoError> { subscriber in
        return updatePremiumPromoConfigurationOnce(accountPeerId: accountPeerId, postbox: postbox, network: network).start(completed: {
            subscriber.putCompletion()
        })
    }
    return (poll |> then(.complete() |> suspendAwareDelay(10.0 * 60.0 * 60.0, queue: Queue.concurrentDefaultQueue()))) |> restart
}

private func currentPremiumPromoConfiguration(transaction: Transaction) -> PremiumPromoConfiguration {
    if let entry = transaction.getPreferencesEntry(key: PreferencesKeys.premiumPromo)?.get(PremiumPromoConfiguration.self) {
        return entry
    } else {
        return PremiumPromoConfiguration.defaultValue
    }
}

private func updatePremiumPromoConfiguration(transaction: Transaction, _ f: (PremiumPromoConfiguration) -> PremiumPromoConfiguration) {
    let current = currentPremiumPromoConfiguration(transaction: transaction)
    let updated = f(current)
    if updated != current {
        transaction.setPreferencesEntry(key: PreferencesKeys.premiumPromo, value: PreferencesEntry(updated))
    }
}

private extension PremiumPromoConfiguration {
    init(apiPremiumPromo: Api.help.PremiumPromo) {
        switch apiPremiumPromo {
            case let .premiumPromo(premiumPromoData):
                let (statusText, statusEntities, videoSections, videoFiles, options) = (premiumPromoData.statusText, premiumPromoData.statusEntities, premiumPromoData.videoSections, premiumPromoData.videos, premiumPromoData.periodOptions)
                self.status = statusText
                self.statusEntities = messageTextEntitiesFromApiEntities(statusEntities)

                var videos: [String: TelegramMediaFile] = [:]
                for (key, document) in zip(videoSections, videoFiles) {
                    if let file = telegramMediaFileFromApiDocument(document, altDocuments: []) {
                        videos[key] = file
                    }
                }
                self.videos = videos
            
                var productOptions: [PremiumProductOption] = []
                for option in options {
                    if case let .premiumSubscriptionOption(premiumSubscriptionOptionData) = option {
                        let (flags, transaction, months, currency, amount, botUrl, storeProduct) = (premiumSubscriptionOptionData.flags, premiumSubscriptionOptionData.transaction, premiumSubscriptionOptionData.months, premiumSubscriptionOptionData.currency, premiumSubscriptionOptionData.amount, premiumSubscriptionOptionData.botUrl, premiumSubscriptionOptionData.storeProduct)
                        productOptions.append(PremiumProductOption(isCurrent: (flags & (1 << 1)) != 0, months: months, currency: currency, amount: amount, botUrl: botUrl, transactionId: transaction, availableForUpgrade: (flags & (1 << 2)) != 0, storeProductId: storeProduct))
                    }
                }
                self.premiumProductOptions = productOptions
        }
    }
}
