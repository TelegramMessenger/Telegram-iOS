#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias LinkedAdsState = (interPostInterval: Int32?, messages: [Message], startDelay: Int32?, betweenDelay: Int32?)

private func linkedAdsRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedAdsOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedAdsNumber(_ value: Any) throws -> Int64 {
    try linkedAdsRequire(value as? NSNumber).int64Value
}

private func linkedAdsData(_ value: Any) throws -> Data {
    Data(try linkedAdsRequire(value as? [UInt8]))
}

private func linkedAdsChannel(_ id: Int64) -> TelegramChannel {
    let raw = PeerId(id).id._internalGetInt64Value()
    return TelegramChannel(id: PeerId(id), accessHash: .personal(raw + 2000), title: "Host \(raw)", username: nil, photo: [], creationDate: 1,
        version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil,
        adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func linkedAdsMedia(_ media: Media) -> [Any] {
    if let image = media as? TelegramMediaImage {
        return ["image", image.imageId.id, image.representations.map { [$0.dimensions.width, $0.dimensions.height] }]
    }
    if let contact = media as? TelegramMediaContact {
        return ["contact", contact.firstName, contact.lastName, contact.phoneNumber]
    }
    return ["other", String(describing: type(of: media))]
}

private func linkedAdsMessage(_ message: Message) throws -> [Any] {
    let ad = try linkedAdsRequire(message.attributes.compactMap { $0 as? AdMessageAttribute }.first)
    let entities = message.attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.first?.entities.map { [$0.range.lowerBound, $0.range.upperBound] }
    let author = try linkedAdsRequire(message.author as? TelegramChannel)
    var recommended = false
    if case .recommended = ad.messageType {
        recommended = true
    }
    return [
        [message.id.peerId.toInt64(), message.id.namespace, message.id.id] as [Any], message.timestamp, message.flags.rawValue, message.text,
        [author.id.toInt64(), author.title, linkedAdsOptional(author.nameColor?.rawValue), linkedAdsOptional(author.backgroundEmojiId)] as [Any],
        message.peers.map { $0.0.toInt64() }.sorted(),
        [Array(ad.opaqueId), recommended, ad.url, ad.buttonText, linkedAdsOptional(ad.sponsorInfo), linkedAdsOptional(ad.additionalInfo),
            ad.canReport, ad.hasContentMedia, linkedAdsOptional(ad.minDisplayDuration), linkedAdsOptional(ad.maxDisplayDuration)] as [Any],
        linkedAdsOptional(entities), message.media.map(linkedAdsMedia),
    ]
}

private struct LinkedAdsCachedEntry: Codable {
    var opaqueId: Data
    var messageType: Int32?
    var title: String
    var text: String
    var textEntities: [MessageTextEntity]
    var media: [Data]
    var contentMedia: [Data]
    var url: String
    var buttonText: String
}

private struct LinkedAdsCache: Codable {
    var timestamp: Int32
    var interPostInterval: Int32?
    var messages: [LinkedAdsCachedEntry]
}

private func linkedAdsCacheId(_ peerId: Int64) -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 8)
    key.setInt64(0, value: peerId)
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedAdMessageStates, key: key)
}

private func linkedAdsEntry(_ value: Any) throws -> SponsoredMessageEntry {
    let answer = try linkedAdsRequire(Api.parse(TelegramApi.Buffer(data: try linkedAdsData(value))) as? Api.messages.SponsoredMessages)
    guard case let .sponsoredMessages(data) = answer else { throw CocoaError(.coderReadCorrupt) }
    return try linkedAdsRequire(sponsoredMessageEntries(data.messages, mediaPeerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(1))).first)
}

private func linkedAdsPump(seconds: Double) {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private func linkedAdsWait(_ condition: String, _ ready: () throws -> Bool) throws {
    let deadline = Date().addingTimeInterval(30.0)
    while !(try ready()) {
        if Date() >= deadline {
            throw NSError(domain: "linkedAdsWait", code: 1, userInfo: [NSLocalizedDescriptionKey: "timed out waiting for \(condition)"])
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

func observeLinkedHistoryAds(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, engine in
        let channels = try (input["channels"] as? [Any] ?? []).map(linkedAdsNumber).map(linkedAdsChannel)
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            updatePeersCustom(transaction: transaction, peers: channels, update: { _, updated in updated })
            return true
        })
        let messages = TelegramEngine(account: account).messages
        var contexts: [String: AdMessagesHistoryContext] = [:]
        var states: [String: Atomic<[LinkedAdsState]>] = [:]
        var observers: [Disposable] = []
        defer {
            observers.forEach { $0.dispose() }
            contexts = [:]
            linkedAdsPump(seconds: 0.2)
        }
        for action in try linkedAdsRequire(input["actions"] as? [[Any]]) {
            switch try linkedAdsRequire(action.first as? String) {
            case "enqueue":
                let replies = try linkedAdsRequire(action[2] as? [Any]).map { value -> ScriptedEngine.Reply in
                    if let error = value as? String { return .error(error) }
                    return .value(try linkedAdsData(value))
                }
                engine.enqueue(try linkedAdsRequire(action[1] as? String), replies)
            case "open":
                let name = try linkedAdsRequire(action[1] as? String)
                let messageId = try (action[3] as? NSNumber).map { number in
                    MessageId(peerId: PeerId(try linkedAdsNumber(action[2])), namespace: Namespaces.Message.Cloud, id: number.int32Value)
                }
                let context = messages.adMessages(peerId: PeerId(try linkedAdsNumber(action[2])), messageId: messageId,
                    activateManually: try linkedAdsRequire(action[4] as? Bool))
                contexts[name] = context
                let collected = Atomic<[LinkedAdsState]>(value: [])
                states[name] = collected
                observers.append(context.state.start(next: { state in
                    _ = collected.modify { $0 + [state] }
                }))
            case "activate":
                try linkedAdsRequire(contexts[action[1] as? String ?? ""]).activate()
            case "remove":
                try linkedAdsRequire(contexts[action[1] as? String ?? ""]).remove(opaqueId: try linkedAdsData(action[2]))
            case "seen":
                try linkedAdsRequire(contexts[action[1] as? String ?? ""]).markAsSeen(opaqueId: try linkedAdsData(action[2]))
            case "click":
                try linkedAdsRequire(contexts[action[1] as? String ?? ""]).markAction(opaqueId: try linkedAdsData(action[2]),
                    media: try linkedAdsRequire(action[3] as? Bool), fullscreen: try linkedAdsRequire(action[4] as? Bool))
            case "awaitStates":
                let collected = try linkedAdsRequire(states[action[1] as? String ?? ""])
                let count = try linkedAdsRequire(action[2] as? Int)
                try linkedAdsWait("\(count) states of \(action[1])", { collected.with { $0.count } >= count })
            case "awaitRequests":
                let method = try linkedAdsRequire(action[1] as? String)
                let count = try linkedAdsRequire(action[2] as? Int)
                try linkedAdsWait("\(count) requests of \(method)", { engine.payloads(method).count >= count })
            case "settle":
                linkedAdsPump(seconds: 0.5)
            case "engineSeen":
                messages.markAdAsSeen(opaqueId: try linkedAdsData(action[1]))
            case "seed":
                let id = linkedAdsCacheId(try linkedAdsNumber(action[1]))
                let entries = try linkedAdsRequire(action[3] as? [[Any]]).map { entry in
                    LinkedAdsCachedEntry(opaqueId: try linkedAdsData(entry[0]), messageType: (entry[1] as? NSNumber)?.int32Value,
                        title: try linkedAdsRequire(entry[2] as? String), text: "body", textEntities: [], media: [], contentMedia: [],
                        url: "https://plain", buttonText: "Open")
                }
                let cache = LinkedAdsCache(timestamp: Int32(Date().timeIntervalSince1970) - Int32(try linkedAdsNumber(action[2])),
                    interPostInterval: 7, messages: entries)
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    guard let entry = CodableEntry(cache) else { return false }
                    transaction.putItemCacheEntry(id: id, entry: entry)
                    return true
                })
            case "awaitCache":
                let id = linkedAdsCacheId(try linkedAdsNumber(action[1]))
                let expected = try linkedAdsRequire(action[2] as? [Any]).map(linkedAdsData)
                try linkedAdsWait("cached ads \(action[2])", {
                    try host.first(account.postbox.transaction { transaction -> Bool in
                        transaction.retrieveItemCacheEntry(id: id)?.get(LinkedAdsCache.self)?.messages.map(\.opaqueId) == expected
                    })
                })
            case "equal":
                let entries = try linkedAdsRequire(action[1] as? [Any]).map(linkedAdsEntry)
                let base = try linkedAdsRequire(entries.first)
                trace.append(entries.map { base == $0 })
            case "states":
                let collected = try linkedAdsRequire(states[action[1] as? String ?? ""]).swap([])
                trace.append(try collected.map { state -> [Any] in
                    [linkedAdsOptional(state.interPostInterval), linkedAdsOptional(state.startDelay), linkedAdsOptional(state.betweenDelay),
                        try state.messages.map(linkedAdsMessage)]
                })
            case "requests":
                trace.append(engine.payloads(try linkedAdsRequire(action[1] as? String)).map { Array($0) })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
