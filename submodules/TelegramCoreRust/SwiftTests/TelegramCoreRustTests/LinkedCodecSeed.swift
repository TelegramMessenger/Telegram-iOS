#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func linkedRootObject(_ hex: Any) -> PostboxCoding {
    linkedDecoder(linkedData(hex as! String)).decodeRootObject()!
}

private func linkedRootHex(_ value: PostboxCoding) -> String {
    linkedHex(linkedRecord { $0.encodeRootObject(value) })
}

private func linkedNumber(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func linkedNullableValue<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedSeedAttributes(_ value: Any) -> [MessageAttribute] {
    (value as! [String]).map { linkedRootObject($0) as! MessageAttribute }
}

private func linkedSeedReaction(_ value: Any) -> MessageReaction.Reaction {
    if let text = value as? String {
        return text == "stars" ? .stars : .builtin(text)
    }
    return .custom(linkedNumber(value))
}

private func linkedTagAttribute(_ spec: [Any]) -> MessageAttribute {
    let isTags = (spec[1] as! NSNumber).boolValue
    let entries = spec[2] as! [[Any]]
    if spec[0] as! String == "stored" {
        let reactions = entries.map { entry in
            MessageReaction(value: linkedSeedReaction(entry[0]), count: 1, chosenOrder: (entry[1] as! NSNumber).boolValue ? 0 : nil)
        }
        return ReactionsMessageAttribute(canViewList: false, isTags: isTags, reactions: reactions, recentPeers: [], topPeers: [])
    }
    let reactions = entries.map { entry in
        PendingReactionsMessageAttribute.PendingReaction(value: linkedSeedReaction(entry[0]), sendAsPeerId: nil)
    }
    return PendingReactionsMessageAttribute(accountPeerId: PeerId(1), reactions: reactions, isLarge: false, storeAsRecentlyUsed: false, isTags: isTags)
}

private func linkedCachedData(_ spec: [Any]) -> CachedPeerData {
    let timeout: CachedPeerAutoremoveTimeout?
    if let value = spec[1] as? NSNumber {
        timeout = .known(CachedPeerAutoremoveTimeout.Value(peerValue: value.int32Value))
    } else if spec[1] is NSNull {
        timeout = .known(nil)
    } else {
        timeout = nil
    }
    switch spec[0] as! String {
    case "user":
        return timeout.map { CachedUserData().withUpdatedAutoremoveTimeout($0) } ?? CachedUserData()
    case "group":
        return timeout.map { CachedGroupData().withUpdatedAutoremoveTimeout($0) } ?? CachedGroupData()
    default:
        let value = timeout.map { CachedChannelData().withUpdatedAutoremoveTimeout($0) } ?? CachedChannelData()
        if spec.count > 2, let forum = spec[2] as? NSNumber {
            return value.withUpdatedViewForumAsMessages(.known(forum.boolValue))
        }
        return value
    }
}

private func linkedSeedMessage(_ media: [Media]) -> Message {
    Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: PeerId(1), namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: media, peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
}

private func linkedSeedMedia(_ kind: String) -> Media {
    switch kind {
    case "toChannel":
        return TelegramMediaAction(action: .groupMigratedToChannel(channelId: PeerId(1)))
    case "fromGroup":
        return TelegramMediaAction(action: .channelMigratedFromGroup(title: "t", groupId: PeerId(1)))
    case "created":
        return TelegramMediaAction(action: .groupCreated(title: "t"))
    default:
        return TelegramMediaDice(emoji: "d", value: nil)
    }
}

private func linkedSeedCall(_ call: [Any]) throws -> Any {
    let seed = telegramPostboxSeedConfiguration
    switch call[0] as! String {
    case "threadHoles":
        let namespace = PeerId.Namespace._internalFromInt32Value(Int32(linkedNumber(call[1])))
        return linkedNullableValue(seed.messageThreadHoles(namespace, (call[2] as? NSNumber)?.int64Value))
    case "counterTags":
        return seed.peerSummaryCounterTags(linkedRootObject(call[1]) as! Peer, (call[2] as! NSNumber).boolValue).rawValue
    case "threadBased":
        let associated = (call[2] as? String).map { linkedRootObject($0) as! Peer }
        let result = seed.peerSummaryIsThreadBased(linkedRootObject(call[1]) as! Peer, associated)
        return [result.value, result.threadsArePeers]
    case "autoremove":
        return linkedNullableValue(seed.decodeAutoremoveTimeout(linkedCachedData(call[1] as! [Any])))
    case "asChat":
        return seed.decodeDisplayPeerAsRegularChat(linkedCachedData(call[1] as! [Any]))
    case "upgrade":
        return seed.isPeerUpgradeMessage(linkedSeedMessage((call[1] as! [String]).map(linkedSeedMedia)))
    case "threadIndex":
        guard let info = seed.automaticThreadIndexInfo(PeerId(linkedNumber(call[1])), 7) else {
            return NSNull()
        }
        return [linkedHex(info.data.data), info.summary.totalUnreadCount, info.summary.isMarkedUnread, linkedNullableValue(info.summary.mutedUntil), info.summary.maxOutgoingReadId] as [Any]
    case "threadInfo":
        let entry: CodableEntry
        if let spec = call[1] as? [Any] {
            let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: PeerId(1), info: EngineMessageHistoryThread.Info(title: spec[0] as! String, icon: (spec[1] as? NSNumber)?.int64Value, iconColor: Int32(linkedNumber(spec[2]))), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: (spec[3] as! NSNumber).boolValue, isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
            entry = CodableEntry(data)!
        } else {
            entry = CodableEntry(data: Data())
        }
        guard let info = seed.decodeMessageThreadInfo(entry) else {
            return NSNull()
        }
        return [info.title, linkedNullableValue(info.icon), info.iconColor, info.isClosed] as [Any]
    case "merge":
        var updated = linkedSeedAttributes(call[3])
        seed.mergeMessageAttributes(linkedSeedAttributes(call[1]), call[2] as! String, &updated, call[4] as! String)
        return updated.map { linkedRootHex($0) }
    case "keptKinds":
        let peer = (call[2] as? String).map { linkedRootObject($0) as! Peer }
        return seed.messageCounterKeptKinds(PeerId(linkedNumber(call[1])), peer, (call[3] as? NSNumber)?.int64Value).rawValue
    case "keptOut":
        let kinds = MessageCounterKind(rawValue: Int32(linkedNumber(call[1])))
        return seed.messageCounterKeptOutVersion(kinds, linkedSeedAttributes(call[2]), []).0.map { linkedRootHex($0) }
    case "customTags":
        return seed.customTagsFromAttributes((call[1] as! [[Any]]).map(linkedTagAttribute)).map { linkedHex($0.makeData()) }
    case "shape":
        return [
            "tags": [seed.existingGlobalMessageTags.rawValue, seed.messageTagsWithSummary.rawValue],
            "namespaces": [
                seed.peerNamespacesRequiringMessageTextIndex.map { $0._internalGetInt32Value() },
                seed.chatMessagesNamespaces.sorted(),
                seed.messageNamespacesRequiringGroupStatsValidation.sorted(),
                seed.messageHoles.keys.map { $0._internalGetInt32Value() }.sorted(),
                seed.upgradedMessageHoles.keys.map { $0._internalGetInt32Value() }.sorted(),
                seed.messageHistoryAnchoredNamespaces.keys.map { $0._internalGetInt32Value() }.sorted()
            ],
            "globalIds": seed.globalMessageIdsPeerIdNamespaces.map { [$0.peerIdNamespace._internalGetInt32Value(), $0.messageIdNamespace] }.sorted { $0[0] < $1[0] },
            "hole": [seed.initializeChatListWithHole.topLevel!.index.timestamp, seed.initializeChatListWithHole.groups!.index.timestamp],
            "counters": [seed.messageCounterNamespace, linkedNullableValue(seed.additionalChatListIndexNamespace)]
        ] as [String: Any]
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func linkedSeedAccount(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let peers = (input["peers"] as! [String]).map { linkedRootObject($0) as! Peer }
    let settings = linkedData(input["settings"] as! String)
    var result: [Any] = []
    try host.withAccount { account, _ in
        result = try host.first(account.postbox.transaction { transaction -> [Any] in
            let seed = telegramPostboxSeedConfiguration
            let unset = seed.getGlobalNotificationSettings(transaction) == nil
            transaction.setPreferencesEntry(key: PreferencesKeys.globalNotifications, value: PreferencesEntry(data: settings))
            let stored = seed.getGlobalNotificationSettings(transaction)!
            return [unset, peers.map { stored.defaultIncludePeer($0) }, peers.map { seed.defaultGlobalNotificationSettings.defaultIncludePeer($0) }]
        })
    }
    return result
}

private func linkedStandalone(host: OfflineAccountCase) throws -> Any {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("linked-standalone-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: ValueBoxEncryptionParameters.Key(data: Data(count: 32))!, salt: ValueBoxEncryptionParameters.Salt(data: Data(count: 16))!)
    TempBox.initializeShared(basePath: directory.path, processType: "linked-codec-seed", launchSpecificId: 1)
    let key = ValueBoxKey(length: 4)
    key.setInt32(0, value: 9)
    weak var opened: Postbox?
    let run = { (write: Bool, id: Int64, useCopy: Bool) -> Signal<String, AccountTransactionError> in
        accountTransaction(rootPath: directory.path, id: AccountRecordId(rawValue: id), encryptionParameters: encryption, isReadOnly: false, useCopy: useCopy, useCaches: false, removeDatabaseOnError: false, transaction: { postbox, transaction -> String in
            opened = postbox
            if write {
                transaction.setPreferencesEntry(key: key, value: PreferencesEntry(data: Data([1, 2])))
            }
            return linkedHex(transaction.getPreferencesEntry(key: key)?.data ?? Data())
        })
    }
    var values: [Any] = []
    for (write, id, useCopy) in [(true, Int64(5), false), (false, 5, false), (false, 6, true)] {
        let signal = run(write, id, useCopy) |> `catch` { _ -> Signal<String, NoError> in
            return .single("error")
        }
        values.append(try host.first(signal))
        for _ in 0 ..< 1000 where opened != nil {
            Thread.sleep(forTimeInterval: 0.01)
        }
        Postbox.sharedQueue.sync {}
    }
    return values
}

func observeLinkedCodecSeed(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    if input["peers"] != nil {
        return try linkedSeedAccount(input, host: host)
    }
    if input["standalone"] != nil {
        return try linkedStandalone(host: host)
    }
    return try (input["calls"] as! [[Any]]).map(linkedSeedCall)
}
#endif
