#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func communityNumber(_ value: Any?) -> Int64 {
    (value as? NSNumber)?.int64Value ?? 0
}

private func communityInt(_ value: Any?) -> Int32 {
    Int32(truncatingIfNeeded: communityNumber(value))
}

private func communityPeerId(_ value: Any?) -> PeerId {
    PeerId(communityNumber(value))
}

private func communityOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func communityPeer(_ fields: Fields) -> Peer {
    let id = communityPeerId(fields["id"])
    switch fields["kind"] as? String {
    case "community":
        return TelegramCommunity(id: id, accessHash: .personal(communityNumber(fields["hash"])), title: "Community", photo: [],
            creationDate: communityInt(fields["date"]), participationStatus: .member, flags: [],
            collapsedInDialogs: fields["collapsed"] as? Bool, adminRights: nil, defaultBannedRights: nil)
    case "secret":
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: communityPeerId(fields["user"]), accessHash: 1, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default:
        return TelegramUser(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 100), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}

private func communityApply(_ input: Fields, transaction: Transaction) {
    updatePeersCustom(transaction: transaction, peers: (input["peers"] as? [Fields] ?? []).map(communityPeer), update: { _, updated in updated })
    for fields in input["links"] as? [Fields] ?? [] {
        let links = (fields["peers"] as! [Any]).map { CachedCommunityData.CommunityLinkedPeer(peerId: communityPeerId($0), visible: nil) }
        transaction.updatePeerCachedData(peerIds: [communityPeerId(fields["community"])]) { _, _ in
            CachedCommunityData().withUpdatedLinkedPeers(links)
        }
    }
    for message in input["messages"] as? [Fields] ?? [] {
        let id = message["id"] as! [NSNumber]
        let peerId = PeerId(id[0].int64Value)
        let _ = transaction.addMessages([StoreMessage(id: MessageId(peerId: peerId, namespace: id[1].int32Value, id: id[2].int32Value), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: communityInt(message["ts"]), flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "", attributes: [], media: [])], location: .UpperHistoryBlock)
    }
    for fields in input["states"] as? [Fields] ?? [] {
        let peerId = communityPeerId(fields["peer"])
        if fields["secret"] as? Bool == true {
            let lower = MessageIndex.lowerBound(peerId: peerId, namespace: Namespaces.Message.SecretIncoming)
            transaction.resetIncomingReadStates([peerId: [Namespaces.Message.SecretIncoming: .indexBased(maxIncomingReadIndex: lower, maxOutgoingReadIndex: lower, count: communityInt(fields["count"]), markedUnread: fields["marked"] as? Bool ?? false)]])
        } else {
            transaction.resetIncomingReadStates([peerId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: communityInt(fields["in"]), maxOutgoingReadId: communityInt(fields["out"]), maxKnownId: communityInt(fields["known"]), count: communityInt(fields["count"]), markedUnread: fields["marked"] as? Bool ?? false)]])
        }
    }
    let deleted = (input["delete"] as? [[NSNumber]] ?? []).map { MessageId(peerId: PeerId($0[0].int64Value), namespace: $0[1].int32Value, id: $0[2].int32Value) }
    if !deleted.isEmpty {
        transaction.deleteMessages(deleted, forEachMedia: { _ in })
    }
    for fields in input["inclusions"] as? [Fields] ?? [] {
        transaction.updatePeerChatListInclusion(communityPeerId(fields["peer"]), inclusion: .ifHasMessagesOrOneOf(groupId: PeerGroupId(rawValue: communityInt(fields["group"])), pinningIndex: (fields["pin"] as? NSNumber)?.uint16Value, minTimestamp: (fields["min"] as? NSNumber)?.int32Value))
    }
    if let communities = input["communities"] {
        let ids = (communities as? [Any]).map { $0.map(communityPeerId) }
        let _ = updateCommunitiesState(transaction: transaction) { _ in CommunitiesState(communityIds: ids) }
    }
}

private func communityIndex(_ index: MessageIndex) -> [Any] {
    [Int(index.timestamp), Int(index.id.namespace), Int(index.id.id)]
}

private func communityCounters(_ counters: EnginePeerReadCounters) -> [Any] {
    let states = (counters._asReadCounters()?.states ?? []).map { namespace, state -> [Any] in
        switch state {
        case let .idBased(maxIncomingReadId, maxOutgoingReadId, maxKnownId, count, markedUnread):
            return [Int(namespace), Int(maxIncomingReadId), Int(maxOutgoingReadId), Int(maxKnownId), Int(count), markedUnread]
        case let .indexBased(maxIncomingReadIndex, maxOutgoingReadIndex, count, markedUnread):
            return [Int(namespace), communityIndex(maxIncomingReadIndex), communityIndex(maxOutgoingReadIndex), Int(count), markedUnread]
        }
    }
    return [states, counters.isMuted]
}

private func communitySummaries(_ summaries: [PeerId: CommunityChatListItemSummary]) -> [Any] {
    summaries.sorted(by: { $0.key.toInt64() < $1.key.toInt64() }).map { communityId, summary -> [Any] in
        let top: Any = summary.topMessage.map { [$0.id.peerId.toInt64(), Int($0.id.namespace), Int($0.id.id)] as [Any] } ?? NSNull()
        return [communityId.toInt64(), top, communityOptional(summary.readCounters.map(communityCounters)), communityOptional(summary.topTimestamp.map { Int($0) }), summary.hasLinkedPeers, summary.collapsedInDialogs]
    }
}

private func communityReport(_ ids: [PeerId], transaction: Transaction) -> [Any] {
    ids.map { id -> [Any] in
        let inclusion: Any
        switch transaction.getPeerChatListInclusion(id) {
        case .notIncluded:
            inclusion = NSNull()
        case let .ifHasMessagesOrOneOf(groupId, pinningIndex, minTimestamp):
            inclusion = [Int(groupId.rawValue), communityOptional(pinningIndex.map { Int($0) }), communityOptional(minTimestamp.map { Int($0) })] as [Any]
        }
        let linked = (transaction.getPeerCachedData(peerId: id) as? CachedCommunityData).map { $0.linkedPeers.map { $0.peerId.toInt64() } }
        return [id.toInt64(), inclusion, communityOptional(linked)]
    }
}

func observeLinkedMessagesCommunity(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [[UInt8]] = []
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [String]] ?? [:] {
            engine.enqueue(method, replies.map { .error($0) })
        }
        func barrier() throws {
            for _ in 0 ..< 16 {
                _ = try host.first(account.postbox.transaction { _ in true })
            }
        }
        func apply(_ fields: Fields) throws {
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                communityApply(fields, transaction: transaction)
                return true
            })
            try barrier()
        }
        try apply(input["setup"] as? Fields ?? [:])

        let emissions = Atomic<[[PeerId: CommunityChatListItemSummary]]>(value: [])
        let disposables = DisposableSet()
        defer {
            disposables.dispose()
        }
        for action in input["actions"] as? [Fields] ?? [] {
            switch action["do"] as! String {
            case "summaries":
                let ids = (action["ids"] as! [Any]).map(communityPeerId)
                trace.append(communitySummaries(try host.first(communityChatListItemSummaries(postbox: account.postbox, communityIds: ids))))
            case "watch":
                let ids = (action["ids"] as! [Any]).map(communityPeerId)
                disposables.add(communityChatListItemSummaries(postbox: account.postbox, communityIds: ids).start(next: { value in
                    let _ = emissions.modify { $0 + [value] }
                }))
                try barrier()
            case "emissions":
                trace.append(emissions.swap([]).map(communitySummaries))
            case "apply":
                try apply(action)
            case "manage":
                disposables.add(managedCommunityChatListItemSummaries(postbox: account.postbox, network: account.network, accountPeerId: account.peerId).start())
                try barrier()
            case "settle":
                usleep(400000)
                try barrier()
            case "report":
                let ids = (action["ids"] as! [Any]).map(communityPeerId)
                trace.append(try host.first(account.postbox.transaction { communityReport(ids, transaction: $0) }))
            default:
                trace.append("unknown")
            }
        }
        requests = engine.payloads("channels.getFullChannel").map { Array($0) }
    }
    return ["trace": trace, "requests": requests]
}
#endif
