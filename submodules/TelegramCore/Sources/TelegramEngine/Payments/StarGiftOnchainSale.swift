import Foundation
import SwiftSignalKit
import NetworkPrimitives
import Postbox
internal import TelegramApi

public enum StarGiftOnchainSaleAction: Equatable {
    /// `peerId` is the recipient when the gift is bought for someone else (the "Send a Gift" flow), nil for oneself:
    /// the bought gift goes to that peer's address. `hideName`, `text` and `entities` are the sender's name choice and
    /// the message on the recipient's gift card, as for a gift bought inside Telegram (`inputInvoiceStarGiftResale`).
    case buy(expectedAmount: Int64, peerId: EnginePeer.Id?, hideName: Bool = true, text: String? = nil, entities: [MessageTextEntity]? = nil)
    /// Pays a Stars resale listing (`resell_amount` in Stars, no `onchain_sale`/`fixed_sale`) with on-chain Grams
    /// (`stars_resale_ton_topup_enabled`). The server quotes the Grams for the Stars price at its current rate and
    /// answers with a top-up transaction (a Telemint-shaped payload: `nftAddress` is the top-up address, not the NFT's);
    /// once it lands the Stars are credited and spent on the listing at once. `expectedAmount` 0 asks for the quote
    /// only; any other value is the quote the user confirmed (STARGIFT_ONCHAIN_PRICE_CHANGED when it no longer holds).
    case buyStarsListing(expectedAmount: Int64, peerId: EnginePeer.Id?, hideName: Bool = true, text: String? = nil, entities: [MessageTextEntity]? = nil)
    case list(amount: Int64)
    case changePrice(amount: Int64)
    case cancel
}

/// The transaction of an on-chain sale step. The server picks the protocol, not the client.
public enum StarGiftOnchainSalePayload: Equatable, Sendable {
    /// A legacy Fragment (Telemint) step: one message of `amount` to `nftAddress` with `payload` as its body.
    public struct Telemint: Equatable, Sendable {
        public let nftAddress: String
        public let amount: Int64
        public let payload: Data
        public let gaslessAvailable: Bool
    }

    /// A standalone fixed-sale step: every message is sent, in the server's order, in one signed transfer (listing
    /// usually deploys the sale contract and transfers the NFT to it). `gaslessMessages`, when present, replace
    /// `messages` for gasless delivery; they are not added to them. Each message is used exactly as given.
    public struct FixedSale: Equatable, Sendable {
        public typealias Message = StarGiftOnchainOfferTransaction.Message

        public let saleAddress: String
        public let messages: [Message]
        public let gaslessMessages: [Message]?
    }

    case telemint(Telemint)
    case fixedSale(FixedSale)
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
    case disallowedStarGift
    case paidMessageRequired
    case serverProvided(String)
    case generic

    init(serverError: String, code: Int32) {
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
        case "USER_DISALLOWED_STARGIFTS": self = .disallowedStarGift
        case "STARGIFT_NOT_FOUND", "STARGIFT_RESELL_NOT_ALLOWED": self = .notForSale
        case "ALLOW_PAYMENT_REQUIRED": self = .paidMessageRequired
        case let value where value.hasPrefix("ALLOW_PAYMENT_REQUIRED_"): self = .paidMessageRequired
        default: self = code == 406 ? .serverProvided(serverError) : .generic
        }
    }
}

func _internal_requestStarGiftOnchainSalePayload(account: Account, slug: String, action: StarGiftOnchainSaleAction) -> Signal<StarGiftOnchainSalePayload, StarGiftOnchainSaleError> {
    guard !slug.isEmpty else { return .fail(.itemNotFound) }

    let request: Signal<Api.payments.StarGiftOnchainSalePayload, MTRpcError>
    switch action {
    case let .buy(expectedAmount, peerId, hideName, text, entities), let .buyStarsListing(expectedAmount, peerId, hideName, text, entities):
        if case .buy = action {
            guard expectedAmount > 0 else { return .fail(.priceInvalid) }
        } else {
            guard expectedAmount >= 0 else { return .fail(.priceInvalid) }
        }
        let network = account.network
        request = account.postbox.transaction { transaction -> Api.InputPeer?? in
            guard let peerId else {
                return .some(nil)
            }
            return transaction.getPeer(peerId).flatMap(apiInputPeer).map { .some($0) }
        }
        |> castError(MTRpcError.self)
        |> mapToSignal { inputPeer -> Signal<Api.payments.StarGiftOnchainSalePayload, MTRpcError> in
            guard let inputPeer else {
                return .fail(MTRpcError(errorCode: 400, errorDescription: "PEER_ID_INVALID"))
            }
            var flags: Int32 = 0
            var message: Api.TextWithEntities?
            if inputPeer != nil {
                flags |= 1 << 0
            }
            if let text, !text.isEmpty {
                flags |= 1 << 1
                message = .textWithEntities(.init(text: text, entities: entities.flatMap { apiEntitiesFromMessageTextEntities($0, associatedPeers: SimpleDictionary()) } ?? []))
            }
            if !hideName {
                // `show_name`: without it the server marks the gift `name_hidden`.
                flags |= 1 << 2
            }
            return network.request(Api.functions.payments.buyStarGiftOnchain(flags: flags, slug: slug, expectedAmount: expectedAmount, peer: inputPeer, message: message), automaticFloodWait: false)
        }
    case let .list(amount), let .changePrice(amount):
        guard amount > 0 else { return .fail(.priceInvalid) }
        request = account.network.request(Api.functions.payments.updateStarGiftOnchainPrice(slug: slug, amount: amount), automaticFloodWait: false)
    case .cancel:
        request = account.network.request(Api.functions.payments.cancelStarGiftOnchainSale(slug: slug), automaticFloodWait: false)
    }

    return request
    |> mapError { StarGiftOnchainSaleError(serverError: $0.errorDescription, code: $0.errorCode) }
    |> mapToSignal { result -> Signal<StarGiftOnchainSalePayload, StarGiftOnchainSaleError> in
        switch result {
        case let .starGiftOnchainSalePayload(data):
            guard data.amount > 0, !data.nftAddress.isEmpty else { return .fail(.generic) }
            let payload = data.payload.makeData()
            switch action {
            case let .buy(expectedAmount, _, _, _, _):
                guard data.amount == expectedAmount else { return .fail(.priceChanged) }
            case let .buyStarsListing(expectedAmount, _, _, _, _):
                // The payload carries the payment's identifying comment: a top-up without it is never credited.
                guard !payload.isEmpty else { return .fail(.generic) }
                if expectedAmount != 0 {
                    guard data.amount == expectedAmount else { return .fail(.priceChanged) }
                }
            case .changePrice:
                return .fail(.saleInactive)
            case .list, .cancel:
                guard !payload.isEmpty else { return .fail(.generic) }
            }
            return .single(.telemint(StarGiftOnchainSalePayload.Telemint(nftAddress: data.nftAddress, amount: data.amount, payload: payload, gaslessAvailable: (data.flags & 1) != 0)))
        case let .starGiftOnchainFixedSalePayload(data):
            if case .buyStarsListing = action {
                // A Stars listing is always paid with a single top-up transaction.
                return .fail(.generic)
            }
            // The buyer pays the base price plus the royalty, so the total is not checked against `expectedAmount`:
            // the server re-checks the base price against the chain and answers STARGIFT_ONCHAIN_PRICE_CHANGED.
            let messages = data.messages.map(StarGiftOnchainOfferTransaction.Message.init)
            guard !data.saleAddress.isEmpty, !messages.isEmpty else { return .fail(.generic) }
            var gaslessMessages = data.gaslessMessages.map { $0.map(StarGiftOnchainOfferTransaction.Message.init) }
            if gaslessMessages?.isEmpty == true {
                gaslessMessages = nil
            }
            return .single(.fixedSale(StarGiftOnchainSalePayload.FixedSale(saleAddress: data.saleAddress, messages: messages, gaslessMessages: gaslessMessages)))
        }
    }
}
