#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func privacyPeerId(_ value: Any) -> PeerId {
    let fields = value as! [Int64]
    return PeerId(namespace: ._internalFromInt32Value(Int32(fields[0])), id: ._internalFromInt64Value(fields[1]))
}

private func privacyPeer(_ id: PeerId, host: OfflineAccountCase) throws -> Peer {
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        return host.fixtureUser(id.id._internalGetInt64Value())
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 7, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case Namespaces.Peer.CloudChannel:
        return TelegramChannel(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    case Namespaces.Peer.SecretChat:
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(1), accessHash: 1, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func privacyPeers(_ peers: [PeerId: SelectivePrivacyPeer]) -> Any {
    peers.values.sorted { $0.peer.id.toInt64() < $1.peer.id.toInt64() }.map {
        [$0.peer.id.namespace._internalGetInt32Value(), $0.peer.id.id._internalGetInt64Value(), $0.participantCount as Any, $0.userCount] as [Any]
    }
}

private func privacyRules(_ settings: SelectivePrivacySettings) -> Any {
    switch settings {
    case let .enableEveryone(disableFor):
        return ["everyone", privacyPeers(disableFor)] as [Any]
    case let .enableContacts(enableFor, disableFor, enableForPremium, enableForBots):
        return ["contacts", privacyPeers(enableFor), privacyPeers(disableFor), enableForPremium, enableForBots] as [Any]
    case let .disableEveryone(enableFor, enableForCloseFriends, enableForPremium, enableForBots):
        return ["nobody", privacyPeers(enableFor), enableForCloseFriends, enableForPremium, enableForBots] as [Any]
    }
}

private func privacyGlobal(_ settings: GlobalPrivacySettings) -> Any {
    let nonContacts: Any
    switch settings.nonContactChatsPrivacy {
    case .everybody: nonContacts = "everybody"
    case .requirePremium: nonContacts = "premium"
    case let .paidMessages(amount): nonContacts = amount.value
    }
    return [settings.automaticallyArchiveAndMuteNonContacts, settings.keepArchivedUnmuted, settings.keepArchivedFolders, settings.hideReadTime, nonContacts, settings.disallowedGifts.rawValue, settings.displayGiftButton] as [Any]
}

private func privacySelective(_ value: [Any], host: OfflineAccountCase) throws -> SelectivePrivacySettings {
    func peers(_ raw: Any) throws -> [PeerId: SelectivePrivacyPeer] {
        var result: [PeerId: SelectivePrivacyPeer] = [:]
        for id in (raw as! [Any]).map(privacyPeerId) {
            result[id] = SelectivePrivacyPeer(peer: try privacyPeer(id, host: host), participantCount: nil)
        }
        return result
    }
    switch value[0] as! String {
    case "everyone": return .enableEveryone(disableFor: try peers(value[1]))
    case "contacts": return .enableContacts(enableFor: try peers(value[1]), disableFor: try peers(value[2]), enableForPremium: value[3] as! Bool, enableForBots: value[4] as! Bool)
    case "nobody": return .disableEveryone(enableFor: try peers(value[1]), enableForCloseFriends: value[2] as! Bool, enableForPremium: value[3] as! Bool, enableForBots: value[4] as! Bool)
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedAuthPrivacy(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let privacy = TelegramEngine(account: account).privacy
        let replies = input["replies"] as! [String: [Any]]
        let polled = "messages.getDefaultHistoryTTL"
        let deadline = Date().addingTimeInterval(20)
        while engine.payloads(polled).isEmpty && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        let earlier = engine.payloads(polled).count
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func stored() throws -> Any {
            try host.first(account.postbox.transaction { tx -> Any in
                let global = tx.getPreferencesEntry(key: PreferencesKeys.globalPrivacySettings)?.get(GlobalPrivacySettings.self)
                let autoremove = tx.getPreferencesEntry(key: PreferencesKeys.globalMessageAutoremoveTimeoutSettings)?.get(GlobalMessageAutoremoveTimeoutSettings.self)
                return [global.map(privacyGlobal) as Any, autoremove.map { [$0.messageAutoremoveTimeout as Any] } as Any] as [Any]
            })
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "peers":
                let peers = try (a[1] as! [Any]).map { try privacyPeer(privacyPeerId($0), host: host) }
                _ = try host.terminal(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: peers, update: { _, updated in updated })
                })
            case "fetch":
                let values = Atomic<[Any]>(value: [])
                let completed = try host.terminal(privacy.requestAccountPrivacySettings() |> beforeNext { s in
                    let rules = [s.presence, s.groupInvitations, s.voiceCalls, s.voiceCallsP2P, s.profilePhoto, s.forwards, s.phoneNumber, s.voiceMessages, s.bio, s.birthday, s.giftsAutoSave, s.noPaidMessages, s.savedMusic].map(privacyRules)
                    let row: [Any] = [rules, s.phoneDiscoveryEnabled, privacyGlobal(s.globalSettings), s.accountRemovalTimeout, s.messageAutoremoveTimeout as Any]
                    _ = values.modify { $0 + [row] }
                })
                trace.append([completed, values.with { $0 }] as [Any])
            case "stored": trace.append(try stored())
            case "titles":
                let ids = (a[1] as! [Any]).map(privacyPeerId)
                trace.append(try host.first(account.postbox.transaction { tx in
                    ids.map { id -> Any in
                        let peer = tx.getPeer(id)
                        if let user = peer as? TelegramUser { return [user.firstName as Any, user.flags.contains(.isCloseFriend)] as [Any] }
                        if let group = peer as? TelegramGroup { return group.title }
                        if let channel = peer as? TelegramChannel { return channel.title }
                        return NSNull()
                    }
                }))
            case "global": trace.append(try host.terminal(privacy.updateGlobalPrivacySettings()))
            case "set":
                let f = a[1] as! [Any]
                let nonContacts: GlobalPrivacySettings.NonContactChatsPrivacy
                if let stars = f[4] as? Int64 {
                    nonContacts = .paidMessages(StarsAmount(value: stars, nanos: 0))
                } else {
                    nonContacts = f[4] as! String == "premium" ? .requirePremium : .everybody
                }
                let settings = GlobalPrivacySettings(automaticallyArchiveAndMuteNonContacts: f[0] as! Bool, keepArchivedUnmuted: f[1] as! Bool, keepArchivedFolders: f[2] as! Bool, hideReadTime: f[3] as! Bool, nonContactChatsPrivacy: nonContacts, disallowedGifts: .init(rawValue: f[5] as! Int32), displayGiftButton: f[6] as! Bool)
                trace.append(try host.terminal(privacy.updateGlobalPrivacySettings(settings: settings)))
            case "archive": trace.append(try host.terminal(privacy.updateAccountAutoArchiveChats(value: a[1] as! Bool)))
            case "folders": trace.append(try host.terminal(privacy.updateAccountKeepArchivedFolders(value: a[1] as! Bool)))
            case "unmuted": trace.append(try host.terminal(privacy.updateAccountKeepArchivedUnmuted(value: a[1] as! Bool)))
            case "nonContacts": trace.append(try host.terminal(privacy.updateNonContactChatsPrivacy(value: a[1] as! Bool ? .requirePremium : .everybody)))
            case "accountTTL": trace.append(try host.terminal(privacy.updateAccountRemovalTimeout(timeout: a[1] as! Int32)))
            case "messageTTL": trace.append(try host.terminal(privacy.updateGlobalMessageRemovalTimeout(timeout: a[1] as? Int32)))
            case "discovery": trace.append(try host.terminal(privacy.updatePhoneNumberDiscovery(value: a[1] as! Bool)))
            case "selective":
                let type: UpdateSelectiveAccountPrivacySettingsType
                switch a[1] as! String {
                case "presence": type = .presence
                case "groupInvitations": type = .groupInvitations
                case "voiceCalls": type = .voiceCalls
                case "voiceCallsP2P": type = .voiceCallsP2P
                case "profilePhoto": type = .profilePhoto
                case "forwards": type = .forwards
                case "phoneNumber": type = .phoneNumber
                case "voiceMessages": type = .voiceMessages
                case "bio": type = .bio
                case "birthday": type = .birthday
                case "giftsAutoSave": type = .giftsAutoSave
                case "noPaidMessages": type = .noPaidMessages
                case "savedMusic": type = .savedMusic
                default: throw CocoaError(.featureUnsupported)
                }
                trace.append(try host.terminal(privacy.updateSelectiveAccountPrivacySettings(type: type, settings: try privacySelective(a[2] as! [Any], host: host))))
            case "block": trace.append(try host.terminal(privacy.requestUpdatePeerIsBlocked(peerId: privacyPeerId(a[1]), isBlocked: a[2] as! Bool)))
            case "blockStories": trace.append(try host.terminal(privacy.requestUpdatePeerIsBlockedFromStories(peerId: privacyPeerId(a[1]), isBlocked: a[2] as! Bool)))
            case "cached":
                let id = privacyPeerId(a[1])
                trace.append(try host.first(account.postbox.transaction { tx -> Any in
                    guard let data = tx.getPeerCachedData(peerId: id) as? CachedUserData else { return NSNull() }
                    return [data.isBlocked, data.flags.contains(.isBlockedFromStories)] as [Any]
                }))
            case "contacts":
                let ids = Set((a[1] as! [Any]).map(privacyPeerId))
                _ = try host.terminal(account.postbox.transaction { $0.replaceContactPeerIds(ids) })
            case "close":
                trace.append(try host.terminal(privacy.updateCloseFriends(peerIds: (a[1] as! [Any]).map(privacyPeerId))))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).dropFirst(method == polled ? earlier : 0).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
