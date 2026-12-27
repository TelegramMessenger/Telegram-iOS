#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias GiftFields = [String: Any]

private func linkedGiftReference(_ f: GiftFields) throws -> StarGiftReference {
    if let slug = f["slug"] as? String { return .slug(slug: slug) }
    let peer = PeerId(f["peer"] as! Int64)
    if let message = f["message"] as? Int32 {
        return .message(messageId: MessageId(peerId: peer, namespace: f["namespace"] as! Int32, id: message))
    }
    return .peer(peerId: peer, id: f["id"] as! Int64)
}

private func linkedGiftAmount(_ price: [Int64]) -> CurrencyAmount {
    CurrencyAmount(amount: StarsAmount(value: price[1], nanos: Int32(price[2])), currency: CurrencyAmount.Currency(rawValue: Int32(price[0]))!)
}

private func linkedGiftPrice(_ price: CurrencyAmount) -> [Int64] {
    [Int64(price.currency.rawValue), price.amount.value, Int64(price.amount.nanos)]
}

private func linkedGiftEntities(_ entities: [MessageTextEntity]?) throws -> Any {
    try entities.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) } as Any
}

private func linkedGiftAttribute(_ attribute: StarGift.UniqueGift.Attribute) throws -> [Any] {
    switch attribute {
    case let .model(name, file, rarity, crafted):
        return ["model", name, file.fileId.id, String(describing: rarity), crafted]
    case let .pattern(name, file, rarity):
        return ["pattern", name, file.fileId.id, String(describing: rarity)]
    case let .backdrop(name, id, inner, outer, pattern, text, rarity):
        return ["backdrop", name, id, inner, outer, pattern, text, String(describing: rarity)]
    case let .originalInfo(sender, recipient, date, text, entities):
        return ["original", sender?.toInt64() as Any, recipient.toInt64(), date, text as Any, try linkedGiftEntities(entities)]
    }
}

private func linkedGiftUnique(_ gift: StarGift.UniqueGift) -> [Any] {
    let owner: Any
    switch gift.owner {
    case let .peerId(id)?: owner = ["peer", id.toInt64()] as [Any]
    case let .name(name)?: owner = ["name", name]
    case let .address(address)?: owner = ["address", address]
    case nil: owner = NSNull()
    }
    let color = gift.peerColor.map { c -> [Any] in [c.accentColor, c.colors, c.darkAccentColor as Any, c.darkColors as Any] }
    return [gift.id, gift.giftId, gift.title, gift.slug, gift.number, owner, gift.availability.issued, gift.availability.total,
        gift.flags.rawValue, gift.resellForTonOnly, gift.resellAmounts?.map(linkedGiftPrice) as Any, gift.releasedBy?.toInt64() as Any,
        gift.valueAmount as Any, gift.valueCurrency as Any, gift.valueUsdAmount as Any, gift.themePeerId?.toInt64() as Any,
        gift.hostPeerId?.toInt64() as Any, gift.minOfferStars as Any, gift.minOfferNanotons as Any, gift.feeBps as Any,
        gift.craftChancePermille as Any, gift.valueWeekAgoUsdAmount as Any, color as Any]
}

private func linkedGiftCatalogItem(_ gift: StarGift) -> [Any] {
    switch gift {
    case let .unique(item): return linkedGiftUnique(item)
    case let .generic(item):
        let availability = item.availability.map { a -> [Any] in [a.remains, a.total, a.resale as Any, a.minResaleStars as Any] }
        return [item.id, item.title as Any, item.file.fileId.id, item.price, item.convertStars, item.flags.rawValue,
            availability as Any, item.soldOut.map { [$0.firstSale, $0.lastSale] } as Any, item.upgradeStars as Any,
            item.releasedBy?.toInt64() as Any, item.perUserLimit.map { [$0.total, $0.remains] } as Any,
            item.lockedUntilDate as Any, item.auctionSlug as Any, item.auctionGiftsPerRound as Any, item.auctionStartDate as Any,
            item.upgradeVariantsCount as Any, item.background.map { [$0.centerColor, $0.edgeColor, $0.textColor] } as Any]
    }
}

private func linkedGiftUpdate(_ gift: ProfileGiftsContext.State.StarGift, details: Bool) throws -> [Any] {
    let ref: Any
    switch gift.reference {
    case let .message(id)?: ref = ["message", id.peerId.toInt64(), id.namespace, id.id] as [Any]
    case let .peer(peer, id)?: ref = ["peer", peer.toInt64(), id] as [Any]
    case let .slug(slug)?: ref = ["slug", slug]
    case nil: ref = NSNull()
    }
    var row: [Any] = [ref, gift.gift.giftId, gift.gift.title as Any, gift.date, gift.text as Any]
    if details {
        row += [try linkedGiftEntities(gift.entities), gift.nameHidden, gift.savedToProfile, gift.canExportDate as Any,
            gift.transferStars as Any, gift.canTransferDate as Any, gift.canResaleDate as Any, gift.dropOriginalDetailsStars as Any,
            gift.canCraftAt as Any, gift.isRefunded]
    } else {
        row.append(gift.fromPeer?.id.toInt64() as Any)
    }
    return row
}

func observeLinkedGifts(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    func event<T, E>(_ signal: Signal<T, E>, value: (T) throws -> Any) throws -> Any {
        switch try host.first(dematerialize(signal: signal)) {
        case let .Next(item): return try value(item)
        case let .Error(error):
            if let purchase = error as? BuyStarGiftError {
                switch purchase {
                case let .priceChanged(price): return ["priceChanged", linkedGiftPrice(price)] as [Any]
                case let .serverProvided(text): return ["serverProvided", text]
                default: break
                }
            }
            return String(describing: error)
        case .Completion: return "completed"
        }
    }
    func finish<E>(_ signal: Signal<Never, E>) throws -> Any {
        try event(signal) { value in switch value {} }
    }
    try host.withAccount { account, engine in
        try host.seedUsers(input["users"] as! [Int64], in: account)
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                if let rpc = value as? GiftFields { return .rpcError(rpc["code"] as! Int32, rpc["error"] as! String) }
                return .value(Data(value as! [UInt8]))
            })
        }
        var preview: StarGiftUpgradePreview?
        for a in input["actions"] as! [GiftFields] {
            func peer() -> PeerId { PeerId(a["peer"] as! Int64) }
            func slug() -> String { a["slug"] as! String }
            func ref() throws -> StarGiftReference { try linkedGiftReference(a["ref"] as! GiftFields) }
            func refs() throws -> [StarGiftReference] { try (a["refs"] as! [GiftFields]).map(linkedGiftReference) }
            func price() -> CurrencyAmount? { (a["price"] as? [Int64]).map(linkedGiftAmount) }
            switch a["op"] as! String {
            case "seedCount":
                _ = try host.first(account.postbox.transaction { tx in
                    tx.updatePeerCachedData(peerIds: [peer()]) { _, _ in CachedUserData().withUpdatedStarGiftsCount(a["count"] as? Int32) }
                })
            case "counts":
                let ids = (a["peers"] as! [Int64]).map(PeerId.init)
                trace.append(try host.first(account.postbox.transaction { tx in ids.map { (tx.getPeerCachedData(peerId: $0) as? CachedUserData)?.starGiftsCount as Any } }))
            case "peer":
                trace.append(try host.first(account.postbox.transaction { $0.getPeer(peer())?.id.toInt64() }) as Any)
            case "catalog":
                let list = try host.first(_internal_cachedStarGifts(postbox: account.postbox))
                trace.append(list.map { [$0.hashValue, $0.items.map(linkedGiftCatalogItem)] as [Any] } as Any)
            case "sync":
                let result = try host.first(synchronizeStarGiftsOnce(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, sendsHash: a["hash"] as! Bool))
                switch result {
                case let .answered(next): trace.append(["answered", next as Any] as [Any])
                case .failed: trace.append("failed")
                case .refused: trace.append("refused")
                }
            case "unique":
                trace.append(try event(_internal_getUniqueStarGift(account: account, slug: slug()), value: linkedGiftUnique))
            case "cachedUnique":
                trace.append(try host.first(_internal_cachedUniqueStarGift(account: account, slug: slug())).map(linkedGiftUnique) as Any)
            case "unlisted":
                let attributes = try (a["attributes"] as! [GiftFields]).map { f -> ResaleGiftsContext.Attribute in
                    switch f["type"] as! String {
                    case "model": return .model(f["id"] as! Int64)
                    case "pattern": return .pattern(f["id"] as! Int64)
                    case "backdrop": return .backdrop(f["id"] as! Int32)
                    default: throw CocoaError(.coderInvalidValue)
                    }
                }
                let page = try host.first(_internal_getUnlistedStarGifts(account: account, giftIds: a["ids"] as! [Int64], attributes: attributes, offerable: a["offerable"] as! Bool, offset: a["offset"] as! String, limit: a["limit"] as! Int32))
                trace.append(page.map { p -> [Any] in [p.gifts.map { [$0.id, $0.slug] as [Any] }, p.count, p.nextOffset as Any] } as Any)
            case "value":
                let info = try host.first(_internal_getUniqueStarGiftValueInfo(account: account, slug: slug()))
                trace.append(info.map { i -> [Any] in
                    [i.isLastSaleOnFragment, i.valueIsAverage, i.value, i.currency, i.initialSaleDate, i.initialSaleStars, i.initialSalePrice,
                     i.lastSaleDate as Any, i.lastSalePrice as Any, i.floorPrice as Any, i.averagePrice as Any, i.listedCount as Any,
                     i.fragmentListedCount as Any, i.fragmentListedUrl as Any]
                } as Any)
            case "preview", "withAttributes":
                if let indices = a["indices"] as? [Int] {
                    preview = preview.map { current in current.withAttributes(indices.map { current.attributes[$0] }) }
                } else {
                    preview = try host.first(_internal_starGiftUpgradePreview(account: account, giftId: a["id"] as! Int64))
                }
                trace.append(try preview.map { p -> [Any] in
                    [try p.attributes.map(linkedGiftAttribute), p.prices.map { [Int64($0.date), $0.stars] }, p.nextPrices.map { [Int64($0.date), $0.stars] }]
                } as Any)
            case "attributes":
                let values = Atomic<[[StarGift.UniqueGift.Attribute]?]>(value: [])
                let signal = _internal_getStarGiftUpgradeAttributes(account: account, giftId: a["id"] as! Int64)
                let ended = try host.terminal(signal |> beforeNext { item in _ = values.modify { $0 + [item] } })
                let items = try values.with { $0 }.map { try $0?.map(linkedGiftAttribute) as Any }
                trace.append([ended, items] as [Any])
            case "cachedAttributes":
                let key = ValueBoxKey(length: 8)
                key.setInt64(0, value: a["id"] as! Int64)
                let id = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedGiftUpgradesAttributes, key: key)
                let cached = try host.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: id)?.get(CachedStartGiftUpgradeAttributes.self)?.attributes })
                trace.append(try cached?.map(linkedGiftAttribute) as Any)
            case "canSend":
                switch try host.first(_internal_checkCanSendStarGift(account: account, giftId: a["id"] as! Int64)) {
                case .available: trace.append("available")
                case .failed: trace.append("failed")
                case let .unavailable(text, entities): trace.append(["unavailable", text, try linkedGiftEntities(entities)] as [Any])
                }
            case "convert": trace.append(try host.terminal(_internal_convertStarGift(account: account, reference: ref())))
            case "delete": trace.append(try host.terminal(_internal_deleteStarGift(account: account, reference: ref())))
            case "save": trace.append(try host.terminal(_internal_updateStarGiftAddedToProfile(account: account, reference: ref(), added: a["added"] as! Bool)))
            case "pin": trace.append(try host.terminal(_internal_updateStarGiftsPinnedToTop(account: account, peerId: peer(), references: refs())))
            case "display": trace.append(try host.terminal(_internal_displayStarGift(account: account, peerId: (a["peer"] as? Int64).map(PeerId.init), slug: slug())))
            case "toggle": trace.append(try host.terminal(_internal_toggleStarGiftsNotifications(account: account, peerId: peer(), enabled: a["enabled"] as! Bool)))
            case "deposit":
                trace.append(try event(_internal_depositStarGift(account: account, peerId: peer(), slug: slug(), hideSender: a["hide"] as! Bool)) {
                    [$0.nftAddress, Array($0.payload), $0.amount] as [Any]
                })
            case "resale": trace.append(try finish(_internal_updateStarGiftResalePrice(account: account, reference: ref(), price: price())))
            case "transfer": trace.append(try finish(_internal_transferStarGift(account: account, prepaid: a["prepaid"] as! Bool, reference: ref(), peerId: peer())))
            case "buy":
                let entities = try a["entities"].map { try JSONDecoder().decode([MessageTextEntity].self, from: JSONSerialization.data(withJSONObject: $0)) }
                trace.append(try finish(_internal_buyStarGift(account: account, slug: slug(), peerId: peer(), price: price(), hideName: a["hide"] as! Bool, text: a["text"] as? String, entities: entities)))
            case "craft":
                trace.append(try event(_internal_craftStarGift(account: account, references: refs())) { try linkedGiftUpdate($0, details: a["details"] as! Bool) })
            case "upgrade":
                trace.append(try event(_internal_upgradeStarGift(account: account, formId: a["form"] as? Int64, reference: ref(), keepOriginalInfo: a["keep"] as! Bool)) { try linkedGiftUpdate($0, details: a["details"] as! Bool) })
            default: throw CocoaError(.coderInvalidValue)
            }
        }
        for method in replies.keys { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
