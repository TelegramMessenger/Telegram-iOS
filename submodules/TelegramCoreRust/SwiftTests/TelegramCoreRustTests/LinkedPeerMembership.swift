#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedMembershipFields = [String: Any]

private func linkedMembershipField<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedMembershipJSON<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedMembershipId(_ value: Any?) throws -> PeerId {
    let id: Int64 = try linkedMembershipField(value)
    return PeerId(id)
}

private func linkedMembershipSeed(_ fields: LinkedMembershipFields) throws -> (Peer, CachedPeerData?) {
    let kind: String = try linkedMembershipField(fields["kind"])
    let id = try linkedMembershipId(fields["id"])
    let data = fields["cache"] as? LinkedMembershipFields
    switch kind {
    case "group":
        let group = try TelegramGroup(id: id, title: linkedMembershipField(fields["title"]), photo: [],
            participantCount: linkedMembershipField(fields["count"]), role: .member, membership: .Member, flags: [],
            defaultBannedRights: nil, migrationReference: nil, creationDate: linkedMembershipField(fields["date"]),
            version: linkedMembershipField(fields["version"]))
        guard let data else { return (group, nil) }
        var cached = CachedGroupData().withUpdatedAbout(data["about"] as? String)
        if let roster = data["roster"] as? [LinkedMembershipFields] {
            let participants: [GroupParticipant] = try roster.map { item in
                let kind: String = try linkedMembershipField(item["kind"])
                let id = try linkedMembershipId(item["id"])
                let rank = item["rank"] as? String
                switch kind {
                case "creator": return .creator(id: id, rank: rank)
                case "member": return try .member(id: id, invitedBy: linkedMembershipId(item["by"]),
                    invitedAt: linkedMembershipField(item["at"]), rank: rank)
                case "admin": return try .admin(id: id, invitedBy: linkedMembershipId(item["by"]),
                    invitedAt: linkedMembershipField(item["at"]), rank: rank)
                default: throw CocoaError(.featureUnsupported)
                }
            }
            cached = try cached.withUpdatedParticipants(.init(participants: participants, version: linkedMembershipField(data["version"])))
        }
        return (group, cached)
    case "channel":
        let channel = try TelegramChannel(id: id, accessHash: .personal(linkedMembershipField(fields["hash"])),
            title: linkedMembershipField(fields["title"]), username: nil, photo: [], creationDate: linkedMembershipField(fields["date"]),
            version: linkedMembershipField(fields["version"]), participationStatus: .member, info: .group(.init(flags: [])),
            flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil, linkedCommunityId: nil)
        guard let data else { return (channel, nil) }
        return (channel, CachedChannelData().withUpdatedAbout(data["about"] as? String).withUpdatedParticipantsSummary(
            .init(memberCount: data["members"] as? Int32, adminCount: data["admins"] as? Int32,
                bannedCount: data["banned"] as? Int32, kickedCount: data["kicked"] as? Int32)))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedMembershipGroupParticipant(_ value: GroupParticipant) -> [Any] {
    switch value {
    case let .creator(id, rank): return ["creator", id.toInt64(), linkedMembershipJSON(rank)]
    case let .member(id, by, at, rank): return ["member", id.toInt64(), by.toInt64(), at, linkedMembershipJSON(rank)]
    case let .admin(id, by, at, rank): return ["admin", id.toInt64(), by.toInt64(), at, linkedMembershipJSON(rank)]
    }
}

private func linkedMembershipChannelParticipant(_ value: ChannelParticipant) -> [Any] {
    func admin(_ value: ChannelParticipantAdminInfo) -> [Any] {
        [value.rights.rights.rawValue, value.promotedBy.toInt64(), value.canBeEditedByAccountPeer]
    }
    switch value {
    case let .creator(id, info, rank):
        return ["creator", id.toInt64(), linkedMembershipJSON(info.map(admin)), linkedMembershipJSON(rank)]
    case let .member(id, at, info, ban, rank, subscription):
        let ban = ban.map { [$0.rights.flags.rawValue, $0.rights.untilDate, $0.restrictedBy.toInt64(), $0.timestamp, $0.isMember] as [Any] }
        return ["member", id.toInt64(), at, linkedMembershipJSON(info.map(admin)), linkedMembershipJSON(ban),
            linkedMembershipJSON(rank), linkedMembershipJSON(subscription)]
    }
}

private func linkedMembershipInvitee(_ value: TelegramForbiddenInvitePeer) -> [Any] {
    [value.peer.id.toInt64(), value.canInviteWithPremium, value.premiumRequiredToContact]
}

private func linkedMembershipGroupError(_ error: AddGroupMemberError) -> Any {
    if case let .privacy(result) = error {
        return ["privacy", linkedMembershipJSON(result?.forbiddenPeers.map(linkedMembershipInvitee))]
    }
    return String(describing: error)
}

private func linkedMembershipChannelError(_ error: AddChannelMemberError) -> Any {
    switch error {
    case let .restricted(peer): return ["restricted", linkedMembershipJSON(peer.map(linkedMembershipInvitee))] as [Any]
    case let .bot(id): return ["bot", id.toInt64()] as [Any]
    default: return String(describing: error)
    }
}

private func linkedMembershipResult<T, E>(_ signal: Signal<T, E>, host: OfflineAccountCase,
    value: @escaping (T) -> Any, error: @escaping (E) -> Any = { String(describing: $0) }) throws -> LinkedMembershipFields {
    try host.first(signal |> map { ["value": value($0)] }
        |> `catch` { failure -> Signal<LinkedMembershipFields, NoError> in .single(["error": error(failure)]) })
}

private func linkedMembershipStatus(_ status: PeerEmojiStatus) -> [Any] {
    switch status.content {
    case let .emoji(id):
        return ["emoji", id, linkedMembershipJSON(status.expirationDate)]
    case let .starGift(id, file, title, slug, pattern, inner, outer, patternColor, textColor):
        return ["gift", id, file, title, slug, pattern, inner, outer, patternColor, textColor, linkedMembershipJSON(status.expirationDate)]
    }
}

private func linkedMembershipGift(_ fields: LinkedMembershipFields) throws -> StarGift.UniqueGift {
    let attributes: [LinkedMembershipFields] = try linkedMembershipField(fields["attributes"])
    let parsed: [StarGift.UniqueGift.Attribute] = try attributes.map { value in
        let kind: String = try linkedMembershipField(value["kind"])
        let name: String = try linkedMembershipField(value["name"])
        let rarity: StarGift.UniqueGift.Attribute.Rarity
        switch value["rarity"] as? String {
        case "rare": rarity = .rare
        case "uncommon": rarity = .uncommon
        default: throw CocoaError(.featureUnsupported)
        }
        switch kind {
        case "model", "pattern":
            let id = try MediaId(namespace: linkedMembershipField(value["namespace"]), id: linkedMembershipField(value["file"]))
            let size: Int64 = try linkedMembershipField(value["size"])
            let file = try TelegramMediaFile(fileId: id, partialReference: nil, resource: EmptyMediaResource(),
                previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                mimeType: linkedMembershipField(value["mime"]), size: size,
                attributes: [], alternativeRepresentations: [])
            if kind == "model" {
                return try .model(name: name, file: file, rarity: rarity, crafted: linkedMembershipField(value["crafted"]))
            }
            return .pattern(name: name, file: file, rarity: rarity)
        case "backdrop":
            return try .backdrop(name: name, id: linkedMembershipField(value["id"]),
                innerColor: linkedMembershipField(value["inner"]), outerColor: linkedMembershipField(value["outer"]),
                patternColor: linkedMembershipField(value["pattern"]), textColor: linkedMembershipField(value["text"]), rarity: rarity)
        default: throw CocoaError(.featureUnsupported)
        }
    }
    return try StarGift.UniqueGift(id: linkedMembershipField(fields["id"]), giftId: linkedMembershipField(fields["giftId"]),
        title: linkedMembershipField(fields["title"]), number: linkedMembershipField(fields["number"]), slug: linkedMembershipField(fields["slug"]),
        owner: nil, attributes: parsed, availability: .init(issued: linkedMembershipField(fields["issued"]), total: linkedMembershipField(fields["total"])),
        giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil,
        valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
}

private func linkedMembershipRead(_ view: String, tx: Transaction, id: PeerId) -> Any {
    switch view {
    case "roster":
        let roster = (tx.getPeerCachedData(peerId: id) as? CachedGroupData)?.participants
        return linkedMembershipJSON(roster.map { [$0.version, $0.participants.map(linkedMembershipGroupParticipant)] as [Any] })
    case "counts":
        let counts = (tx.getPeerCachedData(peerId: id) as? CachedChannelData)?.participantsSummary
        return linkedMembershipJSON(counts.map {
            [linkedMembershipJSON($0.memberCount), linkedMembershipJSON($0.adminCount),
                linkedMembershipJSON($0.bannedCount), linkedMembershipJSON($0.kickedCount)]
        })
    case "about":
        let cached = tx.getPeerCachedData(peerId: id)
        if let group = cached as? CachedGroupData { return ["about": linkedMembershipJSON(group.about)] }
        if let channel = cached as? CachedChannelData { return ["about": linkedMembershipJSON(channel.about)] }
        return NSNull()
    case "title":
        let peer = tx.getPeer(id)
        if let group = peer as? TelegramGroup { return [group.title, group.participantCount, group.version] as [Any] }
        return linkedMembershipJSON((peer as? TelegramChannel)?.title)
    case "colors":
        return linkedMembershipJSON((tx.getPeer(id) as? TelegramChannel).map {
            [$0.title, linkedMembershipJSON($0.nameColor?.rawValue), linkedMembershipJSON($0.backgroundEmojiId),
                linkedMembershipJSON($0.profileColor?.rawValue), linkedMembershipJSON($0.profileBackgroundEmojiId)] as [Any]
        })
    case "status":
        return linkedMembershipJSON((tx.getPeer(id) as? TelegramChannel)?.emojiStatus.map(linkedMembershipStatus))
    case "bot":
        return linkedMembershipJSON((tx.getPeer(id) as? TelegramUser).map {
            [linkedMembershipJSON($0.firstName), linkedMembershipJSON($0.username), $0.botInfo != nil] as [Any]
        })
    default: return NSNull()
    }
}

private func linkedMembershipAction(_ action: LinkedMembershipFields, account: Account,
    peers: TelegramEngine.Peers, host: OfflineAccountCase) throws -> Any {
    func peer() throws -> PeerId { try linkedMembershipId(action["peer"]) }
    func member() throws -> PeerId { try linkedMembershipId(action["member"]) }
    func nameColor() throws -> PeerNameColor { try PeerNameColor(rawValue: linkedMembershipField(action["nameColor"])) }
    let op: String = try linkedMembershipField(action["op"])
    let profileColor = (action["profileColor"] as? Int32).map { PeerNameColor(rawValue: $0) }
    switch op {
    case "groupInvite":
        return try linkedMembershipResult(peers.addGroupMember(peerId: peer(), memberId: member()),
            host: host, value: { _ in true }, error: linkedMembershipGroupError)
    case "channelInvite":
        return try linkedMembershipResult(peers.addChannelMember(peerId: peer(), memberId: member()), host: host, value: { result in
            let (previous, rendered) = result
            return ["previous": linkedMembershipJSON(previous.map(linkedMembershipChannelParticipant)),
                "participant": linkedMembershipChannelParticipant(rendered.participant), "peer": rendered.peer.id.toInt64(),
                "peers": rendered.peers.values.map { $0.id.toInt64() }.sorted(),
                "activity": linkedMembershipJSON((rendered.presences[rendered.peer.id] as? TelegramUserPresence)?.lastActivity)] as LinkedMembershipFields
        }, error: linkedMembershipChannelError)
    case "batchInvite":
        let ids: [Int64] = try linkedMembershipField(action["members"])
        return try linkedMembershipResult(peers.addChannelMembers(peerId: peer(), memberIds: ids.map { PeerId($0) }),
            host: host, value: { $0.forbiddenPeers.map(linkedMembershipInvitee) }, error: linkedMembershipChannelError)
    case "title":
        return try linkedMembershipResult(peers.updatePeerTitle(peerId: peer(), title: linkedMembershipField(action["title"])),
            host: host, value: { _ in true })
    case "about":
        return try linkedMembershipResult(peers.updatePeerDescription(peerId: peer(), description: action["about"] as? String),
            host: host, value: { _ in true })
    case "nameColor":
        return try linkedMembershipResult(peers.updatePeerNameColor(peerId: peer(), nameColor: nameColor(),
            backgroundEmojiId: action["background"] as? Int64), host: host, value: { _ in true })
    case "profileColor":
        return try linkedMembershipResult(peers.updatePeerProfileColor(peerId: peer(), profileColor: profileColor,
            profileBackgroundEmojiId: action["profileBackground"] as? Int64), host: host, value: { _ in true })
    case "colors":
        return try linkedMembershipResult(peers.updatePeerNameColorAndEmoji(peerId: peer(), nameColor: nameColor(),
            backgroundEmojiId: action["background"] as? Int64, profileColor: profileColor,
            profileBackgroundEmojiId: action["profileBackground"] as? Int64), host: host, value: { _ in true })
    case "status":
        return try host.terminal(peers.updatePeerEmojiStatus(peerId: peer(), fileId: action["file"] as? Int64,
            expirationDate: action["expires"] as? Int32))
    case "gift":
        return try host.terminal(peers.updatePeerStarGiftStatus(peerId: peer(), starGift: linkedMembershipGift(linkedMembershipField(action["gift"])),
            expirationDate: action["expires"] as? Int32))
    case "requestedMessage", "requestedWebView":
        let ids: [Int64] = try linkedMembershipField(action["requested"])
        let requested = ids.map { PeerId($0) }
        let button: Int32 = try linkedMembershipField(action["button"])
        let signal: Signal<Void, SendBotRequestedPeerError>
        if op == "requestedMessage" {
            let message = try MessageId(peerId: peer(), namespace: linkedMembershipField(action["namespace"]), id: linkedMembershipField(action["message"]))
            signal = peers.sendBotRequestedPeer(messageId: message, buttonId: button, requestedPeerIds: requested)
        } else {
            signal = try peers.sendBotRequestedPeer(peerId: peer(), requestId: linkedMembershipField(action["request"]),
                buttonId: button, requestedPeerIds: requested)
        }
        return try linkedMembershipResult(signal, host: host, value: { _ in true })
    case "bot":
        return try linkedMembershipResult(peers.createBot(name: linkedMembershipField(action["name"]), username: linkedMembershipField(action["username"]),
            managerPeerId: peer(), viaDeeplink: linkedMembershipField(action["deeplink"])), host: host, value: { $0.id.toInt64() }, error: { error in
                if case let .suffixLimitExceeded(limit) = error { return ["suffixLimitExceeded", linkedMembershipJSON(limit)] as [Any] }
                return String(describing: error)
            })
    case "button":
        return try linkedMembershipResult(peers.getRequestedWebViewButton(botId: peer(), requestId: linkedMembershipField(action["request"])),
            host: host, value: { button in
                [button.title, String(describing: button.action), linkedMembershipJSON(button.titleWhenForwarded),
                    linkedMembershipJSON(button.style?.color?.rawValue), linkedMembershipJSON(button.style?.iconFileId)] as [Any]
            })
    case "media":
        let files: [Int64] = try linkedMembershipField(action["files"])
        let namespace: Int32 = try linkedMembershipField(action["namespace"])
        return try host.first(account.postbox.transaction { tx in
            files.map { file in
                linkedMembershipJSON((tx.getMedia(MediaId(namespace: namespace, id: file)) as? TelegramMediaFile)?.fileId.id)
            }
        })
    case "read":
        let id = try peer()
        let view: String = try linkedMembershipField(action["view"])
        return try host.first(account.postbox.transaction { linkedMembershipRead(view, tx: $0, id: id) })
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedPeerMembership(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: LinkedMembershipFields = [:]
    try host.withAccount { account, engine in
        let users: [Int64] = try linkedMembershipField(input["users"])
        try host.seedUsers(users, in: account)
        let fixtureFields: [LinkedMembershipFields] = try linkedMembershipField(input["peers"])
        let fixtures = try fixtureFields.map(linkedMembershipSeed)
        let presenceFields: [LinkedMembershipFields] = try linkedMembershipField(input["presences"])
        let presences = try Dictionary(uniqueKeysWithValues: presenceFields.map { fields -> (PeerId, PeerPresence) in
            try (linkedMembershipId(fields["id"]), TelegramUserPresence(status: .recently(isHidden: linkedMembershipField(fields["hidden"])),
                lastActivity: linkedMembershipField(fields["activity"])))
        })
        _ = try host.first(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: fixtures.map { $0.0 }, update: { _, updated in updated })
            let cached: [PeerId: CachedPeerData] = Dictionary(uniqueKeysWithValues: fixtures.compactMap { peer, value in
                value.map { (peer.id, $0) }
            })
            tx.updatePeerCachedData(peerIds: Set(cached.keys)) { id, _ in cached[id] }
            tx.updatePeerPresencesInternal(presences: presences, merge: { _, updated in updated })
        })
        let scripts: [String: [Any]] = try linkedMembershipField(input["replies"])
        for (method, values) in scripts {
            engine.enqueue(method, try values.map { value in
                if let error = value as? String { return .error(error) }
                let bytes: [UInt8] = try linkedMembershipField(value)
                return .value(Data(bytes))
            })
        }
        let dispatched = ValuePromise<Bool>(false)
        let awaited = input["awaitDispatch"] as? [String: String]
        if let awaited {
            let method: String = try linkedMembershipField(awaited["method"])
            let error: String = try linkedMembershipField(awaited["error"])
            engine.route(method) { _ in
                dispatched.set(true)
                return .error(error)
            }
        }
        let methods: [String] = try linkedMembershipField(input["methods"])
        let actions: [LinkedMembershipFields] = try linkedMembershipField(input["actions"])
        let peers = TelegramEngine(account: account).peers
        let trace = try actions.map { try linkedMembershipAction($0, account: account, peers: peers, host: host) }
        if awaited != nil { _ = try host.first(dispatched.get() |> filter { $0 }) }
        result = ["trace": trace, "payloads": Dictionary(uniqueKeysWithValues: methods.map { method in
            (method, engine.payloads(method).map { Array($0) })
        })]
    }
    return result
}
#endif
