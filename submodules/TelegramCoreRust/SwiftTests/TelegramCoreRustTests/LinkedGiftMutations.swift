#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias MutationFields = [String: Any]

private func mutationJSON<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func mutationReference(_ input: MutationFields) -> StarGiftReference {
    if let slug = input["slug"] as? String { return .slug(slug: slug) }
    let peer = PeerId(input["peer"] as! Int64)
    if let message = input["message"] as? Int32 {
        return .message(messageId: MessageId(peerId: peer, namespace: input["namespace"] as! Int32, id: message))
    }
    return .peer(peerId: peer, id: input["id"] as! Int64)
}

private func mutationReferenceValue(_ reference: StarGiftReference?) -> Any {
    switch reference {
    case let .peer(peer, id)?: return ["peer", peer.toInt64(), id] as [Any]
    case let .message(id)?: return ["message", id.peerId.toInt64(), id.namespace, id.id] as [Any]
    case let .slug(slug)?: return ["slug", slug]
    case nil: return NSNull()
    }
}

private func mutationPrice(_ input: [Int64]) -> CurrencyAmount {
    CurrencyAmount(amount: .init(value: input[1], nanos: Int32(input[2])), currency: .init(rawValue: Int32(input[0]))!)
}

private func mutationPriceValue(_ price: CurrencyAmount) -> [Int64] {
    [Int64(price.currency.rawValue), price.amount.value, Int64(price.amount.nanos)]
}

private func mutationCollectible(_ gift: StarGift?) -> StarGift.UniqueGift? {
    if case let .unique(value)? = gift { return value }
    return nil
}

private func mutationCollectibleValue(_ gift: StarGift) -> Any {
    guard let value = mutationCollectible(gift) else { return ["generic", gift.giftId] as [Any] }
    return [value.id, value.slug, value.resellForTonOnly, value.isListedOnchain,
        mutationJSON(value.resellAmounts?.map(mutationPriceValue)),
        value.attributes.map { String(describing: $0.attributeType) }] as [Any]
}

private func mutationProfileGift(_ item: ProfileGiftsContext.State.StarGift) -> [Any] {
    [mutationReferenceValue(item.reference), mutationCollectibleValue(item.gift), item.date,
     item.savedToProfile, item.pinnedToTop, mutationJSON(item.dropOriginalDetailsStars)]
}

private func mutationProfile(_ context: ProfileGiftsContext, wait: MutationFields, host: OfflineAccountCase) throws -> [String: Any] {
    let state = try host.first(context.state |> filter { state in
        if let count = wait["count"] as? Int32, state.count != count { return false }
        if let count = wait["filtered"] as? Int, state.filteredGifts.count != count { return false }
        if let notifications = wait["notifications"] as? Bool, state.notificationsEnabled != notifications { return false }
        if let slug = wait["slug"] as? String, mutationCollectible(state.gifts.first?.gift)?.slug != slug { return false }
        if let listed = wait["listed"] as? Bool, mutationCollectible(state.gifts.first?.gift)?.isListedOnchain != listed { return false }
        if wait["ready"] as? Bool == true, case .loading = state.dataState { return false }
        return true
    })
    let page: [Any]
    switch state.dataState {
    case .loading: page = ["loading"]
    case let .ready(more, offset): page = ["ready", more, mutationJSON(offset)]
    }
    return ["count": mutationJSON(state.count), "filter": state.filter.rawValue, "notifications": mutationJSON(state.notificationsEnabled),
        "gifts": state.gifts.map(mutationProfileGift), "filtered": state.filteredGifts.map(mutationProfileGift), "page": page]
}

private func mutationMarket(_ context: ResaleGiftsContext, wait: MutationFields, host: OfflineAccountCase) throws -> [String: Any] {
    let state = try host.first(context.state |> filter { state in
        if let count = wait["count"] as? Int32, state.count != count { return false }
        if let count = wait["gifts"] as? Int, state.gifts.count != count { return false }
        if wait["ready"] as? Bool == true, case .loading = state.dataState { return false }
        return true
    })
    let page: [Any]
    switch state.dataState {
    case .loading: page = ["loading"]
    case let .ready(more, offset): page = ["ready", more, mutationJSON(offset)]
    }
    return ["count": mutationJSON(state.count), "gifts": state.gifts.map(mutationCollectibleValue), "page": page]
}

private func mutationResult<T, E>(_ signal: Signal<T, E>, host: OfflineAccountCase, value: (T) -> Any) throws -> Any {
    switch try host.first(dematerialize(signal: signal)) {
    case let .Next(item):
        return value(item)
    case .Completion:
        return ["completed"]
    case let .Error(error):
        if let error = error as? BuyStarGiftError, case let .priceChanged(price) = error {
            return ["priceChanged", mutationPriceValue(price)] as [Any]
        }
        if let error = error as? UpdateStarGiftPriceError, case let .starGiftResellTooEarly(seconds) = error {
            return ["starGiftResellTooEarly", seconds] as [Any]
        }
        if let error = error as? WithdrawStarGiftError, case let .authSessionTooFresh(seconds) = error {
            return ["authSessionTooFresh", seconds] as [Any]
        }
        if let error = error as? RequestStarGiftWithdrawalError {
            switch error {
            case let .twoStepAuthTooFresh(seconds): return ["twoStepAuthTooFresh", seconds] as [Any]
            case let .authSessionTooFresh(seconds): return ["authSessionTooFresh", seconds] as [Any]
            default: break
            }
        }
        return [String(describing: error)]
    }
}

private func mutationFinish<E>(_ signal: Signal<Never, E>, host: OfflineAccountCase) throws -> Any {
    try mutationResult(signal, host: host) { value in switch value {} }
}

private func mutationTokenId(_ input: MutationFields) -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 1)
    key.setUInt8(0, value: input["key"] as! UInt8)
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedTwoStepToken, key: key)
}

private func mutationMessageId(_ reference: StarGiftReference) throws -> MessageId {
    guard case let .message(id) = reference else { throw CocoaError(.coderInvalidValue) }
    return id
}

private func mutationMessage(_ input: MutationFields, id: MessageId, gift: StarGift.UniqueGift) -> StoreMessage {
    let peer = PeerId(input["peer"] as! Int64)
    let author = PeerId(input["author"] as! Int64)
    let forward = StoreMessageForwardInfo(authorId: author, sourceId: peer, sourceMessageId: nil,
        date: input["forwardDate"] as! Int32, authorSignature: input["signature"] as? String, psaType: nil, flags: [])
    let entities = (input["bold"] as? [Int]).map { [MessageTextEntity(range: $0[0]..<$0[1], type: .Bold)] }
    let action = TelegramMediaAction(action: .starGiftUnique(
        gift: .unique(gift), isUpgrade: input["upgrade"] as! Bool, isTransferred: input["transferred"] as! Bool,
        savedToProfile: input["saved"] as! Bool, canExportDate: input["export"] as? Int32,
        transferStars: input["transferStars"] as? Int64, isRefunded: input["refunded"] as! Bool,
        isPrepaidUpgrade: input["prepaid"] as! Bool, peerId: peer, senderId: author, savedId: input["savedId"] as? Int64,
        resaleAmount: (input["resale"] as? [Int64]).map(mutationPrice), canTransferDate: input["transferDate"] as? Int32,
        canResaleDate: input["resaleDate"] as? Int32, dropOriginalDetailsStars: input["dropPrice"] as? Int64,
        assigned: input["assigned"] as! Bool, fromOffer: input["offer"] as! Bool, canCraftAt: input["craftDate"] as? Int32,
        isCrafted: input["crafted"] as! Bool, text: input["note"] as? String, entities: entities, nameHidden: input["hiddenName"] as! Bool
    ))
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
        timestamp: input["timestamp"] as! Int32, flags: .init(rawValue: input["flags"] as! UInt32),
        tags: [], globalTags: [], localTags: [], forwardInfo: forward, authorId: author, text: input["text"] as! String,
        attributes: [], media: [action])
}

private func mutationStoredMessage(_ message: Message?) -> Any {
    guard let message else { return NSNull() }
    let media = message.media.compactMap { item -> [Any]? in
        guard let action = item as? TelegramMediaAction,
              case let .starGiftUnique(gift, upgrade, transferred, saved, exportDate, transferStars, refunded, prepaid,
                  peer, sender, savedId, resale, transferDate, resaleDate, dropPrice, assigned, offer, craftDate,
                  crafted, note, entities, hiddenName) = action.action else { return nil }
        return [mutationCollectibleValue(gift), upgrade, transferred, saved, mutationJSON(exportDate), mutationJSON(transferStars),
            refunded, prepaid, mutationJSON(peer?.toInt64()), mutationJSON(sender?.toInt64()), mutationJSON(savedId),
            mutationJSON(resale.map(mutationPriceValue)), mutationJSON(transferDate), mutationJSON(resaleDate), mutationJSON(dropPrice),
            assigned, offer, mutationJSON(craftDate), crafted, mutationJSON(note),
            mutationJSON(entities?.map { [$0.range.lowerBound, $0.range.upperBound, String(describing: $0.type)] as [Any] }), hiddenName]
    }
    return [mutationReferenceValue(.message(messageId: message.id)), message.text, message.timestamp,
        mutationJSON(message.author?.id.toInt64()), mutationJSON(message.forwardInfo?.authorSignature),
        mutationJSON(message.forwardInfo?.date), message.flags.rawValue, message.media.count, media] as [Any]
}

func observeLinkedGiftMutations(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        try host.seedUsers(input["users"] as! [Int64], in: account)
        let scripts = input["replies"] as! [String: [Any]]
        let gates = input["gates"] as? [String: Int] ?? [:]
        var groups: [String: DispatchGroup] = [:]
        for (method, replies) in scripts {
            engine.enqueue(method, replies.enumerated().map { index, reply in
                if let error = reply as? String { return .error(error) }
                let bytes = Data(reply as! [UInt8])
                if gates[method] == index {
                    let group = DispatchGroup()
                    group.enter()
                    groups[method] = group
                    return .releasing(group, bytes)
                }
                return .value(bytes)
            })
        }
        var profiles: [String: ProfileGiftsContext] = [:]
        var markets: [String: ResaleGiftsContext] = [:]
        for action in input["actions"] as! [MutationFields] {
            func profile() -> ProfileGiftsContext { profiles[action["context"] as! String]! }
            func market() -> ResaleGiftsContext { markets[action["context"] as! String]! }
            func reference() -> StarGiftReference { mutationReference(action["ref"] as! MutationFields) }
            func price() -> CurrencyAmount? { (action["price"] as? [Int64]).map(mutationPrice) }
            func collectible() throws -> StarGift.UniqueGift {
                let source = profiles[action["source"] as! String]!
                let id = action["giftId"] as! Int64
                let state = try host.first(source.state)
                guard let gift = state.gifts.lazy.compactMap({ mutationCollectible($0.gift) }).first(where: { $0.id == id }) else {
                    throw CocoaError(.coderValueNotFound)
                }
                return gift
            }
            switch action["op"] as! String {
            case "profile":
                profiles[action["context"] as! String] = ProfileGiftsContext(account: account, peerId: PeerId(action["peer"] as! Int64))
            case "market":
                markets[action["context"] as! String] = ResaleGiftsContext(account: account,
                    source: .collection(giftId: action["collection"] as! Int64), forCrafting: action["crafting"] as! Bool)
            case "profileState":
                trace.append(try mutationProfile(profile(), wait: action["wait"] as? MutationFields ?? [:], host: host))
            case "marketState":
                trace.append(try mutationMarket(market(), wait: action["wait"] as? MutationFields ?? [:], host: host))
            case "profileCache":
                let key = giftsEntryId(peerId: PeerId(action["peer"] as! Int64), collectionId: action["collection"] as? Int32)
                let value = try host.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: key)?.get(CachedProfileGifts.self) })
                trace.append(mutationJSON(value.map {
                    ["count": $0.count, "notifications": mutationJSON($0.notificationsEnabled), "gifts": $0.gifts.map(mutationProfileGift)] as MutationFields
                }))
            case "marketPrice":
                trace.append(try mutationFinish(market().updateStarGiftResellPrice(slug: action["slug"] as! String, price: price()), host: host))
            case "marketBuy":
                trace.append(try mutationFinish(market().buyStarGift(slug: action["slug"] as! String, peerId: PeerId(action["peer"] as! Int64),
                    price: price(), hideName: action["hideName"] as! Bool), host: host))
            case "marketReload":
                market().reload()
            case "profilePrice":
                trace.append(try mutationFinish(profile().updateStarGiftResellPrice(reference: reference(), price: price(),
                    id: action["giftId"] as? Int64), host: host))
            case "localGift":
                var gift = try collectible().withResellAmounts(price().map { [$0] })
                if let flags = action["flags"] as? Int32 { gift = gift.withFlags(.init(rawValue: flags)) }
                profile().updateUniqueGiftLocally(reference: reference(), gift: gift, confirmed: action["confirmed"] as! Bool)
            case "filter":
                profile().updateFilter(.init(rawValue: action["flags"] as! Int32))
            case "pin":
                profile().updatePinnedToTopStarGifts(references: (action["refs"] as! [MutationFields]).map(mutationReference))
            case "display":
                profile().updateStarGiftAddedToProfile(reference: reference(), added: action["added"] as! Bool)
            case "waitReply":
                let group = groups[action["method"] as! String]!
                trace.append(try host.first(Signal<Bool, NoError> { subscriber in
                    group.notify(queue: .main) {
                        subscriber.putNext(true)
                        subscriber.putCompletion()
                    }
                    return EmptyDisposable
                }))
            case "seedMessage":
                let row = try mutationMessage(action["row"] as! MutationFields, id: mutationMessageId(reference()), gift: collectible())
                trace.append(try host.terminal(account.postbox.transaction { _ = $0.addMessages([row], location: .UpperHistoryBlock) }))
            case "message":
                let id = try mutationMessageId(reference())
                trace.append(mutationStoredMessage(try host.first(account.postbox.transaction { $0.getMessage(id) })))
            case "dropDetails":
                trace.append(try host.terminal(profile().dropOriginalDetails(reference: reference())))
            case "seedToken":
                let token = TemporaryTwoStepPasswordToken(token: Data(action["bytes"] as! [UInt8]),
                    validUntilDate: action["expires"] as! Int32, requiresBiometrics: action["biometrics"] as! Bool)
                guard let entry = CodableEntry(token) else { throw CocoaError(.coderInvalidValue) }
                let id = mutationTokenId(action)
                trace.append(try host.terminal(account.postbox.transaction { $0.putItemCacheEntry(id: id, entry: entry) }))
            case "token":
                let id = mutationTokenId(action)
                let token = try host.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: id)?.get(TemporaryTwoStepPasswordToken.self) })
                trace.append(mutationJSON(token.map { [Array($0.token), $0.validUntilDate, $0.requiresBiometrics] as [Any] }))
            case "withdraw":
                trace.append(try mutationFinish(profile().withdrawStarGift(reference: reference(), keepOnProfile: action["keep"] as! Bool,
                    password: action["password"] as? String), host: host))
            case "withdrawAvailability":
                trace.append(try mutationFinish(TelegramEngine(account: account).payments.checkStarGiftWithdrawalAvailability(reference: reference()), host: host))
            case "withdrawURL":
                let signal = TelegramEngine(account: account).payments.requestStarGiftWithdrawalUrl(reference: reference(), password: action["password"] as? String)
                trace.append(try mutationResult(signal, host: host) { ["url", $0] })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in scripts.keys { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
