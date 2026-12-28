#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedStoryUploadsFields = [String: Any]

private struct LinkedStoryUploadsLegacyTarget: Encodable {
    let tt: Int32
}

private struct LinkedStoryUploadsLegacyItem: Encodable {
    let target: LinkedStoryUploadsLegacyTarget?
    let stableId: Int32
    let timestamp: Int32
    let media: Data
    let text: String
    let entities: [MessageTextEntity]
    let embeddedStickers: Data
    let pin: Bool
    let privacy: EngineStoryPrivacy
    let period: Int32
    let randomId: Int64
}

private struct LinkedStoryUploadsLegacyState: Encodable {
    let items: [LinkedStoryUploadsLegacyItem]
}

private func linkedStoryUploadsRequired<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedStoryUploadsOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedStoryUploadsPeerId(_ value: Any?) throws -> PeerId {
    let parts = try linkedStoryUploadsRequired(value as? [Any])
    let kind = try linkedStoryUploadsRequired(parts[0] as? String)
    let id = try linkedStoryUploadsRequired(parts[1] as? Int64)
    let namespace: PeerId.Namespace
    switch kind {
    case "channel", "megagroup": namespace = Namespaces.Peer.CloudChannel
    case "group": namespace = Namespaces.Peer.CloudGroup
    default: namespace = Namespaces.Peer.CloudUser
    }
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(id))
}

private func linkedStoryUploadsPeer(_ row: [Any], host: OfflineAccountCase) throws -> Peer {
    let id = try linkedStoryUploadsPeerId(row)
    let kind = try linkedStoryUploadsRequired(row[0] as? String)
    let raw = id.id._internalGetInt64Value()
    switch kind {
    case "channel", "megagroup":
        return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: kind == "megagroup" ? .group(.init(flags: [])) : .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: row.count > 2 ? row[2] as? Bool : nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    case "group":
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    default:
        return host.fixtureUser(raw)
    }
}

private func linkedStoryUploadsFile(_ row: LinkedStoryUploadsFields) throws -> TelegramMediaFile {
    let id = try linkedStoryUploadsRequired(row["id"] as? Int64)
    let reference = (row["reference"] as? [UInt8]).map { Data($0) }
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 1, size: 10, fileReference: reference, fileName: nil), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: 10, attributes: [], alternativeRepresentations: [])
}

private func linkedStoryUploadsMedia(_ row: LinkedStoryUploadsFields, account: Account) throws -> Media {
    let kind = try linkedStoryUploadsRequired(row["kind"] as? String)
    switch kind {
    case "geo":
        return TelegramMediaMap(latitude: try linkedStoryUploadsRequired(row["latitude"] as? Double), longitude: try linkedStoryUploadsRequired(row["longitude"] as? Double), heading: nil, accuracyRadius: nil, venue: nil)
    case "image":
        let id = try linkedStoryUploadsRequired(row["id"] as? Int64)
        let resource = LocalFileMediaResource(fileId: id)
        account.postbox.mediaBox.storeResourceData(resource.id, data: Data(try linkedStoryUploadsRequired(row["bytes"] as? [UInt8])), synchronous: true)
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 480), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func linkedStoryUploadsItem(_ row: LinkedStoryUploadsFields, account: Account) throws -> Stories.PendingItem {
    let target: Stories.PendingTarget
    let parts = try linkedStoryUploadsRequired(row["target"] as? [Any])
    switch try linkedStoryUploadsRequired(parts[0] as? String) {
    case "self": target = .myStories
    case "peer": target = .peer(try linkedStoryUploadsPeerId(parts[1]))
    case "bot": target = .botPreview(id: try linkedStoryUploadsPeerId(parts[1]), language: parts[2] as? String)
    default: throw CocoaError(.featureUnsupported)
    }
    let entities = try (row["entities"] as? [[Any]] ?? []).map { entity -> MessageTextEntity in
        let range = try linkedStoryUploadsRequired(entity[1] as? Int) ..< (try linkedStoryUploadsRequired(entity[2] as? Int))
        if entity.count > 3 {
            return MessageTextEntity(range: range, type: .TextMention(peerId: try linkedStoryUploadsPeerId(entity[3])))
        }
        return MessageTextEntity(range: range, type: .Bold)
    }
    let areas = (row["areas"] as? [String] ?? []).map { url in
        MediaArea.link(coordinates: MediaArea.Coordinates(x: 1.0, y: 2.0, width: 3.0, height: 4.0, rotation: 5.0, cornerRadius: nil), url: url)
    }
    let base: EngineStoryPrivacy.Base
    switch row["privacy"] as? String ?? "everyone" {
    case "contacts": base = .contacts
    case "closeFriends": base = .closeFriends
    case "nobody": base = .nobody
    default: base = .everyone
    }
    let forward = try (row["forward"] as? LinkedStoryUploadsFields).map {
        Stories.PendingForwardInfo(peerId: try linkedStoryUploadsPeerId($0["peer"]), storyId: try linkedStoryUploadsRequired($0["id"] as? Int32), isModified: try linkedStoryUploadsRequired($0["modified"] as? Bool))
    }
    let group = row["group"] as? [Int32]
    return Stories.PendingItem(
        target: target,
        stableId: try linkedStoryUploadsRequired(row["stableId"] as? Int32),
        timestamp: row["timestamp"] as? Int32 ?? 100,
        media: try linkedStoryUploadsMedia(try linkedStoryUploadsRequired(row["media"] as? LinkedStoryUploadsFields), account: account),
        mediaAreas: areas,
        text: row["text"] as? String ?? "",
        entities: entities,
        embeddedStickers: try (row["stickers"] as? [LinkedStoryUploadsFields] ?? []).map(linkedStoryUploadsFile),
        pin: row["pin"] as? Bool ?? false,
        privacy: EngineStoryPrivacy(base: base, additionallyIncludePeers: try (row["include"] as? [Any] ?? []).map(linkedStoryUploadsPeerId)),
        isForwardingDisabled: row["protected"] as? Bool ?? false,
        period: row["period"] as? Int32 ?? 86400,
        randomId: try linkedStoryUploadsRequired(row["random"] as? Int64),
        forwardInfo: forward,
        folders: row["folders"] as? [Int64] ?? [],
        music: try (row["music"] as? LinkedStoryUploadsFields).map(linkedStoryUploadsFile),
        uploadInfo: group.map { StoryUploadInfo(groupingId: $0[0], index: $0[1], total: $0[2]) }
    )
}

private func linkedStoryUploadsMediaValue(_ media: Media) -> Any {
    if let map = media as? TelegramMediaMap {
        return ["geo", Int(map.latitude * 10.0), Int(map.longitude * 10.0)] as [Any]
    }
    if let image = media as? TelegramMediaImage {
        return ["image", image.imageId.id] as [Any]
    }
    return "other"
}

private func linkedStoryUploadsTargetValue(_ target: Stories.PendingTarget) -> [Any] {
    switch target {
    case .myStories: return ["self"]
    case let .peer(id): return ["peer", id.id._internalGetInt64Value()]
    case let .botPreview(id, language): return ["bot", id.id._internalGetInt64Value(), linkedStoryUploadsOptional(language)]
    }
}

private func linkedStoryUploadsItemValue(_ item: Stories.PendingItem) -> LinkedStoryUploadsFields {
    [
        "target": linkedStoryUploadsTargetValue(item.target),
        "stableId": item.stableId,
        "timestamp": item.timestamp,
        "media": linkedStoryUploadsMediaValue(item.media),
        "areas": item.mediaAreas.map { area -> Any in
            if case let .link(_, url) = area { return url }
            return "other"
        },
        "text": item.text,
        "entities": item.entities.map { [$0.range.lowerBound, $0.range.upperBound] },
        "stickers": item.embeddedStickers.map { $0.fileId.id },
        "pin": item.pin,
        "privacy": Int(item.privacy.base.rawValue),
        "include": item.privacy.additionallyIncludePeers.map { $0.id._internalGetInt64Value() },
        "protected": item.isForwardingDisabled,
        "period": item.period,
        "random": item.randomId,
        "forward": linkedStoryUploadsOptional(item.forwardInfo.map { [$0.peerId.id._internalGetInt64Value(), $0.storyId, $0.isModified] as [Any] }),
        "folders": item.folders,
        "music": linkedStoryUploadsOptional(item.music?.fileId.id),
        "group": linkedStoryUploadsOptional(item.uploadInfo.map { [$0.groupingId, $0.index, $0.total] })
    ]
}

private func linkedStoryUploadsLocal(_ transaction: Transaction) -> [Stories.PendingItem] {
    transaction.getLocalStoryState()?.get(Stories.LocalState.self)?.items ?? []
}

private func linkedStoryUploadsPause(_ seconds: Double) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private func linkedStoryUploadsRecord<T>(_ signal: Signal<T, NoError>, into events: Atomic<[String: [Any]]>, name: String, value: @escaping (T) -> Any) -> Disposable {
    signal.start(next: { element in
        let mapped = value(element)
        _ = events.modify { current in
            var current = current
            current[name, default: []].append(mapped)
            return current
        }
    })
}

private func linkedStoryUploadsPercent(_ value: Float) -> Int {
    Int((value * 100.0).rounded())
}

private func linkedStoryUploadsProgress(_ values: [Int32: Float]) -> [[Any]] {
    values.sorted { $0.key < $1.key }.map { [$0.key, linkedStoryUploadsPercent($0.value)] }
}

func observeLinkedStoryUploads(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let actions = try linkedStoryUploadsRequired(input["actions"] as? [[Any]])
    var trace: [Any] = []
    try host.withAccount { account, network in
        var manager: PendingStoryManager?
        var groups: [String: DispatchGroup] = [:]
        var observers: [String: Disposable] = [:]
        var disposables: [Disposable] = []
        let events = Atomic<[String: [Any]]>(value: [:])
        defer {
            for disposable in disposables { disposable.dispose() }
            for disposable in observers.values { disposable.dispose() }
        }
        for action in actions {
            let operation = try linkedStoryUploadsRequired(action[0] as? String)
            switch operation {
            case "peers":
                let rows = try linkedStoryUploadsRequired(action[1] as? [[Any]])
                let peers = try rows.map { try linkedStoryUploadsPeer($0, host: host) }
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                })
            case "items":
                let rows = try linkedStoryUploadsRequired(action[1] as? [LinkedStoryUploadsFields])
                let items = try rows.map { try linkedStoryUploadsItem($0, account: account) }
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setLocalStoryState(state: CodableEntry(Stories.LocalState(items: items)))
                })
            case "legacy":
                let image = try linkedStoryUploadsMedia(["kind": "geo", "latitude": 1.0, "longitude": 2.0], account: account)
                let mediaEncoder = PostboxEncoder()
                mediaEncoder.encodeRootObject(image)
                let stickersEncoder = PostboxEncoder()
                stickersEncoder.encodeObjectArray([TelegramMediaFile](), forKey: "stickers")
                let rows = try linkedStoryUploadsRequired(action[1] as? [LinkedStoryUploadsFields])
                let items = try rows.map { row in
                    LinkedStoryUploadsLegacyItem(target: (row["discriminator"] as? Int32).map { LinkedStoryUploadsLegacyTarget(tt: $0) }, stableId: try linkedStoryUploadsRequired(row["stableId"] as? Int32), timestamp: 7, media: mediaEncoder.makeData(), text: "legacy", entities: [], embeddedStickers: stickersEncoder.makeData(), pin: true, privacy: EngineStoryPrivacy(base: .contacts, additionallyIncludePeers: []), period: 60, randomId: 3)
                }
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setLocalStoryState(state: CodableEntry(LinkedStoryUploadsLegacyState(items: items)))
                })
            case "clearFeeds":
                _ = try host.first(account.postbox.transaction { transaction in
                    for key in [PostboxStorySubscriptionsKey.filtered, .hidden] {
                        let (state, _) = transaction.getAllStorySubscriptions(key: key)
                        transaction.replaceAllStorySubscriptions(key: key, state: state, peerIds: [])
                    }
                })
            case "local":
                trace.append(try host.first(account.postbox.transaction { transaction in
                    linkedStoryUploadsLocal(transaction).map(linkedStoryUploadsItemValue)
                }))
            case "equality":
                let rows = try linkedStoryUploadsRequired(action[1] as? [LinkedStoryUploadsFields])
                let items = try rows.map { try linkedStoryUploadsItem($0, account: account) }
                var results = items.map { items[0] == $0 }
                results.append(Stories.LocalState(items: items) == Stories.LocalState(items: items))
                trace.append(results)
            case "manager":
                let created = PendingStoryManager(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, stateManager: account.stateManager, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, auxiliaryMethods: account.auxiliaryMethods)
                manager = created
                disposables.append(linkedStoryUploadsRecord(created.hasPending, into: events, name: "pending", value: { $0 }))
                disposables.append(linkedStoryUploadsRecord(created.allStoriesUploadProgress, into: events, name: "peers", value: { values in
                    values.map { [$0.key.id._internalGetInt64Value(), linkedStoryUploadsPercent($0.value)] as [Any] }.sorted { ($0[0] as! Int64) < ($1[0] as! Int64) }
                }))
                disposables.append(linkedStoryUploadsRecord(created.pendingStoryUploads, into: events, name: "uploads", value: linkedStoryUploadsProgress))
                disposables.append(linkedStoryUploadsRecord(created.pendingStoryUploadStatuses, into: events, name: "statuses", value: { values in
                    values.sorted { $0.key < $1.key }.map { [$0.key, linkedStoryUploadsPercent($0.value.progress), $0.value.phase == .uploading ? "uploading" : "processing"] as [Any] }
                }))
                disposables.append(linkedStoryUploadsRecord(created.allStoriesUploadEvents(), into: events, name: "done", value: { [$0.0, $0.1] }))
            case "observe":
                let name = try linkedStoryUploadsRequired(action[1] as? String)
                let stableId = try linkedStoryUploadsRequired(action[2] as? Int32)
                observers[name] = linkedStoryUploadsRecord(try linkedStoryUploadsRequired(manager).storyUploadProgress(stableId: stableId), into: events, name: name, value: { linkedStoryUploadsPercent($0) })
            case "unobserve":
                try linkedStoryUploadsRequired(observers.removeValue(forKey: try linkedStoryUploadsRequired(action[1] as? String))).dispose()
            case "events":
                if action.count > 1 {
                    let counts = try linkedStoryUploadsRequired(action[1] as? [String: Int])
                    let deadline = Date().addingTimeInterval(20.0)
                    while !events.with({ current in counts.allSatisfy { (current[$0.key]?.count ?? 0) >= $0.value } }) && Date() < deadline {
                        linkedStoryUploadsPause(0.01)
                    }
                }
                linkedStoryUploadsPause(0.3)
                trace.append(events.swap([:]))
            case "localUntil":
                let stableIds = try linkedStoryUploadsRequired(action[1] as? [Int32])
                let deadline = Date().addingTimeInterval(20.0)
                while try host.first(account.postbox.transaction { linkedStoryUploadsLocal($0).map { $0.stableId } }) != stableIds && Date() < deadline {
                    linkedStoryUploadsPause(0.01)
                }
            case "mapping":
                let peerId = try linkedStoryUploadsPeerId(action[1])
                let stableId = try linkedStoryUploadsRequired(action[2] as? Int32)
                trace.append([
                    linkedStoryUploadsOptional(try linkedStoryUploadsRequired(manager).lookUpPendingStoryIdMapping(peerId: peerId, stableId: stableId)),
                    linkedStoryUploadsOptional(_internal_lookUpPendingBotPreviewIdMapping(peerId: peerId, stableId: stableId)?.id)
                ])
            case "enqueue":
                let method = try linkedStoryUploadsRequired(action[1] as? String)
                let replies = try linkedStoryUploadsRequired(action[2] as? [Any])
                network.enqueue(method, try replies.map { reply in
                    if let error = reply as? String { return .error(error) }
                    return .value(Data(try linkedStoryUploadsRequired(reply as? [UInt8])))
                })
            case "hold":
                let method = try linkedStoryUploadsRequired(action[1] as? String)
                let name = try linkedStoryUploadsRequired(action[2] as? String)
                let group = DispatchGroup()
                group.enter()
                groups[name] = group
                network.enqueue(method, [.after(group, delay: .milliseconds(0), Data(try linkedStoryUploadsRequired(action[3] as? [UInt8])))])
            case "release":
                try linkedStoryUploadsRequired(groups.removeValue(forKey: try linkedStoryUploadsRequired(action[1] as? String))).leave()
            case "sent":
                let method = try linkedStoryUploadsRequired(action[1] as? String)
                let count = try linkedStoryUploadsRequired(action[2] as? Int)
                let deadline = Date().addingTimeInterval(20.0)
                while network.payloads(method).count < count && Date() < deadline {
                    linkedStoryUploadsPause(0.01)
                }
                trace.append(["sent", network.payloads(method).count] as [Any])
            case "stories":
                let peerId = try linkedStoryUploadsPeerId(action[1])
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    let rows = transaction.getStoryItems(peerId: peerId).map { row -> Any in
                        guard case let .item(item) = row.value.get(Stories.StoredItem.self) else { return "other" }
                        return [item.id, item.text, linkedStoryUploadsOptional(item.privacy.map { Int($0.base.rawValue) }),
                            linkedStoryUploadsOptional(item.privacy.map { $0.additionallyIncludePeers.map { $0.id._internalGetInt64Value() } }),
                            linkedStoryUploadsOptional(item.authorId?.id._internalGetInt64Value())] as [Any]
                    }
                    let feeds = [PostboxStorySubscriptionsKey.filtered, .hidden].map { key in
                        transaction.getAllStorySubscriptions(key: key).peerIds.map { $0.id._internalGetInt64Value() }
                    }
                    return [rows, feeds]
                }))
            case "seedPreview":
                let peerId = try linkedStoryUploadsPeerId(action[1])
                let items = try (try linkedStoryUploadsRequired(action[2] as? [Int64])).map { id in
                    CachedUserData.BotPreview.Item(media: TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []), timestamp: Int32(id))
                }
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [peerId]) { _, data in
                        (data as? CachedUserData ?? CachedUserData()).withUpdatedBotPreview(CachedUserData.BotPreview(items: items, alternativeLanguageCodes: ["es"]))
                    }
                })
            case "preview":
                let peerId = try linkedStoryUploadsPeerId(action[1])
                trace.append(linkedStoryUploadsOptional(try host.first(account.postbox.transaction { transaction in
                    (transaction.getPeerCachedData(peerId: peerId) as? CachedUserData)?.botPreview.map { preview in
                        preview.items.map { [linkedStoryUploadsOptional($0.media.id?.id), $0.timestamp] as [Any] }
                    }
                })))
            case "botEvents":
                disposables.append(linkedStoryUploadsRecord(account.stateManager.botPreviewUpdates, into: events, name: "bot", value: { values in
                    values.map { update -> Any in
                        switch update {
                        case let .added(peerId, language, item):
                            return ["added", peerId.id._internalGetInt64Value(), linkedStoryUploadsOptional(language), linkedStoryUploadsOptional(item.media.id?.id), item.timestamp] as [Any]
                        case let .deleted(peerId, language, ids):
                            return ["deleted", peerId.id._internalGetInt64Value(), linkedStoryUploadsOptional(language), ids.map { $0.id }] as [Any]
                        }
                    }
                }))
            case "payloads":
                let method = try linkedStoryUploadsRequired(action[1] as? String)
                trace.append(network.payloads(method).map { Array($0) })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
