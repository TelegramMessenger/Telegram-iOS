#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func reportPeerId(_ value: Any) -> PeerId {
    let fields = value as! [Int64]
    return PeerId(namespace: ._internalFromInt32Value(Int32(fields[0])), id: ._internalFromInt64Value(fields[1]))
}

private func reportMessageId(_ value: [Int64]) -> MessageId {
    MessageId(peerId: reportPeerId(value), namespace: Int32(value[2]), id: Int32(value[3]))
}

private func linkedReportPeer(_ fields: [String: Any]) throws -> Peer {
    let id = reportPeerId(fields["peer"]!)
    let name = fields["name"] as! String
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        return TelegramUser(id: id, accessHash: (fields["hash"] as? Int64).map { .personal($0) }, firstName: name,
            lastName: nil, username: nil, phone: nil, photo: [], botInfo: (fields["bot"] as! Bool) ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil,
            restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: name, photo: [], participantCount: 2, role: .member, membership: .Member,
            flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case Namespaces.Peer.CloudChannel:
        return TelegramChannel(id: id, accessHash: .personal(fields["hash"] as! Int64), title: name, username: nil, photo: [],
            creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [.isForum],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil, linkedCommunityId: nil)
    case Namespaces.Peer.SecretChat:
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: reportPeerId(fields["user"]!), accessHash: fields["hash"] as! Int64,
            role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedReportReason(_ value: Any) throws -> ReportReason {
    switch value as! String {
    case "spam": return .spam
    case "fake": return .fake
    case "violence": return .violence
    case "porno": return .porno
    case "childAbuse": return .childAbuse
    case "copyright": return .copyright
    case "irrelevantLocation": return .irrelevantLocation
    case "illegalDrugs": return .illegalDrugs
    case "personalDetails": return .personalDetails
    case "custom": return .custom
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedReportCache(_ kind: String, _ value: Any) throws -> CachedPeerData {
    let status = (value as? [Any]).map { fields in
        PeerStatusSettings(flags: .init(rawValue: fields[0] as! Int32), requestChatTitle: fields[1] as? String,
            botInviterId: (fields[2] as? Int64).map { PeerId($0) })
    }
    switch kind {
    case "user": return status.map { CachedUserData().withUpdatedPeerStatusSettings($0) } ?? CachedUserData()
    case "group": return CachedGroupData().withUpdatedPeerStatusSettings(status)
    case "channel": return CachedChannelData().withUpdatedPeerStatusSettings(status)
    case "secret": return CachedSecretChatData(peerStatusSettings: status)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedReportStatus(_ data: CachedPeerData?) -> Any {
    let status: PeerStatusSettings?
    switch data {
    case let user as CachedUserData: status = user.peerStatusSettings
    case let group as CachedGroupData: status = group.peerStatusSettings
    case let channel as CachedChannelData: status = channel.peerStatusSettings
    case let secret as CachedSecretChatData: status = secret.peerStatusSettings
    default: status = nil
    }
    guard let status else { return NSNull() }
    return [status.flags.rawValue, status.requestChatTitle as Any, status.botInviterId?.toInt64() as Any] as [Any]
}

private func linkedReportSound(_ sound: PeerMessageSound) -> Any {
    switch sound {
    case .none: return "none"
    case .default: return "default"
    case let .cloud(id): return ["cloud", id] as [Any]
    case let .bundledModern(id): return ["modern", id] as [Any]
    case let .bundledClassic(id): return ["classic", id] as [Any]
    }
}

private func linkedReportSettings(_ settings: TelegramPeerNotificationSettings?) -> Any {
    guard let settings else { return NSNull() }
    let mute: Any
    switch settings.muteState {
    case .default: mute = "default"
    case .unmuted: mute = "unmuted"
    case let .muted(until): mute = until
    }
    return [mute, linkedReportSound(settings.messageSound), String(describing: settings.displayPreviews),
            settings.storySettings.mute.rawValue, settings.storySettings.hideSender.rawValue, linkedReportSound(settings.storySettings.sound)] as [Any]
}

func observeLinkedPeerReports(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let peers = TelegramEngine(account: account).peers
        let records = try (input["peers"] as! [[String: Any]]).map(linkedReportPeer)
        _ = try host.terminal(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: records, update: { _, updated in updated })
        })
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        for a in input["actions"] as! [[Any]] {
            let id = reportPeerId(a[1])
            switch a[0] as! String {
            case "cache":
                let data = try linkedReportCache(a[2] as! String, a[3])
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.updatePeerCachedData(peerIds: [id], update: { _, _ in data })
                })
            case "status": trace.append(try host.first(account.postbox.transaction { linkedReportStatus($0.getPeerCachedData(peerId: id)) }))
            case "report": trace.append(try host.terminal(peers.reportPeer(peerId: id, reason: try linkedReportReason(a[2]), message: a[3] as! String, sourceMessageId: (a[4] as? [Int64]).map(reportMessageId))))
            case "photo": trace.append(try host.terminal(peers.reportPeerPhoto(peerId: id, reason: try linkedReportReason(a[2]), message: a[3] as! String, sourceMessageId: (a[4] as? [Int64]).map(reportMessageId))))
            case "spam": trace.append(try host.terminal(peers.reportPeer(peerId: id, sourceMessageId: (a[2] as? [Int64]).map(reportMessageId))))
            case "bot": trace.append(try host.first(peers.reportBotInvitationSpam(botPeerId: id)))
            case "dismiss": trace.append(try host.terminal(peers.dismissPeerStatusOptions(peerId: id)))
            case "notSpam": trace.append(try host.terminal(peers.reportPeerNotSpam(peerId: id)))
            case "reaction": trace.append(try host.terminal(peers.reportPeerReaction(authorId: id, messageId: reportMessageId(a[2] as! [Int64]))))
            case "story": trace.append(try host.terminal(peers.reportPeerStory(peerId: id, storyId: a[2] as! Int32, reason: try linkedReportReason(a[3]), message: a[4] as! String)))
            case "messages": trace.append(try host.terminal(peers.reportPeerMessages(messageIds: (a[2] as! [[Int64]]).map(reportMessageId), reason: try linkedReportReason(a[3]), message: a[4] as! String)))
            case "replies": trace.append(try host.terminal(peers.reportRepliesMessage(messageId: reportMessageId(a[1] as! [Int64]), deleteMessage: a[2] as! Bool, deleteHistory: a[3] as! Bool, reportSpam: a[4] as! Bool)))
            case "recent":
                let recent = CachedRecentPeers(enabled: a[2] as! Bool, ids: (a[3] as! [Int64]).map { PeerId($0) })
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.putItemCacheEntry(id: cachedRecentPeersEntryId(), entry: CodableEntry(recent)!)
                })
            case "current":
                let settings = TelegramPeerNotificationSettings(muteState: .muted(until: a[2] as! Int32), messageSound: .cloud(fileId: a[3] as! Int64),
                    displayPreviews: (a[4] as! Bool) ? .show : .hide, storySettings: .init(mute: .init(rawValue: a[5] as! Int32)!,
                    hideSender: .init(rawValue: a[6] as! Int32)!, sound: (a[7] as? Int64).map { .cloud(fileId: $0) } ?? .none))
                _ = try host.terminal(account.postbox.transaction { $0.updateCurrentPeerNotificationSettings([id: settings]) })
            case "archive":
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: PeerGroupId(rawValue: a[2] as! Int32), pinningIndex: a[3] as? UInt16, minTimestamp: a[4] as? Int32))
                    tx.updateCurrentPeerNotificationSettings([id: TelegramPeerNotificationSettings.defaultSettings.withUpdatedMuteState(.muted(until: a[5] as! Int32))])
                })
            case "inclusion":
                trace.append(try host.first(account.postbox.transaction { tx -> Any in
                    switch tx.getPeerChatListInclusion(id) {
                    case .notIncluded: return NSNull()
                    case let .ifHasMessagesOrOneOf(group, pin, time): return [group.rawValue, pin as Any, time as Any] as [Any]
                    }
                }))
            case "pending": trace.append(try host.first(account.postbox.transaction { linkedReportSettings($0.getPendingPeerNotificationSettings(id) as? TelegramPeerNotificationSettings) }))
            case "effective": trace.append(try host.first(account.postbox.transaction { linkedReportSettings($0.getPeerNotificationSettings(id: id) as? TelegramPeerNotificationSettings) }))
            case "mute": trace.append(try host.terminal(peers.updatePeerMuteSetting(peerId: id, threadId: nil, muteInterval: a[2] as? Int32)))
            case "toggle": trace.append(try host.terminal(peers.togglePeerMuted(peerId: id, threadId: nil)))
            case "toggleStories": trace.append(try host.terminal(peers.togglePeerStoriesMuted(peerId: id)))
            case "preview": trace.append(try host.terminal(peers.updatePeerDisplayPreviewsSetting(peerId: id, threadId: nil, displayPreviews: (a[2] as! Bool) ? .show : .hide)))
            case "sound": trace.append(try host.terminal(peers.updatePeerNotificationSoundInteractive(peerId: id, threadId: nil, sound: (a[2] as? Int64).map { .cloud(fileId: $0) } ?? .none)))
            case "storyMute": trace.append(try host.terminal(peers.updatePeerStoriesMutedSetting(peerId: id, mute: .init(rawValue: a[2] as! Int32)!)))
            case "storyHide": trace.append(try host.terminal(peers.updatePeerStoriesHideSenderSetting(peerId: id, hideSender: .init(rawValue: a[2] as! Int32)!)))
            case "storySound": trace.append(try host.terminal(peers.updatePeerStorySoundInteractive(peerId: id, sound: (a[2] as? Int64).map { .cloud(fileId: $0) } ?? .none)))
            case "clear": trace.append(try host.terminal(peers.removeCustomNotificationSettings(peerIds: [id])))
            case "clearStories": trace.append(try host.terminal(peers.removeCustomStoryNotificationSettings(peerIds: [id])))
            case "push":
                let settings = try host.first(account.postbox.transaction { $0.getPendingPeerNotificationSettings(id) as? TelegramPeerNotificationSettings })
                guard let settings else {
                    trace.append(NSNull())
                    continue
                }
                trace.append(try host.terminal(pushPeerNotificationSettings(postbox: account.postbox, network: account.network, peerId: id, threadId: nil, settings: settings)))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
