#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedStoryParsingFields = [String: Any]

private func linkedStoryParsingRequired<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedStoryParsingOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedStoryParsingPeerId(_ value: Any?) throws -> PeerId {
    let parts = try linkedStoryParsingRequired(value as? [Any])
    let kind = try linkedStoryParsingRequired(parts[0] as? String)
    let id = try linkedStoryParsingRequired(parts[1] as? Int64)
    let namespace: PeerId.Namespace
    switch kind {
    case "channel": namespace = Namespaces.Peer.CloudChannel
    case "group": namespace = Namespaces.Peer.CloudGroup
    default: namespace = Namespaces.Peer.CloudUser
    }
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(id))
}

private func linkedStoryParsingPeer(_ id: PeerId, host: OfflineAccountCase) -> Peer {
    let raw = id.id._internalGetInt64Value()
    switch id.namespace {
    case Namespaces.Peer.CloudChannel:
        return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    default:
        return host.fixtureUser(raw)
    }
}

private func linkedStoryParsingReaction(_ value: MessageReaction.Reaction?) -> Any {
    switch value {
    case let .builtin(emoji): return emoji
    case let .custom(id): return id
    case .stars: return "stars"
    case nil: return NSNull()
    }
}

private func linkedStoryParsingForward(_ value: Stories.Item.ForwardInfo?) -> Any {
    switch value {
    case let .known(peerId, storyId, isModified): return ["known", peerId.toInt64(), storyId, isModified] as [Any]
    case let .unknown(name, isModified): return ["unknown", name, isModified] as [Any]
    case nil: return NSNull()
    }
}

private func linkedStoryParsingItem(_ value: Stories.StoredItem) -> Any {
    switch value {
    case let .item(item):
        return [
            "id": item.id,
            "text": item.text,
            "privacy": linkedStoryParsingOptional(item.privacy.map { [$0.base.rawValue, $0.additionallyIncludePeers.map { $0.toInt64() }] as [Any] }),
            "forward": linkedStoryParsingForward(item.forwardInfo),
            "folders": linkedStoryParsingOptional(item.folderIds),
            "music": linkedStoryParsingOptional(item.music?.fileId.id),
            "alternative": item.alternativeMediaList.compactMap { ($0 as? TelegramMediaFile)?.fileId.id },
            "views": linkedStoryParsingOptional(item.views.map { [$0.seenCount, $0.reactedCount, $0.forwardCount, $0.seenPeerIds.map { $0.toInt64() }] as [Any] }),
            "reaction": linkedStoryParsingReaction(item.myReaction),
            "my": item.isMy
        ] as LinkedStoryParsingFields
    case let .placeholder(placeholder):
        return ["placeholder": placeholder.id]
    }
}

private func linkedStoryParsingEntries(_ transaction: Transaction, peerId: PeerId) -> [Any] {
    transaction.getStoryItems(peerId: peerId).map { row -> Any in
        let text: Any
        switch row.value.get(Stories.StoredItem.self) {
        case let .item(item): text = item.text
        case .placeholder: text = "placeholder"
        case nil: text = NSNull()
        }
        return [row.id, text, linkedStoryParsingOptional(row.expirationTimestamp), row.isCloseFriends] as [Any]
    }
}

private func linkedStoryParsingSeed(_ row: LinkedStoryParsingFields) throws -> Stories.StoredItem {
    let id = try linkedStoryParsingRequired(row["id"] as? Int32)
    if row["placeholder"] as? Bool == true {
        return .placeholder(Stories.Placeholder(id: id, timestamp: 100 + id, expirationTimestamp: 2_100_000_000 + id, isCloseFriends: false, isLiveItem: false))
    }
    let live = row["live"] as? Bool ?? false
    let views = (row["seen"] as? Int).map { Stories.Item.Views(seenCount: $0, reactedCount: 0, forwardCount: 0, seenPeerIds: [], reactions: [], hasList: false) }
    return .item(Stories.Item(
        id: id, timestamp: 100 + id, expirationTimestamp: 2_100_000_000 + id,
        media: live ? TelegramMediaLiveStream(call: GroupCallReference(id: 5, accessHash: 6), kind: .rtc) : TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: Int64(id)), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []),
        alternativeMediaList: [], mediaAreas: [], text: try linkedStoryParsingRequired(row["text"] as? String), entities: [],
        views: views, privacy: nil, isPinned: false, isExpired: false, isPublic: false, isCloseFriends: row["closeFriends"] as? Bool ?? false,
        isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: row["my"] as? Bool ?? false,
        myReaction: (row["reaction"] as? String).map { .builtin($0) },
        forwardInfo: (row["forward"] as? String).map { .unknown(name: $0, isModified: false) },
        music: nil, authorId: nil, folderIds: nil
    ))
}

private func linkedStoryParsingPause(_ seconds: Double) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

func observeLinkedStoryParsing(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let actions = try linkedStoryParsingRequired(input["actions"] as? [[Any]])
    var trace: [Any] = []
    try host.withAccount { account, network in
        for action in actions {
            let operation = try linkedStoryParsingRequired(action[0] as? String)
            switch operation {
            case "peers":
                let peers = try linkedStoryParsingRequired(action[1] as? [Any]).map { linkedStoryParsingPeer(try linkedStoryParsingPeerId($0), host: host) }
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                })
            case "enqueue":
                let method = try linkedStoryParsingRequired(action[1] as? String)
                let replies = try linkedStoryParsingRequired(action[2] as? [Any])
                network.enqueue(method, try replies.map { reply in
                    if let failure = reply as? LinkedStoryParsingFields {
                        return .rpcError(try linkedStoryParsingRequired(failure["code"] as? Int32), try linkedStoryParsingRequired(failure["text"] as? String))
                    }
                    return .value(Data(try linkedStoryParsingRequired(reply as? [UInt8])))
                })
            case "seed":
                let peerId = try linkedStoryParsingPeerId(action[1])
                let items = try linkedStoryParsingRequired(action[2] as? [LinkedStoryParsingFields]).map(linkedStoryParsingSeed)
                let listed = action.count > 3 ? Set(try linkedStoryParsingRequired(action[3] as? [Int32])) : Set(items.map(\.id))
                _ = try host.first(account.postbox.transaction { transaction in
                    var entries: [StoryItemsTableEntry] = []
                    for item in items where listed.contains(item.id) {
                        guard let entry = CodableEntry(item) else { continue }
                        entries.append(StoryItemsTableEntry(value: entry, id: item.id, expirationTimestamp: item.expirationTimestamp, isCloseFriends: item.isCloseFriends, isLiveStream: item.isLiveStream))
                    }
                    transaction.setStoryItems(peerId: peerId, items: entries)
                })
            case "store":
                let peerId = try linkedStoryParsingPeerId(action[1])
                let rows = try linkedStoryParsingRequired(action[2] as? [LinkedStoryParsingFields])
                _ = try host.first(account.postbox.transaction { transaction in
                    for row in rows {
                        let id = row["id"] as? Int32 ?? 0
                        if row["missing"] as? Bool == true {
                            transaction.setStory(id: StoryId(peerId: peerId, id: id), value: CodableEntry(data: Data()))
                        } else if let item = try? linkedStoryParsingSeed(row), let entry = CodableEntry(item) {
                            transaction.setStory(id: StoryId(peerId: peerId, id: id), value: entry)
                        }
                    }
                })
            case "drop":
                let peerId = try linkedStoryParsingPeerId(action[1])
                let id = try linkedStoryParsingRequired(action[2] as? Int32)
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    _internal_dropStoryFromActiveList(transaction: transaction, storyId: StoryId(peerId: peerId, id: id))
                    return linkedStoryParsingEntries(transaction, peerId: peerId)
                }))
            case "fetch":
                let peerId = try linkedStoryParsingPeerId(action[1])
                let ids = try linkedStoryParsingRequired(action[2] as? [Int32])
                let reference = try linkedStoryParsingRequired(PeerReference(linkedStoryParsingPeer(peerId, host: host)))
                let items = try host.first(_internal_getStoriesById(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peer: reference, ids: ids))
                trace.append(items.map(linkedStoryParsingItem))
            case "resolve":
                let peerId = try linkedStoryParsingPeerId(action[1])
                let ids = try linkedStoryParsingRequired(action[2] as? [Int32])
                let options = try linkedStoryParsingRequired(action[3] as? LinkedStoryParsingFields)
                var reference: PeerReference?
                if let other = options["reference"] {
                    reference = PeerReference(linkedStoryParsingPeer(try linkedStoryParsingPeerId(other), host: host))
                }
                let result = try host.first(_internal_getStoriesById(accountPeerId: account.peerId, postbox: account.postbox, source: .network(account.network), peerId: peerId, peerReference: reference, ids: ids, allowFloodWait: false))
                if let result {
                    switch result.stories {
                    case let .stories(data):
                        trace.append(["stories": data.stories.map(\.id), "count": data.count] as LinkedStoryParsingFields)
                    }
                } else {
                    trace.append(NSNull())
                }
            case "live":
                let peerId = try linkedStoryParsingPeerId(action[1])
                trace.append(linkedStoryParsingOptional(try host.first(_internal_pollAndGetLiveStory(account: account, peerId: peerId))))
            case "sent":
                let method = try linkedStoryParsingRequired(action[1] as? String)
                linkedStoryParsingPause(0.1)
                trace.append(network.payloads(method).map { Array($0) })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
