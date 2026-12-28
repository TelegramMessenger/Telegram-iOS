#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func z4RplMsgId(_ raw: Any?) -> MessageId {
    let parts = raw as! [Int64]
    return MessageId(peerId: PeerId(parts[0]), namespace: Int32(parts[1]), id: Int32(parts[2]))
}

private func z4RplChannel(id: PeerId, flags: TelegramChannelFlags, adminRights: TelegramChatAdminRights? = nil) -> TelegramChannel {
    TelegramChannel(
        id: id,
        accessHash: .personal(id.id._internalGetInt64Value() + 3000),
        title: "Ch",
        username: nil,
        photo: [],
        creationDate: 0,
        version: 1,
        participationStatus: .member,
        info: .group(TelegramChannelGroupInfo(flags: [])),
        flags: flags,
        restrictionInfo: nil,
        adminRights: adminRights,
        bannedRights: nil,
        defaultBannedRights: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        emojiStatus: nil,
        approximateBoostLevel: nil,
        subscriptionUntilDate: nil,
        verificationIconFileId: nil,
        sendPaidMessageStars: nil,
        linkedMonoforumId: nil,
        linkedCommunityId: nil
    )
}

private func z4RplAllKeyPermutations(version: String, botId: PeerId, peerId: PeerId, query: String) throws -> [Data] {
    struct Probe: Codable {
        let version: String
        let botId: PeerId
        let peerId: PeerId
        let query: String
    }
    let sample = try JSONEncoder().encode(Probe(version: version, botId: botId, peerId: peerId, query: query))
    let raw = String(data: sample, encoding: .utf8)!
    let inner = String(raw.dropFirst().dropLast())
    var parts: [String] = []
    var current = ""
    var depth = 0
    var inString = false
    var escaped = false
    for ch in inner {
        if escaped {
            current.append(ch)
            escaped = false
            continue
        }
        if ch == "\\" && inString {
            current.append(ch)
            escaped = true
            continue
        }
        if ch == "\"" {
            inString.toggle()
        } else if !inString {
            if ch == "{" || ch == "[" { depth += 1 }
            else if ch == "}" || ch == "]" { depth -= 1 }
            else if ch == "," && depth == 0 {
                parts.append(current)
                current = ""
                continue
            }
        }
        current.append(ch)
    }
    if !current.isEmpty {
        parts.append(current)
    }
    func permute(_ items: [String]) -> [[String]] {
        if items.count <= 1 { return [items] }
        var out: [[String]] = []
        for i in 0 ..< items.count {
            var rest = items
            let picked = rest.remove(at: i)
            for tail in permute(rest) {
                out.append([picked] + tail)
            }
        }
        return out
    }
    return permute(parts).map { Data(("{" + $0.joined(separator: ",") + "}").utf8) }
}

func observeLinkedZ4ReadPinLoad(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var payloads: [String: [[UInt8]]] = [:]
    try host.withAccount { account, network in
        try host.seedUsers([41, 42, 1000], in: account)
        let forumId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(70))
        let monoId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(71))
        let chanMinId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(72))
        let groupCreatorId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(60))
        let groupMemberOkId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(61))
        _ = try host.first(account.postbox.transaction { transaction in
            let pinRights = TelegramChatAdminRights(rights: [.canPinMessages])
            let peers: [Peer] = [
                z4RplChannel(id: forumId, flags: [.isForum], adminRights: pinRights),
                z4RplChannel(id: monoId, flags: [.isMonoforum], adminRights: pinRights),
                z4RplChannel(id: chanMinId, flags: [], adminRights: pinRights),
                TelegramGroup(id: groupCreatorId, title: "GC", photo: [], participantCount: 2, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1),
                TelegramGroup(id: groupMemberOkId, title: "GM", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: TelegramChatBannedRights(flags: [.banSendText], untilDate: 0), migrationReference: nil, creationDate: 0, version: 1)
            ]
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: [chanMinId]) { _, _ in
                CachedChannelData().withUpdatedMinAvailableMessageId(MessageId(peerId: chanMinId, namespace: Namespaces.Message.Cloud, id: 50))
            }
        })
        if let replies = input["replies"] as? [String: [Any]] {
            for (method, values) in replies {
                network.enqueue(method, values.map { value in
                    if let err = value as? String {
                        return .error(err)
                    }
                    return .value(Data(value as! [UInt8]))
                })
            }
        }
        for action in input["actions"] as! [[String: Any]] {
            switch action["op"] as! String {
            case "seedForumThreads":
                _ = try host.first(account.postbox.transaction { transaction in
                    let m1 = StoreMessage(id: MessageId(peerId: forumId, namespace: Namespaces.Message.Cloud, id: 10), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 501, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(41), text: "t1", attributes: [], media: [])
                    let m2 = StoreMessage(id: MessageId(peerId: forumId, namespace: Namespaces.Message.Local, id: 11), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 502, timestamp: 101, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(41), text: "t2", attributes: [], media: [])
                    _ = transaction.addMessages([m1, m2], location: .Random)
                    let badEntry = StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data()), summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0))
                    transaction.setMessageHistoryThreadInfo(peerId: forumId, threadId: 501, info: badEntry)
                    let info = MessageHistoryThreadData(creationDate: 100, isOwnedByMe: false, author: PeerId(41), info: EngineMessageHistoryThread.Info(title: "T2", icon: nil, iconColor: 0), incomingUnreadCount: 2, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 11, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
                    if let entry = StoredMessageHistoryThreadInfo(info) {
                        transaction.setMessageHistoryThreadInfo(peerId: forumId, threadId: 502, info: entry)
                    }
                    transaction.resetIncomingReadStates([
                        forumId: [
                            Namespaces.Message.Local: .idBased(maxIncomingReadId: 1, maxOutgoingReadId: 1, maxKnownId: 1, count: 0, markedUnread: false)
                        ]
                    ])
                })
                trace.append(true)
            case "applyMaxRead":
                let id = z4RplMsgId(action["id"])
                let ts = Int32(action["ts"] as! Int64)
                _ = try host.first(_internal_applyMaxReadIndexInteractively(postbox: account.postbox, stateManager: account.stateManager, index: MessageIndex(id: id, timestamp: ts)))
                trace.append(true)
            case "toggleUnread":
                let peerId = PeerId(action["peer"] as! Int64)
                _ = try host.first(_internal_togglePeerUnreadMarkInteractively(postbox: account.postbox, network: account.network, viewTracker: account.viewTracker, peerId: peerId, setToValue: action["value"] as? Bool))
                trace.append(true)
            case "seedStaleContext":
                let botId = PeerId(action["bot"] as! Int64)
                let peerId = PeerId(action["peer"] as! Int64)
                let query = action["query"] as! String
                let collection = ChatContextResultCollection(
                    botId: botId,
                    peerId: peerId,
                    query: query,
                    geoPoint: nil,
                    queryId: 777,
                    nextOffset: "next1",
                    presentation: .list,
                    switchPeer: nil,
                    webView: nil,
                    results: [],
                    cacheTimeout: 30
                )
                let encoded = try JSONEncoder().encode(collection)
                let cached = CachedChatContextResult(data: encoded, timestamp: 100)
                let keys = try z4RplAllKeyPermutations(version: "3", botId: botId, peerId: peerId, query: query)
                _ = try host.first(account.postbox.transaction { transaction in
                    if let entry = CodableEntry(cached) {
                        for keyData in keys {
                            let key = ValueBoxKey(MemoryBuffer(data: keyData))
                            transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedContextResults, key: key), entry: entry)
                        }
                    }
                })
                trace.append(keys.count)
            case "requestContext":
                let botId = PeerId(action["bot"] as! Int64)
                let peerId = PeerId(action["peer"] as! Int64)
                let query = action["query"] as! String
                let incomplete = action["incomplete"] as! Bool
                let stale = action["stale"] as! Bool
                let done = host.expectation(description: "context")
                var items: [Any] = []
                let disp = _internal_requestChatContextResults(account: account, botId: botId, peerId: peerId, query: query, offset: "", incompleteResults: incomplete, staleCachedResults: stale).start(next: { value in
                    if let value {
                        items.append([value.results.queryId, value.isStale, value.results.nextOffset as Any, value.results.cacheTimeout])
                    } else {
                        items.append(NSNull())
                    }
                }, error: { err in
                    items.append("\(err)")
                    done.fulfill()
                }, completed: {
                    done.fulfill()
                })
                host.wait(for: [done], timeout: 20)
                disp.dispose()
                trace.append(items)
            case "insertPinned":
                let peerId = PeerId(action["peer"] as! Int64)
                let msgId = Int32(action["msgId"] as! Int64)
                let fwd = StoreMessageForwardInfo(authorId: PeerId(41), sourceId: nil, sourceMessageId: nil, date: 90, authorSignature: "Fwd", psaType: nil, flags: [])
                let msg = StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: msgId), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [.pinned], globalTags: [], localTags: [], forwardInfo: fwd, authorId: PeerId(41), text: "Pinned", attributes: [], media: [])
                _ = try host.first(account.postbox.transaction { transaction in
                    _ = transaction.addMessages([msg], location: .Random)
                })
                trace.append(true)
            case "unpinAll":
                let peerId = PeerId(action["peer"] as! Int64)
                let threadId = action["threadId"] as? Int64
                let ok = try host.terminal(_internal_requestUnpinAllMessages(account: account, peerId: peerId, threadId: threadId))
                let stillPinned: Bool = try host.first(account.postbox.transaction { transaction in
                    return !transaction.getMessageIndicesWithTag(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, tag: .pinned).isEmpty
                })
                trace.append([ok, stillPinned])
            case "seedLocalMessage":
                let id = z4RplMsgId(action["id"])
                let msg = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(41), text: "Local", attributes: [], media: [])
                _ = try host.first(account.postbox.transaction { transaction in
                    _ = transaction.addMessages([msg], location: .Random)
                })
                trace.append(true)
            case "loadIfNecessary":
                let ids = (action["ids"] as! [Any]).map { z4RplMsgId($0) }
                let skipLocal = action["skipLocal"] as! Bool
                let done = host.expectation(description: "loadIfNecessary")
                var events: [Any] = []
                let disp = _internal_getMessagesLoadIfNecessary(ids, postbox: account.postbox, network: account.network, accountPeerId: account.peerId, strategy: .cloud(skipLocal: skipLocal)).start(next: { value in
                    switch value {
                    case .progress:
                        events.append("progress")
                    case let .result(msgs):
                        events.append(msgs.map { [$0.id.id, $0.text] as [Any] })
                    }
                }, error: { err in
                    events.append("err:\(err)")
                    done.fulfill()
                }, completed: {
                    done.fulfill()
                })
                host.wait(for: [done], timeout: 20)
                disp.dispose()
                trace.append(events)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as? [String] ?? [] {
            payloads[method] = network.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "rpc": payloads]
}
#endif
