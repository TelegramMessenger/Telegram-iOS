#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func int(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    return PeerId(namespace: ._internalFromInt32Value(Int32(int(fields[0]))), id: ._internalFromInt64Value(int(fields[1])))
}

private func makePeer(_ id: PeerId, _ extra: Any?) -> Peer {
    let raw = id.id._internalGetInt64Value()
    if id.namespace == Namespaces.Peer.CloudUser {
        return TelegramUser(id: id, accessHash: .personal(raw + 1000), firstName: "U", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
            restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    if id.namespace == Namespaces.Peer.SecretChat {
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: peerId(extra!), accessHash: 2, role: .creator, embeddedState: .terminated, messageAutoremoveTimeout: nil)
    }
    if id.namespace == Namespaces.Peer.CloudGroup {
        return TelegramGroup(id: id, title: "G", photo: [], participantCount: 1, role: .member, membership: .Member, flags: [],
            defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    }
    return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "C", username: nil, photo: [], creationDate: 1, version: 0, participationStatus: .member,
        info: .group(TelegramChannelGroupInfo(flags: [])), flags: [.isForum], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
        defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
        emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func muteState(_ value: Any) -> PeerMuteState {
    if let until = value as? NSNumber {
        return .muted(until: until.int32Value)
    }
    return value as! String == "unmuted" ? .unmuted : .default
}

private func sound(_ value: Any) -> PeerMessageSound {
    if let id = value as? NSNumber {
        return .cloud(fileId: id.int64Value)
    }
    return value as! String == "none" ? .none : .default
}

private func storyMute(_ value: Any) -> PeerStoryNotificationSettings.Mute {
    switch value as! String {
    case "muted": return .muted
    case "unmuted": return .unmuted
    default: return .default
    }
}

private func describe(_ value: TelegramPeerNotificationSettings) -> Any {
    let mute: Any
    switch value.muteState {
    case .default: mute = "default"
    case .unmuted: mute = "unmuted"
    case let .muted(until): mute = until
    }
    func name(_ sound: PeerMessageSound) -> Any {
        switch sound {
        case .none: return "none"
        case .default: return "default"
        case let .cloud(fileId): return fileId
        default: return "bundled"
        }
    }
    let previews: String
    switch value.displayPreviews {
    case .default: previews = "default"
    case .show: previews = "show"
    case .hide: previews = "hide"
    }
    return [mute, previews, name(value.messageSound), value.storySettings.mute.rawValue, value.storySettings.hideSender.rawValue, name(value.storySettings.sound)] as [Any]
}

private func seed(_ a: [Any], transaction: Transaction) {
    switch a[0] as! String {
    case "peer":
        transaction.updatePeersInternal([makePeer(peerId(a[1]), a.count > 2 ? a[2] : nil)], update: { _, updated in updated })
    case "current":
        transaction.updateCurrentPeerNotificationSettings([peerId(a[1]): TelegramPeerNotificationSettings(muteState: muteState(a[2]), messageSound: .default, displayPreviews: .default,
            storySettings: PeerStoryNotificationSettings(mute: storyMute(a[3]), hideSender: .default, sound: .default))])
    case "thread":
        let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: PeerId(1000), info: EngineMessageHistoryThread.Info(title: "T", icon: nil, iconColor: 0),
            incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 8, maxOutgoingReadId: 0, isClosed: false, isHidden: false,
            notificationSettings: TelegramPeerNotificationSettings(muteState: muteState(a[3]), messageSound: .default, displayPreviews: .default, storySettings: .default), isMessageFeeRemoved: false)
        let threadId = int(a[2])
        _ = transaction.addMessages([StoreMessage(id: MessageId(peerId: peerId(a[1]), namespace: Namespaces.Message.Cloud, id: Int32(threadId)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
            threadId: threadId, timestamp: 1000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "topic", attributes: [], media: [])], location: .Random)
        transaction.setMessageHistoryThreadInfo(peerId: peerId(a[1]), threadId: threadId, info: StoredMessageHistoryThreadInfo(data)!)
    case "global":
        var settings = GlobalNotificationSettings.defaultSettings
        settings.toBeSynchronized = nil
        settings.remote.privateChats.enabled = a[1] as! Bool
        transaction.setPreferencesEntry(key: PreferencesKeys.globalNotifications, value: PreferencesEntry(settings))
    default:
        preconditionFailure()
    }
}

private func run<T>(_ signal: Signal<T, NoError>) throws {
    let expectation = XCTestExpectation(description: "completed")
    let disposable = signal.start(completed: {
        expectation.fulfill()
    })
    defer { disposable.dispose() }
    guard XCTWaiter.wait(for: [expectation], timeout: 20) == .completed else {
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedEngineNotifySettings(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [[UInt8]] = []
    try host.withAccount { account, scripted in
        let engine = TelegramEngine(account: account)
        scripted.route("account.updateNotifySettings") { _ in .value(Data([0xb5, 0x75, 0x72, 0x99])) }
        func thread(_ value: Any) -> Int64? {
            (value as? NSNumber)?.int64Value
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "seed":
                _ = try host.terminal(account.postbox.transaction { transaction in
                    for item in a[1] as! [[Any]] {
                        seed(item, transaction: transaction)
                    }
                })
            case "toggle":
                try run(engine.peers.togglePeerMuted(peerId: peerId(a[1]), threadId: thread(a[2])))
            case "mute":
                try run(engine.peers.updatePeerMuteSetting(peerId: peerId(a[1]), threadId: thread(a[2]), muteInterval: (a[3] as? NSNumber)?.int32Value))
            case "muteFor":
                let before = Int32(Date().timeIntervalSince1970)
                try run(engine.peers.updatePeerMuteSetting(peerId: peerId(a[1]), threadId: thread(a[2]), muteInterval: Int32(int(a[3]))))
                let after = Int32(Date().timeIntervalSince1970)
                let id = peerId(a[1])
                let threadId = thread(a[2])
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    let settings: TelegramPeerNotificationSettings?
                    if let threadId {
                        settings = transaction.getMessageHistoryThreadInfo(peerId: id, threadId: threadId)?.data.get(MessageHistoryThreadData.self)?.notificationSettings
                    } else {
                        settings = transaction.getPendingPeerNotificationSettings(id) as? TelegramPeerNotificationSettings
                    }
                    if case let .muted(until)? = settings?.muteState {
                        return [until, before, after]
                    }
                    return NSNull()
                }))
            case "previews":
                let value: PeerNotificationDisplayPreviews = a[3] as! String == "show" ? .show : .hide
                try run(engine.peers.updatePeerDisplayPreviewsSetting(peerId: peerId(a[1]), threadId: thread(a[2]), displayPreviews: value))
            case "sound":
                try run(engine.peers.updatePeerNotificationSoundInteractive(peerId: peerId(a[1]), threadId: thread(a[2]), sound: sound(a[3])))
            case "storySound":
                try run(engine.peers.updatePeerStorySoundInteractive(peerId: peerId(a[1]), sound: sound(a[2])))
            case "storiesMuted":
                try run(engine.peers.updatePeerStoriesMutedSetting(peerId: peerId(a[1]), mute: storyMute(a[2])))
            case "hideSender":
                try run(engine.peers.updatePeerStoriesHideSenderSetting(peerId: peerId(a[1]), hideSender: a[2] as! String == "hide" ? .hide : .show))
            case "sent":
                let count = Int(int(a[1]))
                let deadline = Date().addingTimeInterval(20)
                while scripted.payloads("account.updateNotifySettings").count < count {
                    if Date() > deadline {
                        throw CocoaError(.featureUnsupported)
                    }
                    Thread.sleep(forTimeInterval: 0.01)
                }
            case "pending":
                let id = peerId(a[1])
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    opt((transaction.getPendingPeerNotificationSettings(id) as? TelegramPeerNotificationSettings).map(describe))
                }))
            case "threadSettings":
                let id = peerId(a[1])
                let threadId = int(a[2])
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    opt(transaction.getMessageHistoryThreadInfo(peerId: id, threadId: threadId)?.data.get(MessageHistoryThreadData.self).map { describe($0.notificationSettings) })
                }))
            case "resolved":
                var global = GlobalNotificationSettings.defaultSettings.remote
                global.privateChats.storySettings.mute = storyMute(a[1])
                let peer = EnginePeer(makePeer(PeerId(7), nil))
                let settings = (a[2] as? String).map {
                    TelegramPeerNotificationSettings(muteState: .default, messageSound: .default, displayPreviews: .default,
                        storySettings: PeerStoryNotificationSettings(mute: storyMute($0), hideSender: .default, sound: .default))
                }
                trace.append(resolvedAreStoriesMuted(globalSettings: global, peer: peer, peerSettings: settings, topSearchPeers: (a[3] as! [NSNumber]).map { PeerId($0.int64Value) }))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        requests = scripted.payloads("account.updateNotifySettings").map(Array.init)
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
