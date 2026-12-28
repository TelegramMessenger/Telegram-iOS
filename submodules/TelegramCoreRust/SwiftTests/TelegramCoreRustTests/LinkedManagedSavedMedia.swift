#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func savedNumber(_ value: Any) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func savedMediaId(_ id: Int64) -> MediaId {
    return MediaId(namespace: Namespaces.Media.CloudFile, id: id)
}

private func savedFile(_ fields: [String: Any]) -> TelegramMediaFile {
    let id = savedNumber(fields["id"]!)
    let resource: TelegramMediaResource
    if (fields["local"] as? Bool) == true {
        resource = LocalFileMediaResource(fileId: id)
    } else {
        resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 1000, size: nil, fileReference: (fields["ref"] as? [UInt8]).map { Data($0) }, fileName: nil)
    }
    var attributes: [TelegramMediaFileAttribute] = []
    if let pack = fields["pack"] as? String {
        attributes.append(.Sticker(displayText: "s", packReference: .name(pack), maskData: nil))
    }
    return TelegramMediaFile(fileId: savedMediaId(id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "local/mime", size: nil, attributes: attributes, alternativeRepresentations: [])
}

private func savedReference(_ fields: [String: Any]) throws -> FileMediaReference {
    let file = savedFile(fields)
    switch fields["via"] as! String {
    case "standalone": return .standalone(media: file)
    case "savedGif": return .savedGif(media: file)
    case "savedSticker": return .savedSticker(media: file)
    case "recentSticker": return .recentSticker(media: file)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func savedTag(_ kind: String) throws -> PeerOperationLogTag {
    switch kind {
    case "gif": return OperationLogTags.SynchronizeSavedGifs
    case "sticker": return OperationLogTags.SynchronizeSavedStickers
    case "recent": return OperationLogTags.SynchronizeRecentlyUsedStickers
    case "featured": return OperationLogTags.SynchronizeMarkFeaturedStickerPacksAsSeen
    default: throw CocoaError(.featureUnsupported)
    }
}

private func savedCollection(_ kind: String) throws -> Int32 {
    switch kind {
    case "gif": return Namespaces.OrderedItemList.CloudRecentGifs
    case "sticker": return Namespaces.OrderedItemList.CloudSavedStickers
    case "recent": return Namespaces.OrderedItemList.CloudRecentStickers
    case "featured": return Namespaces.OrderedItemList.CloudFeaturedStickerPacks
    default: throw CocoaError(.featureUnsupported)
    }
}

private func savedReferenceBytes(_ reference: FileMediaReference?) -> Any {
    guard let reference else { return NSNull() }
    let bytes = (reference.media.resource as? CloudDocumentMediaResource)?.fileReference.map { Array($0) }
    let via: String
    switch reference {
    case .standalone: via = "standalone"
    case .savedGif: via = "savedGif"
    case .savedSticker: via = "savedSticker"
    case .recentSticker: via = "recentSticker"
    default: via = "other"
    }
    return [via, reference.media.fileId.id, bytes as Any] as [Any]
}

private func savedEntry(_ entry: PeerOperationLogEntry) -> Any {
    if let operation = entry.contents as? SynchronizeSavedGifsOperation {
        switch operation.content {
        case let .add(id, hash, reference): return ["add", id, hash, savedReferenceBytes(reference)] as [Any]
        case let .remove(id, hash): return ["remove", id, hash] as [Any]
        case .sync: return ["sync"]
        }
    }
    if let operation = entry.contents as? SynchronizeSavedStickersOperation {
        switch operation.content {
        case let .add(id, hash, reference): return ["add", id, hash, savedReferenceBytes(reference)] as [Any]
        case let .remove(id, hash): return ["remove", id, hash] as [Any]
        case .sync: return ["sync"]
        }
    }
    if let operation = entry.contents as? SynchronizeRecentlyUsedMediaOperation {
        switch operation.content {
        case let .add(id, hash, reference): return ["add", id, hash, savedReferenceBytes(reference)] as [Any]
        case let .remove(id, hash): return ["remove", id, hash] as [Any]
        case .clear: return ["clear"]
        case .sync: return ["sync"]
        }
    }
    if let operation = entry.contents as? SynchronizeMarkFeaturedStickerPacksAsSeenOperation {
        return ["seen", operation.ids.map { $0.id }.sorted()] as [Any]
    }
    return ["other"]
}

private func savedItems(_ kind: String, _ entries: [OrderedItemListEntry]) -> [Any] {
    return entries.map { entry -> Any in
        let id = RecentMediaItemId(entry.id).mediaId.id
        if kind == "sticker", let item = entry.contents.get(SavedStickerItem.self) {
            let file = item.file._parse()
            return [id, (file.resource as? CloudDocumentMediaResource)?.fileReference.map { Array($0) } as Any, item.stringRepresentations] as [Any]
        }
        if let item = entry.contents.get(RecentMediaItem.self) {
            let file = item.media._parse()
            return [id, (file.resource as? CloudDocumentMediaResource)?.fileReference.map { Array($0) } as Any] as [Any]
        }
        return [id] as [Any]
    }
}

private func savedLoop(_ kind: String, account: Account, manager: AccountStateManager?) throws -> Signal<Void, NoError> {
    let context = MediaReferenceRevalidationContext()
    switch kind {
    case "gif": return managedSynchronizeSavedGifsOperations(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, revalidationContext: context, stateManager: manager)
    case "sticker": return managedSynchronizeSavedStickersOperations(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, revalidationContext: context, stateManager: manager)
    case "recent": return managedSynchronizeRecentlyUsedMediaOperations(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, category: .stickers, revalidationContext: context, stateManager: manager)
    case "featured": return managedSynchronizeMarkFeaturedStickerPacksAsSeenOperations(postbox: account.postbox, network: account.network, stateManager: manager)
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedManagedSavedMedia(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            return try host.first(account.postbox.transaction(body))
        }
        func log(_ kind: String) throws -> [Any] {
            let tag = try savedTag(kind)
            return try transaction { transaction -> [Any] in
                var entries: [Any] = []
                transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: tag, { entry in
                    entries.append(savedEntry(entry))
                    return true
                })
                return entries
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("managed-saved-\(UUID().uuidString)")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        var coreManager: AccountStateManager?
        defer {
            coreManager = nil
            host.drainManager(accountManager)
            try? FileManager.default.removeItem(at: directory)
        }
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "raw":
                let kind = action[1] as! String
                let content = action[2] as! String
                _ = try transaction { transaction -> Void in
                    switch (kind, content) {
                    case ("gif", "sync"): addSynchronizeSavedGifsOperation(transaction: transaction, operation: .sync)
                    case ("gif", _): addSynchronizeSavedGifsOperation(transaction: transaction, operation: .add(id: 1, accessHash: 1001, fileReference: nil))
                    case ("sticker", "sync"): addSynchronizeSavedStickersOperation(transaction: transaction, operation: .sync)
                    case ("sticker", _): addSynchronizeSavedStickersOperation(transaction: transaction, operation: .add(id: 1, accessHash: 1001, fileReference: nil))
                    case ("recent", "sync"): addSynchronizeRecentlyUsedMediaOperation(transaction: transaction, category: .stickers, operation: .sync)
                    default: addSynchronizeRecentlyUsedMediaOperation(transaction: transaction, category: .stickers, operation: .add(id: 1, accessHash: 1001, fileReference: nil))
                    }
                }
            case "hang":
                let kind = action[1] as! String
                let method = action[2] as! String
                let tag = try savedTag(kind)
                let disposable = try savedLoop(kind, account: account, manager: nil).start()
                let deadline = Date().addingTimeInterval(5)
                while engine.payloads(method).count < 1 && Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
                _ = try transaction { transaction -> Void in
                    var first: Int32?
                    transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: tag, { entry in
                        first = entry.tagLocalIndex
                        return false
                    })
                    if let first { let _ = transaction.operationLogRemoveEntry(peerId: PeerId(0), tag: tag, tagLocalIndex: first) }
                }
                let next = action[3] as! String
                while engine.payloads(next).count < (action[4] as! Int) && Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
                disposable.dispose()
                trace.append(try log(kind))
            case "fave":
                let file = savedFile(action[1] as! [String: Any])
                var attributes: [TelegramMediaFileAttribute] = []
                if let pack = action[2] as? [Any] {
                    let reference: StickerPackReference?
                    switch pack[0] as! String {
                    case "name": reference = .name(pack[1] as! String)
                    case "id": reference = .id(id: savedNumber(pack[1]), accessHash: 10)
                    case "dice": reference = .dice("d")
                    default: reference = nil
                    }
                    attributes.append(.Sticker(displayText: "s", packReference: reference, maskData: nil))
                }
                let updated = file.withUpdatedAttributes(attributes)
                let done = host.expectation(description: "faved")
                let outcome = Atomic<String>(value: "")
                let subscription = addSavedStickerWithResult(postbox: account.postbox, network: account.network, file: updated).start(next: { applied in
                    let _ = outcome.swap(applied ? "applied" : "skipped")
                }, error: { error in
                    switch error {
                    case .generic: let _ = outcome.swap("generic")
                    case .notFound: let _ = outcome.swap("notFound")
                    }
                    done.fulfill()
                }, completed: {
                    done.fulfill()
                })
                host.wait(for: [done], timeout: 5)
                subscription.dispose()
                trace.append(outcome.with { $0 })
            case "faveSimple":
                let file = savedFile(action[1] as! [String: Any]).withUpdatedAttributes([.Sticker(displayText: "s", packReference: nil, maskData: nil)])
                let ok = try host.terminal(addSavedSticker(postbox: account.postbox, network: account.network, file: file))
                trace.append(ok)
            case "installPack":
                let id = savedNumber(action[1])
                let items = (action[2] as! [[Any]]).enumerated().map { index, fields -> ItemCollectionItem in
                    let file = savedFile(fields[0] as! [String: Any])
                    let keys = (fields[1] as! [String]).map { ValueBoxKey($0).toMemoryBuffer() }
                    return StickerPackItem(index: ItemCollectionItemIndex(index: Int32(index), id: file.fileId.id), file: file, indexKeys: keys)
                }
                let collectionId = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: id)
                _ = try transaction { $0.replaceItemCollectionItems(collectionId: collectionId, items: items) }
            case "addGif":
                let reference = try savedReference(action[1] as! [String: Any])
                _ = try host.first(addSavedGif(postbox: account.postbox, fileReference: reference))
            case "removeGif":
                _ = try host.first(removeSavedGif(postbox: account.postbox, mediaId: savedMediaId(savedNumber(action[1]))))
            case "addSticker":
                let file = savedFile(action[1] as! [String: Any])
                let strings = action[2] as! [String]
                _ = try transaction { addSavedSticker(transaction: $0, file: file, stringRepresentations: strings) }
            case "removeSticker":
                let id = savedMediaId(savedNumber(action[1]))
                _ = try transaction { removeSavedSticker(transaction: $0, mediaId: id) }
            case "addRecent":
                let reference = try savedReference(action[1] as! [String: Any])
                _ = try transaction { addRecentlyUsedSticker(transaction: $0, fileReference: reference) }
            case "removeRecent":
                let reference = try savedReference(action[1] as! [String: Any])
                _ = try transaction { _internal_removeRecentlyUsedSticker(transaction: $0, fileReference: reference) }
            case "clearRecent":
                _ = try transaction { _internal_clearRecentlyUsedStickers(transaction: $0) }
            case "emojiList":
                let seeded = (action[1] as! [Int64]).map { id in OrderedItemListEntry(id: RecentMediaItemId(savedMediaId(id)).rawValue, contents: CodableEntry(RecentMediaItem(savedFile(["id": id])))!) }
                trace.append(try transaction { transaction -> [Any] in
                    transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.LocalRecentEmoji, items: seeded)
                    let before = transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.LocalRecentEmoji).count
                    _internal_clearRecentlyUsedEmoji(transaction: transaction)
                    return [before, transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.LocalRecentEmoji).count]
                })
            case "seen":
                let ids = (action[1] as! [Int64]).map { ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: $0) }
                _ = try transaction { addSynchronizeMarkFeaturedStickerPacksAsSeenOperation(transaction: $0, ids: ids) }
            case "toggleGif":
                let reference = try savedReference(action[1] as! [String: Any])
                let result = try host.first(toggleGifSaved(account: account, fileReference: reference, saved: action[2] as! Bool))
                switch result {
                case .generic: trace.append(["generic"])
                case let .limitExceeded(limit, premium): trace.append(["limit", limit, premium] as [Any])
                }
            case "isSaved":
                let id = savedMediaId(savedNumber(action[1]))
                trace.append(try transaction { [getIsGifSaved(transaction: $0, mediaId: id), getIsStickerSaved(transaction: $0, fileId: id)] })
            case "account":
                let premium = action[1] as! Bool
                let limits = action[2] as? [String: Any]
                let peerId = account.peerId
                _ = try transaction { transaction -> Void in
                    let user = TelegramUser(id: peerId, accessHash: .personal(1), firstName: "Me", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: premium ? [.isPremium] : [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                    updatePeersCustom(transaction: transaction, peers: [user], update: { _, updated in updated })
                    if let limits {
                        var data: [String: Any] = [:]
                        for (key, value) in limits { data[key] = (value as! NSNumber).doubleValue }
                        let configuration = AppConfiguration(data: JSON(dictionary: data), hash: 0)
                        transaction.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(configuration))
                    }
                }
            case "log":
                trace.append(try log(action[1] as! String))
            case "items":
                let kind = action[1] as! String
                let collection = try savedCollection(kind)
                trace.append(try transaction { savedItems(kind, $0.getOrderedListItems(collectionId: collection)) })
            case "run":
                let kind = action[1] as! String
                let core = action[2] as! Bool
                if core && coreManager == nil {
                    let peerId = account.peerId
                    _ = try transaction { $0.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: peerId, state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 1), invalidatedChannels: [])) }
                    coreManager = AccountStateManager(accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, syncCoreVariant: .core)
                    coreManager?.reset()
                }
                let disposable = try savedLoop(kind, account: account, manager: core ? coreManager : nil).start()
                let deadline = Date().addingTimeInterval(8)
                while try !log(kind).isEmpty {
                    if Date() > deadline { break }
                    Thread.sleep(forTimeInterval: 0.01)
                }
                disposable.dispose()
                trace.append(try log(kind))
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
