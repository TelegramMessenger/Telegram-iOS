import Foundation
import SwiftSignalKit
import MtProtoKit
internal import TelegramApi

public enum StarGiftOnchainSaleAction: Equatable, Sendable {
    case buy(expectedAmount: Int64)
    case list(amount: Int64)
    case cancel
}

public struct StarGiftOnchainSalePayload: Equatable, Sendable {
    public let nftAddress: String
    public let amount: Int64
    public let payload: Data
    public let gaslessAvailable: Bool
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
        default: self = .generic
        }
    }
}

func _internal_requestStarGiftOnchainSalePayload(account: Account, slug: String, action: StarGiftOnchainSaleAction) -> Signal<StarGiftOnchainSalePayload, StarGiftOnchainSaleError> {
    guard !slug.isEmpty else { return .fail(.itemNotFound) }

    let request: Signal<Api.payments.StarGiftOnchainSalePayload, MTRpcError>
    switch action {
    case let .buy(expectedAmount):
        guard expectedAmount > 0 else { return .fail(.priceInvalid) }
        request = account.network.request(Api.functions.payments.buyStarGiftOnchain(slug: slug, expectedAmount: expectedAmount), automaticFloodWait: false)
    case let .list(amount):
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
            case let .buy(expectedAmount):
                guard data.amount == expectedAmount else { return .fail(.priceChanged) }
            case .list, .cancel:
                guard !payload.isEmpty else { return .fail(.generic) }
            }
            return .single(StarGiftOnchainSalePayload(nftAddress: data.nftAddress, amount: data.amount, payload: payload, gaslessAvailable: (data.flags & 1) != 0))
        }
    }
}
