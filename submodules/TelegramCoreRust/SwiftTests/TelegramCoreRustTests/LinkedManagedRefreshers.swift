#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func refresherNumber(_ value: Any) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func refresherOutcome(_ outcome: RefreshOutcome) -> Any {
    switch outcome {
    case .answered: return "answered"
    case .refused: return "refused"
    case .failed: return "failed"
    }
}

private func refresherSet(_ name: String) -> RefreshStickerSet {
    switch name {
    case "animatedEmoji": return .animatedEmoji
    case "animations": return .animatedEmojiAnimations
    case "effects": return .genericEmojiEffects
    case "status": return .iconStatusEmoji
    case "channelStatus": return .iconChannelStatusEmoji
    default: return .iconTopicEmoji
    }
}

private func refresherPreset(_ preset: AutodownloadPresetSettings) -> Any {
    return [preset.disabled, preset.photoSizeMax, preset.videoSizeMax, preset.fileSizeMax, preset.preloadLargeVideo, preset.lessDataForPhoneCalls, preset.videoUploadMaxbitrate] as [Any]
}

private func refresherPack(_ transaction: Transaction, _ key: [Any]) -> Any {
    let cacheKey: ValueBoxKey
    if key[0] as! String == "name" {
        cacheKey = CachedStickerPack.cacheKey(shortName: key[1] as! String)
    } else {
        cacheKey = CachedStickerPack.cacheKey(ItemCollectionId(namespace: Int32(refresherNumber(key[1])), id: refresherNumber(key[2])))
    }
    guard let cached = transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStickerPacks, key: cacheKey))?.get(CachedStickerPack.self), let info = cached.info else {
        return NSNull()
    }
    let items = cached.items.map { item -> Any in
        return [item.index.index, item.file.fileId.id, item.indexKeys.map { String(data: $0.makeData(), encoding: .utf8)! }] as [Any]
    }
    return ["hash": cached.hash, "id": [info.id.namespace, info.id.id] as [Any], "title": info.title, "items": items] as [String: Any]
}

private func refresherFile(_ id: Int64) -> TelegramMediaFile {
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [], alternativeRepresentations: [])
}

private func refresherReplies(_ input: [String: Any], _ engine: ScriptedEngine) {
    for (method, values) in input["replies"] as? [String: [Any]] ?? [:] {
        engine.enqueue(method, values.map { value -> ScriptedEngine.Reply in
            if let error = value as? String {
                return .error(error)
            }
            if let failure = value as? [String: Any] {
                return .rpcError(Int32(refresherNumber(failure["code"]!)), failure["error"] as! String)
            }
            return .value(Data((value as! [NSNumber]).map { $0.uint8Value }))
        })
    }
}

func observeLinkedManagedRefreshers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("refreshers-\(UUID().uuidString)")
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer {
            host.drainManager(manager)
            try? FileManager.default.removeItem(at: directory)
        }
        refresherReplies(input, engine)
        let seed = input["seed"] as? [String: Any] ?? [:]
        _ = try host.first(account.postbox.transaction { transaction -> Void in
            if let installed = seed["installed"] as? [Any] {
                let id = ItemCollectionId(namespace: Int32(refresherNumber(installed[0])), id: refresherNumber(installed[1]))
                let info = StickerPackCollectionInfo(id: id, flags: [], accessHash: 1, title: "Installed", shortName: "installed", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 1, count: 1)
                transaction.replaceItemCollectionInfos(namespace: id.namespace, itemCollectionInfos: [(id, info)])
                transaction.replaceItemCollectionItems(collectionId: id, items: (installed[2] as! [Any]).enumerated().map { index, fileId -> StickerPackItem in
                    return StickerPackItem(index: ItemCollectionItemIndex(index: Int32(index), id: refresherNumber(fileId)), file: refresherFile(refresherNumber(fileId)), indexKeys: [])
                })
            }
            if let cached = seed["cached"] as? [Any] {
                let collection = refresherSet(cached[0] as! String).cacheCollectionId
                let info = StickerPackCollectionInfo(id: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 1), flags: [], accessHash: 1, title: "Seeded", shortName: "seeded", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: Int32(refresherNumber(cached[1])), count: 0)
                transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStickerPacks, key: CachedStickerPack.cacheKey(collection)), entry: CodableEntry(CachedStickerPack(info: info, items: [], hash: Int32(refresherNumber(cached[2]))))!)
            }
            if let settings = seed["webBrowser"] as? [Any] {
                transaction.setPreferencesEntry(key: PreferencesKeys.webBrowserSettings, value: PreferencesEntry(AccountWebBrowserSettings(openExternalBrowser: settings[0] as! Bool, externalExceptions: [], inAppExceptions: [], hash: refresherNumber(settings[1]))))
            }
        })

        func stored() throws -> [String: Any] {
            var values = try host.first(account.postbox.transaction { transaction -> [String: Any] in
                var values: [String: Any] = [:]
                if let info = transaction.getPreferencesEntry(key: PreferencesKeys.emojiGameInfo())?.get(EmojiGameInfo.self) {
                    switch info {
                    case let .available(info):
                        values["emojiGame"] = [info.gameHash, info.previousStake, info.currentStreak, info.parameters, info.playsLeft.map { $0 as Any } ?? NSNull()] as [Any]
                    case .unavailable:
                        values["emojiGame"] = "unavailable"
                    }
                } else {
                    values["emojiGame"] = NSNull()
                }
                values["currentEmojiGameAvailable"] = currentEmojiGameInfo(transaction: transaction) != .unavailable
                if let settings = transaction.getPreferencesEntry(key: PreferencesKeys.webBrowserSettings)?.get(AccountWebBrowserSettings.self) {
                    let exceptions: ([AccountWebBrowserException]) -> [Any] = { list in
                        return list.map { [$0.domain, $0.url, $0.title, $0.favicon.map { $0 as Any } ?? NSNull()] as [Any] }
                    }
                    values["webBrowser"] = [settings.openExternalBrowser, exceptions(settings.externalExceptions), exceptions(settings.inAppExceptions), settings.hash] as [Any]
                } else {
                    values["webBrowser"] = NSNull()
                }
                values["packs"] = (input["packs"] as? [[Any]] ?? []).map { refresherPack(transaction, $0) }
                if let installed = seed["installed"] as? [Any] {
                    values["installedItems"] = transaction.getItemCollectionItems(collectionId: ItemCollectionId(namespace: Int32(refresherNumber(installed[0])), id: refresherNumber(installed[1]))).compactMap { ($0 as? StickerPackItem)?.file.fileId.id }
                }
                return values
            })
            values["autodownload"] = try host.first(manager.transaction { transaction -> Any in
                guard let settings = transaction.getSharedData(SharedDataKeys.autodownloadSettings)?.get(AutodownloadSettings.self) else {
                    return NSNull()
                }
                return [refresherPreset(settings.lowPreset), refresherPreset(settings.mediumPreset), refresherPreset(settings.highPreset)] as [Any]
            })
            return values
        }
        func snapshot() throws -> Data {
            return try JSONSerialization.data(withJSONObject: try stored(), options: [.sortedKeys])
        }
        func events<T>(_ signal: Signal<T, NoError>) -> [String] {
            let lock = NSLock()
            var values: [String] = []
            let completed = DispatchSemaphore(value: 0)
            let task = signal.start(next: { _ in
                lock.lock()
                values.append("next")
                lock.unlock()
            }, completed: {
                lock.lock()
                values.append("completed")
                lock.unlock()
                completed.signal()
            })
            _ = completed.wait(timeout: .now() + 10.0)
            task.dispose()
            lock.lock()
            defer { lock.unlock() }
            return values
        }

        let before = try snapshot()
        let action = input["action"] as! String
        var disposable: Disposable?
        switch action {
        case "autodownload":
            disposable = managedAutodownloadSettingsUpdates(accountManager: manager, network: account.network).start()
        case "autodownloadOnce":
            result["outcome"] = refresherOutcome(try host.first(synchronizeAutodownloadSettingsOnce(accountManager: manager, network: account.network)))
        case "save":
            let preset: SavedAutodownloadPreset
            switch input["preset"] as! String {
            case "low": preset = .low
            case "high": preset = .high
            default: preset = .medium
            }
            let values = input["settings"] as! [Any]
            let settings = AutodownloadPresetSettings(disabled: values[0] as! Bool, photoSizeMax: refresherNumber(values[1]), videoSizeMax: refresherNumber(values[2]), fileSizeMax: refresherNumber(values[3]), preloadLargeVideo: values[4] as! Bool, lessDataForPhoneCalls: values[5] as! Bool, videoUploadMaxbitrate: Int32(refresherNumber(values[6])))
            result["events"] = events(saveAutodownloadSettings(account: account, preset: preset, settings: settings))
        case "animatedEmoji":
            disposable = managedAnimatedEmojiUpdates(postbox: account.postbox, network: account.network).start()
        case "animations":
            disposable = managedAnimatedEmojiAnimationsUpdates(postbox: account.postbox, network: account.network).start()
        case "effects":
            disposable = managedGenericEmojiEffects(postbox: account.postbox, network: account.network).start()
        case "stickerSets":
            var outcomes: [Any] = []
            for name in input["sets"] as! [String] {
                outcomes.append(refresherOutcome(try host.first(synchronizeStickerSetOnce(postbox: account.postbox, network: account.network, set: refresherSet(name), sendsHash: input["sendsHash"] as! Bool))))
            }
            result["outcomes"] = outcomes
        case "emojiGame":
            disposable = managedEmojiGameUpdates(postbox: account.postbox, network: account.network).start()
        case "emojiGameOnce":
            var outcomes: [Any] = []
            for _ in 0 ..< refresherNumber(input["times"] ?? 1) {
                outcomes.append(refresherOutcome(try host.first(synchronizeEmojiGameInfoOnce(postbox: account.postbox, network: account.network))))
            }
            result["outcomes"] = outcomes
        case "emojiGamePublic":
            result["events"] = events(updateEmojiGameInfoOnce(postbox: account.postbox, network: account.network))
        case "webBrowser":
            disposable = managedWebBrowserSettingsUpdates(postbox: account.postbox, network: account.network).start()
        default:
            break
        }
        if disposable != nil {
            let counts = input["requests"] as! [String: Any]
            let deadline = Date().addingTimeInterval(10.0)
            while Date() < deadline && counts.contains(where: { engine.payloads($0.key).count < Int(refresherNumber($0.value)) }) {
                Thread.sleep(forTimeInterval: 0.01)
            }
            if input["changes"] as? Bool != false {
                let changeDeadline = Date().addingTimeInterval(10.0)
                while Date() < changeDeadline, try snapshot() == before {
                    Thread.sleep(forTimeInterval: 0.01)
                }
            }
            Thread.sleep(forTimeInterval: 0.6)
            host.drainManager(manager)
        }
        disposable?.dispose()
        result["stored"] = try stored()
        var requests: [String: Any] = [:]
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { $0.map { Int($0) } }
        }
        result["requests"] = requests
    }
    return result
}
#endif
