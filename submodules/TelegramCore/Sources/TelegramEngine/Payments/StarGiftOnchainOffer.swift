import Foundation
import SwiftSignalKit
import Postbox
internal import TelegramApi

public struct StarGiftOnchainOfferTransaction: Equatable, Sendable {
    public struct Message: Equatable, Sendable {
        public struct InitState: Equatable, Sendable {
            public let code: Data
            public let data: Data
        }

        public let destination: String
        public let value: Int64
        public let mode: Int32
        public let body: Data
        public let initState: InitState?

        init(_ apiMessage: Api.payments.StarGiftOnchainOfferTxMessage) {
            switch apiMessage {
            case let .starGiftOnchainOfferTxMessage(message):
                self.destination = message.destination
                self.value = message.value
                self.mode = message.mode
                self.body = message.body.makeData()
                self.initState = message.initState.map { state in
                    switch state {
                    case let .starGiftOnchainOfferTxInitState(state):
                        return InitState(code: state.code.makeData(), data: state.data.makeData())
                    }
                }
            }
        }
    }

    public let offerId: Int64
    public let offerAddress: String
    public let expiresAt: Int32
    public let message: Message
    public let gaslessMessage: Message?
    public let rentBudget: Int64?
    public let executionAllowance: Int64?
    public let forwardAmount: Int64?
    public let fine: Int64?

    init(apiTransaction: Api.payments.StarGiftOnchainOfferTx, includeGaslessMessage: Bool = false) {
        switch apiTransaction {
        case let .starGiftOnchainOfferTx(transaction):
            self.offerId = transaction.offerId
            self.offerAddress = transaction.offerAddress
            self.expiresAt = transaction.expiresAt
            self.rentBudget = transaction.rentBudget
            self.executionAllowance = transaction.executionAllowance
            self.forwardAmount = transaction.forwardAmount
            self.fine = transaction.fine

            self.message = Message(transaction.message)
            self.gaslessMessage = includeGaslessMessage ? transaction.gaslessMessage.map(Message.init) : nil
        }
    }
}

func _internal_sendStarGiftOnchainOffer(account: Account, slug: String, amount: Int64, duration: Int32, randomId: Int64) -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError> {
    return account.network.request(Api.functions.payments.sendStarGiftOnchainOffer(slug: slug, amount: amount, duration: duration, randomId: randomId), automaticFloodWait: false)
    |> map { StarGiftOnchainOfferTransaction(apiTransaction: $0) }
    |> mapError(tonApiRequestError)
}

func _internal_acceptStarGiftOnchainOffer(account: Account, offerMessageId: Int32) -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError> {
    return account.network.request(Api.functions.payments.acceptStarGiftOnchainOffer(offerMsgId: offerMessageId), automaticFloodWait: false)
    |> map { StarGiftOnchainOfferTransaction(apiTransaction: $0, includeGaslessMessage: true) }
    |> mapError(tonApiRequestError)
}

func _internal_declineStarGiftOnchainOffer(account: Account, offerMessageId: Int32) -> Signal<Never, TonApiRequestError> {
    return account.network.request(Api.functions.payments.declineStarGiftOnchainOffer(offerMsgId: offerMessageId), automaticFloodWait: false)
    |> mapError(tonApiRequestError)
    |> mapToSignal { updates -> Signal<Never, TonApiRequestError> in
        account.stateManager.addUpdates(updates)
        return .complete()
    }
}

func _internal_cancelStarGiftOnchainOffer(account: Account, offerMessageId: Int32) -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError> {
    return account.network.request(Api.functions.payments.cancelStarGiftOnchainOffer(offerMsgId: offerMessageId), automaticFloodWait: false)
    |> map { StarGiftOnchainOfferTransaction(apiTransaction: $0) }
    |> mapError(tonApiRequestError)
}

/// Marks an on-chain offer card with the outcome the user just brought about (accepted, declined, withdrawn), so the
/// message shows it at once; the server's own edit of the message replaces it once the chain confirms.
func _internal_markStarGiftOnchainOfferLocally(account: Account, messageId: EngineMessage.Id, offerId: Int64?, flags: StarGiftOnchainOffer.Flags) -> Signal<Never, NoError> {
    let inactive: StarGiftOnchainOffer.Flags = [.accepted, .declined, .cancelled, .expired, .settled, .cancelling, .accepting]
    return account.postbox.transaction { transaction -> Void in
        transaction.updateMessage(messageId, update: { currentMessage in
            var media = currentMessage.media
            guard let index = media.firstIndex(where: { media in
                guard let action = media as? TelegramMediaAction, case .starGiftOnchainOffer = action.action else {
                    return false
                }
                return true
            }), let action = media[index] as? TelegramMediaAction, case let .starGiftOnchainOffer(offer) = action.action,
               offerId == nil || offer.offerId == offerId,
               offer.flags.intersection(inactive).isEmpty,
               !offer.flags.isSuperset(of: flags) else {
                return .skip
            }
            media[index] = TelegramMediaAction(action: .starGiftOnchainOffer(StarGiftOnchainOffer(
                flags: offer.flags.union(flags),
                offerId: offer.offerId,
                gift: offer.gift,
                amount: offer.amount,
                feeBps: offer.feeBps,
                expiresAt: offer.expiresAt,
                offerAddress: offer.offerAddress,
                buyerRefund: offer.buyerRefund,
                fine: offer.fine
            )))
            var storeForwardInfo: StoreMessageForwardInfo?
            if let forwardInfo = currentMessage.forwardInfo {
                storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
            }
            return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: currentMessage.attributes, media: media))
        })
    }
    |> ignoreValues
}
