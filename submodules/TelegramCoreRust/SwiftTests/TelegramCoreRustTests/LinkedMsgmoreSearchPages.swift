#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias PagesFields = [String: Any]

private func pagesInt64(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func pagesInt32(_ value: Any) -> Int32 {
    (value as! NSNumber).int32Value
}

private func pagesPeer(_ value: Any) -> PeerId {
    PeerId(pagesInt64(value))
}

private func pagesMessageId(_ fields: PagesFields) -> MessageId {
    let peerId = pagesPeer(fields["peer"]!)
    let namespace = peerId.namespace == Namespaces.Peer.SecretChat ? Namespaces.Message.Local : Namespaces.Message.Cloud
    return MessageId(peerId: peerId, namespace: namespace, id: pagesInt32(fields["id"]!))
}

private func pagesOptional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func pagesMessage(_ message: Message) -> [Any] {
    [message.id.id, message.timestamp, pagesOptional(message.threadId), pagesOptional(message.associatedThreadInfo?.title),
        pagesOptional(message.peers[message.id.peerId]?.debugDisplayTitle)]
}

private func pagesResult(_ result: SearchMessagesResult) -> PagesFields {
    let threads = result.threadInfo.map { ($0.key.id, $0.value.info.title) }.sorted { $0.0 < $1.0 }.map { [$0.0, $0.1] as [Any] }
    return ["messages": result.messages.map(pagesMessage), "read": result.readStates.keys.map { $0.toInt64() }.sorted(),
        "threads": threads, "total": result.totalCount, "completed": result.completed]
}

private func pagesChannel(_ fields: PagesFields) -> TelegramChannel {
    var flags: TelegramChannelFlags = []
    if fields["forum"] != nil {
        flags.insert(.isForum)
    }
    if fields["monoforum"] != nil {
        flags.insert(.isMonoforum)
    }
    return TelegramChannel(id: pagesPeer(fields["peer"]!), accessHash: fields["hash"].map { .personal(pagesInt64($0)) },
        title: fields["title"] as! String, username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member,
        info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil,
        defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
        subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
}

private func pagesStore(_ fields: PagesFields) -> StoreMessage {
    let id = pagesMessageId(fields)
    var attributes: [MessageAttribute] = []
    var media: [Media] = []
    var tags: MessageTags = []
    if let reply = fields["reply"] {
        let thread = pagesInt32(reply)
        let threadMessageId = thread == 0 ? nil : MessageId(peerId: id.peerId, namespace: id.namespace, id: thread)
        attributes.append(ReplyMessageAttribute(messageId: MessageId(peerId: id.peerId, namespace: id.namespace, id: 1),
            threadMessageId: threadMessageId, quote: nil, isQuote: false, innerSubject: nil))
    }
    if let transcript = fields["voice"] as? String {
        tags = .voiceOrInstantVideo
        media.append(TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: Int64(id.id)),
            partialReference: nil, resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [],
            immediateThumbnailData: nil, mimeType: "audio/ogg", size: 5,
            attributes: [.Audio(isVoice: true, duration: 2, title: nil, performer: nil, waveform: nil)], alternativeRepresentations: []))
        if !transcript.isEmpty {
            attributes.append(AudioTranscriptionMessageAttribute(id: Int64(id.id), text: transcript, isPending: false, didRate: false,
                error: nil))
        }
    }
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: fields["thread"].map(pagesInt64),
        timestamp: pagesInt32(fields["date"]!), flags: [], tags: tags, globalTags: [], localTags: [], forwardInfo: nil,
        authorId: PeerId(41), text: fields["text"] as! String, attributes: attributes, media: media)
}

private func pagesLocation(_ fields: PagesFields) -> SearchMessagesLocation {
    guard let peer = fields["peer"] else {
        return .general(scope: .everywhere, groupId: nil, tags: nil, minDate: nil, maxDate: nil, folderId: nil, communityId: nil)
    }
    return .peer(peerId: pagesPeer(peer), fromId: nil, tags: fields["photo"] == nil ? nil : .photo,
        reactions: (fields["reactions"] as? [String])?.map { .builtin($0) }, threadId: nil, minDate: nil, maxDate: nil)
}

private func pagesReply(_ value: Any) -> ScriptedEngine.Reply {
    if let error = value as? String {
        return .error(error)
    }
    return .value(Data((value as! [NSNumber]).map { $0.uint8Value }))
}

func observeLinkedMsgmoreSearchPages(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        try host.seedUsers([41], in: account)
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map(pagesReply))
        }
        for (method, routes) in input["routes"] as! [String: [[Any]]] {
            let responses = Dictionary(uniqueKeysWithValues: routes.map {
                (Data(($0[0] as! [NSNumber]).map { $0.uint8Value }), pagesReply($0[1]))
            })
            engine.route(method) { responses[$0] ?? .error("UNEXPECTED_REQUEST") }
        }
        var pages: [(SearchMessagesResult, SearchMessagesState)] = []
        for action in input["actions"] as! [PagesFields] {
            switch action["op"] as! String {
            case "channel":
                let channel = pagesChannel(action)
                try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
                    if let old = action["migrated"] {
                        let group = TelegramGroup(id: pagesPeer(old), title: "Old", photo: [], participantCount: 6, role: .member,
                            membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0,
                            version: 0)
                        updatePeersCustom(transaction: transaction, peers: [group], update: { _, updated in updated })
                        let boundary = MessageId(peerId: group.id, namespace: Namespaces.Message.Cloud, id: 500)
                        transaction.updatePeerCachedData(peerIds: [channel.id]) { _, _ in
                            CachedChannelData().withUpdatedMigrationReference(ChannelMigrationReference(maxMessageId: boundary))
                        }
                    }
                })
            case "hashless":
                let user = TelegramUser(id: pagesPeer(action["peer"]!), accessHash: nil, firstName: "Nohash", lastName: nil,
                    username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                    storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                    subscriberCount: nil, verificationIconFileId: nil)
                try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: [user], update: { _, updated in updated })
                })
            case "message":
                let message = pagesStore(action)
                try host.first(account.postbox.transaction { transaction in
                    let _ = transaction.addMessages([message], location: .UpperHistoryBlock)
                })
            case "thread":
                let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: PeerId(41),
                    info: .init(title: action["title"] as! String, icon: nil, iconColor: 0), incomingUnreadCount: 0,
                    isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: false,
                    isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
                try host.first(account.postbox.transaction { transaction in
                    transaction.setMessageHistoryThreadInfo(peerId: pagesPeer(action["peer"]!), threadId: pagesInt64(action["thread"]!),
                        info: StoredMessageHistoryThreadInfo(data: CodableEntry(data)!, summary: StoredMessageHistoryThreadInfo.Summary(
                            totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
                })
            case "read":
                let id = pagesMessageId(action)
                try host.first(account.postbox.transaction { transaction in
                    transaction.resetIncomingReadStates([id.peerId: [id.namespace: .idBased(maxIncomingReadId: id.id, maxOutgoingReadId: 0,
                        maxKnownId: id.id, count: 0, markedUnread: false)]])
                })
            case "search":
                let previous = action["after"].map { pages[Int(pagesInt32($0))].1 }
                let page = try host.first(_internal_searchMessages(account: account, location: pagesLocation(action),
                    query: action["query"] as! String, state: previous, centerId: nil, limit: 2))
                pages.append(page)
                trace.append(pagesResult(page.0))
            case "compare":
                let left = pages[Int(pagesInt32(action["left"]!))]
                let right = pages[Int(pagesInt32(action["right"]!))]
                trace.append([left.0 == right.0, left.1 == right.1])
            case "count":
                let count = try host.first(_internal_getSearchMessageCount(account: account, location: .peer(
                    peerId: pagesPeer(action["peer"]!), fromId: nil, tags: nil, reactions: nil, threadId: pagesInt64(action["thread"]!),
                    minDate: nil, maxDate: nil), query: "cat"))
                trace.append(pagesOptional(count))
            case "download":
                let values = try host.first(_internal_downloadMessage(accountPeerId: account.peerId, postbox: account.postbox,
                    network: account.network, messageId: pagesMessageId(action))
                    |> map { message -> [Any] in [pagesOptional(message.map(pagesMessage))] }
                    |> reduceLeft(value: [Any](), f: { (list: [Any], next: [Any]) -> [Any] in list + next }))
                trace.append(values)
            case "fetch":
                let user = try host.first(account.postbox.transaction { $0.getPeer(PeerId(41))! })
                let peer = try host.first(account.postbox.transaction { transaction in
                    transaction.getPeer(pagesPeer(action["from"]!)) ?? user
                })
                let reference = MessageReference(peer: peer, author: nil, id: pagesMessageId(action), timestamp: 1, incoming: true,
                    secret: false, threadId: nil)
                let message = try host.first(fetchRemoteMessage(accountPeerId: account.peerId, postbox: account.postbox,
                    source: .network(account.network), message: reference))
                trace.append(pagesOptional(message.map(pagesMessage)))
            case "byTime":
                let found = try host.first(_internal_searchMessageIdByTimestamp(account: account, peerId: pagesPeer(action["peer"]!),
                    threadId: nil, timestamp: pagesInt32(action["date"]!)))
                trace.append(pagesOptional(found.map { [$0.peerId.toInt64(), $0.id] as [Any] }))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
