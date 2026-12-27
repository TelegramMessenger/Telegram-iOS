#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private typealias LinkedStoryFields = [String: Any]

private func linkedStoryField<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedStoryDecode<T: Decodable>(_ type: T.Type, _ value: Any?) throws -> T {
    let data = try JSONSerialization.data(withJSONObject: [value ?? NSNull()])
    return try JSONDecoder().decode([T].self, from: data)[0]
}

private func linkedStoryJSON<T: Encodable>(_ value: T) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
}

private func linkedStoryOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedStoryPeer(_ value: Any?, account: Account) throws -> PeerId {
    if value as? String == "self" { return account.peerId }
    let id: Int64 = try linkedStoryField(value)
    return PeerId(id)
}

private struct LinkedStorySeed: Decodable {
    enum Medium: String, Decodable { case unsupported }

    let id: Int32
    let timestamp: Int32
    let expiration: Int32
    let text: String
    let media: Medium
    let flags: Set<String>
    let folders: [Int64]?

    var item: EngineStoryItem {
        let engineMedia: EngineMedia
        switch media {
        case .unsupported: engineMedia = .unsupported(TelegramMediaUnsupported())
        }
        return EngineStoryItem(
            id: id, timestamp: timestamp, expirationTimestamp: expiration, media: engineMedia,
            alternativeMediaList: [], mediaAreas: [], text: text, entities: [], views: nil, privacy: nil,
            isPinned: flags.contains("pinned"), isExpired: flags.contains("expired"), isPublic: flags.contains("public"),
            isPending: flags.contains("pending"), isCloseFriends: flags.contains("closeFriends"),
            isContacts: flags.contains("contacts"), isSelectedContacts: flags.contains("selectedContacts"),
            isForwardingDisabled: flags.contains("forwardingDisabled"), isEdited: flags.contains("edited"),
            isMy: flags.contains("my"), myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: folders
        )
    }
}

private struct LinkedStoryPin: Decodable {
    let key: Int32
    let story: LinkedStorySeed
}

private func linkedStoryItem(_ item: Stories.Item, fields: [String]) throws -> LinkedStoryFields {
    var result: LinkedStoryFields = [:]
    for field in fields {
        switch field {
        case "id": result[field] = item.id
        case "timestamp": result[field] = item.timestamp
        case "expiration": result[field] = item.expirationTimestamp
        case "text": result[field] = item.text
        case "entities": result[field] = try linkedStoryJSON(item.entities)
        case "pinned": result[field] = item.isPinned
        case "closeFriends": result[field] = item.isCloseFriends
        case "forwardingDisabled": result[field] = item.isForwardingDisabled
        case "edited": result[field] = item.isEdited
        case "my": result[field] = item.isMy
        case "author": result[field] = linkedStoryOptional(item.authorId?.toInt64())
        case "folders": result[field] = linkedStoryOptional(item.folderIds)
        case "forward": result[field] = try linkedStoryJSON(item.forwardInfo)
        case "privacy": result[field] = try linkedStoryJSON(item.privacy)
        case "views": result[field] = try linkedStoryJSON(item.views)
        case "reaction": result[field] = try linkedStoryJSON(item.myReaction)
        default: throw CocoaError(.featureUnsupported)
        }
    }
    return result
}

private func linkedStoryRecord(_ entry: CodableEntry?, fields: [String]) throws -> Any {
    guard let entry else { return NSNull() }
    if entry == CodableEntry(data: Data()) { return ["kind": "tombstone"] }
    switch entry.get(Stories.StoredItem.self) {
    case let .item(item): return ["kind": "item", "fields": try linkedStoryItem(item, fields: fields)] as LinkedStoryFields
    case let .placeholder(value):
        return ["kind": "placeholder", "id": value.id, "timestamp": value.timestamp,
                "expiration": value.expirationTimestamp, "closeFriends": value.isCloseFriends, "live": value.isLiveItem] as LinkedStoryFields
    case nil: return ["kind": "undecodable"]
    }
}

private func linkedStoryAction(_ action: LinkedStoryFields, account: Account, host: OfflineAccountCase) throws -> Any {
    let operation: String = try linkedStoryField(action["op"])
    switch operation {
    case "seed":
        let peer = try linkedStoryPeer(action["peer"], account: account)
        let items = try linkedStoryDecode([LinkedStorySeed].self, action["items"])
        let rows = try items.map { spec -> StoryItemsTableEntry in
            let item = Stories.StoredItem.item(spec.item.asStoryItem())
            guard let entry = CodableEntry(item) else { throw CocoaError(.fileWriteUnknown) }
            return StoryItemsTableEntry(value: entry, id: item.id, expirationTimestamp: item.expirationTimestamp,
                                        isCloseFriends: item.isCloseFriends, isLiveStream: item.isLiveStream)
        }
        return try host.terminal(account.postbox.transaction { transaction in
            transaction.setStoryItems(peerId: peer, items: rows)
            for row in rows { transaction.setStory(id: StoryId(peerId: peer, id: row.id), value: row.value) }
        })
    case "inspect":
        let peer = try linkedStoryPeer(action["peer"], account: account)
        let ids: [Int32] = try linkedStoryField(action["ids"])
        let fields: [String] = try linkedStoryField(action["fields"])
        let copies = try host.first(account.postbox.transaction { transaction in
            let rows = transaction.getStoryItems(peerId: peer)
            return ids.map { id in [transaction.getStory(id: StoryId(peerId: peer, id: id)), rows.first { $0.id == id }?.value] }
        })
        return try copies.map { pair in try pair.map { try linkedStoryRecord($0, fields: fields) } }
    case "list":
        let peer = try linkedStoryPeer(action["peer"], account: account)
        return try host.first(account.postbox.transaction { $0.getStoryItems(peerId: peer).map(\.id) })
    case "availability":
        let target: Stories.PendingTarget
        let kind: String = try linkedStoryField(action["target"])
        switch kind {
        case "self": target = .myStories
        case "peer": target = .peer(try linkedStoryPeer(action["peer"], account: account))
        case "bot": target = .botPreview(id: try linkedStoryPeer(action["peer"], account: account), language: action["language"] as? String)
        default: throw CocoaError(.featureUnsupported)
        }
        switch try host.first(_internal_checkStoriesUploadAvailability(account: account, target: target)) {
        case let .available(remainingCount): return ["available", remainingCount] as [Any]
        case .weeklyLimit: return ["weeklyLimit"]
        case .monthlyLimit: return ["monthlyLimit"]
        case .expiringLimit: return ["expiringLimit"]
        case .premiumRequired: return ["premiumRequired"]
        case .unknownLimit: return ["unknownLimit"]
        case .channelBoostRequired: return ["channelBoostRequired"]
        }
    case "fetch":
        let peer = try linkedStoryPeer(action["peer"], account: account)
        let id: Int32 = try linkedStoryField(action["id"])
        let fields: [String] = try linkedStoryField(action["fields"])
        let value = try host.first(_internal_getStoryById(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peerId: peer, id: id))
        return try value.map { try linkedStoryItem($0.asStoryItem(), fields: fields) as Any } ?? NSNull()
    case "fetchMany":
        let reference = PeerReference.user(id: try linkedStoryField(action["user"]), accessHash: try linkedStoryField(action["hash"]))
        let ids: [Int32] = try linkedStoryField(action["ids"])
        return try host.first(_internal_getStoriesById(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peer: reference, ids: ids)).map(\.id)
    case "refresh":
        return try host.terminal(_internal_refreshStories(account: account, peerId: linkedStoryPeer(action["peer"], account: account),
                                                         ids: linkedStoryField(action["ids"]), skipDeleted: linkedStoryField(action["skipDeleted"])))
    case "privacy":
        let privacy = try EngineStoryPrivacy(linkedStoryDecode(Stories.Item.Privacy.self, action["privacy"]))
        return try host.terminal(_internal_editStoryPrivacy(account: account, id: linkedStoryField(action["id"]), privacy: privacy))
    case "caption":
        let peer = try linkedStoryPeer(action["peer"], account: account)
        let id: Int32 = try linkedStoryField(action["id"])
        let includeAreas: Bool = try linkedStoryField(action["includeAreas"])
        let entities = try linkedStoryDecode([MessageTextEntity]?.self, action["entities"])
        let privacy = try linkedStoryDecode(Stories.Item.Privacy?.self, action["privacy"]).map(EngineStoryPrivacy.init)
        let signal = _internal_editStory(account: account, peerId: peer, id: id, media: nil, mediaAreas: includeAreas ? [] : nil,
                                         text: action["text"] as? String, entities: entities, privacy: privacy)
        switch try host.first(signal) {
        case let .completed(id): return ["completed": linkedStoryOptional(id)]
        case let .progress(progress): return ["progress": progress]
        }
    case "pin":
        let references = try linkedStoryDecode([LinkedStoryPin].self, action["items"])
        let items = Dictionary(uniqueKeysWithValues: references.map { ($0.key, $0.story.item) })
        return try host.terminal(_internal_updateStoriesArePinned(account: account, peerId: linkedStoryPeer(action["peer"], account: account),
                                                                ids: items, isPinned: linkedStoryField(action["pinned"])))
    case "pinTop":
        return try host.terminal(_internal_updatePinnedToTopStories(account: account, peerId: linkedStoryPeer(action["peer"], account: account), ids: linkedStoryField(action["ids"])))
    case "delete":
        return try host.terminal(_internal_deleteStories(account: account, peerId: linkedStoryPeer(action["peer"], account: account), ids: linkedStoryField(action["ids"])))
    case "views":
        let values = try host.first(_internal_getStoryViews(account: account, peerId: linkedStoryPeer(action["peer"], account: account), ids: linkedStoryField(action["ids"])))
        return try linkedStoryJSON(Dictionary(uniqueKeysWithValues: values.map { (String($0.key), $0.value) }))
    case "seenRefresh":
        return try host.terminal(_internal_refreshSeenStories(postbox: account.postbox, network: account.network))
    case "seen":
        return try host.terminal(_internal_markStoryAsSeen(account: account, peerId: linkedStoryPeer(action["peer"], account: account),
                                                         id: linkedStoryField(action["id"]), asPinned: linkedStoryField(action["pinned"])))
    case "boundary":
        let peer = try linkedStoryPeer(action["peer"], account: account)
        return linkedStoryOptional(try host.first(account.postbox.transaction { $0.getPeerStoryState(peerId: peer)?.maxSeenId }))
    case "hide":
        return try host.terminal(_internal_updatePeerStoriesHidden(account: account, id: linkedStoryPeer(action["peer"], account: account), isHidden: linkedStoryField(action["hidden"])))
    case "hidden":
        let peer = try linkedStoryPeer(action["peer"], account: account)
        return linkedStoryOptional(try host.first(account.postbox.transaction { ($0.getPeer(peer) as? TelegramUser)?.storiesHidden }))
    case "link":
        return linkedStoryOptional(try host.first(_internal_exportStoryLink(account: account, peerId: linkedStoryPeer(action["peer"], account: account), id: linkedStoryField(action["id"]))))
    case "reaction":
        let reaction = try linkedStoryDecode(MessageReaction.Reaction?.self, action["reaction"])
        return try host.terminal(_internal_setStoryReaction(account: account, peerId: linkedStoryPeer(action["peer"], account: account),
                                                           id: linkedStoryField(action["id"]), reaction: reaction))
    case "stars":
        return try host.terminal(_internal_sendStoryStars(account: account, peerId: linkedStoryPeer(action["peer"], account: account),
                                                         id: linkedStoryField(action["id"]), count: linkedStoryField(action["count"])))
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedStories(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let users: [Int64] = try linkedStoryField(input["users"])
    let replies: [String: [Any]] = try linkedStoryField(input["replies"])
    let actions: [LinkedStoryFields] = try linkedStoryField(input["actions"])
    let methods: [String] = try linkedStoryField(input["methods"])
    var result: LinkedStoryFields = [:]
    try host.withAccount { account, engine in
        try host.seedUsers(users, in: account)
        for (method, values) in replies {
            engine.enqueue(method, try values.map { value -> ScriptedEngine.Reply in
                if let error = value as? String { return .error(error) }
                let bytes: [UInt8] = try linkedStoryField(value)
                return .value(Data(bytes))
            })
        }
        result["trace"] = try actions.map { try linkedStoryAction($0, account: account, host: host) }
        result["requests"] = Dictionary(uniqueKeysWithValues: methods.map { method in
            (method, engine.payloads(method).map { Array($0) })
        })
    }
    return result
}
#endif
