#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func notifyLong(_ value: Any) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func notifyInt(_ value: Any) -> Int32 {
    return (value as! NSNumber).int32Value
}

private func notifyPeer(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    let namespace: PeerId.Namespace
    switch fields[0] as! String {
    case "group": namespace = Namespaces.Peer.CloudGroup
    case "channel": namespace = Namespaces.Peer.CloudChannel
    case "secret": namespace = Namespaces.Peer.SecretChat
    default: namespace = Namespaces.Peer.CloudUser
    }
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(notifyLong(fields[1])))
}

private func notifySeededPeer(_ value: Any) -> Peer {
    let fields = value as! [Any]
    let id = notifyPeer(fields)
    switch fields[0] as! String {
    case "group":
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case "channel":
        return TelegramChannel(id: id, accessHash: .personal(notifyLong(fields[1]) + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    case "secret":
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(2001), accessHash: notifyLong(fields[1]) + 3000, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default:
        return TelegramUser(id: id, accessHash: .personal(notifyLong(fields[1]) + 1000), firstName: "Fixture", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}

private func notifySound(_ value: Any) -> PeerMessageSound {
    if let name = value as? String {
        return name == "none" ? .none : .default
    }
    let fields = value as! [Any]
    switch fields[0] as! String {
    case "modern": return .bundledModern(id: notifyInt(fields[1]))
    case "classic": return .bundledClassic(id: notifyInt(fields[1]))
    default: return .cloud(fileId: notifyLong(fields[1]))
    }
}

private func notifySoundValue(_ sound: PeerMessageSound) -> Any {
    switch sound {
    case .none: return "none"
    case .default: return "default"
    case let .bundledModern(id): return ["modern", id] as [Any]
    case let .bundledClassic(id): return ["classic", id] as [Any]
    case let .cloud(fileId): return ["cloud", fileId] as [Any]
    }
}

private func notifyStories(_ value: Any) -> PeerStoryNotificationSettings {
    let fields = value as! [Any]
    return PeerStoryNotificationSettings(mute: PeerStoryNotificationSettings.Mute(rawValue: notifyInt(fields[0]))!, hideSender: PeerStoryNotificationSettings.HideSender(rawValue: notifyInt(fields[1]))!, sound: notifySound(fields[2]))
}

private func notifyStoriesValue(_ value: PeerStoryNotificationSettings) -> Any {
    return [value.mute.rawValue, value.hideSender.rawValue, notifySoundValue(value.sound)] as [Any]
}

private func notifyMessageSettings(_ value: Any) -> MessageNotificationSettings {
    let fields = value as! [Any]
    return MessageNotificationSettings(enabled: fields[0] as! Bool, displayPreviews: fields[1] as! Bool, sound: notifySound(fields[2]), storySettings: notifyStories(fields[3]))
}

private func notifyMessageValue(_ value: MessageNotificationSettings) -> Any {
    return [value.enabled, value.displayPreviews, notifySoundValue(value.sound), notifyStoriesValue(value.storySettings)] as [Any]
}

private func notifySet(_ value: Any) -> GlobalNotificationSettingsSet {
    let fields = value as! [String: Any]
    let reactions = fields["reactions"] as! [Any]
    let reactionSettings = PeerReactionNotificationSettings(messages: PeerReactionNotificationSettings.Sources(rawValue: notifyInt(reactions[0]))!, stories: PeerReactionNotificationSettings.Sources(rawValue: notifyInt(reactions[1]))!, hideSender: PeerReactionNotificationSettings.HideSender(rawValue: notifyInt(reactions[2]))!, sound: notifySound(reactions[3]))
    return GlobalNotificationSettingsSet(privateChats: notifyMessageSettings(fields["private"]!), groupChats: notifyMessageSettings(fields["group"]!), channels: notifyMessageSettings(fields["channels"]!), reactionSettings: reactionSettings, contactsJoined: fields["joined"] as! Bool)
}

private func notifySetValue(_ value: GlobalNotificationSettingsSet) -> Any {
    let reactions = value.reactionSettings
    return [
        "private": notifyMessageValue(value.privateChats),
        "group": notifyMessageValue(value.groupChats),
        "channels": notifyMessageValue(value.channels),
        "reactions": [reactions.messages.rawValue, reactions.stories.rawValue, reactions.hideSender.rawValue, notifySoundValue(reactions.sound)] as [Any],
        "joined": value.contactsJoined
    ] as [String: Any]
}

private func notifyPeerSettings(_ value: Any) -> TelegramPeerNotificationSettings {
    let fields = value as! [Any]
    let mute: PeerMuteState
    if let name = fields[0] as? String {
        mute = name == "unmuted" ? .unmuted : .default
    } else {
        mute = .muted(until: notifyInt(fields[0]))
    }
    let previews: PeerNotificationDisplayPreviews
    switch fields[2] as! String {
    case "show": previews = .show
    case "hide": previews = .hide
    default: previews = .default
    }
    return TelegramPeerNotificationSettings(muteState: mute, messageSound: notifySound(fields[1]), displayPreviews: previews, storySettings: notifyStories(fields[3]))
}

private func notifyPeerSettingsValue(_ value: PeerNotificationSettings?) -> Any {
    guard let value = value as? TelegramPeerNotificationSettings else {
        return NSNull()
    }
    let mute: Any
    switch value.muteState {
    case .default: mute = "default"
    case .unmuted: mute = "unmuted"
    case let .muted(until): mute = until
    }
    let previews: String
    switch value.displayPreviews {
    case .default: previews = "default"
    case .show: previews = "show"
    case .hide: previews = "hide"
    }
    return [mute, notifySoundValue(value.messageSound), previews, notifyStoriesValue(value.storySettings)] as [Any]
}

private func notifyGlobal(_ transaction: Transaction) -> Any {
    guard let settings = transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self) else {
        return NSNull()
    }
    return ["pending": settings.toBeSynchronized.map(notifySetValue) ?? NSNull(), "remote": notifySetValue(settings.remote)] as [String: Any]
}

private func notifyOutcome(_ outcome: RefreshOutcome) -> String {
    switch outcome {
    case .answered: return "answered"
    case .refused: return "refused"
    case .failed: return "failed"
    }
}

func observeLinkedManagedNotificationSettings(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let held = DispatchGroup()
        held.enter()
        var released = false
        defer {
            if !released {
                held.leave()
            }
        }
        func reply(_ value: Any) -> ScriptedEngine.Reply {
            if let error = value as? String { return .error(error) }
            if let later = value as? [String: Any] { return .after(held, delay: .milliseconds(1), Data(later["held"] as! [UInt8])) }
            return .value(Data(value as! [UInt8]))
        }
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map(reply))
        }
        for (method, table) in input["routes"] as! [String: [String: Any]] {
            engine.route(method) { payload in
                let key = payload.subdata(in: 4 ..< 8).withUnsafeBytes { $0.load(as: UInt32.self) }
                return reply(table[String(key)] ?? table["*"]!)
            }
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            return try host.first(account.postbox.transaction(body))
        }
        var running: [Disposable] = []
        let refreshed = Atomic<String?>(value: nil)
        defer {
            for disposable in running {
                disposable.dispose()
            }
        }
        let peers = (input["peers"] as! [Any]).map(notifySeededPeer)
        _ = try transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        }
        func wait(_ seconds: TimeInterval, until condition: () throws -> Bool) rethrows {
            let deadline = Date().addingTimeInterval(seconds)
            while try !condition() && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "interactive":
                let replacement = notifySet(action[1])
                let received = Atomic<GlobalNotificationSettingsSet?>(value: nil)
                let _ = try host.first(updateGlobalNotificationSettingsInteractively(postbox: account.postbox, { current in
                    let _ = received.swap(current)
                    return replacement
                }))
                trace.append(received.with { $0 }.map(notifySetValue) ?? NSNull())
            case "remote":
                let remote = action[1] is NSNull ? nil : notifySet(action[1])
                _ = try transaction { transaction -> Void in
                    transaction.updatePreferencesEntry(key: PreferencesKeys.globalNotifications, { current in
                        guard let remote = remote else {
                            return nil
                        }
                        return PreferencesEntry(GlobalNotificationSettings(toBeSynchronized: current?.get(GlobalNotificationSettings.self)?.toBeSynchronized, remote: remote))
                    })
                    transaction.globalNotificationSettingsUpdated()
                }
            case "global":
                trace.append(try transaction(notifyGlobal))
            case "manageGlobal":
                running.append(managedGlobalNotificationSettings(postbox: account.postbox, network: account.network, fetches: action[1] as! Bool).start())
            case "waitFetched":
                try wait(5, until: { try transaction { $0.getPreferencesEntry(key: PreferencesKeys.globalNotifications) != nil } })
            case "waitPushed":
                try wait(5, until: { try transaction { $0.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.toBeSynchronized == nil } })
            case "once":
                trace.append(notifyOutcome(try host.first(synchronizeGlobalNotificationSettingsOnce(postbox: account.postbox, network: account.network))))
            case "beginOnce":
                running.append(synchronizeGlobalNotificationSettingsOnce(postbox: account.postbox, network: account.network).start(next: { outcome in
                    let _ = refreshed.swap(notifyOutcome(outcome))
                }))
            case "finishOnce":
                wait(5, until: { refreshed.with { $0 } != nil })
                trace.append(refreshed.with { $0 }.map { $0 as Any } ?? NSNull())
            case "reset":
                trace.append(try host.terminal(resetPeerNotificationSettings(network: account.network)))
            case "managePending":
                running.append(managedPendingPeerNotificationSettings(postbox: account.postbox, network: account.network).start())
            case "behaviors":
                running.append(managedNotificationSettingsBehaviors(postbox: account.postbox).start())
            case "stop":
                for disposable in running {
                    disposable.dispose()
                }
                running = []
            case "pending":
                let settings = action.dropFirst().map { $0 as! [Any] }
                _ = try transaction { transaction -> Void in
                    for entry in settings {
                        transaction.updatePendingPeerNotificationSettings(peerId: notifyPeer(entry[0]), settings: entry[1] is NSNull ? nil : notifyPeerSettings(entry[1]))
                    }
                }
            case "current":
                let settings = action.dropFirst().map { $0 as! [Any] }
                _ = try transaction { transaction -> Void in
                    for entry in settings {
                        transaction.updateCurrentPeerNotificationSettings([notifyPeer(entry[0]): notifyPeerSettings(entry[1])])
                    }
                }
            case "waitPeer":
                let id = notifyPeer(action[1])
                try wait(5, until: { try transaction { $0.getPendingPeerNotificationSettings(id) == nil } })
            case "waitUnmuted":
                let id = notifyPeer(action[1])
                try wait(5, until: { try transaction { ($0.getPeerNotificationSettings(id: id) as? TelegramPeerNotificationSettings)?.muteState == .unmuted } })
            case "peer":
                let id = notifyPeer(action[1])
                trace.append(try transaction { transaction -> Any in
                    return [notifyPeerSettingsValue(transaction.getPeerNotificationSettings(id: id)), notifyPeerSettingsValue(transaction.getPendingPeerNotificationSettings(id))] as [Any]
                })
            case "thread":
                let id = notifyPeer(action[1])
                let threadId = notifyLong(action[2])
                let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: id, info: .init(title: "Topic", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 1, maxKnownMessageId: 1, maxOutgoingReadId: 1, isClosed: false, isHidden: false, notificationSettings: notifyPeerSettings(action[3]), isMessageFeeRemoved: false)
                let message = StoreMessage(id: MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: Int32(threadId)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id, text: "topic", attributes: [], media: [])
                _ = try transaction { transaction -> Void in
                    _ = transaction.addMessages([message], location: .Random)
                    transaction.setMessageHistoryThreadInfo(peerId: id, threadId: threadId, info: StoredMessageHistoryThreadInfo(data)!)
                }
            case "pushThread":
                let id = notifyPeer(action[1])
                let threadId = notifyLong(action[2])
                trace.append(try host.terminal(pushPeerNotificationSettings(postbox: account.postbox, network: account.network, peerId: id, threadId: threadId, settings: TelegramPeerNotificationSettings.defaultSettings)))
            case "requests":
                let method = action[1] as! String
                let count = action[2] as! Int
                wait(5, until: { engine.payloads(method).count >= count })
            case "count":
                trace.append(engine.payloads(action[1] as! String).count)
            case "release":
                released = true
                held.leave()
            case "sleep":
                Thread.sleep(forTimeInterval: Double(action[1] as! Int) / 1000.0)
            default:
                preconditionFailure()
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { [UInt8]($0) }
        }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
