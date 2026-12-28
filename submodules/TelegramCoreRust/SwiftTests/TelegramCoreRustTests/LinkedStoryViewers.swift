#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias ViewerFields = [String: Any]
private typealias StoryViewer = EngineStoryViewListContext

private func viewerOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func viewerFile(_ input: ViewerFields) -> TelegramMediaFile {
    let id = input["id"] as! Int64
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
        resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
        immediateThumbnailData: nil, mimeType: input["mime"] as! String, size: input["size"] as? Int64,
        attributes: [], alternativeRepresentations: [])
}

private func viewerReaction(_ input: ViewerFields?) throws -> MessageReaction.Reaction? {
    guard let input else { return nil }
    switch input["kind"] as! String {
    case "builtin": return .builtin(input["value"] as! String)
    case "custom": return .custom(input["id"] as! Int64)
    case "stars": return .stars
    default: throw CocoaError(.featureUnsupported)
    }
}

private func viewerReactionValue(_ reaction: MessageReaction.Reaction?) -> Any {
    switch reaction {
    case let .builtin(text)?: return ["builtin", text]
    case let .custom(id)?: return ["custom", id] as [Any]
    case .stars?: return ["stars"]
    case nil: return NSNull()
    }
}

private func viewerStats(_ input: ViewerFields?) -> PeerStoryStats? {
    guard let input else { return nil }
    return PeerStoryStats(totalCount: input["count"] as! Int, unseenCount: input["unseen"] as! Int,
        hasUnseenCloseFriends: input["close"] as! Bool, hasLiveItems: input["live"] as! Bool)
}

private func viewerStatsValue(_ value: PeerStoryStats?) -> Any {
    viewerOptional(value.map { [$0.totalCount, $0.unseenCount, $0.hasUnseenCloseFriends, $0.hasLiveItems] as [Any] })
}

private func viewerViews(_ input: ViewerFields, host: OfflineAccountCase) -> EngineStoryItem.Views {
    EngineStoryItem.Views(
        seenCount: input["seen"] as! Int, reactedCount: input["reacted"] as! Int, forwardCount: input["forwards"] as! Int,
        seenPeers: (input["peers"] as! [Int64]).map { .user(host.fixtureUser($0)) }, reactions: [], hasList: input["hasList"] as! Bool
    )
}

private func viewerStory(_ input: ViewerFields, host: OfflineAccountCase) throws -> EngineStoryItem {
    let flags = Set(input["flags"] as! [String])
    let medium: EngineMedia
    if let file = input["file"] as? ViewerFields {
        medium = .file(viewerFile(file))
    } else {
        medium = .unsupported(TelegramMediaUnsupported())
    }
    return EngineStoryItem(
        id: input["id"] as! Int32, timestamp: input["timestamp"] as! Int32, expirationTimestamp: input["expires"] as! Int32,
        media: medium, alternativeMediaList: [], mediaAreas: [], text: input["text"] as! String, entities: [],
        views: (input["views"] as? ViewerFields).map { viewerViews($0, host: host) },
        privacy: nil, isPinned: flags.contains("pinned"), isExpired: flags.contains("expired"), isPublic: flags.contains("public"),
        isPending: flags.contains("pending"), isCloseFriends: flags.contains("closeFriends"), isContacts: flags.contains("contacts"),
        isSelectedContacts: flags.contains("selectedContacts"), isForwardingDisabled: flags.contains("forwardingDisabled"),
        isEdited: flags.contains("edited"), isMy: flags.contains("my"), myReaction: try viewerReaction(input["reaction"] as? ViewerFields),
        forwardInfo: nil, music: nil, author: (input["author"] as? Int64).map { .user(host.fixtureUser($0)) },
        folderIds: input["folders"] as? [Int64]
    )
}

private func viewerMessageId(_ id: MessageId) -> [Any] {
    [id.peerId.toInt64(), id.namespace, id.id]
}

private func viewerRow(_ value: StoryViewer.Item) -> [Any] {
    let kind: String
    let file: Int64?
    switch value {
    case let .view(item):
        kind = "view"
        file = item.reactionFile?.fileId.id
    case .repost:
        kind = "repost"
        file = nil
    case .forward:
        kind = "forward"
        file = nil
    }
    let key = value.uniqueId
    let identity: [Any] = [key.peerId.toInt64(), viewerOptional(key.storyId), viewerOptional(key.messageId.map(viewerMessageId))]
    let story = value.story.map {
        [$0.id, $0.text, viewerOptional($0.author?.id.toInt64()), viewerOptional($0.views?.seenCount),
         viewerOptional($0.views?.seenPeers.map { $0.id.toInt64() }), $0.isPublic] as [Any]
    }
    return [kind, identity, value.timestamp, viewerReactionValue(value.reaction), viewerOptional(file),
        viewerOptional(story), viewerOptional(value.message.map { [viewerMessageId($0.id), $0.text] as [Any] }),
        viewerStatsValue(value.storyStats)]
}

private func viewerState(_ state: StoryViewer.State) -> ViewerFields {
    ["count": state.totalCount, "reacted": state.totalReactedCount, "next": viewerOptional(state.loadMoreToken?.value),
     "rows": state.items.map(viewerRow)]
}

private func viewerRead(_ source: StoryViewer, wait: ViewerFields, host: OfflineAccountCase) throws -> ViewerFields {
    let value = try host.first(source.state |> filter { state in
        if let rows = wait["rows"] as? Int, state.items.count != rows { return false }
        if let count = wait["count"] as? Int, state.totalCount != count { return false }
        if let offset = wait["offset"] as? String, state.loadMoreToken?.value != offset { return false }
        if wait["offset"] is NSNull, state.loadMoreToken != nil { return false }
        if let unseen = wait["unseen"] as? Int, state.items.first?.storyStats?.unseenCount != unseen { return false }
        return true
    })
    return viewerState(value)
}

private func viewerStored(_ entry: CodableEntry?) -> Any {
    guard case let .item(item)? = entry?.get(Stories.StoredItem.self) else { return NSNull() }
    let counts = item.views.map {
        [$0.seenCount, $0.reactedCount, $0.forwardCount, $0.seenPeerIds.map { $0.toInt64() }, $0.hasList] as [Any]
    }
    return [item.id, item.text, item.timestamp, item.expirationTimestamp, viewerOptional(item.folderIds), item.isPinned,
        item.isCloseFriends, item.isForwardingDisabled, viewerOptional(counts)] as [Any]
}

private func viewerModelRow(_ input: ViewerFields, host: OfflineAccountCase) throws -> StoryViewer.Item {
    let peer = EnginePeer.user(host.fixtureUser(input["peer"] as! Int64))
    let stats = viewerStats(input["stats"] as? ViewerFields)
    switch input["kind"] as! String {
    case "view":
        return .view(.init(peer: peer, timestamp: input["timestamp"] as! Int32, storyStats: stats,
            reaction: try viewerReaction(input["reaction"] as? ViewerFields), reactionFile: (input["file"] as? ViewerFields).map(viewerFile)))
    case "repost":
        return .repost(.init(peer: peer, story: try viewerStory(input["story"] as! ViewerFields, host: host), storyStats: stats))
    case "forward":
        let author = EnginePeer.user(host.fixtureUser(input["author"] as! Int64))
        let id = MessageId(peerId: peer.id, namespace: input["namespace"] as! Int32, id: input["id"] as! Int32)
        let message = EngineMessage(stableId: input["stableId"] as! UInt32, stableVersion: input["version"] as! UInt32, id: id,
            globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: input["timestamp"] as! Int32,
            flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author,
            text: input["text"] as! String, attributes: [], media: [], peers: [peer.id: peer, author.id: author],
            associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return .forward(.init(message: message, storyStats: stats))
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func viewerRoundTrip<T: Codable>(_ type: T.Type, input: ViewerFields) throws -> [Any] {
    let data = try JSONSerialization.data(withJSONObject: input)
    do {
        let value = try JSONDecoder().decode(type, from: data)
        return ["value", try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))]
    } catch is DecodingError {
        return ["decodeError"]
    }
}

func observeLinkedStoryViewers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let replies = input["replies"] as! [String: [Any]]
        let gates = input["gates"] as? [String: ViewerFields] ?? [:]
        var groups: [String: DispatchGroup] = [:]
        defer { for group in groups.values { group.leave() } }
        for (method, values) in replies {
            engine.enqueue(method, values.enumerated().map { index, value in
                if let error = value as? String { return .error(error) }
                let bytes = Data(value as! [UInt8])
                if let gate = gates[method], gate["index"] as? Int == index {
                    let group = DispatchGroup()
                    group.enter()
                    groups[method] = group
                    return .after(group, delay: .nanoseconds(0), bytes)
                }
                return .value(bytes)
            })
        }
        let api = TelegramEngine(account: account).messages
        var contexts: [String: StoryViewer] = [:]
        for action in input["actions"] as! [ViewerFields] {
            func peer() -> PeerId { PeerId(action["peer"] as! Int64) }
            func context() -> StoryViewer { contexts[action["context"] as! String]! }
            switch action["op"] as! String {
            case "users":
                try host.seedUsers(action["ids"] as! [Int64], in: account)
            case "group":
                let group = TelegramGroup(id: peer(), title: action["title"] as! String, photo: [], participantCount: action["count"] as! Int,
                    role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil,
                    creationDate: action["created"] as! Int32, version: action["version"] as! Int)
                trace.append(try host.terminal(account.postbox.transaction {
                    updatePeersCustom(transaction: $0, peers: [group], update: { _, updated in updated })
                }))
            case "media":
                let media = viewerFile(action["file"] as! ViewerFields)
                trace.append(try host.terminal(account.postbox.transaction { $0.storeMediaIfNotPresent(media: media) }))
            case "story":
                let id = peer()
                let story = try viewerStory(action["story"] as! ViewerFields, host: host).asStoryItem()
                guard let entry = CodableEntry(Stories.StoredItem.item(story)) else { throw CocoaError(.coderInvalidValue) }
                let row = StoryItemsTableEntry(value: entry, id: story.id, expirationTimestamp: story.expirationTimestamp,
                    isCloseFriends: story.isCloseFriends, isLiveStream: story.isLiveStream)
                trace.append(try host.terminal(account.postbox.transaction {
                    $0.setStoryItems(peerId: id, items: [row])
                    $0.setStory(id: StoryId(peerId: id, id: story.id), value: entry)
                }))
            case "begin":
                let mode: StoryViewer.ListMode
                switch action["mode"] as! String {
                case "everyone": mode = .everyone
                case "contacts": mode = .contacts
                default: throw CocoaError(.featureUnsupported)
                }
                let sort: StoryViewer.SortMode
                switch action["sort"] as! String {
                case "recent": sort = .recentFirst
                case "reactions": sort = .reactionsFirst
                case "reposts": sort = .repostsFirst
                default: throw CocoaError(.featureUnsupported)
                }
                contexts[action["context"] as! String] = api.storyViewList(peerId: peer(), id: action["id"] as! Int32,
                    views: viewerViews(action["views"] as! ViewerFields, host: host), listMode: mode, sortMode: sort,
                    searchQuery: action["query"] as? String, parentSource: (action["parent"] as? String).flatMap { contexts[$0] })
            case "state":
                trace.append(try viewerRead(context(), wait: action["wait"] as? ViewerFields ?? [:], host: host))
            case "load":
                context().loadMore()
            case "release":
                groups.removeValue(forKey: action["method"] as! String)?.leave()
            case "payloads":
                _ = try host.first(account.postbox.transaction { _ in true })
                trace.append(engine.payloads(action["method"] as! String).map { Array($0) })
            case "copies":
                let peer = peer()
                let id = action["id"] as! Int32
                trace.append(try host.first(account.postbox.transaction {
                    [viewerStored($0.getStory(id: StoryId(peerId: peer, id: id))),
                     viewerStored($0.getStoryItems(peerId: peer).first { $0.id == id }?.value)]
                }))
            case "blocked":
                let ids = (action["ids"] as! [Int64]).map(PeerId.init)
                trace.append(try host.first(account.postbox.transaction { transaction in
                    ids.map { id in
                        viewerOptional((transaction.getPeerCachedData(peerId: id) as? CachedUserData).map {
                            [$0.isBlocked, $0.flags.contains(.isBlockedFromStories)]
                        })
                    }
                }))
            case "contacts":
                let ids = Set((action["ids"] as! [Int64]).map(PeerId.init))
                trace.append(try host.terminal(account.postbox.transaction { $0.replaceContactPeerIds(ids) }))
            case "stats":
                let id = peer()
                let max = action["max"] as? Int32
                let live = action["live"] as? Bool
                let read = action["read"] as! Int32
                trace.append(try host.first(account.postbox.transaction { transaction in
                    if let max, let live { transaction.setStoryItemsInexactMaxId(peerId: id, id: max, hasLiveItems: live) }
                    transaction.setPeerStoryState(peerId: id, state: Stories.PeerState(maxReadId: read).postboxRepresentation)
                    return viewerStatsValue(transaction.getPeerStoryStats(peerId: id))
                }))
            case "model":
                let rows = try (action["rows"] as! [ViewerFields]).map { try viewerModelRow($0, host: host) }
                let comparisons = (action["pairs"] as! [[Int]]).map { pair in
                    let lhs = rows[pair[0]], rhs = rows[pair[1]]
                    return [lhs == rhs, lhs.uniqueId == rhs.uniqueId]
                }
                trace.append(["rows": rows.map(viewerRow), "comparisons": comparisons] as ViewerFields)
            case "pendingTarget":
                trace.append(try viewerRoundTrip(Stories.PendingTarget.self, input: action["value"] as! ViewerFields))
            case "pendingForward":
                trace.append(try viewerRoundTrip(Stories.PendingForwardInfo.self, input: action["value"] as! ViewerFields))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as ViewerFields
}
#endif
