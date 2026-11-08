import Foundation
import SwiftSignalKit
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
    }

    public let offerId: Int64
    public let offerAddress: String
    public let expiresAt: Int32
    public let message: Message
    public let rentBudget: Int64?
    public let executionAllowance: Int64?
    public let forwardAmount: Int64?
    public let fine: Int64?

    init(apiTransaction: Api.payments.StarGiftOnchainOfferTx) {
        switch apiTransaction {
        case let .starGiftOnchainOfferTx(transaction):
            self.offerId = transaction.offerId
            self.offerAddress = transaction.offerAddress
            self.expiresAt = transaction.expiresAt
            self.rentBudget = transaction.rentBudget
            self.executionAllowance = transaction.executionAllowance
            self.forwardAmount = transaction.forwardAmount
            self.fine = transaction.fine

            switch transaction.message {
            case let .starGiftOnchainOfferTxMessage(message):
                let initState = message.initState.map { state -> Message.InitState in
                    switch state {
                    case let .starGiftOnchainOfferTxInitState(state):
                        return Message.InitState(code: state.code.makeData(), data: state.data.makeData())
                    }
                }
                self.message = Message(
                    destination: message.destination,
                    value: message.value,
                    mode: message.mode,
                    body: message.body.makeData(),
                    initState: initState
                )
            }
        }
    }
}

func _internal_sendStarGiftOnchainOffer(account: Account, slug: String, amount: Int64, duration: Int32, randomId: Int64) -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError> {
    return account.network.request(Api.functions.payments.sendStarGiftOnchainOffer(slug: slug, amount: amount, duration: duration, randomId: randomId), automaticFloodWait: false)
    |> map(StarGiftOnchainOfferTransaction.init(apiTransaction:))
    |> mapError(tonApiRequestError)
}

func _internal_acceptStarGiftOnchainOffer(account: Account, offerMessageId: Int32) -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError> {
    return account.network.request(Api.functions.payments.acceptStarGiftOnchainOffer(offerMsgId: offerMessageId), automaticFloodWait: false)
    |> map(StarGiftOnchainOfferTransaction.init(apiTransaction:))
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
    |> map(StarGiftOnchainOfferTransaction.init(apiTransaction:))
    |> mapError(tonApiRequestError)
}
