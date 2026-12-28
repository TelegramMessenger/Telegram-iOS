#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func profileCode(_ item: ProfileGiftsContext.State.StarGift) -> String {
    var code: String
    switch item.gift {
    case let .generic(gift): code = "g\(gift.id)"
    case let .unique(gift): code = gift.slug
    }
    switch item.reference {
    case let .peer(_, id): code += "#\(id)"
    case let .message(messageId): code += "#m\(messageId.id)"
    case let .slug(slug): code += "#\(slug)"
    case .none: code += "#-"
    }
    if item.pinnedToTop { code += "*" }
    if !item.savedToProfile { code += "~" }
    if case let .unique(gift) = item.gift {
        for price in gift.resellAmounts ?? [] {
            code += "$\(price.amount.value)/\(price.currency.rawValue)"
        }
        if gift.resellForTonOnly { code += "t" }
        code += String(repeating: "i", count: gift.attributes.filter { $0.attributeType == .originalInfo }.count)
    }
    if let from = item.fromPeer { code += "<\(from.id.id._internalGetInt64Value())" }
    return code
}

private func profileState(_ state: ProfileGiftsContext.State) -> [Any] {
    let data: Any
    switch state.dataState {
    case .loading: data = "loading"
    case let .ready(canLoadMore, nextOffset): data = [canLoadMore, nextOffset as Any] as [Any]
    }
    return [state.filter.rawValue, state.sorting == .date ? "date" : "value", state.gifts.map(profileCode), state.filteredGifts.map(profileCode), state.count as Any, data, state.notificationsEnabled as Any]
}

func observeLinkedPayProfile(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var emissions: [Any] = []
    var outcomes: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let replies = input["replies"] as! [String: [Any]]
        var held: [DispatchGroup] = []
        defer { held.forEach { $0.leave() } }
        var heldByMethod: [String: DispatchGroup] = [:]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                if let fields = value as? [String: [UInt8]] {
                    let group = DispatchGroup()
                    group.enter()
                    held.append(group)
                    heldByMethod[method] = group
                    return .after(group, delay: .milliseconds(0), Data(fields["held"]!))
                }
                return .value(Data(value as! [UInt8]))
            })
        }
        try host.seedUsers([1000, 55], in: account)
        var context: ProfileGiftsContext?
        var stash: [ProfileGiftsContext.State.StarGift] = []
        let disposable = MetaDisposable()
        defer { disposable.dispose() }
        func reference(_ value: Any) -> StarGiftReference {
            let fields = value as! [Any]
            switch fields[0] as! String {
            case "peer": return .peer(peerId: context!.peerId, id: fields[1] as! Int64)
            case "msg": return .message(messageId: MessageId(peerId: PeerId(0), namespace: Namespaces.Message.Cloud, id: Int32(fields[1] as! Int)))
            default: return .slug(slug: fields[1] as! String)
            }
        }
        func references(_ value: Any) -> [StarGiftReference] {
            (value as! [Any]).map(reference)
        }
        func amount(_ value: Any) -> CurrencyAmount? {
            guard let fields = value as? [Int64] else { return nil }
            return CurrencyAmount(amount: StarsAmount(value: fields[0], nanos: 0), currency: fields[1] == 1 ? .ton : .stars)
        }
        func listed(_ index: Int) -> ProfileGiftsContext.State.StarGift {
            context!.currentState!.gifts[index]
        }
        func outcome<T, E>(_ signal: Signal<T, E>, _ describe: @escaping (T) -> String = { _ in "value" }) throws -> String {
            var values: [String] = []
            let result = try host.first(signal
            |> map { value -> String? in
                values.append(describe(value))
                return nil
            }
            |> then(Signal<String?, E>.single("ok"))
            |> `catch` { error -> Signal<String?, NoError> in
                if let error = error as? BuyStarGiftError, case let .priceChanged(price) = error {
                    return .single("priceChanged \(price.amount.value) \(price.currency.rawValue)")
                }
                return .single(String(describing: error))
            }
            |> filter { $0 != nil })
            return (values + [result!]).joined(separator: " ")
        }
        func wait(_ count: Int) throws {
            let deadline = Date(timeIntervalSinceNow: 20)
            while emissions.count < count {
                guard Date() < deadline else { throw CocoaError(.userCancelled) }
                _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            }
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "open":
                let filter = ProfileGiftsContext.Filters(rawValue: Int32(a[3] as! Int))
                context = ProfileGiftsContext(account: account, peerId: PeerId(a[1] as! Int64), collectionId: (a[2] as? Int).map { Int32($0) }, sorting: a[4] as! String == "date" ? .date : .value, filter: filter, limit: Int32(a[5] as! Int))
                disposable.set(context!.state.start(next: { emissions.append(profileState($0)) }))
            case "wait": try wait(a[1] as! Int)
            case "release": held.removeFirst().leave()
            case "requests":
                let deadline = Date(timeIntervalSinceNow: 20)
                while engine.payloads(a[1] as! String).count < a[2] as! Int {
                    guard Date() < deadline else { throw CocoaError(.userCancelled) }
                    _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
                }
            case "more": context!.loadMore()
            case "reload": context!.reload()
            case "filter": context!.updateFilter(.init(rawValue: Int32(a[1] as! Int)))
            case "sorting": context!.updateSorting(a[1] as! String == "date" ? .date : .value)
            case "save": context!.updateStarGiftAddedToProfile(reference: reference(a[1]), added: a[2] as! Bool)
            case "pin": context!.updateStarGiftPinnedToTop(reference: reference(a[1]), pinnedToTop: a[2] as! Bool)
            case "pinned": context!.updatePinnedToTopStarGifts(references: references(a[1]))
            case "convert": context!.convertStarGift(reference: reference(a[1]))
            case "delete": context!.deleteStarGift(reference: reference(a[1]))
            case "removeRefs": context!.removeStarGifts(references: references(a[1]))
            case "reorder": context!.reorderStarGifts(references: references(a[1]))
            case "stash": stash.append(listed(a[1] as! Int))
            case "insert":
                context!.insertStarGifts(gifts: stash, afterPinned: a[1] as! Bool)
                stash = []
            case "remove": context!.removeStarGift(gift: listed(a[1] as! Int).gift)
            case "local":
                guard case let .unique(gift) = listed(a[1] as! Int).gift else { throw CocoaError(.featureUnsupported) }
                context!.updateUniqueGiftLocally(reference: reference(a[2]), gift: gift.withResellAmounts(amount(a[3]).map { [$0] }), confirmed: a[4] as! Bool)
            case "toggle": context!.toggleStarGiftsNotifications(enabled: a[1] as! Bool)
            case "transfer": outcomes.append(try outcome(context!.transferStarGift(prepaid: a[1] as! Bool, reference: reference(a[2]), peerId: PeerId(a[3] as! Int64))))
            case "buy": outcomes.append(try outcome(context!.buyStarGift(slug: a[1] as! String, peerId: PeerId(a[2] as! Int64), price: amount(a[3]))))
            case "price": outcomes.append(try outcome(context!.updateStarGiftResellPrice(reference: reference(a[1]), price: amount(a[2]), id: a[3] as? Int64)))
            case "drop": outcomes.append(try outcome(context!.dropOriginalDetails(reference: reference(a[1]))))
            case "upgrade": outcomes.append(try outcome(context!.upgradeStarGift(formId: a[1] as? Int64, reference: reference(a[2]), keepOriginalInfo: a[3] as! Bool), profileCode))
            case "withdraw": outcomes.append(try outcome(context!.withdrawStarGift(reference: reference(a[1]), keepOnProfile: a[2] as! Bool, password: nil)))
            case "cache":
                let entry = giftsEntryId(peerId: context!.peerId, collectionId: context!.collectionId)
                outcomes.append(try host.first(account.postbox.transaction { transaction -> Any in
                    guard let cached = transaction.retrieveItemCacheEntry(id: entry)?.get(CachedProfileGifts.self) else {
                        return NSNull()
                    }
                    cached.render(transaction: transaction)
                    return [cached.count, cached.notificationsEnabled as Any, cached.gifts.map(profileCode)] as [Any]
                }))
            case "token":
                let token = TemporaryTwoStepPasswordToken(token: Data(a[1] as! [UInt8]), validUntilDate: Int32.max, requiresBiometrics: false)
                _ = try host.first(account.postbox.transaction { transaction in
                    let key = ValueBoxKey(length: 1)
                    key.setUInt8(0, value: 1)
                    if let entry = CodableEntry(token) {
                        transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedTwoStepToken, key: key), entry: entry)
                    }
                })
            case "seedChannel":
                let id = PeerId(a[1] as! Int64)
                let channel = TelegramChannel(id: id, accessHash: .personal(5), title: "C", username: nil, photo: [], creationDate: 1,
                    version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil,
                    adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                    backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                    subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil,
                    linkedCommunityId: nil)
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
                    transaction.updatePeerCachedData(peerIds: [id], update: { _, _ in
                        CachedChannelData().withUpdatedStarGiftsCount(Int32(a[2] as! Int))
                    })
                })
            case "channelCount":
                let id = PeerId(a[1] as! Int64)
                let expected = Int32(a[2] as! Int)
                let deadline = Date(timeIntervalSinceNow: 20)
                var count: Int32?
                repeat {
                    count = try host.first(account.postbox.transaction { transaction -> Int32 in
                        (transaction.getPeerCachedData(peerId: id) as? CachedChannelData)?.starGiftsCount ?? -1
                    })
                } while count != expected && Date() < deadline
                outcomes.append(Int(count!))
            case "released":
                let ended = Atomic<[String]>(value: [])
                func started<T, E>(_ signal: Signal<T, E>) -> Disposable {
                    signal.start(next: { _ in _ = ended.modify { $0 + ["value"] } },
                        error: { error in _ = ended.modify { $0 + [String(describing: error)] } },
                        completed: { _ = ended.modify { $0 + ["ok"] } })
                }
                func spin(until done: () -> Bool) throws {
                    let deadline = Date(timeIntervalSinceNow: 20)
                    while !done() {
                        guard Date() < deadline else { throw CocoaError(.userCancelled) }
                        _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
                    }
                }
                let method: String
                let running: Disposable
                switch a[1] as! String {
                case "withdraw":
                    method = "payments.withdrawStarGift"
                    running = started(context!.withdrawStarGift(reference: reference(a[2]), keepOnProfile: a[3] as! Bool, password: nil))
                case "buy":
                    method = "payments.sendStarsForm"
                    running = started(context!.buyStarGift(slug: a[2] as! String, peerId: PeerId(a[3] as! Int64), price: nil))
                default:
                    method = "payments.upgradeStarGift"
                    running = started(context!.upgradeStarGift(formId: nil, reference: reference(a[2]), keepOriginalInfo: false))
                }
                defer { running.dispose() }
                try spin { !engine.payloads(method).isEmpty }
                disposable.set(nil)
                context = nil
                var drained = false
                DispatchQueue.main.async { drained = true }
                try spin { drained }
                let group = heldByMethod[method]!
                held.removeAll { $0 === group }
                group.leave()
                try spin { ended.with { !$0.isEmpty } }
                outcomes.append(ended.with { $0.joined(separator: " ") })
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
        context = nil
    }
    return ["states": emissions, "outcomes": outcomes, "requests": requests]
}
#endif
