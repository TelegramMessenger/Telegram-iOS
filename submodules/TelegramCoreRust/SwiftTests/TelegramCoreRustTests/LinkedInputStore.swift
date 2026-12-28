#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias StoreFields = [String: Any]

private func storeRead<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func storeInt(_ value: Any?) throws -> Int64 {
    let number: NSNumber = try storeRead(value)
    return number.int64Value
}

private func storeOptionalInt(_ value: Any?) throws -> Int32? {
    guard let value = value, !(value is NSNull) else { return nil }
    return Int32(try storeInt(value))
}

private func storePeerId(_ value: Any?) throws -> PeerId {
    let fields: [NSNumber] = try storeRead(value)
    return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(fields[0].int32Value),
        id: PeerId.Id._internalFromInt64Value(fields[1].int64Value))
}

private func storePeerIdValue(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func storePeer(_ spec: StoreFields) throws -> Peer {
    let id = try storePeerId(spec["id"])
    let name: String = try storeRead(spec["name"])
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        return TelegramUser(id: id, accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
            restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case Namespaces.Peer.CloudGroup:
        let migration = try spec["migratedTo"].map { TelegramGroupToChannelMigrationReference(peerId: try storePeerId($0), accessHash: 3) }
        return TelegramGroup(id: id, title: name, photo: [], participantCount: 2, role: .member, membership: .Member, flags: [],
            defaultBannedRights: nil, migrationReference: migration, creationDate: 1, version: 1)
    case Namespaces.Peer.CloudChannel:
        let info: TelegramChannelInfo = (spec["broadcast"] as? Bool) == true ? .broadcast(.init(flags: [])) : .group(.init(flags: []))
        return TelegramChannel(id: id, accessHash: .personal(1), title: name, username: nil, photo: [], creationDate: 1, version: 1,
            participationStatus: .member, info: info, flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
            defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func storeDescribe(_ peer: Peer?) -> Any {
    guard let peer = peer else { return NSNull() }
    let name: Any
    if let user = peer as? TelegramUser {
        name = user.firstName ?? ""
    } else if let group = peer as? TelegramGroup {
        name = group.title
    } else if let channel = peer as? TelegramChannel {
        name = channel.title
    } else {
        name = NSNull()
    }
    return [storePeerIdValue(peer.id), name] as [Any]
}

private func storeMedia(_ spec: StoreFields) throws -> Media {
    let kind: String = try storeRead(spec["kind"])
    let fields: [NSNumber] = try storeRead(spec["id"])
    let id = MediaId(namespace: fields[0].int32Value, id: fields[1].int64Value)
    switch kind {
    case "image":
        return TelegramMediaImage(imageId: id, representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    case "music", "voice", "plain":
        var attributes: [TelegramMediaFileAttribute] = []
        if kind != "plain" {
            attributes.append(.Audio(isVoice: kind == "voice", duration: 1, title: nil, performer: nil, waveform: nil))
        }
        return TelegramMediaFile(fileId: id, partialReference: nil, resource: LocalFileMediaResource(fileId: id.id), previewRepresentations: [],
            videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: 1, attributes: attributes,
            alternativeRepresentations: [])
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func storeMediaValue(_ media: Media) -> Any {
    let kind: String
    if media is TelegramMediaImage {
        kind = "image"
    } else if media is TelegramMediaFile {
        kind = "file"
    } else {
        kind = "other"
    }
    return [kind, Int64(media.id?.namespace ?? -1), media.id?.id ?? -1] as [Any]
}

private func storeAttributes(_ spec: StoreFields) throws -> [MessageAttribute] {
    var attributes: [MessageAttribute] = []
    if let thread = spec["thread"] as? StoreFields {
        let users: [Any] = try storeRead(thread["users"])
        attributes.append(ReplyThreadMessageAttribute(count: Int32(try storeInt(thread["count"])), latestUsers: try users.map { try storePeerId($0) },
            commentsPeerId: nil, maxMessageId: try storeOptionalInt(thread["max"]), maxReadMessageId: try storeOptionalInt(thread["read"])))
    }
    if let source = spec["source"] as? StoreFields {
        attributes.append(SourceReferenceMessageAttribute(messageId: MessageId(peerId: try storePeerId(source["peer"]),
            namespace: Namespaces.Message.Cloud, id: Int32(try storeInt(source["id"])))))
    }
    if (spec["link"] as? Bool) == true {
        attributes.append(TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 1, type: .Url)]))
    }
    return attributes
}

private func storeAdd(_ spec: StoreFields, transaction: Transaction) throws -> MessageId {
    let id = MessageId(peerId: try storePeerId(spec["peer"]), namespace: Namespaces.Message.Cloud, id: Int32(try storeInt(spec["id"])))
    let media = try (spec["media"] as? [StoreFields] ?? []).map(storeMedia)
    let forward = (spec["forwarded"] as? Bool) == true ? StoreMessageForwardInfo(authorId: nil, sourceId: nil, sourceMessageId: nil, date: 3,
        authorSignature: "sig", psaType: nil, flags: []) : nil
    _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
        timestamp: 10, flags: [.Incoming], tags: MessageTags(rawValue: UInt32(try storeInt(spec["tags"] ?? 0))), globalTags: [],
        localTags: [], forwardInfo: forward, authorId: nil, text: "x", attributes: try storeAttributes(spec), media: media)], location: .Random)
    return id
}

private func storeThreadValue(_ message: Message?) -> Any {
    for attribute in message?.attributes ?? [] {
        if let attribute = attribute as? ReplyThreadMessageAttribute {
            return ["count": Int(attribute.count), "users": attribute.latestUsers.map(storePeerIdValue),
                "max": attribute.maxMessageId.map { Int($0) as Any } ?? NSNull(),
                "read": attribute.maxReadMessageId.map { Int($0) as Any } ?? NSNull()] as StoreFields
        }
    }
    return NSNull()
}

private func storeMessageValue(_ message: Message?) -> Any {
    guard let message = message else { return NSNull() }
    return ["tags": Int(message.tags.rawValue), "media": message.media.map(storeMediaValue),
        "forward": message.forwardInfo?.authorSignature.map { $0 as Any } ?? NSNull()] as StoreFields
}

func observeLinkedInputStore(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let op: String = try storeRead(input["op"])
    var result: Any = NSNull()
    try host.withAccount { account, _ in
        let seed = try (input["seed"] as? [StoreFields] ?? []).map(storePeer)
        _ = try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: seed, update: { _, updated in updated })
        })
        switch op {
        case "searchPeer":
            let peer = try storePeer(try storeRead(input["peer"]))
            let returned = try host.first(_internal_storedMessageFromSearchPeer(postbox: account.postbox, peer: EnginePeer(peer)))
            let stored = try host.first(account.postbox.transaction { transaction in storeDescribe(transaction.getPeer(peer.id)) })
            result = ["returned": storeDescribe(returned._asPeer()), "stored": stored]
        case "searchPeers":
            let specs: [StoreFields] = try storeRead(input["peers"])
            let peers = try specs.map(storePeer)
            let completed = try host.terminal(_internal_storedMessageFromSearchPeers(account: account, peers: peers.map { EnginePeer($0) }))
            let stored = try host.first(account.postbox.transaction { transaction in peers.map { storeDescribe(transaction.getPeer($0.id)) } })
            result = ["completed": completed, "stored": stored]
        case "searchMessage":
            let specs: [StoreFields] = try storeRead(input["messages"])
            var observations: [Any] = []
            for spec in specs {
                let peerSpecs: [StoreFields] = try storeRead(spec["peers"])
                let peers = try peerSpecs.map(storePeer)
                var dictionary = SimpleDictionary<PeerId, Peer>()
                for peer in peers {
                    dictionary[peer.id] = peer
                }
                let id = MessageId(peerId: peers[0].id, namespace: Namespaces.Message.Cloud, id: Int32(try storeInt(spec["id"])))
                let message = Message(stableId: 1, stableVersion: 0, id: id, globallyUniqueId: 77, groupingKey: nil, groupInfo: nil,
                    threadId: nil, timestamp: Int32(try storeInt(spec["timestamp"])), flags: [.Incoming], tags: [.photo], globalTags: [],
                    localTags: [], customTags: [], forwardInfo: MessageForwardInfo(author: nil, source: nil, sourceMessageId: nil,
                        date: 4, authorSignature: try storeRead(spec["signature"]), psaType: nil, flags: []), author: peers.last,
                    text: try storeRead(spec["text"]), attributes: [], media: [], peers: dictionary,
                    associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil,
                    associatedStories: [:])
                observations.append(try host.first(account.postbox.transaction { transaction -> Any in
                    _internal_storeMessageFromSearch(transaction: transaction, message: message)
                    guard let stored = transaction.getMessage(id) else { return NSNull() }
                    return ["text": stored.text, "timestamp": Int(stored.timestamp), "unique": stored.globallyUniqueId ?? -1,
                        "tags": Int(stored.tags.rawValue), "incoming": stored.flags.contains(.Incoming),
                        "signature": stored.forwardInfo?.authorSignature ?? "",
                        "author": storeDescribe(stored.author),
                        "peers": peers.map { storeDescribe(transaction.getPeer($0.id)) }] as StoreFields
                }))
            }
            result = observations
        case "updateMedia":
            let message: StoreFields = try storeRead(input["message"])
            let id = try host.first(account.postbox.transaction { transaction -> Result<MessageId, Error> in
                Result { try storeAdd(message, transaction: transaction) }
            }).get()
            let target: [NSNumber] = try storeRead(input["target"])
            let replacement = try (input["replacement"] as? StoreFields).map(storeMedia)
            result = try host.first(account.postbox.transaction { transaction -> Any in
                updateMessageMedia(transaction: transaction, id: MediaId(namespace: target[0].int32Value, id: target[1].int64Value), media: replacement)
                return storeMessageValue(transaction.getMessage(id))
            })
        case "threadStats":
            let messages: [StoreFields] = try storeRead(input["messages"])
            let ids = try host.first(account.postbox.transaction { transaction -> Result<[MessageId], Error> in
                Result { try messages.map { try storeAdd($0, transaction: transaction) } }
            }).get()
            let added: [StoreFields] = try storeRead(input["added"])
            let users = try added.map { fields in
                ReplyThreadUserMessage(id: try storePeerId(fields["user"]), messageId: MessageId(peerId: try storePeerId(input["peer"]),
                    namespace: Namespaces.Message.Cloud, id: Int32(try storeInt(fields["id"]))), isOutgoing: try storeRead(fields["outgoing"]))
            }
            let key = MessageThreadKey(peerId: try storePeerId(input["peer"]), threadId: try storeInt(input["threadId"]))
            let removed = Int(try storeInt(input["removed"]))
            result = try host.first(account.postbox.transaction { transaction -> [Any] in
                updateMessageThreadStats(transaction: transaction, threadKey: key, removedCount: removed, addedMessagePeers: users)
                return ids.map { storeThreadValue(transaction.getMessage($0)) }
            })
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return result
}
#endif
