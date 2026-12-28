#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private typealias Fields = [String: Any]

private func outcome<T, E>(_ signal: Signal<T, E>, seconds: TimeInterval = 5, _ value: @escaping (T) -> Any) -> [Any] {
    let ended = XCTestExpectation(description: "ended")
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { next in
        _ = events.modify { $0 + [value(next)] }
    }, error: { error in
        _ = events.modify { $0 + [["error", String(describing: error).replacingOccurrences(of: "TelegramCore.", with: "")] as [Any]] }
        ended.fulfill()
    }, completed: {
        _ = events.modify { $0 + ["done"] }
        ended.fulfill()
    })
    if XCTWaiter.wait(for: [ended], timeout: seconds) != .completed {
        _ = events.modify { $0 + ["pending"] }
    }
    disposable.dispose()
    return events.with { $0 }
}

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func int(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func string(_ value: Any) -> String? {
    value as? String
}

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    return PeerId(namespace: ._internalFromInt32Value(Int32(int(fields[0]))), id: ._internalFromInt64Value(int(fields[1])))
}

private func key(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func time(_ value: Int32) -> Any {
    abs(Int64(value) - Int64(Date().timeIntervalSince1970)) < 120 ? "now" : value
}

private func makePeer(_ fields: Fields) throws -> Peer {
    let id = peerId(fields["id"]!)
    let name = fields["name"] as? String ?? ""
    let hash = fields["hash"].map { TelegramPeerAccessHash.personal(int($0)) }
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        let bot = fields["bot"] as? Bool ?? false
        return TelegramUser(id: id, accessHash: hash, firstName: name, lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: name, photo: [], participantCount: 3, role: .member, membership: .Member,
            flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 4)
    case Namespaces.Peer.CloudChannel:
        if fields["community"] as? Bool ?? false {
            return TelegramCommunity(id: id, accessHash: hash, title: name, photo: [], creationDate: 1, participationStatus: .member,
                flags: [], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
        }
        let broadcast = fields["broadcast"] as? Bool ?? false
        let forum = fields["forum"] as? Bool ?? false
        return TelegramChannel(id: id, accessHash: hash, title: name, username: nil, photo: [], creationDate: 1, version: 1,
            participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])),
            flags: forum ? [.isForum] : [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func adminRights(_ rights: TelegramChatAdminRights?) -> Any {
    opt(rights.map { $0.rights.rawValue })
}

private func adminInfo(_ info: ChannelParticipantAdminInfo?) -> Any {
    opt(info.map { [adminRights($0.rights), key($0.promotedBy), $0.canBeEditedByAccountPeer] as [Any] })
}

private func describe(_ participant: ChannelParticipant?) -> Any {
    guard let participant else { return NSNull() }
    switch participant {
    case let .creator(id, info, rank):
        return ["creator", key(id), adminInfo(info), opt(rank)] as [Any]
    case let .member(id, invitedAt, info, banInfo, rank, subscriptionUntilDate):
        let ban: Any = opt(banInfo.map { [$0.rights.flags.rawValue, $0.rights.untilDate, key($0.restrictedBy), time($0.timestamp), $0.isMember] as [Any] })
        return ["member", key(id), time(invitedAt), adminInfo(info), ban, opt(rank), opt(subscriptionUntilDate)] as [Any]
    }
}

private func describe(_ value: RenderedChannelParticipant?) -> Any {
    guard let value else { return NSNull() }
    return [describe(value.participant), key(value.peer.id),
        value.peers.keys.map(key).sorted { $0.lexicographicallyPrecedes($1) },
        value.presences.keys.map(key).sorted { $0.lexicographicallyPrecedes($1) }] as [Any]
}

private func describe(_ participant: GroupParticipant) -> Any {
    switch participant {
    case let .creator(id, rank):
        return ["creator", key(id), opt(rank)] as [Any]
    case let .member(id, invitedBy, invitedAt, rank):
        return ["member", key(id), key(invitedBy), invitedAt, opt(rank)] as [Any]
    case let .admin(id, invitedBy, invitedAt, rank):
        return ["admin", key(id), key(invitedBy), invitedAt, opt(rank)] as [Any]
    }
}

private func botInfo(_ id: PeerId) -> CachedPeerBotInfo {
    CachedPeerBotInfo(peerId: id, botInfo: BotInfo(description: "", photo: nil, video: nil, commands: [], menuButton: .commands,
        privacyPolicyUrl: nil, appSettings: nil, verifierSettings: nil))
}

private func cachedData(_ kind: String, _ fields: Fields) -> CachedPeerData {
    func count(_ name: String) -> Int32? {
        fields[name].map { Int32(int($0)) }
    }
    let bots = (fields["bots"] as? [Any] ?? []).map { botInfo(peerId($0)) }
    switch kind {
    case "channel":
        return CachedChannelData().withUpdatedBotInfos(bots).withUpdatedParticipantsSummary(
            .init(memberCount: count("members"), adminCount: count("admins"), bannedCount: count("banned"), kickedCount: count("kicked")))
    case "community":
        return CachedCommunityData().withUpdatedKickedCount(count("kicked"))
    case "group":
        let roster = (fields["roster"] as? [[Any]])?.map { item -> GroupParticipant in
            let id = peerId(item[1])
            switch item[0] as! String {
            case "creator": return .creator(id: id, rank: nil)
            case "admin": return .admin(id: id, invitedBy: peerId(item[2]), invitedAt: Int32(int(item[3])), rank: string(item[4]))
            default: return .member(id: id, invitedBy: peerId(item[2]), invitedAt: Int32(int(item[3])), rank: string(item[4]))
            }
        }
        return CachedGroupData().withUpdatedBotInfos(bots).withUpdatedParticipants(roster.map { CachedGroupParticipants(participants: $0, version: 7) })
    default:
        return CachedUserData()
    }
}

private func describeCache(_ data: CachedPeerData?) -> Any {
    if let data = data as? CachedChannelData {
        let summary = data.participantsSummary
        return ["channel", opt(summary.memberCount), opt(summary.adminCount), opt(summary.bannedCount), opt(summary.kickedCount),
            data.botInfos.map { key($0.peerId) }, opt(data.guardBotId.map(key)), opt(data.boostsToUnrestrict)] as [Any]
    } else if let data = data as? CachedGroupData {
        let participants: Any = opt(data.participants.map { [$0.version, $0.participants.map(describe)] as [Any] })
        return ["group", participants, data.botInfos.map { key($0.peerId) }] as [Any]
    } else if let data = data as? CachedCommunityData {
        return ["community", opt(data.kickedCount)] as [Any]
    }
    return NSNull()
}

private func apply(_ a: [Any], account: Account, engine: TelegramEngine, host: OfflineAccountCase) throws -> Any {
    let peers = engine.peers
    func write(_ body: @escaping (Transaction) -> Void) throws -> Any {
        try host.terminal(account.postbox.transaction(body))
    }
    func read(_ body: @escaping (Transaction) -> Any) throws -> Any {
        try host.first(account.postbox.transaction(body))
    }
    switch a[0] as! String {
    case "seed":
        let records = try (a[1] as! [Fields]).map(makePeer)
        return try write { updatePeersCustom(transaction: $0, peers: records, update: { _, updated in updated }) }
    case "presence":
        let id = peerId(a[1])
        return try write { $0.updatePeerPresencesInternal(presences: [id: TelegramUserPresence(status: .present(until: 9), lastActivity: 1)], merge: { _, updated in updated }) }
    case "cache":
        let id = peerId(a[1])
        let data = cachedData(a[2] as! String, a[3] as! Fields)
        return try write { $0.updatePeerCachedData(peerIds: Set([id]), update: { _, _ in data }) }
    case "readCache":
        let id = peerId(a[1])
        return try read { describeCache($0.getPeerCachedData(peerId: id)) }
    case "readRights":
        let id = peerId(a[1])
        return try read { transaction in
            let peer = transaction.getPeer(id)
            let rights = (peer as? TelegramGroup)?.defaultBannedRights ?? (peer as? TelegramChannel)?.defaultBannedRights
                ?? (peer as? TelegramCommunity)?.defaultBannedRights
            return opt(rights.map { [$0.flags.rawValue, $0.untilDate] })
        }
    case "ban":
        let rights = (a[3] as? NSNumber).map { TelegramChatBannedRights(flags: TelegramChatBannedRightsFlags(rawValue: $0.int32Value), untilDate: Int32(int(a[4]))) }
        return outcome(peers.updateChannelMemberBannedRights(peerId: peerId(a[1]), memberId: peerId(a[2]), rights: rights)) {
            [describe($0.0), describe($0.1), $0.2] as [Any]
        }
    case "remove":
        let rights = TelegramChatBannedRights(flags: TelegramChatBannedRightsFlags(rawValue: Int32(int(a[3]))), untilDate: 0)
        return outcome(peers.removeChannelMember(peerId: peerId(a[1]), memberId: peerId(a[2]), rights: rights)) {
            [describe($0.0), describe($0.1), $0.2] as [Any]
        }
    case "removeMember":
        return outcome(peers.removePeerMember(peerId: peerId(a[1]), memberId: peerId(a[2]))) { _ in "value" }
    case "defaultRights":
        let rights = TelegramChatBannedRights(flags: TelegramChatBannedRightsFlags(rawValue: Int32(int(a[2]))), untilDate: Int32(int(a[3])))
        return outcome(peers.updateDefaultChannelMemberBannedRights(peerId: peerId(a[1]), rights: rights)) { _ in "value" }
    case "boosts":
        return outcome(peers.updateChannelBoostsToUnlockRestrictions(peerId: peerId(a[1]), boosts: Int32(int(a[2])))) { _ in "value" }
    case "joinToSend":
        return outcome(peers.toggleChannelJoinToSend(peerId: peerId(a[1]), enabled: a[2] as! Bool)) { _ in "value" }
    case "joinRequest":
        let guardBot = (a[3] as? [Any]).map { peerId($0) }
        return outcome(peers.toggleChannelJoinRequest(peerId: peerId(a[1]), enabled: a[2] as! Bool, guardBotId: guardBot,
            applyToInvites: a[4] as! Bool, clearGuardBot: a[5] as! Bool)) { _ in "value" }
    case "join":
        return outcome(peers.joinChannel(peerId: peerId(a[1]), hash: string(a[2]), forNews: a[3] as! Bool)) { result in
            switch result {
            case let .joined(participant):
                return ["joined", describe(participant)] as [Any]
            case let .webView(value):
                return ["webView", key(value.botPeer.id), opt(value.url), value.queryId, opt(value.peerId.map(key))] as [Any]
            }
        }
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedEngineChannelMembers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let api = TelegramEngine(account: account)
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data((value as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        for a in input["actions"] as! [[Any]] {
            trace.append(try apply(a, account: account, engine: api, host: host))
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
