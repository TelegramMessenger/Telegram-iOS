#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func expiryNumber(_ value: Any?) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func expiryPeerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    let namespace: PeerId.Namespace
    switch fields[0] as! String {
    case "channel":
        namespace = Namespaces.Peer.CloudChannel
    case "secret":
        namespace = Namespaces.Peer.SecretChat
    default:
        namespace = Namespaces.Peer.CloudUser
    }
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(expiryNumber(fields[1])))
}

private func expiryNow() -> Int32 {
    return Int32(Date().timeIntervalSince1970)
}

private func expiryPeer(_ value: Any) -> Peer {
    let fields = value as! [Any]
    let id = expiryPeerId(value)
    var status: PeerEmojiStatus?
    if fields.count > 2, let offset = fields[2] as? NSNumber {
        status = PeerEmojiStatus(content: .emoji(fileId: 500 + expiryNumber(fields[1])), expirationDate: expiryNow() + offset.int32Value)
    }
    switch fields[0] as! String {
    case "channel":
        return TelegramChannel(id: id, accessHash: .personal(1), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: status, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    case "secret":
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(5)), accessHash: 1, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default:
        return TelegramUser(id: id, accessHash: .personal(1), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: status, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}

private func expiryMedia(_ kind: String, id: Int64) -> Media {
    if kind == "image" {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }
    let attributes: [TelegramMediaFileAttribute]
    switch kind {
    case "round":
        attributes = [.Video(duration: 1.0, size: PixelDimensions(width: 1, height: 1), flags: .instantRoundVideo, preloadSize: nil, coverTime: nil, videoCodec: nil)]
    case "voice":
        attributes = [.Audio(isVoice: true, duration: 1, title: nil, performer: nil, waveform: nil)]
    default:
        attributes = [.FileName(fileName: "a.bin")]
    }
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: nil, attributes: attributes, alternativeRepresentations: [])
}

private func expiryAttribute(_ value: [String: Any]) -> MessageAttribute {
    let timeout = Int32(expiryNumber(value["timeout"]))
    let begin = expiryNow() + Int32(expiryNumber(value["in"])) - timeout
    if value["kind"] as! String == "remove" {
        return AutoremoveTimeoutMessageAttribute(timeout: timeout, countdownBeginTime: begin)
    }
    return AutoclearTimeoutMessageAttribute(timeout: timeout, countdownBeginTime: begin)
}

private func expiryMessageId(_ value: [String: Any]) -> MessageId {
    return MessageId(peerId: expiryPeerId(value["peer"]!), namespace: Namespaces.Message.Cloud, id: Int32(expiryNumber(value["id"])))
}

private func expiryMessageValue(_ message: Message?) -> Any {
    guard let message else {
        return NSNull()
    }
    if message.media.first is TelegramMediaAction {
        return "pending transfer"
    }
    let media = message.media.map { media -> String in
        if let expired = media as? TelegramMediaExpiredContent {
            switch expired.data {
            case .image:
                return "expired image"
            case .file:
                return "expired file"
            case .videoMessage:
                return "expired video message"
            case .voiceMessage:
                return "expired voice message"
            }
        }
        if media is TelegramMediaImage {
            return "image"
        }
        return "file"
    }
    var timers: [String] = []
    for attribute in message.attributes {
        if attribute is AutoremoveTimeoutMessageAttribute {
            timers.append("remove")
        } else if attribute is AutoclearTimeoutMessageAttribute {
            timers.append("clear")
        }
    }
    return [
        "media": media,
        "timers": timers,
        "forward": message.forwardInfo.map { [$0.author.map { $0.id.id._internalGetInt64Value() as Any } ?? NSNull(), $0.date] as [Any] } as Any? ?? NSNull(),
        "text": message.text
    ] as [String: Any]
}

func observeLinkedManagedExpiry(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [Any] = []
    try host.withAccount { account, engine in
        var messageIds: [MessageId] = []
        var userIds: [PeerId] = []
        var storyPeer: PeerId?
        for step in input["steps"] as! [[String: Any]] {
            if let values = step["peers"] as? [Any] {
                let peers = values.map(expiryPeer)
                _ = try host.first(account.postbox.transaction { transaction -> Void in
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                })
                userIds.append(contentsOf: peers.map { $0.id })
            }
            if let values = step["messages"] as? [[String: Any]] {
                let messages = values.map { value -> StoreMessage in
                    let id = expiryMessageId(value)
                    var forwardInfo: StoreMessageForwardInfo?
                    if value["forward"] as? Bool == true {
                        forwardInfo = StoreMessageForwardInfo(authorId: id.peerId, sourceId: nil, sourceMessageId: nil, date: 50, authorSignature: nil, psaType: nil, flags: [])
                    }
                    let attributes = (value["timers"] as? [[String: Any]] ?? []).map(expiryAttribute)
                    let media = (value["media"] as? String).map { [expiryMedia($0, id: Int64(id.id))] } ?? []
                    return StoreMessage(id: .Id(id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: forwardInfo, authorId: id.peerId, text: "text", attributes: attributes, media: media)
                }
                _ = try host.first(account.postbox.transaction { transaction -> Void in
                    let _ = transaction.addMessages(messages, location: .Random)
                })
                messageIds.append(contentsOf: values.map(expiryMessageId))
            }
            if let values = step["wallet"] as? [NSNumber] {
                let peerId = expiryPeerId(["user", 5] as [Any])
                let now = expiryNow()
                let ids = try host.first(account.postbox.transaction { transaction -> [MessageId] in
                    return values.enumerated().compactMap { index, offset in
                        return createPendingWalletTransferMessage(transaction: transaction, accountPeerId: account.peerId, peerId: peerId, operationId: "operation \(index)", randomId: Int64(index) + 1, amount: 1, address: "address", comment: nil, commentEncrypted: false, timestamp: now + offset.int32Value)?.messageId
                    }
                })
                messageIds.append(contentsOf: ids)
            }
            if let values = step["stories"] as? [[Any]] {
                let peerId = expiryPeerId(["user", 5] as [Any])
                storyPeer = peerId
                let now = expiryNow()
                let items = values.map { value -> StoryItemsTableEntry in
                    let id = Int32(expiryNumber(value[0]))
                    let expiration = now + Int32(expiryNumber(value[1]))
                    let item = Stories.StoredItem.placeholder(Stories.Placeholder(id: id, timestamp: 1, expirationTimestamp: expiration, isCloseFriends: false, isLiveItem: false))
                    return StoryItemsTableEntry(value: CodableEntry(item)!, id: id, expirationTimestamp: expiration, isCloseFriends: false, isLiveStream: false)
                }
                _ = try host.first(account.postbox.transaction { transaction -> Void in
                    transaction.setStoryItems(peerId: peerId, items: items)
                })
            }
            if let seconds = step["sleep"] as? NSNumber {
                Thread.sleep(forTimeInterval: seconds.doubleValue)
            }
            if step["observe"] as? Bool == true {
                let observedMessages = messageIds
                let observedPeers = userIds
                let observedStories = storyPeer
                result.append(try host.first(account.postbox.transaction { transaction -> [String: Any] in
                    var value: [String: Any] = [:]
                    if !observedMessages.isEmpty {
                        value["messages"] = observedMessages.map { expiryMessageValue(transaction.getMessage($0)) }
                    }
                    if !observedPeers.isEmpty {
                        value["statuses"] = observedPeers.map { id -> Any in
                            let peer = transaction.getPeer(id)
                            let status = (peer as? TelegramUser)?.emojiStatus ?? (peer as? TelegramChannel)?.emojiStatus
                            if case let .emoji(fileId) = status?.content {
                                return fileId
                            }
                            return NSNull()
                        }
                    }
                    if let observedStories {
                        value["stories"] = transaction.getStoryItems(peerId: observedStories).map { $0.id }
                    }
                    return value
                }))
            }
        }
    }
    return result
}
#endif
