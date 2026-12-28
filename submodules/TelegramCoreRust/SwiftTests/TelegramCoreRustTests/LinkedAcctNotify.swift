#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private typealias NotifyFields = [String: Any]

private func notifyNumber(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func notifyPeer(_ value: Any?) -> PeerId {
    let pair = value as! [Any]
    let namespace: PeerId.Namespace
    switch pair[0] as! String {
    case "user": namespace = Namespaces.Peer.CloudUser
    case "group": namespace = Namespaces.Peer.CloudGroup
    case "channel": namespace = Namespaces.Peer.CloudChannel
    default: namespace = Namespaces.Peer.SecretChat
    }
    return PeerId(namespace: namespace, id: ._internalFromInt64Value(notifyNumber(pair[1])))
}

private func notifyChat(_ chat: NotifyFields) -> Peer {
    let id = notifyPeer(chat["id"])
    switch chat["kind"] as! String {
    case "user":
        return TelegramUser(id: id, accessHash: .personal(1), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case "group":
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case "secret":
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: notifyPeer(chat["user"]), accessHash: 5, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default:
        var flags: TelegramChannelFlags = []
        if chat["forum"] as? Bool == true { flags.insert(.isForum) }
        if chat["monoforum"] as? Bool == true { flags.insert(.isMonoforum) }
        let info: TelegramChannelInfo = chat["broadcast"] as? Bool == true ? .broadcast(.init(flags: [])) : .group(.init(flags: []))
        let status: TelegramChannelParticipationStatus
        switch chat["status"] as? String {
        case "left": status = .left
        case "kicked": status = .kicked
        default: status = .member
        }
        return TelegramChannel(id: id, accessHash: .personal(1), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: status, info: info, flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }
}

private func notifySound(_ value: Any) -> PeerMessageSound {
    if let id = value as? NSNumber { return .cloud(fileId: id.int64Value) }
    return value as! String == "none" ? .none : .default
}

private func notifySoundValue(_ value: PeerMessageSound) -> Any {
    switch value {
    case .none: return "none"
    case .default: return "default"
    case let .cloud(fileId): return fileId
    default: return "bundled"
    }
}

private func notifySettings(_ value: [Any]) -> TelegramPeerNotificationSettings {
    let mute: PeerMuteState
    if let deadline = value[0] as? NSNumber {
        mute = .muted(until: deadline.int32Value)
    } else {
        mute = value[0] as! String == "unmuted" ? .unmuted : .default
    }
    let previews: PeerNotificationDisplayPreviews
    switch value[2] as! String {
    case "show": previews = .show
    case "hide": previews = .hide
    default: previews = .default
    }
    return TelegramPeerNotificationSettings(muteState: mute, messageSound: notifySound(value[1]), displayPreviews: previews, storySettings: .default)
}

private func notifyDefaults(_ value: Any?) -> MessageNotificationSettings {
    guard let value = value as? [Any] else { return .defaultSettings }
    return MessageNotificationSettings(enabled: value[0] as! Bool, displayPreviews: value[1] as! Bool, sound: notifySound(value[2]), storySettings: .default)
}

private func notifyMessage(_ value: NotifyFields) -> StoreMessage {
    let peer = notifyPeer(value["peer"])
    let namespace = (value["namespace"] as? NSNumber)?.int32Value ?? Namespaces.Message.Cloud
    var attributes: [MessageAttribute] = []
    var notification: NotificationInfoMessageAttributeFlags = []
    if value["silent"] as? Bool == true { notification.insert(.muted) }
    if value["personal"] as? Bool == true { notification.insert(.personal) }
    if !notification.isEmpty {
        attributes.append(NotificationInfoMessageAttribute(flags: notification))
    }
    if let thread = value["reply"] as? NSNumber {
        let target = MessageId(peerId: peer, namespace: namespace, id: thread.int32Value)
        attributes.append(ReplyMessageAttribute(messageId: target, threadMessageId: target, quote: nil, isQuote: false, innerSubject: nil))
    }
    var media: [Media] = []
    switch value["action"] as? String {
    case "migratedTo": media.append(TelegramMediaAction(action: .groupMigratedToChannel(channelId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9)))))
    case "migratedFrom": media.append(TelegramMediaAction(action: .channelMigratedFromGroup(title: "Old", groupId: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(9)))))
    case "pinned": media.append(TelegramMediaAction(action: .historyCleared))
    default: break
    }
    let author = value["author"].map(notifyPeer) ?? peer
    let forward = value["forwarded"] as? Bool == true ? StoreMessageForwardInfo(authorId: author, sourceId: nil, sourceMessageId: nil, date: 9, authorSignature: nil, psaType: nil, flags: []) : nil
    let id = Int32(notifyNumber(value["id"]))
    return StoreMessage(id: MessageId(peerId: peer, namespace: namespace, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: (value["group"] as? NSNumber)?.int64Value, threadId: (value["thread"] as? NSNumber)?.int64Value, timestamp: (value["date"] as? NSNumber)?.int32Value ?? 100 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: forward, authorId: author, text: "text", attributes: attributes, media: media)
}

func observeLinkedAcctNotify(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observed: Any = NSNull()
    try host.withAccount { account, _ in
        observed = try host.first(account.postbox.transaction { transaction -> [Any] in
            updatePeersCustom(transaction: transaction, peers: (input["chats"] as? [NotifyFields] ?? []).map(notifyChat), update: { _, updated in updated })
            for item in input["settings"] as? [[Any]] ?? [] {
                transaction.updateCurrentPeerNotificationSettings([notifyPeer(item[0]): notifySettings(item[1] as! [Any])])
            }
            for item in input["threads"] as? [[Any]] ?? [] {
                let peer = notifyPeer(item[0])
                let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: peer, info: .init(title: item[2] as! String, icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: notifySettings(item[3] as! [Any]), isMessageFeeRemoved: false)
                transaction.setMessageHistoryThreadInfo(peerId: peer, threadId: notifyNumber(item[1]), info: StoredMessageHistoryThreadInfo(data))
            }
            if let global = input["global"] as? NotifyFields {
                var settings = GlobalNotificationSettingsSet.defaultSettings
                settings.privateChats = notifyDefaults(global["private"])
                settings.groupChats = notifyDefaults(global["group"])
                settings.channels = notifyDefaults(global["channel"])
                transaction.updatePreferencesEntry(key: PreferencesKeys.globalNotifications, { _ in
                    PreferencesEntry(GlobalNotificationSettings(toBeSynchronized: nil, remote: settings))
                })
            }
            let messages = (input["messages"] as? [NotifyFields] ?? []).map(notifyMessage)
            let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
            for item in input["read"] as? [[Any]] ?? [] {
                let maximum = Int32(notifyNumber(item[1]))
                transaction.resetIncomingReadStates([notifyPeer(item[0]): [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: maximum, maxOutgoingReadId: 0, maxKnownId: maximum, count: 0, markedUnread: false)]])
            }
            return (input["queries"] as? [NotifyFields] ?? []).map { query -> [Any] in
                let id = MessageId(peerId: notifyPeer(query["peer"]), namespace: (query["namespace"] as? NSNumber)?.int32Value ?? Namespaces.Message.Cloud, id: Int32(notifyNumber(query["id"])))
                let result = messagesForNotification(transaction: transaction, id: id, alwaysReturnMessage: query["always"] as? Bool ?? false)
                return [result.messages.map { $0.id.id }.sorted(), result.notify, notifySoundValue(result.sound), result.displayContents, result.threadData?.info.title as Any? ?? NSNull()]
            }
        })
    }
    return observed
}
#endif
