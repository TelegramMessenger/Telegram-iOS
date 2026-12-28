#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func optional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    let namespace = fields[0] as! String == "channel" ? Namespaces.Peer.CloudChannel : Namespaces.Peer.CloudUser
    return PeerId(namespace: namespace, id: ._internalFromInt64Value(fields[1] as! Int64))
}

private func peer(_ value: Any, host: OfflineAccountCase) -> Peer {
    let id = peerId(value)
    if id.namespace == Namespaces.Peer.CloudUser {
        return host.fixtureUser(id.id._internalGetInt64Value())
    }
    return TelegramChannel(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 2000), title: "Channel", username: nil, photo: [],
        creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
        sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func localResource(_ fields: [String: Any], account: Account) -> LocalFileMediaResource {
    let resource = LocalFileMediaResource(fileId: fields["id"] as! Int64)
    if let bytes = fields["bytes"] as? [UInt8] {
        account.postbox.mediaBox.storeResourceData(resource.id, data: Data(bytes), synchronous: true)
    }
    return resource
}

private func videoFile(_ fields: [String: Any], resource: TelegramMediaResource) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: fields["id"] as! Int64), partialReference: nil, resource: resource,
        previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil,
        attributes: [.Video(duration: fields["duration"] as! Double, size: PixelDimensions(width: 4, height: 6), flags: .supportsStreaming, preloadSize: nil, coverTime: fields["cover"] as? Double, videoCodec: nil)],
        alternativeRepresentations: [])
}

private func media(_ value: Any, account: Account) -> Media {
    let fields = value as! [String: Any]
    switch fields["kind"] as! String {
    case "screenshot": return TelegramMediaAction(action: .historyScreenshot)
    case "geo": return TelegramMediaMap(latitude: 1.0, longitude: 2.0, heading: nil, accuracyRadius: nil, venue: nil)
    case "image":
        let resource = localResource(fields, account: account)
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: fields["id"] as! Int64),
            representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 480), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)],
            immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    case "video": return videoFile(fields, resource: localResource(fields, account: account))
    default:
        let id = fields["id"] as! Int64
        return videoFile(fields, resource: CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 1, size: 10, fileReference: Data(fields["reference"] as! [UInt8]), fileName: nil))
    }
}

private func entities(_ value: Any?) -> [MessageTextEntity] {
    (value as? [[Any]] ?? []).map { fields in
        MessageTextEntity(range: (fields[0] as! Int) ..< (fields[1] as! Int), type: .TextMention(peerId: peerId(fields[2])))
    }
}

private func pendingItem(_ fields: [String: Any], account: Account) -> Stories.PendingItem {
    let target: Stories.PendingTarget
    if let bot = fields["bot"] {
        target = .botPreview(id: peerId(bot), language: nil)
    } else {
        target = .myStories
    }
    return Stories.PendingItem(target: target, stableId: fields["stableId"] as! Int32, timestamp: 100, media: media(fields["media"]!, account: account),
        mediaAreas: [], text: fields["text"] as? String ?? "", entities: entities(fields["entities"]), embeddedStickers: [], pin: false,
        privacy: EngineStoryPrivacy(base: .everyone, additionallyIncludePeers: []), isForwardingDisabled: false, period: 86400,
        randomId: Int64(fields["stableId"] as! Int32), forwardInfo: nil, folders: [], music: nil, uploadInfo: nil)
}

private func result(_ value: PendingStoryUploadResult) -> [Any] {
    switch value {
    case let .progress(progress, phase): return ["progress", Int((progress * 100.0).rounded()), phase == .uploading ? "uploading" : "processing"]
    case let .completed(id): return ["completed", optional(id)]
    }
}

private func editResult(_ value: StoryUploadResult) -> [Any] {
    switch value {
    case let .progress(progress): return ["progress", Int((progress * 100.0).rounded())]
    case let .completed(id): return ["completed", optional(id)]
    }
}

private func spin(_ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(20.0)
    while !condition() && Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
}

private func collect<T>(_ signal: Signal<T, NoError>, until count: Int?, _ encode: @escaping (T) -> [Any]) -> [Any] {
    let values = Atomic<[[Any]]>(value: [])
    let finished = Atomic<Bool>(value: false)
    let disposable = signal.start(next: { value in
        let encoded = encode(value)
        _ = values.modify { $0 + [encoded] }
    }, completed: {
        _ = finished.swap(true)
    })
    defer { disposable.dispose() }
    if let count {
        spin { values.with { $0.count } >= count }
    } else {
        spin { finished.with { $0 } }
    }
    return [values.with { $0 }, finished.with { $0 }] as [Any]
}

func observeLinkedStoryMoreUploads(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, network in
        var manager: PendingStoryManager?
        var disposables: [Disposable] = []
        var observed: [String: Disposable] = [:]
        let progress = Atomic<[String: [Int]]>(value: [:])
        let statuses = Atomic<[[[Any]]]>(value: [])
        defer {
            for disposable in disposables { disposable.dispose() }
            for disposable in observed.values { disposable.dispose() }
        }
        func local() throws -> [Stories.PendingItem]? {
            try host.first(account.postbox.transaction { $0.getLocalStoryState()?.get(Stories.LocalState.self)?.items })
        }
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "peers":
                let peers = (action[1] as! [Any]).map { peer($0, host: host) }
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                })
            case "route":
                let reply = Data(action[2] as! [UInt8])
                network.route(action[1] as! String, { _ in .value(reply) })
            case "enqueue":
                network.enqueue(action[1] as! String, (action[2] as! [Any]).map { value in
                    if let error = value as? String { return .error(error) }
                    return .value(Data(value as! [UInt8]))
                })
            case "payloads":
                trace.append(network.payloads(action[1] as! String).map { Array($0) })
            case "items":
                let items = (action[1] as! [[String: Any]]).map { pendingItem($0, account: account) }
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setLocalStoryState(state: CodableEntry(Stories.LocalState(items: items)))
                })
            case "local":
                trace.append(optional(try local().map { $0.map { $0.stableId } }))
            case "manager":
                let created = PendingStoryManager(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, stateManager: account.stateManager, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, auxiliaryMethods: account.auxiliaryMethods)
                manager = created
                disposables.append(created.pendingStoryUploadStatuses.start(next: { values in
                    let encoded: [[Any]] = values.sorted { $0.key < $1.key }.map { [$0.key, Int(($0.value.progress * 100.0).rounded()), $0.value.phase == .uploading ? "uploading" : "processing"] }
                    _ = statuses.modify { current in
                        if let last = current.last, (last as NSArray).isEqual(encoded as NSArray) { return current }
                        return current + [encoded]
                    }
                }))
            case "observe":
                let name = action[1] as! String
                observed[name] = manager!.storyUploadProgress(stableId: action[2] as! Int32).start(next: { value in
                    _ = progress.modify { current in
                        var current = current
                        current[name, default: []].append(Int((value * 100.0).rounded()))
                        return current
                    }
                })
                spin { progress.with { $0[name] != nil } }
            case "unobserve": observed.removeValue(forKey: action[1] as! String)!.dispose()
            case "progress":
                let count = action[2] as! Int
                let name = action[1] as! String
                spin { progress.with { ($0[name]?.count ?? 0) >= count } }
                trace.append(progress.with { $0[name] ?? [] })
            case "statuses":
                let history = action[1] as! [Any]
                spin { statuses.with { $0 as NSArray }.isEqual(history as NSArray) }
                trace.append(statuses.with { $0 })
            case "releaseManager":
                for disposable in disposables { disposable.dispose() }
                disposables = []
                manager = nil
                _ = try host.first(account.postbox.transaction { _ in true } |> deliverOnMainQueue)
            case "uploadImpl":
                let fields = action[1] as! [String: Any]
                let signal = _internal_uploadStoryImpl(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, stateManager: account.stateManager, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, auxiliaryMethods: account.auxiliaryMethods, toPeerId: peerId(fields["to"]!), stableId: fields["stableId"] as! Int32, media: media(fields["media"]!, account: account), mediaAreas: [], text: fields["text"] as? String ?? "", entities: entities(fields["entities"]), embeddedStickers: [], pin: false, privacy: EngineStoryPrivacy(base: .everyone, additionallyIncludePeers: []), isForwardingDisabled: false, period: 86400, folders: [], music: nil, randomId: 5, forwardInfo: nil)
                trace.append(collect(signal, until: fields["until"] as? Int, result))
            case "botImpl":
                let fields = action[1] as! [String: Any]
                let signal = _internal_uploadBotPreviewImpl(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, stateManager: account.stateManager, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, auxiliaryMethods: account.auxiliaryMethods, toPeerId: peerId(fields["to"]!), language: nil, stableId: fields["stableId"] as! Int32, media: media(fields["media"]!, account: account), mediaAreas: [], text: "", entities: [], embeddedStickers: [], randomId: 5)
                trace.append(collect(signal, until: fields["until"] as? Int, result))
            case "edit":
                let fields = action[1] as! [String: Any]
                var input: EngineStoryInputMedia?
                if let value = fields["media"] as? [String: Any] {
                    switch value["kind"] as! String {
                    case "image": input = .image(dimensions: PixelDimensions(width: 640, height: 480), data: Data(value["bytes"] as! [UInt8]), stickers: [])
                    case "video": input = .video(dimensions: PixelDimensions(width: 4, height: 6), duration: value["duration"] as! Double, resource: localResource(value, account: account), firstFrameFile: nil, stickers: [], coverTime: value["cover"] as? Double)
                    default: input = .existing(media: media(value, account: account))
                    }
                }
                let signal = _internal_editStory(account: account, peerId: peerId(fields["peer"]!), id: fields["id"] as! Int32, media: input, mediaAreas: nil, text: fields["text"] as? String, entities: fields["entities"].map { entities($0) }, privacy: nil)
                trace.append(collect(signal, until: nil, editResult))
            case "video":
                let fields = action[1] as! [String: Any]
                TempBox.initializeShared(basePath: account.basePath, processType: "linked-story-more-uploads", launchSpecificId: 1)
                let frame = TempBox.shared.tempFile(fileName: "frame.jpg")
                try Data(fields["frame"] as! [UInt8]).write(to: URL(fileURLWithPath: frame.path))
                let resource = localResource(fields, account: account)
                let queue = account.postbox.mediaBox.dataQueue
                let gate = DispatchSemaphore(value: 0)
                queue.async { gate.wait() }
                let signal = TelegramEngine(account: account).messages.uploadStory(target: .myStories, media: .video(dimensions: PixelDimensions(width: 4, height: 6), duration: fields["duration"] as! Double, resource: resource, firstFrameFile: frame, stickers: [], coverTime: fields["cover"] as? Double), mediaAreas: [], text: "", entities: [], pin: false, privacy: EngineStoryPrivacy(base: .everyone, additionallyIncludePeers: []), isForwardingDisabled: false, period: 86400, randomId: 9, forwardInfo: nil, folders: [], music: nil)
                gate.signal()
                let stableId = try host.first(signal)
                queue.sync {}
                let item = try local()!.first { $0.stableId == stableId }!
                let file = item.media as! TelegramMediaFile
                var preview: [Any] = []
                for representation in file.previewRepresentations {
                    let data = try host.first(account.postbox.mediaBox.resourceData(representation.resource) |> filter { $0.complete })
                    preview.append([representation.dimensions.width, representation.dimensions.height, Array(try Data(contentsOf: URL(fileURLWithPath: data.path)))] as [Any])
                }
                var video: [Any] = []
                for attribute in file.attributes {
                    if case let .Video(duration, size, flags, _, coverTime, _, _) = attribute {
                        video = [duration, size.width, size.height, flags.rawValue, optional(coverTime)]
                    }
                }
                trace.append([file.mimeType, optional(file.size), video, preview, FileManager.default.fileExists(atPath: frame.path)] as [Any])
                TelegramEngine(account: account).messages.cancelStoryUpload(stableId: stableId)
                spin { (try? local())??.isEmpty == true }
                trace.append(optional(try local().map { $0.count }))
            case "cancel":
                TelegramEngine(account: account).messages.cancelStoryUpload(stableId: action[1] as! Int32)
                _ = try host.first(account.postbox.transaction { _ in true })
            case "botData":
                let id = peerId(action[1])
                let kind = action[2] as! String
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [id], update: { _, _ in
                        if kind == "bare" { return CachedUserData() }
                        return CachedChannelData()
                    })
                })
            case "preview":
                let id = peerId(action[1])
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    let data = transaction.getPeerCachedData(peerId: id)
                    if let data = data as? CachedUserData {
                        return ["user", optional(data.botPreview.map { $0.items.count })] as [Any]
                    }
                    return data == nil ? "none" : "other"
                }))
            case "delete", "deleteLanguage":
                let messages = TelegramEngine(account: account).messages
                let signal: Signal<Never, NoError>
                if action[0] as! String == "delete" {
                    signal = messages.deleteBotPreviews(peerId: peerId(action[1]), language: nil, media: [])
                } else {
                    signal = messages.deleteBotPreviewsLanguage(peerId: peerId(action[1]), language: "es", media: [])
                }
                trace.append(try host.terminal(signal))
            case "cached":
                let id = action[1] as! Int64
                let resource = CloudPhotoSizeMediaResource(datacenterId: 0, photoId: id, accessHash: 0, sizeSpec: "x", size: nil, fileReference: nil)
                let data = try host.first(account.postbox.mediaBox.resourceData(CloudPhotoSizeMediaResource(datacenterId: action[2] as! Int32, photoId: id, accessHash: resource.accessHash, sizeSpec: "x", size: nil, fileReference: nil)) |> filter { $0.complete })
                trace.append(Array(try Data(contentsOf: URL(fileURLWithPath: data.path))))
            default: throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
