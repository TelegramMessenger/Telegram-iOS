#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias AuctionFields = [String: Any]
private typealias AuctionState = GiftAuctionContext.State
private typealias ProfileGift = ProfileGiftsContext.State.StarGift

private struct LinkedCollectionStorage: Codable {
    let collections: [StarGiftCollection]
}

private func auctionRead<T>(_ input: Any?) throws -> T {
    guard let value = input as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func auctionOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func auctionPeer(_ input: Any?) throws -> PeerId {
    let value: Int64 = try auctionRead(input)
    return PeerId(value)
}

private func auctionBytes(_ input: Any?) throws -> Data {
    let bytes: [UInt8] = try auctionRead(input)
    return Data(bytes)
}

private func auctionApi<T>(_ input: Any?) throws -> T {
    let parsed = try Api.parse(TelegramApi.Buffer(data: auctionBytes(input)))
    guard let value = parsed as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func auctionReference(_ fields: AuctionFields) throws -> StarGiftAuctionReference {
    switch fields["kind"] as? String {
    case "id": return try .giftId(auctionRead(fields["id"]))
    case "slug": return try .slug(auctionRead(fields["slug"]))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func auctionGift(_ input: Any?) throws -> StarGift {
    let api: Api.StarGift = try auctionApi(input)
    guard let gift = StarGift(apiStarGift: api) else { throw CocoaError(.fileReadCorruptFile) }
    return gift
}

private func auctionState(_ input: Any?, peers: [PeerId: Peer]) throws -> AuctionState.AuctionState? {
    let api: Api.StarGiftAuctionState = try auctionApi(input)
    return AuctionState.AuctionState(apiAuctionState: api, peers: peers)
}

private func auctionMine(_ input: Any?) throws -> AuctionState.MyState {
    if let fields = input as? AuctionFields {
        return try AuctionState.MyState(isReturned: auctionRead(fields["returned"]), bidAmount: fields["bid"] as? Int64,
            bidDate: fields["date"] as? Int32, minBidAmount: fields["minimum"] as? Int64,
            bidPeerId: (fields["peer"] as? Int64).map { PeerId($0) }, acquiredCount: auctionRead(fields["acquired"]))
    }
    let api: Api.StarGiftAuctionUserState = try auctionApi(input)
    return AuctionState.MyState(apiAuctionUserState: api)
}

private func auctionStateValue(_ state: AuctionState.AuctionState) -> AuctionFields {
    switch state {
    case let .ongoing(version, start, end, minimum, bids, bidders, next, remaining, current, total, rounds, last):
        let roundValues = rounds.map { round -> [Any] in
            switch round {
            case .generic: return [round.num, round.duration]
            case let .extendable(_, _, top, window): return [round.num, round.duration, top, window]
            }
        }
        let bidValues = bids.map { [$0.position, $0.amount, $0.date] as [Any] }
        return ["kind": "ongoing", "version": version, "start": start, "end": end, "minimum": minimum, "bids": bidValues,
            "bidders": bidders.map { $0.id.toInt64() }, "next": next, "remaining": remaining, "current": current,
            "total": total, "rounds": roundValues, "last": last]
    case let .finished(start, end, average, listed, fragmentCount, fragmentURL):
        return ["kind": "finished", "start": start, "end": end, "average": average,
            "listed": auctionOptional(listed), "fragmentCount": auctionOptional(fragmentCount), "fragmentURL": auctionOptional(fragmentURL)]
    }
}

private func auctionMineValue(_ mine: AuctionState.MyState) -> AuctionFields {
    ["returned": mine.isReturned, "bid": auctionOptional(mine.bidAmount), "date": auctionOptional(mine.bidDate),
        "minimum": auctionOptional(mine.minBidAmount), "peer": auctionOptional(mine.bidPeerId?.toInt64()), "acquired": mine.acquiredCount]
}

private func auctionStatus(_ value: GiftAuctionContext) -> AuctionFields {
    ["gift": value.gift.giftId, "active": value.isActive, "upcoming": value.isUpcoming, "finished": value.isFinished,
        "bidPeer": auctionOptional(value.currentBidPeerId?.toInt64())]
}

private func auctionStateSummary(_ value: AuctionState) -> [Any] {
    [value.gift.giftId, auctionOptional(value.myState.bidAmount)]
}

private func auctionFileValue(_ file: TelegramMediaFile) -> AuctionFields {
    let resource = file.resource as? CloudDocumentMediaResource
    return ["id": file.fileId.id, "namespace": file.fileId.namespace, "mime": file.mimeType, "size": auctionOptional(file.size),
        "resource": auctionOptional(resource.map {
            ["dc": $0.datacenterId, "id": $0.fileId, "hash": $0.accessHash, "reference": auctionOptional($0.fileReference.map { Array($0) }),
                "filename": auctionOptional($0.fileName)] as AuctionFields
        })]
}

private func auctionCollectionValue(_ value: StarGiftCollection) -> AuctionFields {
    ["id": value.id, "title": value.title, "icon": auctionOptional(value.icon.map(auctionFileValue)), "count": value.count, "hash": value.hash]
}

private func auctionLocalCollection(_ fields: AuctionFields) throws -> StarGiftCollection {
    let icon: TelegramMediaFile?
    if let file = fields["icon"] as? AuctionFields {
        let id: Int64 = try auctionRead(file["id"])
        let namespace: Int32 = try auctionRead(file["namespace"])
        let mime: String = try auctionRead(file["mime"])
        icon = TelegramMediaFile(fileId: MediaId(namespace: namespace, id: id), partialReference: nil,
            resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
            mimeType: mime, size: file["size"] as? Int64, attributes: [], alternativeRepresentations: [])
    } else {
        icon = nil
    }
    return try StarGiftCollection(id: auctionRead(fields["id"]), title: auctionRead(fields["title"]), icon: icon,
        count: auctionRead(fields["count"]), hash: auctionRead(fields["hash"]))
}

private func auctionCollection(_ fields: AuctionFields) throws -> StarGiftCollection {
    if let json = fields["json"] {
        return try JSONDecoder().decode(StarGiftCollection.self, from: auctionBytes(json))
    }
    if let bytes = fields["api"] {
        let parsed: Api.StarGiftCollection = try auctionApi(bytes)
        guard let value = StarGiftCollection(apiStarGiftCollection: parsed) else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }
    return try auctionLocalCollection(fields)
}

private func auctionCollectionKey(_ peer: PeerId) -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 8)
    key.setInt64(0, value: peer.toInt64())
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedProfileGiftsCollections, key: key)
}

private func auctionSavedReference(_ fields: AuctionFields) throws -> StarGiftReference {
    switch fields["kind"] as? String {
    case "peer": return try .peer(peerId: auctionPeer(fields["peer"]), id: auctionRead(fields["id"]))
    case "slug": return try .slug(slug: auctionRead(fields["slug"]))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func auctionSavedReferenceValue(_ reference: StarGiftReference?) -> Any {
    switch reference {
    case let .peer(peer, id): return ["peer", peer.toInt64(), id] as [Any]
    case let .slug(slug): return ["slug", slug]
    case let .message(id): return ["message", id.peerId.toInt64(), id.namespace, id.id] as [Any]
    case nil: return NSNull()
    }
}

private func auctionProfileGift(_ fields: AuctionFields) throws -> ProfileGift {
    try ProfileGift(gift: auctionGift(fields["gift"]), reference: (fields["reference"] as? AuctionFields).map(auctionSavedReference),
        fromPeer: nil, date: auctionRead(fields["date"]), text: fields["text"] as? String, entities: nil,
        nameHidden: auctionRead(fields["hidden"]), savedToProfile: auctionRead(fields["saved"]), pinnedToTop: auctionRead(fields["pinned"]),
        convertStars: nil, canUpgrade: false, canExportDate: nil, upgradeStars: nil, transferStars: nil, canTransferDate: nil,
        canResaleDate: nil, collectionIds: fields["collections"] as? [Int32], prepaidUpgradeHash: nil, upgradeSeparate: false,
        dropOriginalDetailsStars: nil, number: fields["number"] as? Int32, isRefunded: false, canCraftAt: nil)
}

private func auctionProfileGiftValue(_ value: ProfileGift) -> AuctionFields {
    ["id": value.gift.giftId, "reference": auctionSavedReferenceValue(value.reference), "pinned": value.pinnedToTop,
        "collections": auctionOptional(value.collectionIds)]
}

private func auctionReferences(_ input: Any?) throws -> [StarGiftReference] {
    let entries: [AuctionFields] = try auctionRead(input)
    return try entries.map(auctionSavedReference)
}

private func auctionGifts(_ input: Any?) throws -> [ProfileGift] {
    let entries: [AuctionFields] = try auctionRead(input)
    return try entries.map(auctionProfileGift)
}

private func auctionMutation(_ fields: AuctionFields) throws -> ProfileGiftsCollectionsContext.UpdateAction {
    switch fields["kind"] as? String {
    case "title": return try .updateTitle(auctionRead(fields["title"]))
    case "add": return try .addGifts(auctionGifts(fields["gifts"]))
    case "remove": return try .removeGifts(auctionReferences(fields["references"]))
    case "reorder": return try .reorderGifts(auctionReferences(fields["references"]))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func auctionAcquired(_ value: GiftAuctionAcquiredGift) -> AuctionFields {
    let entities = value.entities?.map { entity -> [Any] in
        [String(describing: entity.type).lowercased(), entity.range.lowerBound, entity.range.upperBound]
    }
    return ["peer": value.peer.id.toInt64(), "hidden": value.nameHidden, "date": value.date, "amount": value.bidAmount,
        "round": value.round, "position": value.position, "text": auctionOptional(value.text), "entities": auctionOptional(entities),
        "number": auctionOptional(value.number)]
}

private func auctionReply(_ value: Any) throws -> ScriptedEngine.Reply {
    if let error = value as? String { return .error(error) }
    return try .value(auctionBytes(value))
}

private final class LinkedAuctionBinding {
    let account: Account
    let engine: ScriptedEngine
    let host: OfflineAccountCase
    var contexts: [String: GiftAuctionContext] = [:]
    var manager: GiftAuctionsManager?
    var collections: [String: ProfileGiftsCollectionsContext] = [:]
    var children: [String: ProfileGiftsContext] = [:]

    init(account: Account, engine: ScriptedEngine, host: OfflineAccountCase) {
        self.account = account
        self.engine = engine
        self.host = host
    }

    func run(_ fields: AuctionFields) throws -> Any? {
        func name() throws -> String { try auctionRead(fields["name"]) }
        func context() throws -> GiftAuctionContext { try auctionRead(contexts[name()]) }
        func collection() throws -> ProfileGiftsCollectionsContext { try auctionRead(collections[name()]) }
        func collectionId() throws -> Int32 { try auctionRead(fields["id"]) }
        let op: String = try auctionRead(fields["op"])
        switch op {
        case "reference":
            let reference = try auctionReference(auctionRead(fields["reference"]))
            switch reference.apiAuction {
            case let .inputStarGiftAuction(value): return ["id", value.giftId] as [Any]
            case let .inputStarGiftAuctionSlug(value): return ["slug", value.slug]
            }
        case "model":
            let ids: [Int64] = try auctionRead(fields["peers"])
            let peers: [PeerId: Peer] = Dictionary(uniqueKeysWithValues: ids.map { (PeerId($0), host.fixtureUser($0)) })
            guard let auction = try auctionState(fields["auction"], peers: peers) else { return NSNull() }
            let model = try AuctionState(gift: auctionGift(fields["gift"]), auctionState: auction, myState: auctionMine(fields["mine"]))
            let proposals: [AuctionFields] = try auctionRead(fields["proposals"])
            let ranks = proposals.map { proposal in
                let rank = model.getPlace(myBid: proposal["bid"] as? Int64, myBidDate: proposal["date"] as? Int32)
                return auctionOptional(rank.map { [$0.place, $0.isApproximate] as [Any] })
            }
            return ["auction": auctionStateValue(auction), "start": model.startDate, "end": model.endDate,
                "place": auctionOptional(model.place), "ranks": ranks] as AuctionFields
        case "myState":
            return try auctionMineValue(auctionMine(fields["mine"]))
        case "decodeCollection":
            do {
                return try auctionCollectionValue(auctionCollection(auctionRead(fields["collection"])))
            } catch let DecodingError.keyNotFound(key, _) {
                return ["error": "keyNotFound", "key": key.stringValue]
            }
        case "compareCollections":
            return try auctionCollection(auctionRead(fields["first"])) == auctionCollection(auctionRead(fields["second"]))
        case "encodeCollection":
            let collection = try auctionCollection(auctionRead(fields["collection"]))
            let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(collection))
            let values: AuctionFields = try auctionRead(encoded)
            return ["keys": values.keys.sorted(), "id": auctionOptional(values["id"]), "title": auctionOptional(values["title"]),
                "count": auctionOptional(values["count"]), "hash": auctionOptional(values["hash"])] as AuctionFields
        case "collectionRoundTrip":
            let entries: [AuctionFields] = try auctionRead(fields["collections"])
            let values = try entries.map(auctionCollection)
            let input = LinkedCollectionStorage(collections: values)
            guard let stored = CodableEntry(input)?.get(LinkedCollectionStorage.self) else { return NSNull() }
            return stored.collections.map(auctionCollectionValue)
        case "startAuction":
            let gift = try auctionGift(fields["gift"])
            contexts[try name()] = GiftAuctionContext(account: account, gift: gift)
        case "auctionLoad":
            try context().load()
        case "auctionState":
            let value = try context()
            var signal = value.state
            if let acquired = fields["acquired"] as? Int32 {
                signal = signal |> filter { $0?.myState.acquiredCount == acquired }
            }
            guard let state = try host.first(signal) else { return NSNull() }
            return ["auction": auctionStateValue(state.auctionState), "mine": auctionMineValue(state.myState),
                "gift": state.gift.giftId, "title": state.gift.title, "status": auctionStatus(value)] as AuctionFields
        case "updateAuctionState":
            guard let state = try auctionState(fields["auction"], peers: [:]) else { throw CocoaError(.fileReadCorruptFile) }
            try context().updateAuctionState(state)
        case "updateMyState":
            try context().updateMyState(auctionMine(fields["mine"]))
        case "startManager":
            manager = GiftAuctionsManager(account: account)
        case "reloadManager":
            let manager: GiftAuctionsManager = try auctionRead(self.manager)
            manager.reload()
        case "managerState":
            let manager: GiftAuctionsManager = try auctionRead(self.manager)
            var signal = manager.state
            if let count = fields["count"] as? Int {
                signal = signal |> filter { $0.count == count }
            }
            return try host.first(signal).map(auctionStateSummary)
        case "lookup":
            let name = try name()
            let manager: GiftAuctionsManager = try auctionRead(self.manager)
            let reference = try auctionReference(auctionRead(fields["reference"]))
            let found = try host.first(manager.auctionContext(for: reference))
            contexts[name] = found
            return auctionOptional(found.map(auctionStatus))
        case "replaceAuction":
            let source: String = try auctionRead(fields["source"])
            let previous: GiftAuctionContext = try auctionRead(contexts[source])
            guard let state = try host.first(previous.state) else { throw CocoaError(.fileReadCorruptFile) }
            let mine = try auctionMine(fields["mine"])
            let replacement = GiftAuctionContext(account: account, gift: previous.gift,
                initialAuctionState: state.auctionState, initialMyState: mine, initialTimeout: fields["timeout"] as? Int32)
            let manager: GiftAuctionsManager = try auctionRead(self.manager)
            manager.storeAuctionContext(auctionContext: replacement)
            contexts[try name()] = replacement
        case "sameAuction":
            let other: String = try auctionRead(fields["other"])
            let value: GiftAuctionContext = try auctionRead(contexts[other])
            return try context() === value
        case "acquired":
            let id: Int64 = try auctionRead(fields["id"])
            return try host.first(TelegramEngine(account: account).payments.getGiftAuctionAcquiredGifts(giftId: id)).map(auctionAcquired)
        case "storedPeer":
            let id = try auctionPeer(fields["peer"])
            return try host.first(account.postbox.transaction { tx -> Any in
                if let user = tx.getPeer(id) as? TelegramUser {
                    return auctionOptional(user.firstName)
                }
                if let group = tx.getPeer(id) as? TelegramGroup {
                    return group.title
                }
                return NSNull()
            })
        case "startCollections":
            let peer = try auctionPeer(fields["peer"])
            collections[try name()] = ProfileGiftsCollectionsContext(account: account, peerId: peer, allGiftsContext: nil)
        case "reloadCollections":
            try collection().reload()
        case "collections":
            let context = try collection()
            let loading = fields["loading"] as? Bool
            let ids = fields["ids"] as? [Int32]
            let state = try host.first(context.state |> filter { state in
                (loading.map { $0 == state.isLoading } ?? true) && (ids.map { $0 == state.collections.map(\.id) } ?? true)
            })
            return state.collections.map(auctionCollectionValue)
        case "seedCollections":
            let entries: [AuctionFields] = try auctionRead(fields["collections"])
            let values = try entries.map(auctionCollection)
            let key = try auctionCollectionKey(auctionPeer(fields["peer"]))
            guard let entry = CodableEntry(LinkedCollectionStorage(collections: values)) else { throw CocoaError(.fileWriteUnknown) }
            return try host.terminal(account.postbox.transaction { $0.putItemCacheEntry(id: key, entry: entry) })
        case "cachedCollections":
            let key = try auctionCollectionKey(auctionPeer(fields["peer"]))
            return try host.first(account.postbox.transaction { tx -> Any in
                auctionOptional(tx.retrieveItemCacheEntry(id: key)?.get(LinkedCollectionStorage.self)?.collections.map(auctionCollectionValue))
            })
        case "createCollection":
            let values = try collection().createCollection(title: auctionRead(fields["title"]), starGifts: auctionGifts(fields["gifts"]))
            return try auctionOptional(host.first(values).map(auctionCollectionValue))
        case "updateCollection":
            let entries: [AuctionFields] = try auctionRead(fields["mutations"])
            let values = try collection().updateCollection(id: collectionId(), actions: entries.map(auctionMutation))
            return try auctionOptional(host.first(values).map(auctionCollectionValue))
        case "addGifts":
            let values = try collection().addGifts(id: collectionId(), gifts: auctionGifts(fields["gifts"]))
            return try auctionOptional(host.first(values).map(auctionCollectionValue))
        case "removeGifts":
            let values = try collection().removeGifts(id: collectionId(), gifts: auctionReferences(fields["references"]))
            return try auctionOptional(host.first(values).map(auctionCollectionValue))
        case "reorderGifts":
            let values = try collection().reorderGifts(id: collectionId(), gifts: auctionReferences(fields["references"]))
            return try auctionOptional(host.first(values).map(auctionCollectionValue))
        case "renameCollection":
            let values = try collection().renameCollection(id: collectionId(), title: auctionRead(fields["title"]))
            return try auctionOptional(host.first(values).map(auctionCollectionValue))
        case "reorderCollections":
            return try host.first(collection().reorderCollections(order: auctionRead(fields["order"])))
        case "deleteCollection":
            return try host.first(collection().deleteCollection(id: collectionId()))
        case "child":
            let name: String = try auctionRead(fields["child"])
            children[name] = try collection().giftsContextForCollection(id: collectionId())
        case "sameChild":
            let first: String = try name()
            let second: String = try auctionRead(fields["other"])
            let lhs: ProfileGiftsContext = try auctionRead(children[first])
            let rhs: ProfileGiftsContext = try auctionRead(children[second])
            return lhs === rhs
        case "childState":
            let childName = try name()
            let child: ProfileGiftsContext = try auctionRead(children[childName])
            var signal = child.state
            if fields["ready"] as? Bool == true {
                signal = signal |> filter { $0.dataState == .ready(canLoadMore: false, nextOffset: nil) }
            }
            if let references = fields["references"] as? [AuctionFields] {
                let parsed = try references.map(auctionSavedReference)
                signal = signal |> filter { $0.gifts.map(\.reference) == parsed.map(Optional.some) }
            }
            return try host.first(signal).gifts.map(auctionProfileGiftValue)
        case "cachedGifts":
            let key = try giftsEntryId(peerId: auctionPeer(fields["peer"]), collectionId: collectionId())
            return try host.first(account.postbox.transaction { tx in
                guard let cache = tx.retrieveItemCacheEntry(id: key)?.get(CachedProfileGifts.self) else { return NSNull() as Any }
                return ["count": cache.count, "gifts": cache.gifts.map(auctionProfileGiftValue)] as AuctionFields
            })
        case "waitRequests":
            let method: String = try auctionRead(fields["method"])
            let minimum: Int = try auctionRead(fields["count"])
            let engine = self.engine
            let signal = Signal<Never, NoError> { subscriber in
                let timer = DispatchSource.makeTimerSource(queue: .main)
                timer.schedule(deadline: .now(), repeating: .milliseconds(5))
                timer.setEventHandler {
                    if engine.payloads(method).count >= minimum { subscriber.putCompletion() }
                }
                timer.resume()
                return ActionDisposable { timer.cancel() }
            }
            return try host.terminal(signal)
        default:
            throw CocoaError(.featureUnsupported)
        }
        return nil
    }
}

func observeLinkedAuctions(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: AuctionFields = [:]
    try host.withAccount { account, engine in
        let users: [Int64] = try auctionRead(input["users"])
        if !users.isEmpty { try host.seedUsers(users, in: account) }
        let replies: [String: [Any]] = try auctionRead(input["replies"])
        for (method, values) in replies { engine.enqueue(method, try values.map(auctionReply)) }
        if let routes = input["routes"] as? [String: AuctionFields] {
            for (method, fields) in routes {
                let cases: [AuctionFields] = try auctionRead(fields["cases"])
                let values = try Dictionary(uniqueKeysWithValues: cases.map {
                    try (auctionBytes($0["request"]), auctionReply(auctionRead($0["reply"]) as Any))
                })
                let fallback = try auctionReply(auctionRead(fields["fallback"]) as Any)
                engine.route(method) { request in values[request] ?? fallback }
            }
        }
        let binding = LinkedAuctionBinding(account: account, engine: engine, host: host)
        let actions: [AuctionFields] = try auctionRead(input["actions"])
        let trace = try actions.compactMap(binding.run)
        let methods: [String] = try auctionRead(input["methods"])
        result = ["trace": trace,
            "payloads": Dictionary(uniqueKeysWithValues: methods.map { ($0, engine.payloads($0).map { Array($0) }) })]
    }
    return result
}
#endif
