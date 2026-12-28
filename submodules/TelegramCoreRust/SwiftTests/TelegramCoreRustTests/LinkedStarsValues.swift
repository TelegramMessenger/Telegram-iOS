#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private typealias Fields = [String: Any]

private func number(_ value: Any?) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func number32(_ value: Any?) -> Int32? {
    (value as? NSNumber)?.int32Value
}

private func recoded<T: Codable>(_ type: T.Type, _ text: String) -> Any {
    do {
        let value = try JSONDecoder().decode(type, from: Data(text.utf8))
        return try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
    } catch {
        return "error"
    }
}

private func encoded<T: Encodable>(_ value: T) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
}

private func messageId(_ value: Any?) -> MessageId? {
    number32(value).map { MessageId(peerId: PeerId(5), namespace: Namespaces.Message.Cloud, id: $0) }
}

private func webFile(_ value: Any?) -> TelegramMediaWebFile? {
    (value as? String).map {
        TelegramMediaWebFile(resource: HttpReferenceMediaResource(url: $0, size: nil), mimeType: "image/png", size: 1, attributes: [])
    }
}

private func starsAmount(_ value: Any?) -> StarsAmount {
    let parts = value as! [NSNumber]
    return StarsAmount(value: parts[0].int64Value, nanos: parts[1].int32Value)
}

private func user(_ id: Int64) -> EnginePeer {
    EnginePeer(TelegramUser(id: PeerId(id), accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
        restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
        profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
}

private func starGift(_ id: Int64) -> StarGift {
    let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1),
        previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "a/b", size: nil, attributes: [], alternativeRepresentations: [])
    return .generic(StarGift.Gift(id: id, title: nil, file: file, price: 1, convertStars: 1, availability: nil, soldOut: nil, flags: [], upgradeStars: nil,
        releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil, auctionGiftsPerRound: nil, auctionStartDate: nil,
        upgradeVariantsCount: nil, background: nil))
}

private func transaction(_ spec: Fields) -> StarsContext.State.Transaction {
    let peer: StarsContext.State.Transaction.Peer
    switch spec["peer"] as! String {
    case "appStore": peer = .appStore
    case "playMarket": peer = .playMarket
    case "fragment": peer = .fragment
    case "premiumBot": peer = .premiumBot
    case "ads": peer = .ads
    case "apiLimitExtension": peer = .apiLimitExtension
    case "unsupported": peer = .unsupported
    default: peer = .peer(user(Int64(spec["peer"] as! String)!))
    }
    return StarsContext.State.Transaction(
        flags: .init(rawValue: number32(spec["flags"])!),
        id: spec["id"] as! String,
        count: CurrencyAmount(amount: starsAmount(spec["amount"]), currency: CurrencyAmount.Currency(rawValue: number32(spec["currency"])!)!),
        date: number32(spec["date"])!,
        peer: peer,
        title: spec["title"] as? String,
        description: spec["description"] as? String,
        photo: webFile(spec["photo"]),
        transactionDate: number32(spec["transactionDate"]),
        transactionUrl: spec["transactionUrl"] as? String,
        paidMessageId: messageId(spec["paidMessage"]),
        giveawayMessageId: messageId(spec["giveawayMessage"]),
        media: (spec["media"] as! [String]).map { TelegramMediaDice(emoji: $0) },
        subscriptionPeriod: number32(spec["subscriptionPeriod"]),
        starGift: number(spec["starGift"]).map(starGift),
        floodskipNumber: number32(spec["floodskipNumber"]),
        starrefCommissionPermille: number32(spec["starrefCommissionPermille"]),
        starrefPeerId: number(spec["starrefPeerId"]).map { PeerId($0) },
        starrefAmount: (spec["starrefAmount"] as? [NSNumber]).map { starsAmount($0) },
        paidMessageCount: number32(spec["paidMessageCount"]),
        premiumGiftMonths: number32(spec["premiumGiftMonths"]),
        adsProceedsFromDate: number32(spec["adsProceedsFromDate"]),
        adsProceedsToDate: number32(spec["adsProceedsToDate"])
    )
}

private func subscription(_ spec: Fields) -> StarsContext.State.Subscription {
    StarsContext.State.Subscription(
        flags: .init(rawValue: number32(spec["flags"])!),
        id: spec["id"] as! String,
        peer: user(number(spec["peer"])!),
        untilDate: number32(spec["untilDate"])!,
        pricing: StarsSubscriptionPricing(period: number32(spec["period"])!, amount: starsAmount(spec["amount"])),
        inviteHash: spec["inviteHash"] as? String,
        title: spec["title"] as? String,
        photo: webFile(spec["photo"]),
        invoiceSlug: spec["invoiceSlug"] as? String
    )
}

private func state(_ spec: Fields) -> StarsContext.State {
    StarsContext.State(
        flags: .init(rawValue: number32(spec["flags"])!),
        balance: starsAmount(spec["balance"]),
        subscriptions: (spec["subscriptions"] as! [Fields]).map(subscription),
        canLoadMoreSubscriptions: spec["canLoadMoreSubscriptions"] as! Bool,
        transactions: (spec["transactions"] as! [Fields]).map(transaction),
        canLoadMoreTransactions: spec["canLoadMoreTransactions"] as! Bool,
        isLoading: spec["isLoading"] as! Bool
    )
}

private func prices(_ value: Any?) -> [BotPaymentPrice] {
    (value as! [[Any]]).map { BotPaymentPrice(label: $0[0] as! String, amount: number($0[1])!) }
}

private func receipt(_ spec: Fields) -> BotPaymentReceipt {
    BotPaymentReceipt(
        invoice: BotPaymentInvoice(isTest: false, requestedFields: .init(), currency: spec["currency"] as! String, prices: [], tip: nil, termsInfo: nil, subscriptionPeriod: nil),
        date: number32(spec["date"])!,
        info: (spec["name"] as? String).map { BotPaymentRequestedInfo(name: $0, phone: nil, email: nil, shippingAddress: nil) },
        shippingOption: (spec["shipping"] as? String).map { BotPaymentShippingOption(id: $0, title: "Courier", prices: prices([["Door", 2]])) },
        credentialsTitle: spec["credentials"] as! String,
        invoiceMedia: TelegramMediaInvoice(title: spec["media"] as! String, description: "d", photo: nil, receiptMessageId: nil, currency: "USD",
            totalAmount: 1, startParam: "s", extendedMedia: nil, subscriptionPeriod: nil, flags: [], version: 0),
        tipAmount: number(spec["tip"]),
        botPaymentId: PeerId(number(spec["bot"])!),
        transactionId: spec["transactionId"] as? String
    )
}

private func compare<T: Equatable>(_ request: Fields, _ make: (Fields) -> T) -> [Bool] {
    let base = request["base"] as! Fields
    return (request["others"] as! [Fields]).map { change in
        make(base) == make(base.merging(change, uniquingKeysWith: { $1 }))
    }
}

func observeLinkedStarsValues(_ input: [String: Any]) throws -> Any {
    try (input["actions"] as! [Fields]).map { action -> Any in
        switch action["op"] as! String {
        case "recode":
            let text = action["json"] as! String
            switch action["type"] as! String {
            case "topUp": return recoded(StarsTopUpOption.self, text)
            case "gift": return recoded(StarsGiftOption.self, text)
            case "winner": return recoded(StarsGiveawayOption.Winners.self, text)
            case "giveaway": return recoded(StarsGiveawayOption.self, text)
            default: throw CocoaError(.featureUnsupported)
            }
        case "giveaway":
            return try encoded(StarsGiveawayOption(count: number(action["count"])!, yearlyBoosts: number32(action["boosts"])!,
                storeProductId: action["product"] as? String, currency: "USD", amount: 99,
                winners: [StarsGiveawayOption.Winners(users: 2, starsPerUser: 50, isDefault: true)], isExtended: true, isDefault: false))
        case "transactions": return compare(action, transaction)
        case "subscriptions": return compare(action, subscription)
        case "states": return compare(action, state)
        case "receipts": return compare(action, receipt)
        case "credentials":
            let cards = (action["cards"] as! [[String]]).map { BotPaymentSavedCredentials.card(id: $0[0], title: $0[1]) }
            return cards.map { cards[0] == $0 }
        case "paymentInfo":
            return [BotPaymentInfo().rawValue, BotPaymentInfo.paymentInfo.rawValue, BotPaymentInfo.shippingInfo.rawValue]
        default: throw CocoaError(.featureUnsupported)
        }
    }
}
#endif
