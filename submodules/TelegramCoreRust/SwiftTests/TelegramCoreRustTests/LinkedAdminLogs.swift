#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LogFields = [String: Any]

private func logChannel(_ row: LogFields) -> TelegramChannel {
    TelegramChannel(id: PeerId(row["peer"] as! Int64), accessHash: .personal(row["hash"] as! Int64),
        title: row["title"] as! String, username: nil, photo: [], creationDate: row["date"] as! Int32,
        version: row["version"] as! Int32, participationStatus: .member, info: .group(.init(flags: [])),
        flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
        usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func logPeer(_ peer: Peer?) -> Any {
    guard let peer else { return NSNull() }
    return [peer.id.toInt64(), ((peer as? TelegramUser)?.firstName ?? (peer as? TelegramChannel)?.title) as Any] as [Any]
}

private func logMessage(_ message: Message) -> [Any] {
    let reply = message.attributes.compactMap { $0 as? ReplyMessageAttribute }.first?.messageId
    return [message.id.peerId.toInt64(), message.id.id, message.timestamp, message.text,
        logPeer(message.author), logPeer(message.peers[message.id.peerId]), reply?.id as Any,
        reply.flatMap { message.associatedMessages[$0]?.text } as Any]
}

private func logMember(_ value: RenderedChannelParticipant) -> [Any] {
    switch value.participant {
    case let .member(id, date, admin, ban, rank, until):
        let rights = admin.map { [$0.promotedBy.toInt64(), $0.canBeEditedByAccountPeer, $0.rights.rights.rawValue] as [Any] }
        let restriction = ban.map { [$0.restrictedBy.toInt64(), $0.isMember, $0.rights.untilDate, $0.rights.flags.rawValue] as [Any] }
        return [logPeer(value.peer._asPeer()), id.toInt64(), date, rank as Any, until as Any, rights as Any, restriction as Any]
    case let .creator(id, _, rank): return ["creator", id.toInt64(), rank as Any]
    }
}

private func logTopic(_ info: EngineMessageHistoryThread.Info) -> [Any] {
    [info.title, info.iconColor, info.icon as Any]
}

private func logAction(_ action: AdminLogEventAction) -> [Any] {
    switch action {
    case let .changeTitle(old, new): return ["title", old, new]
    case let .linkedPeerUpdated(old, new): return ["linked", logPeer(old), logPeer(new)]
    case .participantJoin: return ["join"]
    case .participantLeave: return ["leave"]
    case let .participantInvite(value): return ["invite", logMember(value)]
    case let .participantToggleAdmin(old, new): return ["admin", logMember(old), logMember(new)]
    case let .participantToggleBan(old, new): return ["ban", logMember(old), logMember(new)]
    case let .participantSubscriptionExtended(old, new): return ["subscription", logMember(old), logMember(new)]
    case let .editRank(id, old, new): return ["rank", id.toInt64(), old, new]
    case let .sendMessage(value): return ["send", logMessage(value)]
    case let .deleteMessage(value): return ["delete", logMessage(value)]
    case let .editMessage(old, new): return ["edit", logMessage(old), logMessage(new)]
    case let .updatePinned(value): return ["pin", value.map(logMessage) as Any]
    case let .pollStopped(value): return ["poll", logMessage(value)]
    case let .updateSlowmode(old, new): return ["slow", old as Any, new as Any]
    case let .changeHistoryTTL(old, new): return ["ttl", old as Any, new as Any]
    case let .changeNameColor(a, b, c, d): return ["name", a.rawValue, b as Any, c.rawValue, d as Any]
    case let .changeProfileColor(a, b, c, d): return ["profile", a?.rawValue as Any, b as Any, c?.rawValue as Any, d as Any]
    case let .changeUsernames(old, new): return ["names", old, new]
    case let .createTopic(info): return ["create", logTopic(info)]
    case let .deleteTopic(info): return ["remove", logTopic(info)]
    case let .editTopic(old, new): return ["topic", logTopic(old.info), old.isClosed, old.isHidden, logTopic(new.info), new.isClosed, new.isHidden]
    case let .pinTopic(old, new): return ["pinTopic", old.map(logTopic) as Any, new.map(logTopic) as Any]
    case let .toggleForum(value): return ["forum", value]
    case let .toggleAntiSpam(value): return ["spam", value]
    case let .toggleCopyProtection(value): return ["copy", value]
    case let .toggleAutoTranslation(value): return ["translation", value]
    case let .toggleSignatureProfiles(value): return ["profiles", value]
    case let .toggleInvites(value): return ["invites", value]
    case let .toggleSignatures(value): return ["signatures", value]
    case let .togglePreHistoryHidden(value): return ["history", value]
    default: return [String(describing: action)]
    }
}

func observeLinkedAdminLogs(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: LogFields = [:]
    try host.withAccount { account, engine in
        let method = input["method"] as! String
        engine.enqueue(method, (input["replies"] as! [Any]).map { value in
            if let error = value as? String { return .error(error) }
            return .value(Data(value as! [UInt8]))
        })
        let channels = (input["channels"] as! [LogFields]).map(logChannel)
        try host.seedUsers(input["users"] as! [Int64], in: account)
        _ = try host.first(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: channels, update: { _, updated in updated })
        })
        var trace: [Any] = []
        for action in input["actions"] as! [LogFields] {
            func messageId(_ id: Int32) -> MessageId {
                MessageId(peerId: PeerId(action["peer"] as! Int64), namespace: action["namespace"] as! Int32, id: id)
            }
            switch action["op"] as! String {
            case "store":
                let messages = (action["rows"] as! [LogFields]).map { row in
                    StoreMessage(id: messageId(row["id"] as! Int32), customStableId: nil, globallyUniqueId: nil,
                        groupingKey: nil, threadId: nil, timestamp: row["date"] as! Int32, flags: [.Incoming],
                        tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(row["author"] as! Int64),
                        text: row["text"] as! String, attributes: [], media: [])
                }
                _ = try host.first(account.postbox.transaction { $0.addMessages(messages, location: .Random) })
            case "messages":
                let ids = (action["ids"] as! [Int32]).map(messageId)
                trace.append(try host.first(account.postbox.transaction { tx in ids.map { tx.getMessage($0)?.text as Any } }))
            case "peers":
                let ids = action["ids"] as! [Int64]
                trace.append(try host.first(account.postbox.transaction { tx in ids.map { logPeer(tx.getPeer(PeerId($0))) } }))
            case "request":
                let request = channelAdminLogEvents(accountPeerId: account.peerId, postbox: account.postbox,
                    network: account.network, peerId: PeerId(action["peer"] as! Int64), maxId: action["max"] as! Int64,
                    minId: action["min"] as! Int64, limit: action["limit"] as! Int32, query: action["query"] as? String,
                    filter: (action["filter"] as? UInt32).map { AdminLogEventsFlags(rawValue: $0) },
                    admins: (action["admins"] as? [Int64])?.map { PeerId($0) })
                let pages = Atomic<[AdminLogEventsResult]>(value: [])
                let completed = try host.terminal(request |> beforeNext { page in _ = pages.modify { $0 + [page] } })
                let rows = pages.with { $0 }.map { page -> [Any] in
                    let peers = page.peers.values.sorted { $0.id.toInt64() < $1.id.toInt64() }.map { logPeer($0) }
                    let events = page.events.map { [$0.id, $0.date, $0.peerId.toInt64(), logAction($0.action)] as [Any] }
                    return [page.peerId.toInt64(), peers, events]
                }
                trace.append([completed, rows] as [Any])
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result = ["trace": trace, "rpc": engine.payloads(method).map { Array($0) }]
    }
    return result
}
#endif
