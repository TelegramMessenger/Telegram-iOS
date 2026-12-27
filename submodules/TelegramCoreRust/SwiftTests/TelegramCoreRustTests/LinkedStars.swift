#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private struct LinkedStarsReply: Decodable {
    let reply: ScriptedEngine.Reply

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let error = try? value.decode(String.self) {
            let fields = error.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            if fields.count == 2, let code = Int32(fields[0]) {
                reply = .rpcError(code, String(fields[1]))
            } else {
                reply = .error(error)
            }
        } else {
            reply = .value(Data(try value.decode([UInt8].self)))
        }
    }
}

private struct LinkedStarsInvoice: Decodable {
    let kind: String
    let value: String?
    let peer: Int64?
    let namespace: Int32?
    let message: Int32?

    func source() throws -> BotPaymentInvoiceSource {
        switch kind {
        case "slug": return .slug(try linkedStarsRequire(value))
        case "subscription": return .starsChatSubscription(hash: try linkedStarsRequire(value))
        case "message":
            return try .message(MessageId(
                peerId: PeerId(linkedStarsRequire(peer)), namespace: linkedStarsRequire(namespace), id: linkedStarsRequire(message)
            ))
        default: throw CocoaError(.featureUnsupported)
        }
    }
}

private struct LinkedStarsAmount: Decodable {
    private enum CodingKeys: String, CodingKey {
        case value, nanos
    }

    let amount: StarsAmount

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let decimal = try values.decode(String.self, forKey: .value)
        amount = try StarsAmount(value: linkedStarsRequire(Int64(decimal)), nanos: values.decode(Int32.self, forKey: .nanos))
    }
}

private struct LinkedStarsWait: Decodable {
    let ids: [String]?
    let count: Int?
    let isLoading: Bool?
    let canLoadMore: Bool?
    let balance: LinkedStarsAmount?

    func matches(ids: [String], isLoading: Bool, canLoadMore: Bool, balance: StarsAmount? = nil) -> Bool {
        (self.ids.map { $0 == ids } ?? true)
            && (count.map { $0 == ids.count } ?? true)
            && (self.isLoading.map { $0 == isLoading } ?? true)
            && (self.canLoadMore.map { $0 == canLoadMore } ?? true)
            && (self.balance.map { balance == $0.amount } ?? true)
    }
}

private struct LinkedStarsAction: Decodable {
    let op: String
    let peer: Int64?
    let id: String?
    let ton: Bool?
    let refund: Bool?
    let cancel: Bool?
    let form: String?
    let source: LinkedStarsInvoice?
    let context: String?
    let mode: String?
    let missingBalance: Bool?
    let force: Bool?
    let amount: LinkedStarsAmount?
    let addTransaction: Bool?
    let waitFor: LinkedStarsWait?
}

private struct LinkedStarsRequest: Decodable {
    let users: [Int64]
    let replies: [String: [LinkedStarsReply]]
    let methods: [String]
    let actions: [LinkedStarsAction]
}

private func linkedStarsRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.coderReadCorrupt) }
    return value
}

private func linkedStarsJSON<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedStarsAmount(_ amount: StarsAmount) -> [String: Any] {
    ["value": String(amount.value), "nanos": amount.nanos]
}

private func linkedStarsMessage(_ id: MessageId) -> [String: Any] {
    ["peer": id.peerId.toInt64(), "namespace": id.namespace, "id": id.id]
}

private func linkedStarsOption(_ count: Int64, _ product: String?, _ currency: String, _ amount: Int64, _ extended: Bool) -> [String: Any] {
    [
        "count": String(count), "product": linkedStarsJSON(product), "currency": currency,
        "amount": String(amount), "extended": extended
    ]
}

private func linkedStarsTransactionPeer(_ peer: StarsContext.State.Transaction.Peer) -> Any {
    switch peer {
    case .appStore: return "appStore"
    case .playMarket: return "playMarket"
    case .fragment: return "fragment"
    case .premiumBot: return "premiumBot"
    case .ads: return "ads"
    case .apiLimitExtension: return "apiLimitExtension"
    case .unsupported: return "unsupported"
    case let .peer(value): return value.id.toInt64()
    }
}

private func linkedStarsTransaction(_ row: StarsContext.State.Transaction) -> [String: Any] {
    [
        "id": row.id, "amount": linkedStarsAmount(row.count.amount), "currency": row.count.currency.rawValue,
        "flags": row.flags.rawValue, "date": row.date, "peer": linkedStarsTransactionPeer(row.peer),
        "title": linkedStarsJSON(row.title), "description": linkedStarsJSON(row.description),
        "transactionDate": linkedStarsJSON(row.transactionDate), "transactionUrl": linkedStarsJSON(row.transactionUrl),
        "paidMessage": linkedStarsJSON(row.paidMessageId.map(linkedStarsMessage)),
        "giveawayMessage": linkedStarsJSON(row.giveawayMessageId.map(linkedStarsMessage)),
        "mediaCount": row.media.count, "subscriptionPeriod": linkedStarsJSON(row.subscriptionPeriod),
        "floodskipNumber": linkedStarsJSON(row.floodskipNumber), "starrefCommissionPermille": linkedStarsJSON(row.starrefCommissionPermille),
        "starrefPeerId": linkedStarsJSON(row.starrefPeerId?.toInt64()), "starrefAmount": linkedStarsJSON(row.starrefAmount.map(linkedStarsAmount)),
        "paidMessageCount": linkedStarsJSON(row.paidMessageCount), "premiumGiftMonths": linkedStarsJSON(row.premiumGiftMonths),
        "adsProceedsFromDate": linkedStarsJSON(row.adsProceedsFromDate), "adsProceedsToDate": linkedStarsJSON(row.adsProceedsToDate)
    ]
}

private func linkedStarsSubscription(_ row: StarsContext.State.Subscription) -> [String: Any] {
    [
        "id": row.id, "flags": row.flags.rawValue, "peer": row.peer.id.toInt64(), "untilDate": row.untilDate,
        "period": row.pricing.period, "amount": linkedStarsAmount(row.pricing.amount), "inviteHash": linkedStarsJSON(row.inviteHash),
        "title": linkedStarsJSON(row.title), "invoiceSlug": linkedStarsJSON(row.invoiceSlug)
    ]
}

private func linkedStarsPayment(_ result: SendBotPaymentResult) -> [String: Any] {
    switch result {
    case let .externalVerificationRequired(url): return ["kind": "verification", "url": url]
    case let .done(receipt, peer, gift):
        return [
            "kind": "done", "receipt": linkedStarsJSON(receipt.map(linkedStarsMessage)),
            "subscriptionPeer": linkedStarsJSON(peer?.toInt64()), "hasGift": gift != nil
        ]
    }
}

private struct LinkedStarsContexts {
    var transactions: [String: StarsTransactionsContext] = [:]
    var subscriptions: [String: StarsSubscriptionsContext] = [:]
    var balances: [String: StarsContext] = [:]

    mutating func run(_ action: LinkedStarsAction, account: Account, host: OfflineAccountCase) throws -> Any {
        let name = try linkedStarsRequire(action.context)
        switch action.op {
        case "openTransactions":
            let mode: StarsTransactionsContext.Mode
            switch action.mode {
            case "all": mode = .all
            case "incoming": mode = .incoming
            case "outgoing": mode = .outgoing
            default: throw CocoaError(.featureUnsupported)
            }
            let subject = try StarsTransactionsContext.Subject.peer(peerId: PeerId(linkedStarsRequire(action.peer)), ton: linkedStarsRequire(action.ton))
            transactions[name] = StarsTransactionsContext(account: account, subject: subject, mode: mode)
        case "openSubscriptions":
            let missing = try linkedStarsRequire(action.missingBalance)
            subscriptions[name] = StarsSubscriptionsContext(account: account, starsContext: nil, missingBalance: missing)
        case "openBalance":
            balances[name] = try StarsContext(account: account, ton: linkedStarsRequire(action.ton))
        case "loadTransactions":
            try linkedStarsRequire(transactions[name]).loadMore()
        case "reloadTransactions":
            try linkedStarsRequire(transactions[name]).reload()
        case "loadSubscriptions":
            try linkedStarsRequire(subscriptions[name]).loadMore()
        case "loadBalance":
            try linkedStarsRequire(balances[name]).load(force: linkedStarsRequire(action.force))
        case "addBalance":
            try linkedStarsRequire(balances[name]).add(
                balance: linkedStarsRequire(action.amount).amount, addTransaction: linkedStarsRequire(action.addTransaction)
            )
        case "transactions":
            let context = try linkedStarsRequire(transactions[name])
            let selection = try linkedStarsRequire(action.waitFor)
            let state = try host.first(context.state |> filter {
                selection.matches(ids: $0.transactions.map(\.id), isLoading: $0.isLoading, canLoadMore: $0.canLoadMore)
            })
            return [
                "transactions": state.transactions.map(linkedStarsTransaction), "canLoadMore": state.canLoadMore,
                "isLoading": state.isLoading
            ] as [String: Any]
        case "subscriptions":
            let context = try linkedStarsRequire(subscriptions[name])
            let selection = try linkedStarsRequire(action.waitFor)
            let state = try host.first(context.state |> filter {
                selection.matches(ids: $0.subscriptions.map(\.id), isLoading: $0.isLoading, canLoadMore: $0.canLoadMore, balance: $0.balance)
            })
            return [
                "subscriptions": state.subscriptions.map(linkedStarsSubscription), "balance": linkedStarsAmount(state.balance),
                "canLoadMore": state.canLoadMore, "isLoading": state.isLoading
            ] as [String: Any]
        case "balance":
            let context = try linkedStarsRequire(balances[name])
            let selection = try linkedStarsRequire(action.waitFor)
            let state = try host.first(context.state |> filter { state in
                guard let state else { return false }
                return selection.matches(
                    ids: state.transactions.map(\.id), isLoading: state.isLoading, canLoadMore: state.canLoadMoreTransactions, balance: state.balance
                )
            })
            let value = try linkedStarsRequire(state)
            return [
                "flags": value.flags.rawValue, "balance": linkedStarsAmount(value.balance), "transactions": value.transactions.map(linkedStarsTransaction),
                "canLoadMore": value.canLoadMoreTransactions, "isLoading": value.isLoading
            ] as [String: Any]
        default: throw CocoaError(.featureUnsupported)
        }
        return NSNull()
    }
}

private func linkedStarsRun(
    _ action: LinkedStarsAction,
    contexts: inout LinkedStarsContexts,
    account: Account,
    host: OfflineAccountCase
) throws -> Any {
    switch action.op {
    case "topUp":
        return try host.first(_internal_starsTopUpOptions(account: account)).map { item in
            linkedStarsOption(item.count, item.storeProductId, item.currency, item.amount, item.isExtended)
        }
    case "giftOptions":
        return try host.first(_internal_starsGiftOptions(account: account, peerId: action.peer.map { PeerId($0) })).map { item in
            linkedStarsOption(item.count, item.storeProductId, item.currency, item.amount, item.isExtended)
        }
    case "giveawayOptions":
        return try host.first(_internal_starsGiveawayOptions(account: account)).map { item in
            var observation = linkedStarsOption(item.count, item.storeProductId, item.currency, item.amount, item.isExtended)
            observation["yearlyBoosts"] = item.yearlyBoosts
            observation["isDefault"] = item.isDefault
            observation["winners"] = item.winners.map { winner -> [String: Any] in
                ["users": winner.users, "starsPerUser": String(winner.starsPerUser), "isDefault": winner.isDefault]
            }
            return observation
        }
    case "payment":
        let form = try linkedStarsRequire(Int64(linkedStarsRequire(action.form)))
        let source = try linkedStarsRequire(action.source).source()
        let signal = _internal_sendStarsPaymentForm(account: account, formId: form, source: source)
        return try host.first(signal |> map(linkedStarsPayment) |> `catch` { error -> Signal<[String: Any], NoError> in
            switch error {
            case let .serverProvided(text): return .single(["kind": "error", "error": "serverProvided", "message": text])
            default: return .single(["kind": "error", "error": String(describing: error)])
            }
        })
    case "lookup":
        let reference = try StarsTransactionReference(
            peerId: PeerId(linkedStarsRequire(action.peer)), ton: linkedStarsRequire(action.ton),
            id: linkedStarsRequire(action.id), isRefund: linkedStarsRequire(action.refund)
        )
        let value = try host.first(_internal_getStarsTransaction(
            accountPeerId: account.peerId, postbox: account.postbox, network: account.network, transactionReference: reference
        ))
        return linkedStarsJSON(value.map(linkedStarsTransaction))
    case "changeSubscription":
        return try host.terminal(_internal_updateStarsSubscription(
            account: account, peerId: PeerId(linkedStarsRequire(action.peer)), subscriptionId: linkedStarsRequire(action.id),
            cancel: linkedStarsRequire(action.cancel)
        ))
    case "fulfillSubscription":
        return try host.terminal(_internal_fulfillStarsSubscription(
            account: account, peerId: PeerId(linkedStarsRequire(action.peer)), subscriptionId: linkedStarsRequire(action.id)
        ))
    case "peerName":
        let peer = PeerId(try linkedStarsRequire(action.peer))
        let name = try host.first(account.postbox.transaction { transaction in
            (transaction.getPeer(peer) as? TelegramUser)?.firstName
        })
        return linkedStarsJSON(name)
    default: return try contexts.run(action, account: account, host: host)
    }
}

func observeLinkedStars(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let data = try JSONSerialization.data(withJSONObject: input)
    let request = try JSONDecoder().decode(LinkedStarsRequest.self, from: data)
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        try host.seedUsers(request.users, in: account)
        for (method, replies) in request.replies {
            engine.enqueue(method, replies.map(\.reply))
        }
        var contexts = LinkedStarsContexts()
        var trace: [Any] = []
        for action in request.actions {
            trace.append(try linkedStarsRun(action, contexts: &contexts, account: account, host: host))
        }
        result["trace"] = trace
        result["payloads"] = Dictionary(uniqueKeysWithValues: request.methods.map { method in
            (method, engine.payloads(method).map { Array($0) })
        })
    }
    return result
}
#endif
