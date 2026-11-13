import Foundation
import SwiftSignalKit
import MtProtoKit
import Postbox
internal import TelegramApi

public enum StarGiftOnchainSaleAction: Equatable, Sendable {
    case buy(expectedAmount: Int64, recipientPeerId: Int64? = nil)
    case list(amount: Int64)
    case changePrice(amount: Int64)
    case cancel
}

public enum StarGiftOnchainSalePayload: Equatable, Sendable {
    case fragment(nftAddress: String, amount: Int64, payload: Data, gaslessAvailable: Bool)
    case fixedSale(saleAddress: String, messages: [StarGiftOnchainOfferTransaction.Message], gaslessMessages: [StarGiftOnchainOfferTransaction.Message]?)

    public var gaslessAvailable: Bool {
        switch self {
        case let .fragment(_, _, _, gaslessAvailable):
            return gaslessAvailable
        case let .fixedSale(_, _, gaslessMessages):
            return gaslessMessages != nil
        }
    }
}

public enum StarGiftOnchainSaleError: Error, Equatable, Sendable {
    case saleDisabled
    case notForSale
    case priceChanged
    case priceInvalid
    case notMinted
    case saleActive
    case saleInactive
    case notOwner
    case itemNotFound
    case selfPurchase
    case walletUnavailable
    case walletCreating
    case transactionCreationFailed
    case generic

    init(serverError: String) {
        switch serverError {
        case "STARGIFT_ONCHAIN_SALE_DISABLED": self = .saleDisabled
        case "STARGIFT_ONCHAIN_NOT_FOR_SALE": self = .notForSale
        case "STARGIFT_ONCHAIN_PRICE_CHANGED": self = .priceChanged
        case "STARGIFT_ONCHAIN_PRICE_INVALID": self = .priceInvalid
        case "STARGIFT_ONCHAIN_NOT_MINTED": self = .notMinted
        case "STARGIFT_ONCHAIN_SALE_ACTIVE": self = .saleActive
        case "STARGIFT_ONCHAIN_SALE_INACTIVE": self = .saleInactive
        case "STARGIFT_ONCHAIN_NOT_OWNER": self = .notOwner
        case "STARGIFT_ONCHAIN_ITEM_NOT_FOUND": self = .itemNotFound
        case "STARGIFT_ONCHAIN_SELF_PURCHASE": self = .selfPurchase
        case "WALLET_UNAVAILABLE": self = .walletUnavailable
        case "WALLET_CREATING": self = .walletCreating
        case "TRANSACTION_CREATION_FAILED": self = .transactionCreationFailed
        default: self = .generic
        }
    }
}

func _internal_requestStarGiftOnchainSalePayload(account: Account, slug: String, action: StarGiftOnchainSaleAction) -> Signal<StarGiftOnchainSalePayload, StarGiftOnchainSaleError> {
    guard !slug.isEmpty else { return .fail(.itemNotFound) }

    let request: Signal<Api.payments.StarGiftOnchainSalePayload, MTRpcError>
    switch action {
    case let .buy(expectedAmount, peerId):
        guard expectedAmount > 0 else { return .fail(.priceInvalid) }
        if let peerId = peerId.map({ PeerId($0) }), peerId != account.peerId {
            request = account.postbox.transaction { transaction in
                transaction.getPeer(peerId).flatMap(apiInputPeer)
            }
            |> castError(MTRpcError.self)
            |> mapToSignal { peer in
                guard let peer else { return .fail(MTRpcError(errorCode: 400, errorDescription: "PEER_ID_INVALID")) }
                return account.network.request(Api.functions.payments.buyStarGiftOnchain(flags: 1, slug: slug, expectedAmount: expectedAmount, peer: peer), automaticFloodWait: false)
            }
        } else {
            request = account.network.request(Api.functions.payments.buyStarGiftOnchain(flags: 0, slug: slug, expectedAmount: expectedAmount, peer: nil), automaticFloodWait: false)
        }
    case let .list(amount), let .changePrice(amount):
        guard amount > 0 else { return .fail(.priceInvalid) }
        request = account.network.request(Api.functions.payments.updateStarGiftOnchainPrice(slug: slug, amount: amount), automaticFloodWait: false)
    case .cancel:
        request = account.network.request(Api.functions.payments.cancelStarGiftOnchainSale(slug: slug), automaticFloodWait: false)
    }

    return request
    |> mapError { StarGiftOnchainSaleError(serverError: $0.errorDescription) }
    |> mapToSignal { result -> Signal<StarGiftOnchainSalePayload, StarGiftOnchainSaleError> in
        switch result {
        case let .starGiftOnchainSalePayload(data):
            guard data.amount > 0, !data.nftAddress.isEmpty else { return .fail(.generic) }
            let payload = data.payload.makeData()
            switch action {
            case let .buy(expectedAmount, _):
                guard data.amount == expectedAmount else { return .fail(.priceChanged) }
            case .changePrice:
                return .fail(.saleInactive)
            case .list, .cancel:
                guard !payload.isEmpty else { return .fail(.generic) }
            }
            return .single(.fragment(nftAddress: data.nftAddress, amount: data.amount, payload: payload, gaslessAvailable: (data.flags & 1) != 0))
        case let .starGiftOnchainFixedSalePayload(data):
            guard !data.saleAddress.isEmpty, !data.messages.isEmpty else { return .fail(.transactionCreationFailed) }
            let messages = data.messages.map(StarGiftOnchainOfferTransaction.Message.init)
            let gaslessMessages: [StarGiftOnchainOfferTransaction.Message]?
            if case .buy = action {
                gaslessMessages = nil
            } else {
                gaslessMessages = data.gaslessMessages.flatMap { $0.isEmpty ? nil : $0.map(StarGiftOnchainOfferTransaction.Message.init) }
            }
            return .single(.fixedSale(saleAddress: data.saleAddress, messages: messages, gaslessMessages: gaslessMessages))
        }
    }
}
