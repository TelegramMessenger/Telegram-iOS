#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private struct LegacyItem: Codable {
    var peerId: Int64
    var threadId: Int64
}

private struct LegacyItems: Codable {
    var items: [LegacyItem]
}

private func int(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func peer(_ fields: Fields) -> Peer {
    let kind = fields["kind"] as! String
    let hash = (fields["hash"] as? NSNumber).map { TelegramPeerAccessHash.personal($0.int64Value) }
    let id = PeerId(int(fields["id"]))
    if kind == "user" {
        return TelegramUser(id: id, accessHash: hash, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    let flags: TelegramChannelFlags = kind == "monoforum" ? [.isMonoforum] : (kind == "forum" ? [.isForum] : [])
    return TelegramChannel(id: id, accessHash: hash, title: "Channel", username: nil, photo: [], creationDate: 1, version: 1,
        participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil,
        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
}

private func store(_ host: OfflineAccountCase, _ account: Account, _ fields: Fields) throws {
    let value = peer(fields)
    _ = try host.first(account.postbox.transaction { transaction in
        updatePeersCustom(transaction: transaction, peers: [value], update: { _, updated in updated })
    })
}

private func pending(_ host: OfflineAccountCase, _ account: Account) throws -> [[Any]] {
    try host.first(account.postbox.transaction { transaction -> [[Any]] in
        let items = transaction.getPreferencesEntry(key: PreferencesKeys.pendingForumThreadInfos)?.get(PendingForumThreadInfos.self)?.items ?? []
        return items.map { [$0.peerId, $0.threadId, $0.refresh] as [Any] }
    })
}

private func until(_ condition: () throws -> Bool) rethrows -> Bool {
    let deadline = Date(timeIntervalSinceNow: 20)
    while try !condition() {
        if Date() > deadline {
            return false
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
    }
    return true
}

func observeLinkedStatemoreForum(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var rpc: Fields = [:]
    try host.withAccount { account, engine in
        for fields in input["peers"] as? [Fields] ?? [] {
            try store(host, account, fields)
        }
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { reply in
                if let text = reply as? String {
                    return .error(text)
                }
                return .value(Data((reply as! [NSNumber]).map(\.uint8Value)))
            })
        }
        let disposable = MetaDisposable()
        defer { disposable.dispose() }
        for step in input["steps"] as! [Fields] {
            switch step["op"] as! String {
            case "seed":
                let messages = step["messages"] as! [[NSNumber]]
                let infos = step["infos"] as! [[Any]]
                _ = try host.first(account.postbox.transaction { transaction in
                    let stored = messages.map { value -> StoreMessage in
                        StoreMessage(id: MessageId(peerId: PeerId(value[0].int64Value), namespace: Namespaces.Message.Cloud, id: value[1].int32Value),
                            customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: value[2].int64Value, timestamp: 100, flags: [.Incoming],
                            tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "seed", attributes: [], media: [])
                    }
                    let _ = transaction.addMessages(stored, location: .Random)
                    for info in infos {
                        let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: account.peerId,
                            info: EngineMessageHistoryThread.Info(title: info[2] as! String, icon: nil, iconColor: 0), incomingUnreadCount: 0,
                            isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: false,
                            isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
                        transaction.setMessageHistoryThreadInfo(peerId: PeerId(int(info[0])), threadId: int(info[1]), info: StoredMessageHistoryThreadInfo(data))
                    }
                })
            case "legacy":
                let items = (step["items"] as! [[NSNumber]]).map { LegacyItem(peerId: $0[0].int64Value, threadId: $0[1].int64Value) }
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.updatePreferencesEntry(key: PreferencesKeys.pendingForumThreadInfos, { _ in PreferencesEntry(LegacyItems(items: items)) })
                })
            case "add":
                let peerId = PeerId(int(step["peer"]))
                let threads = (step["threads"] as! [NSNumber]).map(\.int64Value)
                if let refresh = step["refresh"] as? Bool {
                    _ = try host.first(account.postbox.transaction { transaction in
                        addPendingForumThreadInfos(transaction: transaction, peerId: peerId, threadIds: threads, refresh: refresh)
                    })
                } else {
                    _ = try host.first(addPendingForumThreadInfos(postbox: account.postbox, peerId: peerId, threadIds: threads))
                }
            case "pending":
                trace.append(try pending(host, account))
            case "delays":
                trace.append((step["failures"] as! [NSNumber]).map { Int((forumThreadInfoRetryDelay(failures: $0.intValue) * 1000).rounded()) })
            case "run":
                disposable.set(managedForumThreadInfoRetries(accountPeerId: account.peerId, postbox: account.postbox, network: account.network).start())
            case "waitPending":
                let count = Int(int(step["count"]))
                trace.append(try until { try pending(host, account).count == count })
            case "waitRpc":
                let method = step["method"] as! String
                let count = Int(int(step["count"]))
                trace.append(until { engine.payloads(method).count >= count })
            case "store":
                try store(host, account, step["peer"] as! Fields)
            case "threads":
                let keys = step["keys"] as! [[NSNumber]]
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    keys.map { key -> Any in
                        guard let data = transaction.getMessageHistoryThreadInfo(peerId: PeerId(key[0].int64Value), threadId: key[1].int64Value)?.data.get(MessageHistoryThreadData.self) else {
                            return NSNull()
                        }
                        return [data.info.title, data.creationDate, data.maxKnownMessageId, data.incomingUnreadCount, data.maxIncomingReadId,
                            data.maxOutgoingReadId, data.isMarkedUnread, data.isMessageFeeRemoved] as [Any]
                    }
                }))
            default:
                preconditionFailure()
            }
        }
        for method in input["methods"] as? [String] ?? [] {
            rpc[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "rpc": rpc]
}
#endif
