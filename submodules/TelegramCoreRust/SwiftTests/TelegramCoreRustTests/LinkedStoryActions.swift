#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedStoryActionsFields = [String: Any]

private func linkedStoryActionsRequired<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedStoryActionsOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedStoryActionsPeerId(_ value: Any?) throws -> PeerId {
    let parts = try linkedStoryActionsRequired(value as? [Any])
    let kind = try linkedStoryActionsRequired(parts[0] as? String)
    let id = try linkedStoryActionsRequired(parts[1] as? Int64)
    let namespace: PeerId.Namespace
    switch kind {
    case "channel": namespace = Namespaces.Peer.CloudChannel
    case "group": namespace = Namespaces.Peer.CloudGroup
    default: namespace = Namespaces.Peer.CloudUser
    }
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(id))
}

private func linkedStoryActionsPeer(_ row: LinkedStoryActionsFields, host: OfflineAccountCase) throws -> Peer {
    let id = try linkedStoryActionsPeerId(row["id"])
    let raw = id.id._internalGetInt64Value()
    switch id.namespace {
    case Namespaces.Peer.CloudChannel:
        let info: TelegramChannelInfo = row["supergroup"] as? Bool == true ? .group(.init(flags: [])) : .broadcast(.init(flags: []))
        return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: info, flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    default:
        if row["hashless"] as? Bool == true {
            return TelegramUser(id: id, accessHash: nil, firstName: "Fixture", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        }
        return host.fixtureUser(raw)
    }
}

private func linkedStoryActionsReaction(_ value: MessageReaction.Reaction?) -> Any {
    switch value {
    case let .builtin(emoji): return emoji
    case let .custom(id): return id
    case .stars: return "stars"
    case nil: return NSNull()
    }
}

private func linkedStoryActionsItem(_ item: EngineStoryItem) -> Any {
    let forward: Any
    switch item.forwardInfo {
    case let .known(peer, storyId, isModified): forward = ["known", peer.id.toInt64(), storyId, isModified] as [Any]
    case let .unknown(name, isModified): forward = ["unknown", name, isModified] as [Any]
    case nil: forward = NSNull()
    }
    let media: Any
    if case .liveStream = item.media { media = "liveStream" } else if case .image = item.media { media = "image" } else { media = "other" }
    return [
        "id": item.id, "date": item.timestamp, "expires": item.expirationTimestamp, "media": media, "text": item.text,
        "views": linkedStoryActionsOptional(item.views.map { [$0.seenCount, $0.reactedCount, $0.forwardCount, $0.seenPeers.map { $0.id.toInt64() }, $0.reactions.map { [linkedStoryActionsReaction($0.value), $0.count] as [Any] }, $0.hasList] as [Any] }),
        "privacy": linkedStoryActionsOptional(item.privacy.map { [$0.base.rawValue, $0.additionallyIncludePeers.map { $0.toInt64() }] as [Any] }),
        "flags": [item.isPinned, item.isExpired, item.isPublic, item.isPending, item.isCloseFriends, item.isContacts, item.isSelectedContacts, item.isForwardingDisabled, item.isEdited, item.isMy],
        "reaction": linkedStoryActionsReaction(item.myReaction),
        "forward": forward,
        "music": linkedStoryActionsOptional(item.music?.id?.id),
        "author": linkedStoryActionsOptional(item.author?.id.toInt64()),
        "folders": linkedStoryActionsOptional(item.folderIds)
    ] as LinkedStoryActionsFields
}

private func linkedStoryActionsStealth(_ state: Stories.StealthModeState) -> [Any] {
    [linkedStoryActionsOptional(state.activeUntilTimestamp), linkedStoryActionsOptional(state.cooldownUntilTimestamp)]
}

func observeLinkedStoryActions(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let actions = try linkedStoryActionsRequired(input["actions"] as? [[Any]])
    var trace: [Any] = []
    try host.withAccount { account, network in
        for action in actions {
            let operation = try linkedStoryActionsRequired(action[0] as? String)
            switch operation {
            case "peers":
                let peers = try linkedStoryActionsRequired(action[1] as? [LinkedStoryActionsFields]).map { try linkedStoryActionsPeer($0, host: host) }
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                })
            case "enqueue":
                let method = try linkedStoryActionsRequired(action[1] as? String)
                let replies = try linkedStoryActionsRequired(action[2] as? [Any])
                network.enqueue(method, try replies.map { reply in
                    if let error = reply as? String { return .error(error) }
                    return .value(Data(try linkedStoryActionsRequired(reply as? [UInt8])))
                })
            case "live":
                let peerId = try linkedStoryActionsPeerId(action[1])
                let options = try linkedStoryActionsRequired(action[2] as? LinkedStoryActionsFields)
                let base: Stories.Item.Privacy.Base = try linkedStoryActionsRequired(Stories.Item.Privacy.Base(rawValue: try linkedStoryActionsRequired(options["base"] as? Int32)))
                let include = try linkedStoryActionsRequired(options["include"] as? [Any]).map(linkedStoryActionsPeerId)
                let item = try host.first(_internal_beginStoryLivestream(
                    account: account,
                    peerId: peerId,
                    rtmp: options["rtmp"] as? Bool ?? false,
                    privacy: EngineStoryPrivacy(base: base, additionallyIncludePeers: include),
                    isForwardingDisabled: options["protected"] as? Bool ?? false,
                    messagesEnabled: options["messages"] as? Bool ?? false,
                    sendPaidMessageStars: options["stars"] as? Int64
                ))
                trace.append(linkedStoryActionsOptional(item.map(linkedStoryActionsItem)))
            case "appConfig":
                let values = try linkedStoryActionsRequired(action[1] as? [String: Double])
                let entries = Dictionary(uniqueKeysWithValues: values.map { ($0.key, JSON.number($0.value)) })
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(AppConfiguration(data: .dictionary(entries), hash: 1)))
                })
            case "stealth":
                let start = Int32(Date().timeIntervalSince1970)
                _ = try host.terminal(_internal_enableStoryStealthMode(account: account))
                let state = try host.first(account.postbox.transaction { _internal_getStoryConfigurationState(transaction: $0).stealthModeState })
                let end = Int32(Date().timeIntervalSince1970)
                trace.append([start, linkedStoryActionsStealth(state), end] as [Any])
            case "stealthState":
                trace.append(try host.first(account.postbox.transaction { transaction in
                    linkedStoryActionsStealth(_internal_getStoryConfigurationState(transaction: transaction).stealthModeState)
                }))
            case "actualized":
                let rows = try linkedStoryActionsRequired(action[1] as? [[Any]])
                trace.append(rows.map { row in
                    linkedStoryActionsStealth(Stories.StealthModeState(activeUntilTimestamp: row[0] as? Int32, cooldownUntilTimestamp: row[1] as? Int32).actualizedNow())
                })
            case "sent":
                let method = try linkedStoryActionsRequired(action[1] as? String)
                trace.append(network.payloads(method).map { Array($0) })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
