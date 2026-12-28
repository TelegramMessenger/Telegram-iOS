#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func events<T, E>(_ signal: Signal<T, E>) -> [String] {
    let result = Atomic<[String]>(value: [])
    let done = Atomic<Bool>(value: false)
    let disposable = signal.start(next: { value in
        _ = result.modify { $0 + [String(describing: value)] }
    }, error: { error in
        _ = result.modify { $0 + ["error " + String(describing: error)] }
        _ = done.swap(true)
    }, completed: {
        _ = result.modify { $0 + ["completed"] }
        _ = done.swap(true)
    })
    let deadline = Date(timeIntervalSinceNow: 20)
    while !done.with({ $0 }) && Date() < deadline {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
    }
    disposable.dispose()
    return result.with { $0 }
}

private func call(_ name: String, payments: TelegramEngine.Payments, unauthorized: TelegramEngineUnauthorized.Payments) -> [String] {
    let peer = PeerId(41)
    let slug = StarGiftReference.slug(slug: "g")
    let message = StarGiftReference.message(messageId: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 9))
    switch name {
    case "topUp":
        return events(payments.starsTopUpOptions())
    case "giftOptions":
        return events(payments.starsGiftOptions(peerId: nil))
    case "giveawayOptions":
        return events(payments.starsGiveawayOptions())
    case "fulfill":
        return events(payments.fulfillStarsSubscription(peerId: peer, subscriptionId: "sub"))
    case "convert":
        return events(payments.convertStarGift(reference: slug))
    case "delete":
        return events(payments.deleteStarGift(reference: message))
    case "save":
        return events(payments.updateStarGiftAddedToProfile(reference: slug, added: false))
    case "drop":
        return events(payments.dropStarGiftOriginalDetails(reference: slug))
    case "transfer":
        return events(payments.transferStarGift(prepaid: true, reference: slug, peerId: peer))
    case "deposit":
        return events(payments.depositStarGift(peerId: peer, slug: "s", hideSender: true))
    case "display":
        return events(payments.displayStarGift(peerId: peer, slug: "s"))
    case "buy":
        return events(payments.buyStarGift(slug: "s", peerId: peer, price: nil, hideName: false, text: "hi"))
    case "upgrade":
        return events(payments.upgradeStarGift(formId: 5, reference: slug, keepOriginalInfo: true))
    case "preview":
        return events(payments.starGiftUpgradePreview(giftId: 61))
    case "canSend":
        return events(payments.checkCanSendStarGift(giftId: 62))
    case "unlisted":
        return events(payments.getUnlistedStarGifts(giftIds: [11], attributes: [], offerable: true, offset: "o", limit: 3))
    case "unique":
        return events(payments.getUniqueStarGift(slug: "s"))
    case "cached":
        return events(payments.cachedUniqueStarGift(slug: "s"))
    case "value":
        return events(payments.getUniqueStarGiftValueInfo(slug: "s"))
    case "notifications":
        return events(payments.toggleStarGiftsNotifications(peerId: peer, enabled: true))
    case "price":
        return events(payments.updateStarGiftResalePrice(reference: .peer(peerId: peer, id: 77),
            price: CurrencyAmount(amount: StarsAmount(value: 500, nanos: 0), currency: .stars)))
    case "attributes":
        return events(payments.getStarGiftUpgradeAttributes(giftId: 63))
    case "transaction":
        return events(payments.getStarsTransaction(reference: StarsTransactionReference(peerId: peer, ton: true, id: "t", isRefund: true)))
    case "canPurchase":
        return events(unauthorized.canPurchasePremium(purpose: .subscription))
    case "appStore":
        return events(unauthorized.sendAppStoreReceipt(receipt: Data([1, 2, 3]), purpose: .restore))
    default:
        preconditionFailure()
    }
}

func observeLinkedStarsFacade(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var rpc: Fields = [:]
    try host.withAccount { account, engine in
        try host.seedUsers([41], in: account)
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { reply in
                if let text = reply as? String {
                    let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
                    return .rpcError(Int32(parts[0])!, parts[1])
                }
                return .value(Data((reply as! [NSNumber]).map(\.uint8Value)))
            })
        }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/stars-facade", isTemporary: true, isReadOnly: false, useCaches: false,
            removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        let record = try host.first(manager.transaction { $0.createAuth([]) })!
        let login = UnauthorizedAccount(accountManager: manager, networkArguments: account.networkArguments, id: record.id,
            rootPath: account.basePath, basePath: account.basePath, testingEnvironment: true, postbox: account.postbox,
            network: account.network, shouldKeepAutoConnection: false)
        let payments = TelegramEngine(account: account).payments
        let unauthorized = TelegramEngineUnauthorized(account: login).payments
        for name in input["calls"] as! [String] {
            trace.append(call(name, payments: payments, unauthorized: unauthorized))
        }
        for method in input["methods"] as! [String] {
            rpc[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "rpc": rpc]
}
#endif
