#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedFacadeFields = [String: Any]

private func linkedFacadeField<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedFacadeOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedFacadePeerId(_ value: Any?) throws -> PeerId {
    let id: Int64 = try linkedFacadeField(value)
    return PeerId(id)
}

private func linkedFacadeSeedPeer(_ fields: LinkedFacadeFields) throws -> Peer {
    let kind: String = try linkedFacadeField(fields["kind"])
    let id = try linkedFacadePeerId(fields["id"])
    switch kind {
    case "channel":
        return try TelegramChannel(id: id, accessHash: .personal(linkedFacadeField(fields["hash"])),
            title: linkedFacadeField(fields["title"]), username: nil, photo: [],
            creationDate: linkedFacadeField(fields["date"]), version: linkedFacadeField(fields["version"]),
            participationStatus: .member, info: .group(.init(flags: [])), flags: [],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    case "group":
        let migration = try (fields["migration"] as? LinkedFacadeFields).map { reference in
            try TelegramGroupToChannelMigrationReference(peerId: linkedFacadePeerId(reference["peer"]),
                accessHash: linkedFacadeField(reference["hash"]))
        }
        return try TelegramGroup(id: id, title: linkedFacadeField(fields["title"]), photo: [], participantCount: linkedFacadeField(fields["count"]),
            role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: migration,
            creationDate: linkedFacadeField(fields["date"]), version: linkedFacadeField(fields["version"]))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedFacadePreviews(_ value: Any?) throws -> PeerNotificationDisplayPreviews {
    let state: String = try linkedFacadeField(value)
    switch state {
    case "show": return .show
    case "hide": return .hide
    case "default": return .default
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedFacadeSound(_ value: Any?) throws -> PeerMessageSound {
    let fields: LinkedFacadeFields = try linkedFacadeField(value)
    let kind: String = try linkedFacadeField(fields["kind"])
    switch kind {
    case "default": return .default
    case "none": return .none
    case "cloud": return try .cloud(fileId: linkedFacadeField(fields["file"]))
    case "bundledClassic": return try .bundledClassic(id: linkedFacadeField(fields["id"]))
    case "bundledModern": return try .bundledModern(id: linkedFacadeField(fields["id"]))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedFacadeStoryMute(_ value: Any?) throws -> PeerStoryNotificationSettings.Mute {
    let raw: Int32 = try linkedFacadeField(value)
    guard let mute = PeerStoryNotificationSettings.Mute(rawValue: raw) else { throw CocoaError(.fileReadCorruptFile) }
    return mute
}

private func linkedFacadeStoryHide(_ value: Any?) throws -> PeerStoryNotificationSettings.HideSender {
    let raw: Int32 = try linkedFacadeField(value)
    guard let hide = PeerStoryNotificationSettings.HideSender(rawValue: raw) else { throw CocoaError(.fileReadCorruptFile) }
    return hide
}

private func linkedFacadeSeedNotification(_ fields: LinkedFacadeFields) throws -> TelegramPeerNotificationSettings {
    let state: String = try linkedFacadeField(fields["mute"])
    let mute: PeerMuteState
    switch state {
    case "unmuted": mute = .unmuted
    case "muted": mute = try .muted(until: linkedFacadeField(fields["until"]))
    case "default": mute = .default
    default: throw CocoaError(.featureUnsupported)
    }
    return try TelegramPeerNotificationSettings(muteState: mute, messageSound: linkedFacadeSound(fields["sound"]),
        displayPreviews: linkedFacadePreviews(fields["previews"]), storySettings: .init(
            mute: linkedFacadeStoryMute(fields["storyMute"]), hideSender: linkedFacadeStoryHide(fields["storyHide"]),
            sound: linkedFacadeSound(fields["storySound"])))
}

private func linkedFacadeSoundValue(_ sound: PeerMessageSound) -> [Any] {
    switch sound {
    case .default: return ["default"]
    case .none: return ["none"]
    case let .cloud(fileId): return ["cloud", fileId]
    case let .bundledClassic(id): return ["bundledClassic", id]
    case let .bundledModern(id): return ["bundledModern", id]
    }
}

private func linkedFacadeNotification(_ settings: TelegramPeerNotificationSettings) -> LinkedFacadeFields {
    let mute: [Any]
    switch settings.muteState {
    case .default: mute = ["default"]
    case .unmuted: mute = ["unmuted"]
    case let .muted(until): mute = ["muted", until]
    }
    return ["mute": mute, "sound": linkedFacadeSoundValue(settings.messageSound),
        "previews": String(describing: settings.displayPreviews),
        "story": [settings.storySettings.mute.rawValue, settings.storySettings.hideSender.rawValue, linkedFacadeSoundValue(settings.storySettings.sound)] as [Any]]
}

private func linkedFacadePresence(_ presence: TelegramUserPresence) -> [Any] {
    let status: [Any]
    switch presence.status {
    case .none: status = ["none"]
    case let .present(until): status = ["present", until]
    case let .recently(hidden): status = ["recently", hidden]
    case let .lastWeek(hidden): status = ["lastWeek", hidden]
    case let .lastMonth(hidden): status = ["lastMonth", hidden]
    }
    return [status, presence.lastActivity]
}

private func linkedFacadeRecent(_ entry: RecentlySearchedPeer) -> [Any] {
    let label: String?
    switch entry.peer.peer {
    case let user as TelegramUser: label = user.firstName
    case let channel as TelegramChannel: label = channel.title
    case let group as TelegramGroup: label = group.title
    default: label = nil
    }
    return [entry.peer.peerId.toInt64(), linkedFacadeOptional(label),
        linkedFacadeOptional(entry.presence.map(linkedFacadePresence)),
        linkedFacadeOptional(entry.notificationSettings.map(linkedFacadeNotification)),
        entry.unreadCount, linkedFacadeOptional(entry.subpeerSummary?.count)]
}

private func linkedFacadeDomain(_ fields: LinkedFacadeFields) throws -> AddressNameDomain {
    let kind: String = try linkedFacadeField(fields["domain"])
    switch kind {
    case "account": return .account
    case "peer": return try .peer(linkedFacadePeerId(fields["peer"]))
    case "bot": return try .bot(linkedFacadePeerId(fields["peer"]))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedFacadeEmissions<T>(_ signal: Signal<T, NoError>, host: OfflineAccountCase,
    render: @escaping (T) -> Any) throws -> LinkedFacadeFields {
    let values = Atomic<[Any]>(value: [])
    let completed = try host.terminal(signal |> beforeNext { value in
        _ = values.modify { $0 + [render(value)] }
    })
    return ["completed": completed, "values": values.with { $0 }]
}

private func linkedFacadeAction(_ fields: LinkedFacadeFields, peers: TelegramEngine.Peers, account: Account, host: OfflineAccountCase) throws -> Any {
    func peer() throws -> PeerId { try linkedFacadePeerId(fields["peer"]) }
    let thread = fields["thread"] as? Int64
    let op: String = try linkedFacadeField(fields["op"])
    switch op {
    case "recentAdd":
        return try host.terminal(peers.addRecentlySearchedPeer(peerId: peer()))
    case "recentRemove":
        return try host.terminal(peers.removeRecentlySearchedPeer(peerId: peer()))
    case "recentClear":
        return try host.terminal(peers.clearRecentlySearchedPeers())
    case "recent":
        return try host.first(peers.recentlySearchedPeers()).map(linkedFacadeRecent)
    case "previews":
        return try host.terminal(peers.updatePeerDisplayPreviewsSetting(peerId: peer(), threadId: thread,
            displayPreviews: linkedFacadePreviews(fields["value"])))
    case "sound":
        return try host.terminal(peers.updatePeerNotificationSoundInteractive(peerId: peer(), threadId: thread,
            sound: linkedFacadeSound(fields["value"])))
    case "mute":
        return try host.terminal(peers.updatePeerMuteSetting(peerId: peer(), threadId: thread, muteInterval: fields["interval"] as? Int32))
    case "muteBatch":
        let ids: [Int64] = try linkedFacadeField(fields["ids"])
        return try host.terminal(peers.updateMultiplePeerMuteSettings(peerIds: ids.map { PeerId($0) }, muted: linkedFacadeField(fields["muted"])))
    case "muteToggle":
        return try host.terminal(peers.togglePeerMuted(peerId: peer(), threadId: thread))
    case "storyMute":
        return try host.terminal(peers.updatePeerStoriesMutedSetting(peerId: peer(), mute: linkedFacadeStoryMute(fields["value"])))
    case "storyHide":
        return try host.terminal(peers.updatePeerStoriesHideSenderSetting(peerId: peer(), hideSender: linkedFacadeStoryHide(fields["value"])))
    case "storySound":
        return try host.terminal(peers.updatePeerStorySoundInteractive(peerId: peer(), sound: linkedFacadeSound(fields["value"])))
    case "storyToggle":
        return try host.terminal(peers.togglePeerStoriesMuted(peerId: peer()))
    case "pending":
        let ids: [Int64] = try linkedFacadeField(fields["ids"])
        return try host.first(account.postbox.transaction { tx in
            ids.map { id in
                linkedFacadeOptional((tx.getPendingPeerNotificationSettings(PeerId(id)) as? TelegramPeerNotificationSettings).map(linkedFacadeNotification))
            }
        })
    case "validate":
        return try linkedFacadeEmissions(peers.validateAddressNameInteractive(domain: linkedFacadeDomain(fields),
            name: linkedFacadeField(fields["name"])), host: host, render: { value in
                switch value {
                case .checking: return ["checking"]
                case let .invalidFormat(error): return ["invalidFormat", String(describing: error)]
                case let .availability(status): return ["availability", String(describing: status)]
                }
            })
    case "availability":
        let status = try host.first(peers.addressNameAvailability(domain: linkedFacadeDomain(fields), name: linkedFacadeField(fields["name"])))
        return String(describing: status)
    case "antiSpamReport":
        let message = try MessageId(peerId: linkedFacadePeerId(fields["messagePeer"]),
            namespace: linkedFacadeField(fields["namespace"]), id: linkedFacadeField(fields["message"]))
        return try linkedFacadeEmissions(peers.reportAntiSpamFalsePositive(peerId: peer(), messageId: message), host: host, render: { $0 })
    case "antiSpam":
        return try linkedFacadeEmissions(peers.toggleAntiSpamProtection(peerId: peer(), enabled: linkedFacadeField(fields["enabled"])),
            host: host, render: { _ in NSNull() })
    case "autoTranslation":
        return try host.terminal(peers.toggleAutoTranslation(peerId: peer(), enabled: linkedFacadeField(fields["enabled"])))
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedPeerFacade(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: LinkedFacadeFields = [:]
    try host.withAccount { account, engine in
        let users: [Int64] = try linkedFacadeField(input["users"])
        try host.seedUsers(users, in: account)
        let fixtureFields: [LinkedFacadeFields] = try linkedFacadeField(input["peers"])
        let fixtures = try fixtureFields.map(linkedFacadeSeedPeer)
        let cacheFields: [LinkedFacadeFields] = try linkedFacadeField(input["cachedChannels"])
        let cached = try Dictionary(uniqueKeysWithValues: cacheFields.map { fields in
            try (linkedFacadePeerId(fields["id"]), CachedChannelData().withUpdatedParticipantsSummary(.init(
                memberCount: fields["members"] as? Int32, adminCount: fields["admins"] as? Int32,
                bannedCount: fields["banned"] as? Int32, kickedCount: fields["kicked"] as? Int32)))
        })
        let presenceFields: [LinkedFacadeFields] = try linkedFacadeField(input["presences"])
        let presences = try Dictionary(uniqueKeysWithValues: presenceFields.map { fields -> (PeerId, PeerPresence) in
            try (linkedFacadePeerId(fields["id"]), TelegramUserPresence(status: .present(until: linkedFacadeField(fields["until"])),
                lastActivity: linkedFacadeField(fields["activity"])))
        })
        let settingsFields: [LinkedFacadeFields] = try linkedFacadeField(input["settings"])
        let settings = try Dictionary(uniqueKeysWithValues: settingsFields.map { fields -> (PeerId, PeerNotificationSettings) in
            try (linkedFacadePeerId(fields["id"]), linkedFacadeSeedNotification(fields))
        })
        _ = try host.first(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: fixtures, update: { _, updated in updated })
            tx.updatePeerCachedData(peerIds: Set(cached.keys)) { id, _ in cached[id] }
            tx.updatePeerPresencesInternal(presences: presences, merge: { _, updated in updated })
            tx.updateCurrentPeerNotificationSettings(settings)
        })
        let scripts: [String: [Any]] = try linkedFacadeField(input["replies"])
        for (method, values) in scripts {
            engine.enqueue(method, try values.map { value in
                if let error = value as? String { return .error(error) }
                let bytes: [UInt8] = try linkedFacadeField(value)
                return .value(Data(bytes))
            })
        }
        let methods: [String] = try linkedFacadeField(input["methods"])
        let actions: [LinkedFacadeFields] = try linkedFacadeField(input["actions"])
        let peers = TelegramEngine(account: account).peers
        let trace = try actions.map { try linkedFacadeAction($0, peers: peers, account: account, host: host) }
        result = ["trace": trace, "payloads": Dictionary(uniqueKeysWithValues: methods.map { method in
            (method, engine.payloads(method).map { Array($0) })
        })]
    }
    return result
}
#endif
