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

        fileprivate init(_ apiMessage: Api.payments.StarGiftOnchainOfferTxMessage) {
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
