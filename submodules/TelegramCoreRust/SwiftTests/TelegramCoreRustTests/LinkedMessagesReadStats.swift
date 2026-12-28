#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func readStatsNumber(_ value: Any?) -> Int64 {
    (value as? NSNumber)?.int64Value ?? 0
}

private func readStatsMessageId(_ value: Any?) -> MessageId {
    let fields = value as! [NSNumber]
    return MessageId(peerId: PeerId(fields[0].int64Value), namespace: fields[1].int32Value, id: fields[2].int32Value)
}

private func readStatsPeer(_ value: Any, host: OfflineAccountCase) -> Peer {
    let id = PeerId(readStatsNumber(value))
    let raw = id.id._internalGetInt64Value()
    switch id.namespace {
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 4, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case Namespaces.Peer.CloudChannel:
        return TelegramChannel(id: id, accessHash: .personal(raw + 1000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    default:
        return host.fixtureUser(id.toInt64())
    }
}

private func readStatsValue(_ stats: MessageReadStats?) -> Any {
    guard let stats else {
        return NSNull()
    }
    let timestamps = stats.readTimestamps.sorted(by: { $0.key.toInt64() < $1.key.toInt64() }).map { [$0.key.toInt64(), Int64($0.value)] }
    return [stats.reactionCount, stats.peers.map { $0.id.toInt64() }, timestamps] as [Any]
}

func observeLinkedMessagesReadStats(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: Fields = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            updatePeersCustom(transaction: transaction, peers: (input["peers"] as? [Any] ?? []).map { readStatsPeer($0, host: host) }, update: { _, updated in updated })
            for message in input["messages"] as? [Fields] ?? [] {
                let id = readStatsMessageId(message["id"])
                let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(readStatsNumber(message["author"])), text: "", attributes: [], media: [])], location: .UpperHistoryBlock)
            }
            return true
        })
        for value in input["messageIds"] as? [Any] ?? [] {
            trace.append(readStatsValue(try host.first(_internal_messageReadStats(account: account, id: readStatsMessageId(value)))))
        }
        for method in input["methods"] as? [String] ?? [] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
