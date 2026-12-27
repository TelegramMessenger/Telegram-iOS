#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private struct LinkedCachedPeerReply: Decodable {
    let reply: ScriptedEngine.Reply

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let error = try? value.decode(String.self) {
            reply = .error(error)
        } else {
            reply = .value(Data(try value.decode([UInt8].self)))
        }
    }
}

private struct LinkedCachedPeerSeed: Decodable {
    let kind: String
    let id: Int64
    let title: String?
    let hash: Int64?
    let creationDate: Int32
    let version: Int32?
    let flags: Int32?
    let participantCount: Int?
    let regularPeer: Int64?
    let role: Int32?
    let embeddedState: Int32?

    func peer() throws -> Peer {
        switch kind {
        case "group":
            return try TelegramGroup(
                id: PeerId(id), title: linkedCachedPeerRequire(title), photo: [], participantCount: linkedCachedPeerRequire(participantCount),
                role: .member, membership: .Member, flags: .init(rawValue: linkedCachedPeerRequire(flags)), defaultBannedRights: nil,
                migrationReference: nil, creationDate: creationDate, version: Int(linkedCachedPeerRequire(version))
            )
        case "channel":
            return try TelegramChannel(
                id: PeerId(id), accessHash: hash.map { .personal($0) }, title: linkedCachedPeerRequire(title), username: nil, photo: [],
                creationDate: creationDate, version: linkedCachedPeerRequire(version), participationStatus: .member, info: .group(.init(flags: [])),
                flags: .init(rawValue: linkedCachedPeerRequire(flags)), restrictionInfo: nil, adminRights: nil,
                bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
                verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil
            )
        case "community":
            return try TelegramCommunity(
                id: PeerId(id), accessHash: .personal(linkedCachedPeerRequire(hash)), title: linkedCachedPeerRequire(title),
                photo: [], creationDate: creationDate, participationStatus: .member, flags: .init(rawValue: linkedCachedPeerRequire(flags)),
                collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil
            )
        case "secret":
            let role = try linkedCachedPeerRequire(SecretChatRole(rawValue: linkedCachedPeerRequire(self.role)))
            let state = try linkedCachedPeerRequire(SecretChatEmbeddedPeerState(rawValue: linkedCachedPeerRequire(embeddedState)))
            return try TelegramSecretChat(
                id: PeerId(id), creationDate: creationDate, regularPeerId: PeerId(linkedCachedPeerRequire(regularPeer)),
                accessHash: linkedCachedPeerRequire(hash), role: role, embeddedState: state, messageAutoremoveTimeout: nil
            )
        default: throw CocoaError(.featureUnsupported)
        }
    }
}

private struct LinkedCachedPeerCacheSeed: Decodable {
    let kind: String
    let peer: Int64
    let about: String?
    let flags: Int32?
    let statusFlags: Int32?
    let inaccessible: Bool?

    func data() throws -> CachedPeerData {
        let status = statusFlags.map { PeerStatusSettings(flags: .init(rawValue: $0)) }
        switch kind {
        case "user":
            let data = try CachedUserData().withUpdatedAbout(about).withUpdatedFlags(.init(rawValue: linkedCachedPeerRequire(flags)))
            return status.map { data.withUpdatedPeerStatusSettings($0) } ?? data
        case "group":
            return CachedGroupData().withUpdatedAbout(about).withUpdatedPeerStatusSettings(status)
        case "channel":
            return try CachedChannelData().withUpdatedAbout(about).withUpdatedPeerStatusSettings(status)
                .withUpdatedIsNotAccessible(linkedCachedPeerRequire(inaccessible))
        case "secret":
            return CachedSecretChatData(peerStatusSettings: status)
        default: throw CocoaError(.featureUnsupported)
        }
    }
}

private struct LinkedCachedPeerMessage: Decodable {
    let peer: Int64
    let namespace: Int32
    let id: Int32
    let timestamp: Int32
    let flags: UInt32
    let text: String

    var message: StoreMessage {
        StoreMessage(
            id: MessageId(peerId: PeerId(peer), namespace: namespace, id: id),
            customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
            timestamp: timestamp, flags: .init(rawValue: flags), tags: [], globalTags: [], localTags: [],
            forwardInfo: nil, authorId: nil, text: text, attributes: [], media: []
        )
    }
}

private enum LinkedCachedPeerRefresh: String, Decodable {
    case supplemental, full

    func signal(account: Account, peer: PeerId) -> Signal<Bool, NoError> {
        switch self {
        case .supplemental:
            return fetchAndUpdateSupplementalCachedPeerData(peerId: peer, accountPeerId: account.peerId, network: account.network, postbox: account.postbox)
        case .full:
            return _internal_fetchAndUpdateCachedPeerData(accountPeerId: account.peerId, peerId: peer, network: account.network, postbox: account.postbox)
        }
    }
}

private struct LinkedCachedPeerAction: Decodable {
    let op: String
    let peer: Int64?
    let refresh: LinkedCachedPeerRefresh?
    let calls: [LinkedCachedPeerRefresh]?
    let terminal: Bool?
    let handle: String?
    let seed: LinkedCachedPeerSeed?
    let fields: [String]?
    let messages: [Int32]?
    let namespace: Int32?
}

private struct LinkedCachedPeerRequest: Decodable {
    let users: [Int64]
    let peers: [LinkedCachedPeerSeed]
    let caches: [LinkedCachedPeerCacheSeed]
    let messages: [LinkedCachedPeerMessage]
    let methods: [String]
    let replies: [String: [LinkedCachedPeerReply]]
    let actions: [LinkedCachedPeerAction]
}

private func linkedCachedPeerRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.coderReadCorrupt) }
    return value
}

private func linkedCachedPeerJSON<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedCachedPeerEncode<T: Encodable>(_ value: T?) throws -> Any {
    guard let value else { return NSNull() }
    return try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: .fragmentsAllowed)
}

private func linkedCachedPeerAmount(_ value: StarsAmount) -> [String: Any] {
    ["value": String(value.value), "nanos": value.nanos]
}

private func linkedCachedPeerMessage(_ id: MessageId) -> [String: Any] {
    ["peer": id.peerId.toInt64(), "namespace": id.namespace, "id": id.id]
}

private func linkedCachedPeerTimeout(_ timeout: CachedPeerAutoremoveTimeout) -> Any {
    switch timeout {
    case .unknown: return NSNull()
    case let .known(value): return ["value": linkedCachedPeerJSON(value?.peerValue)]
    }
}

private func linkedCachedPeerStatus(_ settings: PeerStatusSettings) -> [String: Any] {
    let bot = settings.managingBot.map { value -> [String: Any] in
        ["peer": value.id.toInt64(), "url": linkedCachedPeerJSON(value.manageUrl), "isPaused": value.isPaused, "canReply": value.canReply]
    }
    return [
        "flags": settings.flags.rawValue,
        "requestChatTitle": linkedCachedPeerJSON(settings.requestChatTitle), "requestChatDate": linkedCachedPeerJSON(settings.requestChatDate),
        "requestChatIsChannel": linkedCachedPeerJSON(settings.requestChatIsChannel), "managingBot": linkedCachedPeerJSON(bot),
        "paidMessageStars": linkedCachedPeerJSON(settings.paidMessageStars.map(linkedCachedPeerAmount)),
        "registrationDate": linkedCachedPeerJSON(settings.registrationDate), "phoneCountry": linkedCachedPeerJSON(settings.phoneCountry),
        "nameChangeDate": linkedCachedPeerJSON(settings.nameChangeDate), "photoChangeDate": linkedCachedPeerJSON(settings.photoChangeDate),
        "botInviter": linkedCachedPeerJSON(settings.botInviterId?.toInt64()), "botOwner": linkedCachedPeerJSON(settings.botOwnerId?.toInt64())
    ]
}

private func linkedCachedPeerParticipant(_ participant: GroupParticipant) -> [String: Any] {
    switch participant {
    case let .member(id, inviter, date, rank):
        return ["kind": "member", "id": id.toInt64(), "invitedBy": inviter.toInt64(), "invitedAt": date, "rank": linkedCachedPeerJSON(rank)]
    case let .creator(id, rank):
        return ["kind": "creator", "id": id.toInt64(), "rank": linkedCachedPeerJSON(rank)]
    case let .admin(id, inviter, date, rank):
        return ["kind": "admin", "id": id.toInt64(), "invitedBy": inviter.toInt64(), "invitedAt": date, "rank": linkedCachedPeerJSON(rank)]
    }
}

private func linkedCachedPeerUser(_ value: CachedUserData) -> [String: Any] {
    let personal: Any
    switch value.personalChannel {
    case .unknown: personal = NSNull()
    case let .known(channel):
        personal = ["value": linkedCachedPeerJSON(channel.map { item -> [String: Any] in
            [
                "id": item.peerId.toInt64(), "subscriberCount": linkedCachedPeerJSON(item.subscriberCount),
                "topMessageId": linkedCachedPeerJSON(item.topMessageId)
            ]
        })]
    }
    let bot = value.connectedBot.map { item -> [String: Any] in
        [
            "id": item.id.toInt64(), "device": linkedCachedPeerJSON(item.device),
            "date": linkedCachedPeerJSON(item.date), "location": linkedCachedPeerJSON(item.location)
        ]
    }
    return [
        "kind": "user", "about": linkedCachedPeerJSON(value.about), "flags": value.flags.rawValue,
        "status": linkedCachedPeerJSON(value.peerStatusSettings.map(linkedCachedPeerStatus)),
        "statusFlags": linkedCachedPeerJSON(value.peerStatusSettings?.flags.rawValue), "isBlocked": value.isBlocked,
        "voiceCallsAvailable": value.voiceCallsAvailable, "videoCallsAvailable": value.videoCallsAvailable,
        "callsPrivate": value.callsPrivate, "canPinMessages": value.canPinMessages, "voiceMessagesAvailable": value.voiceMessagesAvailable,
        "hasScheduledMessages": value.hasScheduledMessages, "commonGroupCount": value.commonGroupCount,
        "pinnedMessage": linkedCachedPeerJSON(value.pinnedMessageId.map(linkedCachedPeerMessage)),
        "autoremoveTimeout": linkedCachedPeerTimeout(value.autoremoveTimeout),
        "personalChannel": personal, "starGiftsCount": linkedCachedPeerJSON(value.starGiftsCount),
        "sendPaidMessageStars": linkedCachedPeerJSON(value.sendPaidMessageStars.map(linkedCachedPeerAmount)),
        "botManager": linkedCachedPeerJSON(value.botManagerId?.toInt64()), "connectedBot": linkedCachedPeerJSON(bot)
    ]
}

private func linkedCachedPeerGroup(_ value: CachedGroupData) throws -> [String: Any] {
    let participants = value.participants.map { list -> [String: Any] in
        ["version": list.version, "participants": list.participants.map(linkedCachedPeerParticipant)]
    }
    return [
        "kind": "group", "about": linkedCachedPeerJSON(value.about), "flags": value.flags.rawValue,
        "statusFlags": linkedCachedPeerJSON(value.peerStatusSettings?.flags.rawValue),
        "hasScheduledMessages": value.hasScheduledMessages, "participants": linkedCachedPeerJSON(participants),
        "invitedBy": linkedCachedPeerJSON(value.invitedBy?.toInt64()),
        "pinnedMessage": linkedCachedPeerJSON(value.pinnedMessageId.map(linkedCachedPeerMessage)),
        "autoremoveTimeout": linkedCachedPeerTimeout(value.autoremoveTimeout),
        "chatTheme": try linkedCachedPeerEncode(value.chatTheme), "inviteRequestsPending": linkedCachedPeerJSON(value.inviteRequestsPending),
        "reactionSettings": try linkedCachedPeerEncode(value.reactionSettings.knownValue)
    ]
}

private func linkedCachedPeerChannel(_ value: CachedChannelData) throws -> [String: Any] {
    let discussion: Any
    switch value.linkedDiscussionPeerId {
    case .unknown: discussion = NSNull()
    case let .known(id): discussion = ["value": linkedCachedPeerJSON(id?.toInt64())]
    }
    let summary = value.participantsSummary
    let counts = [
        "member": linkedCachedPeerJSON(summary.memberCount), "admin": linkedCachedPeerJSON(summary.adminCount),
        "banned": linkedCachedPeerJSON(summary.bannedCount), "kicked": linkedCachedPeerJSON(summary.kickedCount)
    ]
    return [
        "kind": "channel", "isNotAccessible": value.isNotAccessible, "about": linkedCachedPeerJSON(value.about),
        "flags": value.flags.rawValue, "statusFlags": linkedCachedPeerJSON(value.peerStatusSettings?.flags.rawValue),
        "participants": counts, "pinnedMessage": linkedCachedPeerJSON(value.pinnedMessageId.map(linkedCachedPeerMessage)),
        "minAvailableMessage": linkedCachedPeerJSON(value.minAvailableMessageId.map(linkedCachedPeerMessage)),
        "discussion": discussion, "autoremoveTimeout": linkedCachedPeerTimeout(value.autoremoveTimeout),
        "hasScheduledMessages": value.hasScheduledMessages, "invitedBy": linkedCachedPeerJSON(value.invitedBy?.toInt64()),
        "invitedOn": linkedCachedPeerJSON(value.invitedOn), "reactionSettings": try linkedCachedPeerEncode(value.reactionSettings.knownValue),
        "viewForumAsMessages": linkedCachedPeerJSON(value.viewForumAsMessages.knownValue),
        "membersHidden": linkedCachedPeerJSON(value.membersHidden.knownValue?.value),
        "boostsToUnrestrict": linkedCachedPeerJSON(value.boostsToUnrestrict)
    ]
}

private func linkedCachedPeerCommunity(_ value: CachedCommunityData) -> [String: Any] {
    [
        "kind": "community", "about": linkedCachedPeerJSON(value.about), "photo": linkedCachedPeerJSON(value.photo?.id?.id),
        "adminsCount": linkedCachedPeerJSON(value.adminsCount), "kickedCount": linkedCachedPeerJSON(value.kickedCount),
        "pendingRequests": linkedCachedPeerJSON(value.pendingRequests),
        "linkedPeers": value.linkedPeers.map { peer -> [String: Any] in
            ["id": peer.peerId.toInt64(), "visible": linkedCachedPeerJSON(peer.visible), "canViewHistory": peer.canViewHistory]
        }
    ]
}

private func linkedCachedPeerSnapshot(_ value: CachedPeerData?) throws -> [String: Any]? {
    guard let value else { return nil }
    switch value {
    case let user as CachedUserData: return linkedCachedPeerUser(user)
    case let group as CachedGroupData: return try linkedCachedPeerGroup(group)
    case let channel as CachedChannelData: return try linkedCachedPeerChannel(channel)
    case let community as CachedCommunityData: return linkedCachedPeerCommunity(community)
    case let secret as CachedSecretChatData:
        return ["kind": "secret", "status": linkedCachedPeerJSON(secret.peerStatusSettings.map(linkedCachedPeerStatus))]
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedCachedPeerNotification(_ value: TelegramPeerNotificationSettings) -> [String: Any] {
    let mute: [String: Any]
    switch value.muteState {
    case .default: mute = ["kind": "default"]
    case .unmuted: mute = ["kind": "unmuted"]
    case let .muted(until): mute = ["kind": "muted", "until": until]
    }
    let previews: String
    switch value.displayPreviews {
    case .default: previews = "default"
    case .show: previews = "show"
    case .hide: previews = "hide"
    }
    return ["mute": mute, "previews": previews]
}

private struct LinkedCachedPeerPending {
    let value: ValuePromise<[Bool]?>
    let disposable: Disposable
}

private func linkedCachedPeerRun(
    _ action: LinkedCachedPeerAction,
    pending: inout [String: LinkedCachedPeerPending],
    account: Account,
    host: OfflineAccountCase
) throws -> Any {
    switch action.op {
    case "start":
        let name = try linkedCachedPeerRequire(action.handle)
        let peer = PeerId(try linkedCachedPeerRequire(action.peer))
        let calls = try linkedCachedPeerRequire(action.calls)
        let value = ValuePromise<[Bool]?>(nil)
        let disposable = (combineLatest(calls.map { $0.signal(account: account, peer: peer) }) |> take(1)).start(next: { value.set($0) })
        pending[name]?.disposable.dispose()
        pending[name] = LinkedCachedPeerPending(value: value, disposable: disposable)
        return NSNull()
    case "peek", "await":
        let name = try linkedCachedPeerRequire(action.handle)
        let signal = try linkedCachedPeerRequire(pending[name]).value.get()
        let observation = try host.first(action.op == "await" ? (signal |> filter { $0 != nil }) : signal)
        return linkedCachedPeerJSON(observation)
    case "insert":
        let peer = try linkedCachedPeerRequire(action.seed).peer()
        _ = try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
        })
        return NSNull()
    default: break
    }

    let peer = PeerId(try linkedCachedPeerRequire(action.peer))
    switch action.op {
    case "refresh":
        let signal = try linkedCachedPeerRequire(action.refresh).signal(account: account, peer: peer)
        return action.terminal == true ? try host.terminal(signal) : try host.first(signal)
    case "exists":
        return try host.first(account.postbox.transaction { $0.getPeer(peer) != nil })
    case "cache":
        let cached = try host.first(account.postbox.transaction { $0.getPeerCachedData(peerId: peer) })
        guard let snapshot = try linkedCachedPeerSnapshot(cached) else { return NSNull() }
        let fields = try linkedCachedPeerRequire(action.fields)
        return try Dictionary(uniqueKeysWithValues: fields.map { ($0, try linkedCachedPeerRequire(snapshot[$0])) })
    case "notification":
        let value = try host.first(account.postbox.transaction { $0.getPeerNotificationSettings(id: peer) as? TelegramPeerNotificationSettings })
        return linkedCachedPeerJSON(value.map(linkedCachedPeerNotification))
    case "messages":
        let ids = try linkedCachedPeerRequire(action.messages)
        let namespace = try linkedCachedPeerRequire(action.namespace)
        return try host.first(account.postbox.transaction { transaction in
            ids.map { id in
                linkedCachedPeerJSON(transaction.getMessage(MessageId(peerId: peer, namespace: namespace, id: id))?.text)
            }
        })
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedCachedPeers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let data = try JSONSerialization.data(withJSONObject: input)
    let request = try JSONDecoder().decode(LinkedCachedPeerRequest.self, from: data)
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        try host.seedUsers(request.users, in: account)
        let peers = try request.peers.map { try $0.peer() }
        let caches = try request.caches.map { (PeerId($0.peer), try $0.data()) }
        _ = try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
            for (peer, cache) in caches {
                transaction.updatePeerCachedData(peerIds: [peer]) { _, _ in cache }
            }
            _ = transaction.addMessages(request.messages.map(\.message), location: .UpperHistoryBlock)
        })
        for (method, replies) in request.replies {
            engine.enqueue(method, replies.map(\.reply))
        }
        var pending: [String: LinkedCachedPeerPending] = [:]
        defer { pending.values.forEach { $0.disposable.dispose() } }
        var trace: [Any] = []
        for action in request.actions {
            trace.append(try linkedCachedPeerRun(action, pending: &pending, account: account, host: host))
        }
        result["trace"] = trace
        result["payloads"] = Dictionary(uniqueKeysWithValues: request.methods.map { method in
            (method, engine.payloads(method).map { Array($0) })
        })
    }
    return result
}
#endif
