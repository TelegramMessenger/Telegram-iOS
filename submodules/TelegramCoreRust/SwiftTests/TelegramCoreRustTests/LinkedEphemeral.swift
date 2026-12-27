#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias EphemeralFields = [String: Any]

private func ephemeralKey(_ raw: Any?) -> MessageId {
    let parts = raw as! [Int64]
    return MessageId(peerId: PeerId(parts[0]), namespace: Int32(parts[1]), id: Int32(parts[2]))
}

private func ephemeralParts(_ id: MessageId) -> [Int64] {
    [id.peerId.toInt64(), Int64(id.namespace), Int64(id.id)]
}

private func ephemeralDraft(_ row: EphemeralFields) -> StoreMessage {
    var attributes: [MessageAttribute] = []
    var media: [Media] = []
    if let marker = row["marker"] as? EphemeralFields {
        attributes.append(EphemeralOutgoingMessageAttribute(botPeerId: PeerId(marker["bot"] as! Int64),
            randomId: marker["random"] as! Int64, state: .init(rawValue: marker["state"] as! Int32)!, isWelcomeTemplate: marker["welcome"] as! Bool))
    }
    if let target = row["replacement"] as? EphemeralFields {
        attributes.append(EphemeralReplacementMessageAttribute(state: .init(rawValue: target["state"] as! Int32)!,
            replacementMessageId: ephemeralKey(target["id"]), receiverId: target["receiver"] as! Int64))
    }
    let entities = (row["bold"] as! [[Int]]).map { MessageTextEntity(range: $0[0]..<$0[1], type: .Bold) }
    if let reply = row["reply"] as? EphemeralFields {
        let quote = (reply["text"] as? String).map { EngineMessageReplyQuote(text: $0, offset: reply["offset"] as? Int, entities: entities, media: nil) }
        var subject: EngineMessageReplyInnerSubject?
        if let item = reply["task"] as? Int32 { subject = .todoItem(item) }
        if let bytes = reply["poll"] as? [UInt8] { subject = .pollOption(Data(bytes)) }
        attributes.append(ReplyMessageAttribute(messageId: ephemeralKey(reply["id"]), threadMessageId: nil, quote: quote,
            isQuote: reply["isQuote"] as! Bool, innerSubject: subject))
    }
    if row["invert"] as! Bool { attributes.append(InvertMediaMessageAttribute()) }
    if !entities.isEmpty { attributes.append(TextEntitiesMessageAttribute(entities: entities)) }
    if let contact = row["contact"] as? [String] {
        media.append(TelegramMediaContact(firstName: contact[0], lastName: contact[1], phoneNumber: contact[2], peerId: nil, vCardData: nil))
    }
    if row["screenshot"] as! Bool { media.append(TelegramMediaAction(action: .historyScreenshot)) }
    return StoreMessage(id: ephemeralKey(row["id"]), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
        threadId: row["thread"] as? Int64, timestamp: row["date"] as! Int32, flags: StoreMessageFlags(rawValue: row["flags"] as! UInt32),
        tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(row["author"] as! Int64),
        text: row["text"] as! String, attributes: attributes, media: media)
}

private func ephemeralEntities(_ entities: [MessageTextEntity]) -> [[Any]] {
    entities.map { [$0.range.lowerBound, $0.range.upperBound, String(describing: $0.type)] }
}

private func ephemeralObservation(_ message: Message?, field: String) throws -> Any {
    guard let m = message else { return NSNull() }
    let outgoing = m.attributes.compactMap { $0 as? EphemeralOutgoingMessageAttribute }.first
    switch field {
    case "stable": return m.stableId
    case "version": return m.stableVersion
    case "text": return m.text
    case "draft":
        return [m.text, m.threadId as Any, m.invertMedia, m.flags.intersection([.Failed, .Sending, .Unsent]).rawValue,
            outgoing?.botPeerId.toInt64() as Any, outgoing?.randomId as Any, outgoing?.state.rawValue as Any, outgoing?.isWelcomeTemplate as Any] as [Any]
    case "server":
        let info = m.attributes.compactMap { $0 as? EphemeralMessageAttribute }.first
        let entities = m.attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.first
        return [m.text, m.author?.id.toInt64() as Any, m.timestamp, m.threadId as Any, m.flags.contains(.Incoming),
            m.invertMedia, m.media.count, outgoing?.state.rawValue as Any, info?.receiverId as Any, info?.isWelcomeTemplate as Any,
            info?.isForwardingDisabled as Any, info?.anchorMessageId.map(ephemeralParts) as Any, entities.map { ephemeralEntities($0.entities) } as Any] as [Any]
    case "reply":
        guard let reply = m.attributes.compactMap({ $0 as? ReplyMessageAttribute }).first else { return NSNull() }
        let subject: Any
        switch reply.innerSubject {
        case let .todoItem(id): subject = id
        case let .pollOption(data): subject = Array(data)
        case nil: subject = NSNull()
        }
        return [ephemeralParts(reply.messageId), reply.isQuote, subject, reply.quote?.text as Any, reply.quote?.offset as Any,
            reply.quote.map { ephemeralEntities($0.entities) } as Any] as [Any]
    case "replacement":
        guard let value = m.attributes.last as? EphemeralReplacementMessageAttribute else { return NSNull() }
        return [m.text, m.threadId as Any, m.invertMedia, value.state.rawValue, ephemeralParts(value.replacementMessageId),
            value.receiverId, value.associatedMessageIds.map(ephemeralParts)] as [Any]
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedEphemeral(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: EphemeralFields = [:]
    try host.withAccount { account, network in
        try host.seedUsers(input["users"] as! [Int64], in: account)
        let scripts = input["replies"] as! [String: [Any]]
        for (method, replies) in scripts {
            network.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let messages = TelegramEngine(account: account).messages
        var trace: [Any] = []
        for action in input["actions"] as! [EphemeralFields] {
            switch action["op"] as! String {
            case "group":
                let id = PeerId(action["peer"] as! Int64)
                let group = TelegramGroup(id: id, title: action["title"] as! String, photo: [], participantCount: action["count"] as! Int,
                    role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil,
                    creationDate: action["date"] as! Int32, version: action["version"] as! Int)
                _ = try host.first(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: [group], update: { _, updated in updated })
                    tx.updatePeerCachedData(peerIds: [id]) { _, _ in CachedGroupData().withUpdatedFlags(.init(rawValue: action["flags"] as! Int32)) }
                })
            case "channel":
                let id = PeerId(action["peer"] as! Int64)
                let channel = TelegramChannel(id: id, accessHash: .personal(action["hash"] as! Int64), title: action["title"] as! String,
                    username: nil, photo: [], creationDate: action["date"] as! Int32, version: action["version"] as! Int32,
                    participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
                    bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                    profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
                    verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
                _ = try host.first(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: [channel], update: { _, updated in updated })
                    tx.updatePeerCachedData(peerIds: [id]) { _, _ in CachedChannelData().withUpdatedFlags(.init(rawValue: action["flags"] as! Int32)) }
                })
            case "insert":
                let rows = (action["rows"] as! [EphemeralFields]).map(ephemeralDraft)
                _ = try host.first(account.postbox.transaction { tx in _ = tx.addMessages(rows, location: .Random) })
            case "setPending":
                _ = try host.first(account.postbox.transaction { tx in
                    tx.setPreferencesEntry(key: PreferencesKeys.pendingEphemeralSendPeers, value: (action["ids"] as? [Int64]).flatMap { PreferencesEntry(PendingEphemeralSendPeers(peerIds: $0)) })
                })
            case "mark":
                _ = try host.first(account.postbox.transaction { markPendingEphemeralSend(transaction: $0, peerId: PeerId(action["peer"] as! Int64)) })
            case "pending":
                let ids = try host.first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.pendingEphemeralSendPeers)?.get(PendingEphemeralSendPeers.self)?.peerIds })
                trace.append(ids as Any)
            case "flags":
                let flags = try host.first(account.postbox.transaction { tx -> Int32? in
                    let data = tx.getPeerCachedData(peerId: PeerId(action["peer"] as! Int64))
                    return (data as? CachedGroupData)?.flags.rawValue ?? (data as? CachedChannelData)?.flags.rawValue
                })
                trace.append(flags as Any)
            case "read":
                let message = try host.first(account.postbox.transaction { $0.getMessage(ephemeralKey(action["id"])) })
                trace.append(try ephemeralObservation(message, field: action["field"] as! String))
            case "refresh": trace.append(try host.terminal(messages.refreshWelcomeMessages(peerId: PeerId(action["peer"] as! Int64))))
            case "clear": trace.append(try host.terminal(messages.deleteAllWelcomeMessages(peerId: PeerId(action["peer"] as! Int64))))
            case "sweep": trace.append(try host.terminal(_internal_failStaleEphemeralOutgoingMessages(postbox: account.postbox)))
            case "revert": trace.append(try host.terminal(messages.revertAnchoredEphemeralMessage(messageId: ephemeralKey(action["id"]))))
            case "retry": trace.append(try host.first(messages.retryEphemeralOutgoingMessage(messageId: ephemeralKey(action["id"]))).map(ephemeralParts) as Any)
            case "send": trace.append(try host.first(_internal_sendEphemeralOutgoingMessage(account: account, messageId: ephemeralKey(action["id"]))).map(ephemeralParts) as Any)
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["rpc"] = Dictionary(uniqueKeysWithValues: scripts.keys.map { ($0, network.payloads($0).map { Array($0) }) })
    }
    return result
}
#endif
