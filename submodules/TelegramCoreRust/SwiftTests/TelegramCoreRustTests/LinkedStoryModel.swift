#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedStoryModelFields = [String: Any]

private func linkedStoryModelRequired<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedStoryModelOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedStoryModelImage(_ id: Int64) -> TelegramMediaImage {
    TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func linkedStoryModelFile(_ id: Int64) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: 3, attributes: [], alternativeRepresentations: [])
}

private func linkedStoryModelViews(seen: Int) -> Stories.Item.Views {
    Stories.Item.Views(seenCount: seen, reactedCount: 1, forwardCount: 2, seenPeerIds: [PeerId(7)], reactions: [MessageReaction(value: .builtin("a"), count: 4, chosenOrder: 0)], hasList: true)
}

private func linkedStoryModelItem(_ variant: String) -> Stories.Item {
    func pick<T>(_ name: String, _ changed: T, _ base: T) -> T {
        variant == name ? changed : base
    }
    let media: Media? = variant == "noMedia" || variant == "noMediaBoth" ? nil : linkedStoryModelImage(variant == "media" ? 2 : 1)
    let music: TelegramMediaFile? = variant == "noMusic" || variant == "noMusicBoth" ? nil : linkedStoryModelFile(variant == "music" ? 6 : 5)
    let area = MediaArea.link(coordinates: .init(x: 1, y: 2, width: 3, height: 4, rotation: 5, cornerRadius: nil), url: variant == "areas" ? "b" : "a")
    return Stories.Item(
        id: pick("id", 12, 11),
        timestamp: pick("timestamp", 101, 100),
        expirationTimestamp: pick("expiration", 201, 200),
        media: media,
        alternativeMediaList: [linkedStoryModelFile(variant == "alternative" ? 4 : 3)],
        mediaAreas: [area],
        text: pick("text", "other", "caption"),
        entities: [MessageTextEntity(range: 0 ..< pick("entities", 2, 1), type: .Bold)],
        views: linkedStoryModelViews(seen: pick("views", 9, 8)),
        privacy: Stories.Item.Privacy(base: pick("privacy", .nobody, .contacts), additionallyIncludePeers: [PeerId(7)]),
        isPinned: pick("pinned", true, false),
        isExpired: pick("expired", true, false),
        isPublic: pick("public", true, false),
        isCloseFriends: pick("closeFriends", true, false),
        isContacts: pick("contacts", true, false),
        isSelectedContacts: pick("selected", true, false),
        isForwardingDisabled: pick("protected", true, false),
        isEdited: pick("edited", true, false),
        isMy: pick("my", true, false),
        myReaction: pick("reaction", .custom(9), .builtin("a")),
        forwardInfo: .unknown(name: pick("forward", "Bob", "Ada"), isModified: false),
        music: music,
        authorId: PeerId(pick("author", 8, 7)),
        folderIds: pick("folders", [1], [1, 2])
    )
}

private func linkedStoryModelReaction(_ value: MessageReaction.Reaction?) -> Any {
    switch value {
    case let .builtin(emoji): return emoji
    case let .custom(id): return id
    case .stars: return "stars"
    case nil: return NSNull()
    }
}

private func linkedStoryModelForward(_ value: Stories.Item.ForwardInfo?) -> Any {
    switch value {
    case let .known(peerId, storyId, isModified): return ["known", peerId.toInt64(), storyId, isModified] as [Any]
    case let .unknown(name, isModified): return ["unknown", name, isModified] as [Any]
    case nil: return NSNull()
    }
}

private func linkedStoryModelItemValue(_ item: Stories.Item) -> LinkedStoryModelFields {
    [
        "id": item.id, "date": item.timestamp, "expires": item.expirationTimestamp, "text": item.text,
        "media": linkedStoryModelOptional(item.media.map { String(describing: type(of: $0)) }),
        "alternative": item.alternativeMediaList.map { String(describing: type(of: $0)) },
        "areas": item.mediaAreas.count, "entities": item.entities.count,
        "views": linkedStoryModelOptional(item.views.map { [$0.seenCount, $0.reactedCount, $0.forwardCount, $0.seenPeerIds.map { $0.toInt64() }, $0.reactions.map { [linkedStoryModelReaction($0.value), $0.count] as [Any] }, $0.hasList] as [Any] }),
        "privacy": linkedStoryModelOptional(item.privacy.map { [$0.base.rawValue, $0.additionallyIncludePeers.map { $0.toInt64() }] as [Any] }),
        "flags": [item.isPinned, item.isExpired, item.isPublic, item.isCloseFriends, item.isContacts, item.isSelectedContacts, item.isForwardingDisabled, item.isEdited, item.isMy],
        "reaction": linkedStoryModelReaction(item.myReaction),
        "forward": linkedStoryModelForward(item.forwardInfo),
        "music": linkedStoryModelOptional(item.music?.fileId.id),
        "author": linkedStoryModelOptional(item.authorId?.toInt64()),
        "folders": linkedStoryModelOptional(item.folderIds)
    ]
}

private func linkedStoryModelStored(_ value: Stories.StoredItem?) -> Any {
    guard let value else { return NSNull() }
    var result: LinkedStoryModelFields = [
        "summary": [value.id, value.timestamp, value.expirationTimestamp, value.isCloseFriends, value.isLiveStream] as [Any]
    ]
    switch value {
    case let .item(item): result["item"] = linkedStoryModelItemValue(item)
    case let .placeholder(placeholder): result["placeholder"] = [placeholder.id, placeholder.timestamp, placeholder.expirationTimestamp, placeholder.isCloseFriends, placeholder.isLiveItem] as [Any]
    }
    return result
}

private func linkedStoryModelSubscription(_ variant: String, host: OfflineAccountCase) -> EngineStorySubscriptions.Item {
    func pick<T>(_ name: String, _ changed: T, _ base: T) -> T {
        variant == name ? changed : base
    }
    return EngineStorySubscriptions.Item(
        peer: EnginePeer(host.fixtureUser(pick("peer", 8, 7))),
        hasUnseen: pick("unseen", true, false),
        hasUnseenCloseFriends: pick("unseenCloseFriends", true, false),
        hasLiveItems: pick("live", true, false),
        hasPending: pick("pending", true, false),
        storyCount: pick("count", 4, 3),
        unseenCount: pick("unseenCount", 2, 1),
        lastTimestamp: pick("last", 101, 100)
    )
}

private func linkedStoryModelRecord(_ record: LinkedStoryModelFields) throws -> CodableEntry {
    let kind = try linkedStoryModelRequired(record["kind"] as? String)
    let entry: CodableEntry?
    switch kind {
    case "placeholder":
        entry = CodableEntry(Stories.StoredItem.placeholder(Stories.Placeholder(id: 3, timestamp: 4, expirationTimestamp: 5, isCloseFriends: true, isLiveItem: false)))
    case "peerState":
        entry = CodableEntry(Stories.PeerState(maxReadId: try linkedStoryModelRequired(record["maxReadId"] as? Int32)))
    case "subscriptions":
        let refreshId = try linkedStoryModelRequired(record["refreshId"] as? Int64)
        entry = CodableEntry(Stories.SubscriptionsState(opaqueState: "ab", refreshId: UInt64(bitPattern: refreshId), hasMore: true))
    case "stealth":
        entry = CodableEntry(Stories.ConfigurationState(stealthModeState: Stories.StealthModeState(activeUntilTimestamp: record["active"] as? Int32, cooldownUntilTimestamp: record["cooldown"] as? Int32)))
    case "privacy":
        entry = CodableEntry(Stories.Item.Privacy(base: .closeFriends, additionallyIncludePeers: [PeerId(7), PeerId(8)]))
    case "views":
        entry = CodableEntry(Stories.Item.Views(seenCount: Int.max, reactedCount: 2, forwardCount: 3, seenPeerIds: [PeerId(7)], reactions: [], hasList: false))
    default:
        throw CocoaError(.featureUnsupported)
    }
    return try linkedStoryModelRequired(entry)
}

private func linkedStoryModelDecoded(_ kind: String, entry: CodableEntry) throws -> Any {
    switch kind {
    case "stored", "placeholder":
        return linkedStoryModelStored(entry.get(Stories.StoredItem.self))
    case "peerState":
        return linkedStoryModelOptional(entry.get(Stories.PeerState.self)?.maxReadId)
    case "subscriptions":
        return linkedStoryModelOptional(entry.get(Stories.SubscriptionsState.self).map { [$0.opaqueState, Int64(bitPattern: $0.refreshId), $0.hasMore] as [Any] })
    case "stealth":
        return linkedStoryModelOptional(entry.get(Stories.ConfigurationState.self).map { [linkedStoryModelOptional($0.stealthModeState.activeUntilTimestamp), linkedStoryModelOptional($0.stealthModeState.cooldownUntilTimestamp)] })
    case "privacy":
        return linkedStoryModelOptional(entry.get(Stories.Item.Privacy.self).map { [$0.base.rawValue, $0.additionallyIncludePeers.map { $0.toInt64() }] as [Any] })
    case "views":
        return linkedStoryModelOptional(entry.get(Stories.Item.Views.self).map { [$0.seenCount, $0.reactedCount, $0.forwardCount, $0.seenPeerIds.map { $0.toInt64() }, $0.reactions.count, $0.hasList, $0.isEmpty] as [Any] })
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedStoryModel(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { _, _ in
        for action in try linkedStoryModelRequired(input["actions"] as? [[Any]]) {
            let operation = try linkedStoryModelRequired(action[0] as? String)
            switch operation {
            case "decode":
                let kind = try linkedStoryModelRequired(action[1] as? String)
                let data = Data(try linkedStoryModelRequired(action[2] as? [UInt8]))
                trace.append(try linkedStoryModelDecoded(kind, entry: CodableEntry(data: data)))
            case "encode":
                let record = try linkedStoryModelRequired(action[1] as? LinkedStoryModelFields)
                let entry = try linkedStoryModelRecord(record)
                trace.append([
                    "bytes": Array(entry.data),
                    "decoded": try linkedStoryModelDecoded(try linkedStoryModelRequired(record["kind"] as? String), entry: entry)
                ] as LinkedStoryModelFields)
            case "roundTrip":
                let item = linkedStoryModelItem(try linkedStoryModelRequired(action[1] as? String))
                let entry = try linkedStoryModelRequired(CodableEntry(Stories.StoredItem.item(item)))
                let decoded = try linkedStoryModelRequired(entry.get(Stories.StoredItem.self))
                trace.append([
                    "equal": decoded == .item(item),
                    "value": linkedStoryModelStored(decoded)
                ] as LinkedStoryModelFields)
            case "items":
                let variants = try linkedStoryModelRequired(action[1] as? [String])
                trace.append(variants.map { variant -> Any in
                    let left = linkedStoryModelItem(variant == "noMediaBoth" || variant == "noMusicBoth" ? variant : "base")
                    return [variant, left == linkedStoryModelItem(variant)] as [Any]
                })
            case "placeholders":
                let rows = try linkedStoryModelRequired(action[1] as? [[Any]])
                let values = try rows.map { row in
                    Stories.Placeholder(id: try linkedStoryModelRequired(row[0] as? Int32), timestamp: try linkedStoryModelRequired(row[1] as? Int32), expirationTimestamp: try linkedStoryModelRequired(row[2] as? Int32), isCloseFriends: try linkedStoryModelRequired(row[3] as? Bool), isLiveItem: try linkedStoryModelRequired(row[4] as? Bool))
                }
                trace.append([
                    "equal": values.map { values[0] == $0 },
                    "stored": values.map { linkedStoryModelStored(.placeholder($0)) },
                    "mixed": Stories.StoredItem.placeholder(values[0]) == Stories.StoredItem.item(linkedStoryModelItem("base"))
                ] as LinkedStoryModelFields)
            case "states":
                trace.append([
                    [Int32(1), 1, 2].map { Stories.PeerState(maxReadId: 1) == Stories.PeerState(maxReadId: $0) },
                    [("a", 1, true), ("a", 1, true), ("b", 1, true), ("a", 2, true), ("a", 1, false)].map { row in
                        Stories.SubscriptionsState(opaqueState: "a", refreshId: 1, hasMore: true) == Stories.SubscriptionsState(opaqueState: row.0, refreshId: UInt64(row.1), hasMore: row.2)
                    }
                ] as [Any])
            case "subscriptionItems":
                let variants = try linkedStoryModelRequired(action[1] as? [String])
                let base = linkedStoryModelSubscription("base", host: host)
                trace.append([
                    "same": base == base,
                    "items": variants.map { [$0, base == linkedStoryModelSubscription($0, host: host)] as [Any] }
                ] as LinkedStoryModelFields)
            case "subscriptions":
                let one = linkedStoryModelSubscription("base", host: host)
                let two = linkedStoryModelSubscription("peer", host: host)
                let base = EngineStorySubscriptions(accountItem: one, items: [two], hasMoreToken: "t")
                trace.append([
                    base == base,
                    base == EngineStorySubscriptions(accountItem: one, items: [two], hasMoreToken: "t"),
                    base == EngineStorySubscriptions(accountItem: two, items: [two], hasMoreToken: "t"),
                    base == EngineStorySubscriptions(accountItem: nil, items: [two], hasMoreToken: "t"),
                    base == EngineStorySubscriptions(accountItem: one, items: [one], hasMoreToken: "t"),
                    base == EngineStorySubscriptions(accountItem: one, items: [two], hasMoreToken: nil)
                ])
            case "forwardPeers":
                let peer = host.fixtureUser(7)
                let inputs: [Stories.Item.ForwardInfo] = [
                    .known(peerId: peer.id, storyId: 4, isModified: true),
                    .known(peerId: PeerId(99), storyId: 4, isModified: true),
                    .unknown(name: "Ada", isModified: false)
                ]
                trace.append(inputs.map { value -> Any in
                    switch EngineStoryItem.ForwardInfo(value, peers: [peer.id: peer]) {
                    case let .known(found, storyId, isModified): return ["known", found.id.toInt64(), storyId, isModified] as [Any]
                    case let .unknown(name, isModified): return ["unknown", name, isModified] as [Any]
                    case nil: return NSNull()
                    }
                })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
