#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private let cacheCategoryNames: [(StorageUsageStats.CategoryKey, String)] = [
    (.photos, "photos"), (.videos, "videos"), (.files, "files"), (.music, "music"),
    (.stickers, "stickers"), (.avatars, "avatars"), (.misc, "misc"), (.stories, "stories")
]

private func cacheInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func cacheCategory(_ name: String) -> StorageUsageStats.CategoryKey {
    cacheCategoryNames.first(where: { $0.1 == name })!.0
}

private func cacheMessageId(_ value: Any) -> MessageId {
    let row = value as! [Any]
    return MessageId(peerId: PeerId(cacheInt(row[0])), namespace: Namespaces.Message.Cloud, id: Int32(cacheInt(row[1])))
}

private func cacheResourceName(_ number: Int64) -> String {
    "telegram-local-file-\(number)"
}

private func cacheResourceId(_ value: Any) -> MediaResourceId {
    if let number = value as? NSNumber {
        return MediaResourceId(cacheResourceName(number.int64Value))
    }
    return MediaResourceId(value as! String)
}

private func cacheRepresentations(_ value: Any?) -> [TelegramMediaImageRepresentation] {
    (value as? [NSNumber] ?? []).map { number in
        TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 32, height: 24), resource: LocalFileMediaResource(fileId: number.int64Value), progressiveSizes: [], immediateThumbnailData: nil)
    }
}

private func cacheImage(_ spec: [String: Any]) -> TelegramMediaImage {
    TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: cacheInt(spec["image"])), representations: cacheRepresentations(spec["resources"]), immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func cacheFile(_ spec: [String: Any]) -> TelegramMediaFile {
    let size = PixelDimensions(width: 32, height: 24)
    let attributes: [TelegramMediaFileAttribute]
    switch spec["kind"] as? String ?? "plain" {
    case "video":
        attributes = [.Video(duration: 2, size: size, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)]
    case "instant":
        attributes = [.Video(duration: 2, size: size, flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)]
    case "animation":
        attributes = [.Video(duration: 2, size: size, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil), .Animated]
    case "music":
        attributes = [.Audio(isVoice: false, duration: 2, title: nil, performer: nil, waveform: nil)]
    case "voice":
        attributes = [.Audio(isVoice: true, duration: 2, title: nil, performer: nil, waveform: nil)]
    case "sticker":
        attributes = [.Sticker(displayText: "s", packReference: nil, maskData: nil)]
    case "emoji":
        attributes = [.CustomEmoji(isPremium: false, isSingleColor: false, alt: "e", packReference: nil)]
    default:
        attributes = []
    }
    let identifier = cacheInt(spec["file"])
    let alternatives = (spec["alternatives"] as? [NSNumber] ?? []).map { number in
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: number.int64Value), partialReference: nil, resource: LocalFileMediaResource(fileId: number.int64Value), previewRepresentations: cacheRepresentations([NSNumber(value: number.int64Value + 1)]), videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: attributes, alternativeRepresentations: [])
    }
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: identifier), partialReference: nil, resource: LocalFileMediaResource(fileId: identifier), previewRepresentations: cacheRepresentations(spec["previews"]), videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: nil, attributes: attributes, alternativeRepresentations: alternatives)
}

private func cacheMedia(_ spec: [String: Any]) -> Media {
    if spec["contact"] != nil {
        return TelegramMediaContact(firstName: "A", lastName: "B", phoneNumber: "1", peerId: nil, vCardData: nil)
    }
    if let identifier = spec["webpage"] as? NSNumber {
        let content = TelegramMediaWebpageLoadedContent(url: "https://site.test", displayUrl: "site.test", hash: 1, type: nil, websiteName: nil, title: "t", text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: false, imageIsVideoCover: false, image: (spec["photo"] as? [String: Any]).map(cacheImage), file: (spec["document"] as? [String: Any]).map(cacheFile), story: nil, attributes: [], instantPage: nil)
        return TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: identifier.int64Value), content: (spec["pending"] as? Bool ?? false) ? .Pending(0, nil) : .Loaded(content))
    }
    if let identifier = spec["game"] as? NSNumber {
        return TelegramMediaGame(gameId: identifier.int64Value, accessHash: 1, name: "g", title: "t", description: "d", image: (spec["photo"] as? [String: Any]).map(cacheImage), file: (spec["document"] as? [String: Any]).map(cacheFile))
    }
    if spec["image"] != nil {
        return cacheImage(spec)
    }
    return cacheFile(spec)
}

private func cacheExpiring(_ expiring: Bool) -> [MessageAttribute] {
    expiring ? [AutoclearTimeoutMessageAttribute(timeout: 8, countdownBeginTime: nil)] : []
}

private func cacheLooseMessage(_ row: [Any]) -> Message {
    let id = cacheMessageId(row)
    return Message(stableId: UInt32(id.id), stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 7200 + id.id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "cached \(id.id)", attributes: cacheExpiring(row[2] as! Bool), media: [], peers: .init(), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
}

private func cacheSorted<Value>(_ values: [MessageId: Value]) -> [(MessageId, Value)] {
    values.sorted(by: { ($0.key.peerId.toInt64(), $0.key.id) < ($1.key.peerId.toInt64(), $1.key.id) }).map { ($0.key, $0.value) }
}

private func cacheCategories(_ stats: StorageUsageStats) -> [String: Any] {
    var result: [String: Any] = [:]
    for (key, data) in stats.categories {
        result[cacheCategoryNames.first(where: { $0.0 == key })!.1] = [
            "size": data.size,
            "messages": cacheSorted(data.messages).map { [$0.0.peerId.toInt64(), $0.0.id, $0.1] as [Any] }
        ] as [String: Any]
    }
    return result
}

private func cacheBoxStats(_ stats: StorageBox.Stats) -> [String: Any] {
    var result: [String: Any] = [:]
    for (contentType, value) in stats.contentTypes where value.size != 0 {
        result["\(contentType)"] = [
            "size": value.size,
            "messages": cacheSorted(value.messages).map { [$0.0.peerId.toInt64(), $0.0.id, $0.1] as [Any] }
        ] as [String: Any]
    }
    return result
}

private func cacheRounded(_ value: Float) -> Int {
    Int((value * 1000).rounded())
}

func observeLinkedResourcesCacheUsage(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observations: [Any] = []
    try host.withAccount { account, _ in
        let engine = TelegramEngine(account: account)
        let box = account.postbox.mediaBox
        let extra = account.basePath + "/extra"
        let logs = account.basePath + "/logs"
        let container = account.basePath + "/container"
        let documents = NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true)[0]
        let caches = NSSearchPathForDirectoriesInDomains(.cachesDirectory, .userDomainMask, true)[0]

        func root(_ name: String) -> String {
            switch name {
            case "media": return box.basePath
            case "extra": return extra
            case "logs": return logs
            case "container": return container
            case "documents":
                precondition(documents.hasPrefix(ProcessInfo.processInfo.environment["TELEGRAM_CORE_TEST_HOME"]!))
                return documents
            default: fatalError()
            }
        }

        func normalized(_ path: String) -> String {
            let url = URL(fileURLWithPath: path)
            let resolved = url.deletingLastPathComponent().resolvingSymlinksInPath().path + "/" + url.lastPathComponent
            for name in ["media", "extra", "logs"] {
                let prefix = URL(fileURLWithPath: root(name)).resolvingSymlinksInPath().path + "/"
                if resolved.hasPrefix(prefix) {
                    return "\(name):" + resolved.dropFirst(prefix.count)
                }
            }
            let folder = URL(fileURLWithPath: account.basePath).resolvingSymlinksInPath().path
            if resolved == folder {
                return "<account>"
            }
            if resolved.hasPrefix(folder + "/") {
                return "<account>/" + resolved.dropFirst(folder.count + 1)
            }
            return path
        }

        func unlistedTempSize(_ stats: CacheUsageStats) throws -> Int64 {
            var listed: Int64 = 0
            for path in stats.tempPaths {
                let values = try URL(fileURLWithPath: path).resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileAllocatedSizeKey])
                if values.isDirectory != true && values.isSymbolicLink != true {
                    listed += Int64(values.fileAllocatedSize ?? 0)
                }
            }
            return stats.tempSize - listed
        }

        func messages(_ value: Any?) throws -> [EngineMessage] {
            let ids = (value as? [Any] ?? []).map(cacheMessageId)
            return try host.first(account.postbox.transaction { transaction in
                ids.map { EngineMessage(transaction.getMessage($0)!) }
            })
        }

        func collected(_ signal: Signal<Float, NoError>) throws -> [Int] {
            let values = Atomic<[Int]>(value: [])
            _ = try host.terminal(signal |> afterNext { value in
                _ = values.modify { $0 + [cacheRounded(value)] }
            })
            return values.with { $0 }
        }

        func indexedEntries() throws -> [StorageBox.Entry] {
            let ids = try host.first(box.storageBox.enumerateItems(startingWith: nil, limit: 100000) |> map { $0.ids })
            return try host.first(box.storageBox.get(ids: ids))
        }

        func indexState() throws -> [Any] {
            try indexedEntries().map { entry -> (String, [[Int64]]) in
                let name = String(data: entry.id, encoding: .utf8) ?? "bytes:\(entry.id.map { String($0) }.joined(separator: ","))"
                let references = entry.references.map { [$0.peerId, Int64($0.messageId)] }.sorted { ($0[0], $0[1]) < ($1[0], $1[1]) }
                return (name, references)
            }.sorted(by: { $0.0 < $1.0 }).map { [$0.0, $0.1] as [Any] }
        }

        for step in input["steps"] as! [[String: Any]] {
            switch step["op"] as! String {
            case "users":
                try host.seedUsers((step["ids"] as! [NSNumber]).map { $0.int64Value }, in: account)
            case "install":
                let rows = step["messages"] as! [[String: Any]]
                _ = try host.first(account.postbox.transaction { transaction in
                    let stored = rows.map { row -> StoreMessage in
                        let id = cacheMessageId([row["peer"]!, row["id"]!])
                        return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 7200 + id.id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: "stored \(id.id)", attributes: cacheExpiring(row["expiring"] as? Bool ?? false), media: (row["media"] as? [[String: Any]] ?? []).map(cacheMedia))
                    }
                    _ = transaction.addMessages(stored, location: .Random)
                    for number in step["visible"] as? [NSNumber] ?? [] {
                        transaction.updatePeerChatListInclusion(PeerId(number.int64Value), inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
                    }
                    for number in step["hidden"] as? [NSNumber] ?? [] {
                        transaction.updatePeerChatListInclusion(PeerId(number.int64Value), inclusion: .notIncluded)
                    }
                })
            case "index":
                let target = (step["cache"] as? Bool ?? false) ? box.cacheStorageBox : box.storageBox
                target.batchAdd(items: (step["items"] as! [[Any]]).map { row in
                    let identifier: Data
                    if let bytes = row[0] as? [NSNumber] {
                        identifier = Data(bytes.map { $0.uint8Value })
                    } else {
                        identifier = Data(cacheResourceId(row[0]).stringRepresentation.utf8)
                    }
                    return (reference: StorageBox.Reference(peerId: cacheInt(row[1]), messageNamespace: 0, messageId: Int32(cacheInt(row[2]))), id: identifier, contentType: UInt8(cacheInt(row[3])), size: cacheInt(row[4]))
                })
            case "write":
                for row in step["resources"] as! [[Any]] {
                    let paths = box.storePathsForId(cacheResourceId(row[0]))
                    try Data(repeating: 7, count: Int(cacheInt(row[1]))).write(to: URL(fileURLWithPath: (step["partial"] as? Bool ?? false) ? paths.partial : paths.complete))
                }
            case "files":
                for row in step["files"] as! [[Any]] {
                    let path = URL(fileURLWithPath: root(row[0] as! String) + "/" + (row[1] as! String))
                    try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data(repeating: 7, count: Int(cacheInt(row[2]))).write(to: path)
                }
            case "link":
                try FileManager.default.createSymbolicLink(atPath: root(step["root"] as! String) + "/" + (step["name"] as! String), withDestinationPath: root(step["root"] as! String) + "/" + (step["target"] as! String))
            case "present":
                observations.append((step["resources"] as! [Any]).filter { value in
                    let paths = box.storePathsForId(cacheResourceId(value))
                    return FileManager.default.fileExists(atPath: paths.complete) || FileManager.default.fileExists(atPath: paths.partial)
                })
            case "listing":
                observations.append((step["files"] as! [[String]]).filter { row in
                    FileManager.default.fileExists(atPath: root(row[0]) + "/" + row[1])
                }.map { $0[1] })
            case "indexState":
                observations.append(try indexState())
            case "stats":
                let stats = try host.first(box.storageBox.getAllStats())
                observations.append([
                    "total": cacheBoxStats(stats.total),
                    "peers": stats.peers.filter { !cacheBoxStats($0.value).isEmpty }.sorted(by: { $0.key < $1.key }).map { [$0.key.toInt64(), cacheBoxStats($0.value)] as [Any] }
                ] as [String: Any])
            case "totals":
                observations.append([
                    try host.first(engine.resources.storageTotalSize()),
                    try host.first(engine.resources.cacheStorageTotalSize())
                ])
            case "usageStats":
                let stats = try host.first(engine.resources.collectStorageUsageStats())
                observations.append([
                    "total": cacheCategories(stats.totalStats),
                    "peers": stats.peers.sorted(by: { $0.key < $1.key }).map { [$0.key.toInt64(), $0.value.peer.id.toInt64(), cacheCategories($0.value.stats)] as [Any] },
                    "space": [stats.deviceAvailableSpace > 0, stats.deviceFreeSpace > 0, stats.deviceFreeSpace <= stats.deviceAvailableSpace]
                ] as [String: Any])
            case "render":
                var categories: [StorageUsageStats.CategoryKey: StorageUsageStats.CategoryData] = [:]
                for (name, rows) in step["stats"] as! [String: [[Any]]] {
                    var sizes: [EngineMessage.Id: Int64] = [:]
                    for row in rows {
                        sizes[cacheMessageId(row)] = cacheInt(row[2])
                    }
                    categories[cacheCategory(name)] = .init(size: sizes.values.reduce(0, +), messages: sizes)
                }
                var existing: [EngineMessage.Id: EngineMessage] = [:]
                for row in step["existing"] as! [[Any]] {
                    existing[cacheMessageId(row)] = EngineMessage(cacheLooseMessage(row))
                }
                let rendered = try host.first(engine.resources.renderStorageUsageStatsMessages(stats: StorageUsageStats(categories: categories), categories: (step["categories"] as! [String]).map(cacheCategory), existingMessages: existing))
                observations.append(cacheSorted(rendered).map { [$0.0.peerId.toInt64(), $0.0.id, $0.1.text] as [Any] })
            case "clear":
                observations.append(try collected(engine.resources.clearStorage(peerId: (step["peer"] as? NSNumber).map { PeerId($0.int64Value) }, categories: (step["categories"] as! [String]).map(cacheCategory), includeMessages: try messages(step["include"]), excludeMessages: try messages(step["exclude"]))))
            case "clearPeers":
                observations.append(try collected(engine.resources.clearStorage(peerIds: Set((step["peers"] as! [NSNumber]).map { PeerId($0.int64Value) }), includeMessages: try messages(step["include"]), excludeMessages: try messages(step["exclude"]))))
            case "clearMessages":
                observations.append(try host.terminal(engine.resources.clearStorage(messages: try messages(step["messages"]))))
            case "clearResources":
                observations.append(try collected(engine.resources.clearCachedMediaResources(mediaResourceIds: Set((step["resources"] as! [Any]).map { EngineMediaResource.Id(cacheResourceId($0).stringRepresentation) }))))
            case "reindex":
                observations.append(try host.terminal(engine.resources.reindexCacheInBackground(lowImpact: step["lowImpact"] as! Bool)))
            case "reindexCancel":
                let disposable = engine.resources.reindexCacheInBackground(lowImpact: true).start()
                let deadline = Date(timeIntervalSinceNow: 5)
                while try indexedEntries().isEmpty && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.002)
                }
                disposable.dispose()
                Thread.sleep(forTimeInterval: 1.0)
            case "collect":
                let output = try host.first(engine.resources.collectCacheUsageStats(additionalCachePaths: (step["additional"] as? Bool ?? false) ? [extra, account.basePath + "/absent"] : [], logFilesPath: (step["logs"] as? Bool ?? false) ? logs : nil))
                guard case let .result(stats) = output else {
                    observations.append("progress")
                    break
                }
                var database: Int64 = 0
                for url in try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: account.basePath + "/postbox/db"), includingPropertiesForKeys: [.fileSizeKey], options: []) {
                    database += Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
                }
                var media: [(Int64, Int32, Int64, Int64)] = []
                for (peerId, categories) in stats.media {
                    for (category, items) in categories {
                        for (mediaId, size) in items {
                            media.append((peerId.toInt64(), category.rawValue, mediaId.id, size))
                        }
                    }
                }
                media.sort { ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2) }
                observations.append([
                    "media": media.map { [$0.0, $0.1, $0.2, $0.3] as [Any] },
                    "resources": stats.mediaResourceIds.sorted(by: { $0.key.id < $1.key.id }).map { [$0.key.id, $0.value.map { $0.stringRepresentation }.sorted()] as [Any] },
                    "peers": stats.peers.keys.map { $0.toInt64() }.sorted(),
                    "otherSize": stats.otherSize,
                    "otherPaths": stats.otherPaths.map { $0.hasPrefix("/") ? normalized($0) : $0 }.sorted(),
                    "cacheSize": stats.cacheSize,
                    "tempPaths": stats.tempPaths.filter { !$0.contains("/contract-logs-") }.map(normalized).sorted(),
                    "tempSize": stats.tempSize,
                    "tempSizeBesidesListed": try unlistedTempSize(stats),
                    "immutableBesidesDatabase": stats.immutableSize - database
                ] as [String: Any])
            case "report":
                let report = collectRawStorageUsageReport(containerPath: container + "/" + (step["path"] as! String))
                observations.append(report.components(separatedBy: "\n").map { line -> String in
                    var line = line.replacingOccurrences(of: documents, with: "<documents>").replacingOccurrences(of: caches, with: "<caches>").replacingOccurrences(of: container, with: "<container>")
                    if line.hasPrefix("System Cache (<caches>): "), Int64(line.dropFirst("System Cache (<caches>): ".count)) != nil {
                        line = "System Cache (<caches>): *"
                    }
                    return line
                })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return observations
}
#endif
