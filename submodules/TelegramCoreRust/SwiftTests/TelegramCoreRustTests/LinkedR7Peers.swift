#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private let r7pSuccess = Data([0xb5, 0x75, 0x72, 0x99])

private func r7pWait(_ condition: @escaping () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 25)
    while !condition() && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
    }
    XCTAssertTrue(condition())
}

private func r7pBytes(_ value: Any?) throws -> Data {
    Data(try XCTUnwrap(value as? [UInt8]))
}

private func r7pInt(_ value: Any?) throws -> Int64 {
    try XCTUnwrap(value as? NSNumber).int64Value
}

private func r7pStore(_ peers: [Peer], in account: Account, host: OfflineAccountCase) throws {
    _ = try host.first(account.postbox.transaction { transaction -> Bool in
        updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        return true
    })
}

private func r7pPeer(_ id: PeerId, in account: Account, host: OfflineAccountCase) throws -> Peer? {
    try host.first(account.postbox.transaction { $0.getPeer(id) })
}

private func r7pChannel(_ id: PeerId, title: String, broadcast: Bool) -> TelegramChannel {
    TelegramChannel(
        id: id, accessHash: .personal(77), title: title, username: nil, photo: [], creationDate: 1, version: 0,
        participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: [],
        restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
        nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
        approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
        linkedMonoforumId: nil, linkedCommunityId: nil
    )
}

private func r7pGroup(_ id: PeerId, photoId: Int64) -> TelegramGroup {
    TelegramGroup(
        id: id, title: "stored group", photo: [r7pRepresentation(photoId)], participantCount: 2, role: .member,
        membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 0
    )
}

private func r7pRepresentation(_ photoId: Int64) -> TelegramMediaImageRepresentation {
    TelegramMediaImageRepresentation(
        dimensions: PixelDimensions(width: 80, height: 80),
        resource: CloudPeerPhotoSizeMediaResource(datacenterId: 2, photoId: photoId, sizeSpec: .small, volumeId: nil, localId: nil),
        progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false
    )
}

private func r7pPhotoIds(_ peer: Peer?) -> [Int64] {
    (peer?.profileImageRepresentations ?? []).compactMap { ($0.resource as? CloudPeerPhotoSizeMediaResource)?.photoId }
}

private func r7pSecret(_ id: PeerId, regular: PeerId, creator: Bool) -> TelegramSecretChat {
    TelegramSecretChat(
        id: id, creationDate: 1, regularPeerId: regular, accessHash: 3,
        role: creator ? .creator : .participant, embeddedState: .active, messageAutoremoveTimeout: nil
    )
}

private func r7pSecretId(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(id))
}

private func r7pResource(_ fileId: Int64, in account: Account) -> LocalFileMediaResource {
    let resource = LocalFileMediaResource(fileId: fileId, size: 4)
    account.postbox.mediaBox.storeResourceData(resource.id, data: Data([1, 2, 3, 4]), synchronous: true)
    return resource
}

private func r7pPreupload(_ fileId: Int64, encrypt: Bool, account: Account, engine: ScriptedEngine) -> Disposable {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("r7-preupload-\(UUID().uuidString)").path
    XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: Data([1, 2, 3, 4])))
    let completed = Atomic<Bool>(value: false)
    engine.route("upload.saveFilePart") { _ in .value(r7pSuccess) }
    let disposable = TelegramEngine(account: account).resources.preUpload(id: fileId, encrypt: encrypt, tag: nil, source: .single(EngineMediaResource.ResourceData(path: path, availableSize: 4, isComplete: true)), onComplete: {
        _ = completed.swap(true)
    })
    r7pWait { completed.with { $0 } }
    try? FileManager.default.removeItem(atPath: path)
    return disposable
}

private func r7pFailure(_ signal: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>) -> Bool {
    let finished = Atomic<Bool>(value: false)
    let failed = Atomic<Bool>(value: false)
    let disposable = signal.start(error: { _ in
        _ = failed.swap(true)
        _ = finished.swap(true)
    }, completed: {
        _ = finished.swap(true)
    })
    r7pWait { finished.with { $0 } }
    disposable.dispose()
    return failed.with { $0 }
}

func observeLinkedR7Peers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = try XCTUnwrap(input["kind"] as? String)
    var out: Any = NSNull()
    try host.withAccount { account, engine in
        try host.seedUsers([5, 6, 1000], in: account)
        let peers = TelegramEngine(account: account).peers
        switch kind {
        case "reorder_bot_names":
            let replaced = try XCTUnwrap(input["replaced"] as? Bool)
            let id = PeerId(5)
            let gate = DispatchGroup()
            gate.enter()
            engine.enqueue("bots.reorderUsernames", [.after(gate, delay: .milliseconds(0), r7pSuccess)])
            let done = Atomic<Bool>(value: false)
            let names = try XCTUnwrap(input["names"] as? [String]).map { TelegramPeerUsername(flags: [.isActive], username: $0) }
            let disposable = peers.reorderAddressNames(domain: .bot(id), names: names).start(completed: {
                _ = done.swap(true)
            })
            defer { disposable.dispose() }
            r7pWait { engine.payloads("bots.reorderUsernames").count == 1 }
            if replaced {
                try r7pStore([r7pChannel(id, title: "replacement", broadcast: false)], in: account, host: host)
            }
            gate.leave()
            r7pWait { done.with { $0 } }
            let peer = try r7pPeer(id, in: account, host: host)
            let stored: [TelegramPeerUsername] = (peer as? TelegramChannel)?.usernames ?? (peer as? TelegramUser)?.usernames ?? []
            out = ["channel": peer is TelegramChannel, "names": stored.map { $0.username }]
        case "secret_video":
            let encrypt = try XCTUnwrap(input["encrypt"] as? Bool)
            let photo = r7pResource(8001, in: account)
            let video = r7pResource(8002, in: account)
            let holder = r7pPreupload(8002, encrypt: encrypt, account: account, engine: engine)
            defer { holder.dispose() }
            engine.enqueue("photos.uploadProfilePhoto", [.error("STOP")])
            let failed = r7pFailure(_internal_updateAccountPhoto(account: account, resource: photo, videoResource: video, videoStartTimestamp: nil, markup: nil, fallback: false, mapResourceToAvatarSizes: { _, _ in .single([:]) }))
            out = ["failed": failed, "requests": engine.payloads("photos.uploadProfilePhoto").count]
        case "secret_photo":
            let encrypt = try XCTUnwrap(input["encrypt"] as? Bool)
            let resource = r7pResource(8003, in: account)
            let holder = r7pPreupload(8003, encrypt: encrypt, account: account, engine: engine)
            defer { holder.dispose() }
            engine.enqueue("photos.uploadProfilePhoto", [.error("STOP")])
            let photo = _internal_uploadedPeerVideo(postbox: account.postbox, network: account.network, messageMediaPreuploadManager: account.messageMediaPreuploadManager, resource: resource)
            let failed = r7pFailure(_internal_updatePeerPhoto(postbox: account.postbox, network: account.network, stateManager: nil, accountPeerId: account.peerId, peerId: account.peerId, photo: photo, mapResourceToAvatarSizes: { _, _ in .single([:]) }))
            out = ["failed": failed, "requests": engine.payloads("photos.uploadProfilePhoto").count]
        case "stored_group_photo":
            let upload = try XCTUnwrap(input["upload"] as? Bool)
            let group = try XCTUnwrap(input["group"] as? Bool)
            let reply = try r7pBytes(input["reply"])
            let user = host.fixtureUser(1000).withUpdatedPhoto([r7pRepresentation(11)])
            try r7pStore([group ? r7pGroup(account.peerId, photoId: 11) : user], in: account, host: host)
            engine.route("upload.saveFilePart") { _ in .value(r7pSuccess) }
            let method = upload ? "photos.uploadProfilePhoto" : "photos.updateProfilePhoto"
            engine.enqueue(method, [.value(reply)])
            let photo: Signal<UploadedPeerPhotoData, NoError>? = upload ? _internal_uploadedPeerPhoto(postbox: account.postbox, network: account.network, resource: r7pResource(8004, in: account)) : nil
            let done = Atomic<Bool>(value: false)
            let disposable = _internal_updatePeerPhotoInternal(postbox: account.postbox, network: account.network, stateManager: nil, accountPeerId: account.peerId, peer: .single(user), photo: photo, video: nil, videoStartTimestamp: nil, mapResourceToAvatarSizes: { _, _ in .single([:]) }).start(completed: {
                _ = done.swap(true)
            })
            defer { disposable.dispose() }
            if upload {
                r7pWait { engine.payloads("users.getFullUser").count == 1 }
            } else {
                r7pWait { done.with { $0 } }
            }
            let stored = try r7pPeer(account.peerId, in: account, host: host)
            out = ["group": stored is TelegramGroup, "photos": r7pPhotoIds(stored), "requests": engine.payloads(method).count]
        case "status_settings":
            let layout = try XCTUnwrap(input["layout"] as? String)
            let reply = try r7pBytes(input["reply"])
            let secret = r7pSecretId(40)
            let inner = r7pSecretId(41)
            let odd = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(4), id: ._internalFromInt64Value(5))
            let requested: PeerId
            let target: PeerId
            var existing: CachedPeerData?
            switch layout {
            case "cached_secret_data":
                requested = PeerId(5)
                target = requested
                existing = CachedSecretChatData(peerStatusSettings: PeerStatusSettings(flags: [.canBlock], managingBot: nil))
            case "user_under_secret_id", "user_under_unknown_namespace":
                requested = layout == "user_under_secret_id" ? secret : odd
                target = requested
                let user = TelegramUser(id: requested, accessHash: .personal(9), firstName: "moved", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    transaction.updatePeersInternal([user], update: { _, updated in updated })
                    return true
                })
            case "nested_creator", "nested_participant", "nested_contact":
                requested = secret
                target = inner
                try r7pStore([
                    r7pSecret(secret, regular: inner, creator: false),
                    r7pSecret(inner, regular: PeerId(5), creator: layout == "nested_creator")
                ], in: account, host: host)
                if layout == "nested_contact" {
                    _ = try host.first(account.postbox.transaction { transaction -> Bool in
                        transaction.replaceContactPeerIds(Set([PeerId(5)]))
                        return true
                    })
                }
                if layout == "nested_participant" {
                    existing = CachedSecretChatData(peerStatusSettings: nil)
                }
            default:
                throw CocoaError(.featureUnsupported)
            }
            if let existing = existing {
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    transaction.updatePeerCachedData(peerIds: [target], update: { _, _ in existing })
                    return true
                })
            }
            engine.enqueue("messages.getPeerSettings", [.value(reply)])
            let result = try host.first(fetchAndUpdateSupplementalCachedPeerData(peerId: requested, accountPeerId: account.peerId, network: account.network, postbox: account.postbox))
            let cached = try host.first(account.postbox.transaction { $0.getPeerCachedData(peerId: target) })
            let flags: Any = (cached as? CachedSecretChatData)?.peerStatusSettings.map { $0.flags.rawValue as Any } ?? NSNull()
            out = [
                "result": result,
                "hasCache": cached != nil,
                "flags": flags,
                "requests": engine.payloads("messages.getPeerSettings").count
            ] as [String: Any]
        case "autoremove":
            let id = PeerId(6)
            try r7pStore([r7pSecret(id, regular: PeerId(5), creator: true)], in: account, host: host)
            engine.enqueue("messages.setHistoryTTL", [.error("STOP")])
            _ = try host.terminal(peers.setChatMessageAutoremoveTimeouts(peerIds: [id, PeerId(5)], timeout: Int32(try r7pInt(input["timeout"]))))
            r7pWait { !engine.payloads("messages.setHistoryTTL").isEmpty }
            for _ in 0 ..< 3 {
                engine.enqueue("help.getNearestDc", [.error("PROBE")])
                _ = try host.terminal(account.network.request(Api.functions.help.getNearestDc()))
            }
            out = engine.payloads("messages.setHistoryTTL").map { [UInt8]($0) }
        case "slow_next_unread":
            let current = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(121))
            let next = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(122))
            let unread = Int32(try r7pInt(input["unread"]))
            try r7pStore([r7pChannel(current, title: "current", broadcast: true), r7pChannel(next, title: "next", broadcast: true)], in: account, host: host)
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                for (id, count) in [(current, 0), (next, unread)] {
                    transaction.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
                    _ = transaction.addMessages([StoreMessage(id: MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id, text: "post", attributes: [], media: [])], location: .UpperHistoryBlock)
                    transaction.resetIncomingReadStates([id: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 1, count: count, markedUnread: false)]])
                }
                return true
            })
            let built = CFAbsoluteTimeGetCurrent()
            let signal = peers.getNextUnreadChannel(peerId: current, chatListFilterId: nil, getFilterPredicate: { _ in ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [], pinnedPeerIds: [], messageCounterKind: nil, includeAdditionalPeerGroupIds: [], include: { _, _, _, _, _ in false }) })
            r7pWait { CFAbsoluteTimeGetCurrent() - built > 0.5 }
            let value = try host.first(signal)
            out = value.map { [$0.peer.id.id._internalGetInt64Value(), $0.unreadCount] as [Any] } ?? []
        case "cached_requests":
            let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(121))
            try r7pStore([r7pChannel(channel, title: "requests", broadcast: false)], in: account, host: host)
            let cached = CachedPeerInvitationImporters(peerIds: [PeerId(6), PeerId(5)], dates: [PeerId(5): 50, PeerId(6): 60], abouts: [PeerId(5): "please"], joinedViaFolderLink: [PeerId(5): false, PeerId(6): false], count: 2)
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                if let entry = CodableEntry(cached) {
                    transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedPeerInvitationImporters, key: CachedPeerInvitationImporters.key(peerId: channel, link: "requests", requested: false)), entry: entry)
                }
                return true
            })
            let context = peers.peerInvitationImporters(peerId: channel, subject: .requests(query: nil))
            let latest = Atomic<PeerInvitationImportersState?>(value: nil)
            let disposable = context.state.start(next: { state in
                _ = latest.swap(state)
            })
            defer { disposable.dispose() }
            r7pWait { latest.with { !($0?.importers.isEmpty ?? true) } }
            out = latest.with { state in
                (state?.importers ?? []).map { importer in
                    [importer.peer.peerId.id._internalGetInt64Value(), importer.date, importer.about.map { $0 as Any } ?? NSNull(), importer.joinedViaFolderLink] as [Any]
                }
            }
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return out
}
#endif
