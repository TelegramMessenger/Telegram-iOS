#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func msgfacadeStoriesNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func msgfacadeStoriesInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func msgfacadeStoriesPeerId(_ value: Any?) -> PeerId {
    PeerId(msgfacadeStoriesInt(value))
}

private func msgfacadeStoriesPeer(_ fields: [String: Any]) -> Peer {
    let id = msgfacadeStoriesPeerId(fields["id"])
    let hidden = fields["hidden"] as? Bool
    if fields["kind"] as! String == "user" {
        var flags = UserInfoFlags()
        if fields["premium"] as? Bool == true { flags.insert(.isPremium) }
        return TelegramUser(id: id, accessHash: fields["nohash"] as? Bool == true ? nil : .personal(id.id._internalGetInt64Value() + 1000), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: hidden, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    if fields["kind"] as! String == "group" {
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    }
    return TelegramChannel(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: hidden, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func msgfacadeStoriesImage(_ id: Int64) -> TelegramMediaImage {
    TelegramMediaImage(imageId: MediaId(namespace: 0, id: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func msgfacadeStoriesEntry(_ fields: [String: Any]) -> StoryItemsTableEntry {
    let id = Int32(msgfacadeStoriesInt(fields["id"]))
    let date = Int32(msgfacadeStoriesInt(fields["date"]))
    let close = fields["close"] as? Bool == true
    let kind = fields["kind"] as? String ?? "image"
    var media: Media?
    var live = false
    switch kind {
    case "image":
        media = msgfacadeStoriesImage(msgfacadeStoriesInt(fields["media"]))
    case "live":
        media = TelegramMediaLiveStream(call: GroupCallReference(id: 1, accessHash: 2), kind: .rtc)
        live = true
    default:
        media = nil
    }
    let stored: Stories.StoredItem
    if kind == "placeholder" {
        stored = .placeholder(.init(id: id, timestamp: date, expirationTimestamp: 2000000000, isCloseFriends: close, isLiveItem: false))
    } else {
        let coordinates = MediaArea.Coordinates(x: 1, y: 1, width: 1, height: 1, rotation: 0, cornerRadius: nil)
        let areas = (fields["reactions"] as? [String] ?? []).map { MediaArea.reaction(coordinates: coordinates, reaction: .builtin($0), flags: []) }
        stored = .item(Stories.Item(id: id, timestamp: date, expirationTimestamp: 2000000000, media: media,
            alternativeMediaList: (fields["alternative"] as? NSNumber).map { [msgfacadeStoriesImage($0.int64Value)] } ?? [], mediaAreas: areas, text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: false, isCloseFriends: close, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: fields["mine"] as? Bool == true, myReaction: nil, forwardInfo: nil, music: nil, authorId: nil, folderIds: nil))
    }
    return StoryItemsTableEntry(value: CodableEntry(stored)!, id: id, expirationTimestamp: 2000000000, isCloseFriends: close, isLiveStream: live)
}

private func msgfacadeStoriesPending(_ target: Any, _ timestamp: Any, _ stableId: Int32) -> Stories.PendingItem {
    let resolved: Stories.PendingTarget = target is String ? .myStories : .peer(msgfacadeStoriesPeerId(target))
    return Stories.PendingItem(target: resolved, stableId: stableId, timestamp: Int32(msgfacadeStoriesInt(timestamp)), media: msgfacadeStoriesImage(900), mediaAreas: [], text: "", entities: [], embeddedStickers: [], pin: false, privacy: EngineStoryPrivacy(base: .everyone, additionallyIncludePeers: []), isForwardingDisabled: false, period: 86400, randomId: Int64(stableId), forwardInfo: nil, folders: [], music: nil, uploadInfo: nil)
}

private func msgfacadeStoriesItem(_ item: EngineStorySubscriptions.Item) -> [Any] {
    [item.peer.id.toInt64(), item.hasUnseen, item.hasUnseenCloseFriends, item.hasLiveItems, item.hasPending, item.storyCount, item.unseenCount, item.lastTimestamp]
}

private func msgfacadeStoriesSubscriptions(_ value: EngineStorySubscriptions) -> [Any] {
    [msgfacadeStoriesNull(value.accountItem.map(msgfacadeStoriesItem)), value.items.map(msgfacadeStoriesItem), msgfacadeStoriesNull(value.hasMoreToken)]
}

private func msgfacadeStoriesPreload(_ value: [EngineMedia.Id: StoryPreloadInfo]) -> [Any] {
    value.sorted { $0.value.priority < $1.value.priority }.map { key, info in
        let reactions = info.reactions.map { reaction -> String in
            if case let .builtin(text) = reaction { return text }
            return "?"
        }
        let position: Any
        switch info.priority {
        case let .top(index): position = ["top", index] as [Any]
        case let .next(index): position = ["next", index] as [Any]
        }
        return [key.id, info.peer.id.toInt64(), info.storyId, msgfacadeStoriesNull(info.media.id?.id), reactions, position]
    }
}

private func msgfacadeStoriesEnd<T, E>(_ signal: Signal<T, E>, _ describe: @escaping (T) -> Any) -> [String: Any] {
    let values = Atomic<[Any]>(value: [])
    let state = Atomic<String>(value: "pending")
    let ended = XCTestExpectation(description: "ended")
    let disposable = signal.start(next: { value in
        _ = values.modify { $0 + [describe(value)] }
    }, error: { error in
        _ = state.swap(String(describing: error))
        ended.fulfill()
    }, completed: {
        _ = state.swap("done")
        ended.fulfill()
    })
    defer { disposable.dispose() }
    _ = XCTWaiter.wait(for: [ended], timeout: 5)
    return ["values": values.with { $0 }, "end": state.with { $0 }]
}

func observeLinkedMsgfacadeStories(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var payloads: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let messages = TelegramEngine(account: account).messages
        for (method, values) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        let watched = Atomic<[Any]>(value: [])
        var disposables: [Disposable] = []
        defer { disposables.forEach { $0.dispose() } }
        for step in input["steps"] as! [[Any]] {
            switch step[0] as! String {
            case "peers":
                let peers = (step[1] as! [[String: Any]]).map(msgfacadeStoriesPeer)
                _ = try transaction { tx in updatePeersCustom(transaction: tx, peers: peers, update: { _, updated in updated }) }
            case "stories":
                let peerId = msgfacadeStoriesPeerId(step[1])
                let entries = (step[2] as! [[String: Any]]).map(msgfacadeStoriesEntry)
                _ = try transaction { tx in tx.setStoryItems(peerId: peerId, items: entries) }
            case "peerState":
                let peerId = msgfacadeStoriesPeerId(step[1])
                let maxRead = Int32(msgfacadeStoriesInt(step[2]))
                _ = try transaction { tx in
                    tx.setPeerStoryState(peerId: peerId, state: StoredStoryPeerState(entry: CodableEntry(Stories.PeerState(maxReadId: maxRead))!, maxSeenId: maxRead))
                }
            case "subscriptions":
                let key: PostboxStorySubscriptionsKey = step[1] as! String == "hidden" ? .hidden : .filtered
                let state = (step[2] as? [Any]).map {
                    CodableEntry(Stories.SubscriptionsState(opaqueState: $0[0] as! String, refreshId: UInt64(msgfacadeStoriesInt($0[1])), hasMore: $0[2] as! Bool))!
                }
                let ids = (step[3] as! [NSNumber]).map { PeerId($0.int64Value) }
                _ = try transaction { tx in
                    tx.replaceAllStorySubscriptions(key: key, state: state, peerIds: ids)
                    tx.setSubscriptionsStoriesState(key: key, state: state)
                }
            case "local":
                let items = (step[1] as! [[Any]]).enumerated().map { msgfacadeStoriesPending($0.element[0], $0.element[1], Int32($0.offset + 1)) }
                _ = try transaction { tx in tx.setLocalStoryState(state: CodableEntry(Stories.LocalState(items: items))!) }
            case "subs":
                let value = try host.first(messages.storySubscriptions(isHidden: step[1] as! Bool))
                trace.append(msgfacadeStoriesSubscriptions(value))
            case "watch":
                disposables.append(messages.storySubscriptions(isHidden: step[1] as! Bool, tempKeepNewlyArchived: step[2] as! Bool).start(next: { value in
                    let row = msgfacadeStoriesSubscriptions(value)[1]
                    _ = watched.modify { values in
                        if let last = values.last, (last as! NSArray).isEqual(row) { return values }
                        return values + [row]
                    }
                }))
            case "watched":
                let count = Int(msgfacadeStoriesInt(step[1]))
                let arrived = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in watched.with { $0.count } >= count }, object: nil)
                _ = XCTWaiter.wait(for: [arrived], timeout: 5)
                trace.append(watched.with { $0.last ?? NSNull() })
            case "preload":
                let value = try host.first(messages.preloadStorySubscriptions(isHidden: step[1] as! Bool, preferHighQuality: .single(step[2] as! Bool)))
                trace.append(msgfacadeStoriesPreload(value))
            case "ready":
                trace.append(try host.first(messages.peerStoriesAreReady(id: msgfacadeStoriesPeerId(step[1]), minId: Int32(msgfacadeStoriesInt(step[2])))))
            case "uploads":
                let peerId = account.peerId
                trace.append([
                    msgfacadeStoriesEnd(messages.allStoriesUploadEvents(), { [$0.0, $0.1] as [Any] }),
                    msgfacadeStoriesNull(messages.lookUpPendingStoryIdMapping(peerId: peerId, stableId: 1)),
                    msgfacadeStoriesEnd(messages.allStoriesUploadProgress(), { $0.count }),
                    msgfacadeStoriesEnd(messages.pendingStoryUploads(), { $0.count }),
                    msgfacadeStoriesEnd(messages.pendingStoryUploadStatuses(), { $0.count }),
                    msgfacadeStoriesEnd(messages.storyUploadProgress(stableId: 1), { Double($0) })
                ] as [Any])
            case "cancelUpload":
                messages.cancelStoryUpload(stableId: Int32(msgfacadeStoriesInt(step[1])))
                trace.append(try transaction { tx -> Any in
                    msgfacadeStoriesNull(tx.getLocalStoryState()?.get(Stories.LocalState.self).map { $0.items.map(\.stableId) })
                })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as? [String] ?? [] {
            payloads[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "payloads": payloads]
}
#endif
