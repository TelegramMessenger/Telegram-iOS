#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias ContentFields = [String: Any]

private func contentRead<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func contentInt(_ value: Any?) throws -> Int64 {
    let number: NSNumber = try contentRead(value)
    return number.int64Value
}

private func contentData(_ value: Any?) throws -> Data {
    let bytes: [NSNumber] = try contentRead(value)
    return Data(bytes.map { $0.uint8Value })
}

private func contentHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func contentWire(_ write: (TelegramApi.Buffer) -> Void) -> String {
    let buffer = TelegramApi.Buffer()
    write(buffer)
    return contentHex(buffer.makeData())
}

private func contentStoreData(_ postbox: Postbox, basePath: String, resource: TelegramMediaResource, data: Data) throws {
    let tmpPath = basePath + "/psc-\(UUID().uuidString)"
    try data.write(to: URL(fileURLWithPath: tmpPath))
    postbox.mediaBox.moveResourceData(resource.id, fromTempPath: tmpPath)
    postbox.mediaBox.dataQueue.sync {}
}

private func contentPackReference(_ value: Any?) throws -> StickerPackReference? {
    guard let value = value, !(value is NSNull) else { return nil }
    if let name = value as? String {
        switch name {
        case "animatedEmoji": return .animatedEmoji
        case "premiumGifts": return .premiumGifts
        default: return .name(name)
        }
    }
    let ids: [NSNumber] = try contentRead(value)
    return .id(id: ids[0].int64Value, accessHash: ids[1].int64Value)
}

private func contentFileAttribute(_ spec: ContentFields) throws -> TelegramMediaFileAttribute {
    let kind: String = try contentRead(spec["kind"])
    switch kind {
    case "animated": return .Animated
    case "name": return .FileName(fileName: try contentRead(spec["name"]))
    case "size": return .ImageSize(size: PixelDimensions(width: Int32(try contentInt(spec["width"])), height: Int32(try contentInt(spec["height"]))))
    case "sticker":
        var mask: StickerMaskCoords?
        if let values = spec["mask"] as? [NSNumber] {
            mask = StickerMaskCoords(n: values[0].int32Value, x: values[1].doubleValue, y: values[2].doubleValue, zoom: values[3].doubleValue)
        }
        return .Sticker(displayText: try contentRead(spec["alt"]), packReference: try contentPackReference(spec["pack"]), maskData: mask)
    case "linkedStickers": return .HasLinkedStickers
    case "video":
        var metadata: TelegramMediaVideoDisplayMetadata?
        if let events = spec["layouts"] as? [[NSNumber]] {
            metadata = TelegramMediaVideoDisplayMetadata(events: events.map { .init(pts: $0[0].int64Value, isInstant: $0[1].boolValue,
                data: .layout(swapped: $0[2].boolValue, pip: $0[3].boolValue)) })
        }
        return .Video(duration: (try contentRead(spec["duration"]) as NSNumber).doubleValue,
            size: PixelDimensions(width: Int32(try contentInt(spec["width"])), height: Int32(try contentInt(spec["height"]))),
            flags: TelegramMediaVideoFlags(rawValue: Int32(try contentInt(spec["flags"]))), preloadSize: (spec["preload"] as? NSNumber)?.int32Value,
            coverTime: (spec["cover"] as? NSNumber)?.doubleValue, videoCodec: spec["codec"] as? String, displayMetadata: metadata)
    case "audio":
        return .Audio(isVoice: try contentRead(spec["voice"]), duration: Int(try contentInt(spec["duration"])), title: spec["title"] as? String,
            performer: spec["performer"] as? String, waveform: try spec["waveform"].map { try contentData($0) })
    case "large": return .hintFileIsLarge
    case "validated": return .hintIsValidated
    case "noPremium": return .NoPremium
    case "customEmoji":
        return .CustomEmoji(isPremium: false, isSingleColor: false, alt: try contentRead(spec["alt"]), packReference: try contentPackReference(spec["pack"]))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func contentResource(_ spec: ContentFields, account: Account) throws -> TelegramMediaResource {
    if let local = spec["local"] {
        return LocalFileMediaResource(fileId: try contentInt(local))
    }
    if let cloud = spec["cloud"] {
        let id = try contentInt(cloud)
        return CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 500, size: 3,
            fileReference: try spec["reference"].map { try contentData($0) }, fileName: nil)
    }
    if let secret = spec["secret"] {
        let id = try contentInt(secret)
        return SecretFileMediaResource(fileId: id, accessHash: id + 500, containerSize: 16, decryptedSize: 3, datacenterId: 2,
            key: SecretFileEncryptionKey(aesKey: Data(repeating: 1, count: 32), aesIv: Data(repeating: 2, count: 32)))
    }
    if let path = spec["path"] {
        let id = try contentInt(path)
        let bytes = try contentData(spec["bytes"])
        let location = account.basePath + "/upload-source-\(id)"
        try bytes.write(to: URL(fileURLWithPath: location))
        let resource = LocalFileReferenceMediaResource(localFilePath: location, randomId: id, isUniquelyReferencedTemporaryFile: false,
            size: (spec["size"] as? NSNumber)?.int64Value)
        try contentStoreData(account.postbox, basePath: account.basePath, resource: resource, data: bytes)
        return resource
    }
    throw CocoaError(.featureUnsupported)
}

private func contentPartial(_ value: Any?) throws -> PartialMediaReference? {
    guard let value = value, !(value is NSNull) else { return nil }
    if let name = value as? String {
        switch name {
        case "savedGif": return .savedGif
        case "savedSticker": return .savedSticker
        case "recentSticker": return .recentSticker
        default: throw CocoaError(.featureUnsupported)
        }
    }
    let fields: ContentFields = try contentRead(value)
    return .stickerPack(stickerPack: try contentRead(try contentPackReference(fields["pack"])))
}

private func contentImage(_ spec: ContentFields, account: Account) throws -> TelegramMediaImage {
    let id = MediaId(namespace: Int32(try contentInt(spec["namespace"])), id: try contentInt(spec["id"]))
    let resource = try contentResource(try contentRead(spec["resource"]), account: account)
    var representations: [TelegramMediaImageRepresentation] = []
    if (spec["empty"] as? Bool) != true {
        representations = [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 10), resource: resource,
            progressiveSizes: [], immediateThumbnailData: nil)]
    }
    var reference: TelegramMediaImageReference?
    if let cloud = spec["cloudReference"] {
        let value = try contentInt(cloud)
        reference = .cloud(imageId: value, accessHash: value + 500, fileReference: (spec["noReference"] as? Bool) == true ? nil : Data([1, 2, 3]))
    }
    return TelegramMediaImage(imageId: id, representations: representations, immediateThumbnailData: nil, reference: reference,
        partialReference: try contentPartial(spec["partial"]), flags: [], video: try (spec["video"] as? ContentFields).map { try contentFile($0, account: account) })
}

private func contentFile(_ spec: ContentFields, account: Account) throws -> TelegramMediaFile {
    let id = MediaId(namespace: Int32(try contentInt(spec["namespace"])), id: try contentInt(spec["id"]))
    let thumbnails = try (spec["thumbnails"] as? [ContentFields] ?? []).map {
        TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 10), resource: try contentResource($0, account: account),
            progressiveSizes: [], immediateThumbnailData: nil)
    }
    return TelegramMediaFile(fileId: id, partialReference: try contentPartial(spec["partial"]),
        resource: try contentResource(try contentRead(spec["resource"]), account: account), previewRepresentations: thumbnails, videoThumbnails: [],
        videoCover: try (spec["videoCover"] as? ContentFields).map { try contentImage($0, account: account) }, immediateThumbnailData: nil,
        mimeType: try contentRead(spec["mime"]), size: (spec["size"] as? NSNumber)?.int64Value,
        attributes: try (spec["attributes"] as? [ContentFields] ?? []).map(contentFileAttribute), alternativeRepresentations: [])
}

private func contentMedia(_ spec: ContentFields, account: Account) throws -> Media {
    let kind: String = try contentRead(spec["kind"])
    switch kind {
    case "image": return try contentImage(spec, account: account)
    case "file": return try contentFile(spec, account: account)
    case "paid":
        let children: [ContentFields] = try contentRead(spec["children"])
        return TelegramMediaPaidContent(amount: try contentInt(spec["amount"]), extendedMedia: try children.map { child in
            if (child["kind"] as? String) == "preview" {
                return .preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil)
            }
            return .full(media: try contentMedia(child, account: account))
        })
    case "map":
        return TelegramMediaMap(latitude: 1.5, longitude: 2.5, heading: nil, accuracyRadius: (spec["accuracy"] as? NSNumber)?.doubleValue,
            venue: nil, liveBroadcastingTimeout: (spec["live"] as? NSNumber)?.int32Value, liveProximityNotificationRadius: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func contentRich(_ spec: ContentFields, account: Account) throws -> RichTextMessageAttribute {
    var blocks: [InstantPageBlock] = [.paragraph(.plain(try contentRead(spec["text"])))]
    var media: [MediaId: Media] = [:]
    for value in spec["media"] as? [ContentFields] ?? [] {
        let item = try contentMedia(value, account: account)
        let id = try item.id ?? MediaId(namespace: Int32(contentInt(value["namespace"])), id: contentInt(value["id"]))
        media[id] = item
        if item is TelegramMediaImage {
            blocks.append(.image(id: id, caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false))
        }
    }
    return RichTextMessageAttribute(instantPage: InstantPage(blocks: blocks, rawMedia: media, isComplete: true, rtl: false, url: "",
        views: nil), fullInstantPage: nil)
}

private func contentMessageAttribute(_ spec: ContentFields, account: Account) throws -> MessageAttribute {
    let kind: String = try contentRead(spec["kind"])
    switch kind {
    case "rich": return try contentRich(spec, account: account)
    case "autoclear": return AutoclearTimeoutMessageAttribute(timeout: Int32(try contentInt(spec["seconds"])), countdownBeginTime: nil)
    case "autoremove": return AutoremoveTimeoutMessageAttribute(timeout: Int32(try contentInt(spec["seconds"])), countdownBeginTime: nil)
    case "spoiler": return MediaSpoilerMessageAttribute()
    case "videoTimestamp": return ForwardVideoTimestampAttribute(timestamp: Int32(try contentInt(spec["seconds"])))
    case "info":
        return OutgoingMessageInfoAttribute(uniqueId: 5, flags: OutgoingMessageInfoFlags(rawValue: Int32(try contentInt(spec["flags"]))),
            acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: try contentPartial(spec["partial"]))
    case "stickers":
        let files: [ContentFields] = try contentRead(spec["files"])
        return EmbeddedMediaStickersMessageAttribute(files: try files.map { try contentFile($0, account: account) })
    default: throw CocoaError(.featureUnsupported)
    }
}

private func contentScaled(_ value: Float) -> Int {
    Int((Double(value) * 10000.0).rounded())
}

private func contentKey(_ key: CachedSentMediaReferenceKey?) -> Any {
    guard let key = key else { return NSNull() }
    switch key {
    case let .image(hash): return ["image", contentHex(hash)]
    case let .file(hash): return ["file", contentHex(hash)]
    }
}

private func contentEvent(_ event: PendingMessageUploadedContentResult) -> Any {
    switch event {
    case let .progress(value):
        let children = value.mediaProgress.sorted { $0.key.id < $1.key.id }.map { [$0.key.id, Int64(contentScaled($0.value))] }
        return ["progress", contentScaled(value.progress), children, "\(value.phase)"] as [Any]
    case let .content(result):
        var body: [Any]
        switch result.content {
        case let .text(text): body = ["text", text]
        case let .media(media, text): body = ["media", contentWire { media.serialize($0, true) }, text]
        case let .secretMedia(file, size, key):
            let wire = contentWire { file.serialize($0, true) }
            if case .inputEncryptedFile = file {
                body = ["secret", wire, size, contentHex(key.aesKey), contentHex(key.aesIv)]
            } else {
                body = ["secretUpload", String(wire.prefix(8)), size, key.aesKey.count, key.aesIv.count]
            }
        case let .richMessage(message): body = ["rich", contentWire { message.serialize($0, true) }]
        case .messageScreenshot: body = ["screenshot"]
        case .forward: body = ["forward"]
        case .chatContextResult: body = ["bot"]
        }
        return ["content", body, contentKey(result.cacheReferenceKey), result.reuploadInfo != nil] as [Any]
    }
}

private func contentCacheKey(_ spec: ContentFields) throws -> CachedSentMediaReferenceKey {
    let hash = try contentData(spec["hash"])
    return (spec["type"] as? String) == "image" ? .image(hash: hash) : .file(hash: hash)
}

private func contentMediaSummary(_ media: Media?) -> Any {
    if let image = media as? TelegramMediaImage {
        return ["image", image.imageId.namespace, image.imageId.id] as [Any]
    }
    if let file = media as? TelegramMediaFile {
        return ["file", file.fileId.namespace, file.fileId.id] as [Any]
    }
    if let paid = media as? TelegramMediaPaidContent {
        return ["paid", paid.amount, paid.extendedMedia.map { item -> Any in
            if case let .full(child) = item {
                return contentMediaSummary(child)
            }
            return "preview"
        }] as [Any]
    }
    if media is TelegramMediaMap {
        return "map"
    }
    return NSNull()
}

private func contentMessageId(_ value: Any?) throws -> MessageId {
    let fields: [NSNumber] = try contentRead(value)
    return MessageId(peerId: PeerId(fields[0].int64Value), namespace: fields[1].int32Value, id: fields[2].int32Value)
}

private func contentEdit(_ row: ContentFields, account: Account, host: OfflineAccountCase) throws -> Any {
    let id = try contentMessageId(row["message"])
    var media: RequestEditMessageMedia = .keep
    if let spec = row["media"] as? ContentFields {
        media = .update(.standalone(media: try contentMedia(spec, account: account)))
    }
    let preview = (row["leading"] as? Bool).map {
        WebpagePreviewMessageAttribute(leadingPreview: $0, forceLargeMedia: nil, isManuallyAdded: false, isSafe: false)
    }
    var schedule: OutgoingScheduleInfoMessageAttribute?
    if let time = row["scheduleTime"] as? NSNumber {
        schedule = OutgoingScheduleInfoMessageAttribute(scheduleTime: time.int32Value, repeatPeriod: (row["repeat"] as? NSNumber)?.int32Value)
    }
    let signal = _internal_requestEditMessage(account: account, messageId: id, text: try contentRead(row["text"]), media: media,
        entities: nil, richText: try (row["rich"] as? ContentFields).map { try contentRich($0, account: account) },
        inlineStickers: [:], webpagePreviewAttribute: preview,
        disableUrlPreview: row["disableUrlPreview"] as? Bool ?? false, scheduleInfoAttribute: schedule,
        invertMediaAttribute: (row["invert"] as? Bool) == true ? InvertMediaMessageAttribute() : nil)
    let events = Atomic<[Any]>(value: [])
    let success = try host.terminal(signal |> beforeNext { value in
        switch value {
        case let .progress(progress): _ = events.modify { $0 + [["progress", contentScaled(progress)] as [Any]] }
        case let .done(applied): _ = events.modify { $0 + [["done", applied] as [Any]] }
        }
    } |> mapError { error -> RequestEditMessageError in
        _ = events.modify { $0 + [["error", "\(error)"] as [Any]] }
        return error
    })
    return [success, events.with { $0 }] as [Any]
}

private final class ContentHold {
    let group = DispatchGroup()
    private let lock = NSLock()
    private let progress: Int?
    private let request: ContentPattern?
    private var remaining: Int

    init(_ spec: ContentFields) throws {
        if let values = spec["untilProgress"] as? [NSNumber] {
            progress = values[0].intValue
            remaining = values[1].intValue
        } else {
            progress = nil
            remaining = 1
        }
        request = try (spec["untilRequest"] as? ContentFields).map(ContentPattern.init)
        group.enter()
    }

    func observe(progress value: Int) {
        if value == progress {
            release(1)
        }
    }

    func observe(payload: Data) {
        if request?.matches(payload) == true {
            release(1)
        }
    }

    func release(_ count: Int = .max) {
        lock.lock()
        let held = remaining > 0
        remaining -= min(count, remaining)
        let leave = held && remaining == 0
        lock.unlock()
        if leave { group.leave() }
    }
}

private struct ContentPattern {
    private let offset: Int
    private let bytes: Data

    init(_ spec: ContentFields) throws {
        offset = Int(try contentInt(spec["at"]))
        bytes = try contentData(spec["bytes"])
    }

    func matches(_ payload: Data) -> Bool {
        payload.count >= offset + bytes.count && payload.subdata(in: offset ..< offset + bytes.count) == bytes
    }
}

private func contentHoldReplies(_ specs: [ContentFields], network: ScriptedEngine) throws -> [ContentHold] {
    let held = try specs.map { (try ContentPattern($0), try ContentHold($0)) }
    let accepted = Data([0xb5, 0x75, 0x72, 0x99])
    network.route("upload.saveFilePart") { payload in
        held.forEach { $0.1.observe(payload: payload) }
        guard let match = held.first(where: { $0.0.matches(payload) }) else { return .value(accepted) }
        return .after(match.1.group, delay: .milliseconds(0), accepted)
    }
    return held.map { $0.1 }
}

private func contentHoldResources(_ specs: [ContentFields], account: Account) throws -> [ContentHold] {
    let held = try specs.map { spec -> (MediaResourceId, Data, ContentHold) in
        let resource = try contentResource(try contentRead(spec["resource"]), account: account)
        return (resource.id, try contentData(spec["bytes"]), try ContentHold(spec))
    }
    account.postbox.mediaBox.fetchResource = { resource, _, _ in
        guard let match = held.first(where: { $0.0 == resource.id }) else { return .never() }
        return Signal { subscriber in
            match.2.group.notify(queue: .global()) {
                subscriber.putNext(.dataPart(resourceOffset: 0, data: match.1, range: 0 ..< Int64(match.1.count), complete: true))
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }
    return held.map { $0.2 }
}

private func contentPrepare(_ row: ContentFields, account: Account, network: ScriptedEngine, host: OfflineAccountCase, calls: Atomic<Int>) throws -> Any {
    let media = try (row["media"] as! [ContentFields]).map { try contentMedia($0, account: account) }
    let attributes = try (row["attributes"] as? [ContentFields] ?? []).map { try contentMessageAttribute($0, account: account) }
    let peerId = PeerId(try contentInt(row["peer"]))
    let messageId = try row["message"].map { try contentMessageId($0) }
    let text = row["text"] as? String ?? "caption"
    var transform: TransformOutgoingMessageMedia?
    if (row["transform"] as? String) == "never" {
        transform = { _, _, _, _ in
            _ = calls.modify { $0 + 1 }
            return .never()
        }
    } else if let value = row["transform"] {
        let replacement = try (value as? ContentFields).map { try contentMedia($0, account: account) }
        transform = { _, _, _, _ in
            _ = calls.modify { $0 + 1 }
            return .single(replacement.map { AnyMediaReference.standalone(media: $0) })
        }
    }
    let base = account.auxiliaryMethods
    var auxiliary = base
    if let hashes = row["hashes"] as? ContentFields {
        let values = try hashes.mapValues { try contentData($0) }
        auxiliary = AccountAuxiliaryMethods(fetchResource: base.fetchResource, fetchResourceMediaReferenceHash: { resource in
            var fileId = ""
            if let resource = resource as? LocalFileMediaResource {
                fileId = "\(resource.fileId)"
            } else if let resource = resource as? CloudDocumentMediaResource {
                fileId = "\(resource.fileId)"
            }
            return .single(values[fileId])
        }, prepareSecretThumbnailData: base.prepareSecretThumbnailData, backgroundUpload: base.backgroundUpload)
    }
    let force = row["force"] as? Bool ?? false
    let grouped = row["grouped"] as? Bool ?? false
    let fetchProgress = row["fetchProgress"] as? Bool ?? false
    let prepared = messageContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox,
        auxiliaryMethods: auxiliary, transformOutgoingMessageMedia: transform, messageMediaPreuploadManager: account.messageMediaPreuploadManager,
        revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: force, isGrouped: grouped,
        passFetchProgress: fetchProgress, forceNoBigParts: false, peerId: peerId, messageId: messageId, attributes: attributes,
        text: text, media: media)
    let type = "\(prepared.type)"
    var holds: [ContentHold] = []
    if let specs = row["holds"] as? [ContentFields] {
        holds += try contentHoldReplies(specs, network: network)
    }
    if let specs = row["late"] as? [ContentFields] {
        holds += try contentHoldResources(specs, account: account)
    }
    defer { holds.forEach { $0.release() } }
    let signal: Signal<PendingMessageUploadedContentResult, PendingMessageUploadError>
    switch prepared {
    case let .immediate(value, _): return [type, true, [contentEvent(value)]] as [Any]
    case let .signal(value, _): signal = value
    }
    let events = Atomic<[Any]>(value: [])
    let observed = signal |> beforeNext { value in
        _ = events.modify { $0 + [contentEvent(value)] }
        if case let .progress(progress) = value {
            holds.forEach { $0.observe(progress: contentScaled(progress.progress)) }
        }
    }
    if let method = row["pending"] as? String {
        let finished = Atomic(value: false)
        let subscription = observed.start(error: { _ in
            _ = finished.swap(true)
        }, completed: {
            _ = finished.swap(true)
        })
        defer { subscription.dispose() }
        let deadline = Date(timeIntervalSinceNow: 25.0)
        while (network.payloads(method).isEmpty || events.with({ $0.isEmpty })) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        return [type, finished.with { $0 } ? "finished" : "pending", events.with { $0 }] as [Any]
    }
    let success = try host.terminal(observed)
    return [type, success, events.with { $0 }] as [Any]
}

func observeLinkedPendingSendContent(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: ContentFields = [:]
    try host.withAccount { account, network in
        try host.seedUsers((input["users"] as! [NSNumber]).map { $0.int64Value }, in: account)
        let scripts = input["replies"] as? [String: [Any]] ?? [:]
        for (method, replies) in scripts {
            network.enqueue(method, try replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(try contentData(value))
            })
        }
        if let slow = input["slow"] {
            let match = try contentData(slow)
            network.route("upload.saveFilePart") { payload in
                let accepted = Data([0xb5, 0x75, 0x72, 0x99])
                if match.isEmpty || payload.range(of: match) != nil {
                    return .after(DispatchGroup(), delay: .milliseconds(1000), accepted)
                }
                return .value(accepted)
            }
        }
        let calls = Atomic(value: 0)
        var trace: [Any] = []
        for row in input["actions"] as! [ContentFields] {
            let op: String = try contentRead(row["op"])
            switch op {
            case "prepare":
                trace.append(try contentPrepare(row, account: account, network: network, host: host, calls: calls))
            case "resource":
                let resource = try contentResource(try contentRead(row["resource"]), account: account)
                try contentStoreData(account.postbox, basePath: account.basePath, resource: resource, data: try contentData(row["bytes"]))
            case "cache":
                let key = try contentCacheKey(row)
                let media = try contentMedia(try contentRead(row["media"]), account: account)
                _ = try host.first(account.postbox.transaction { storeCachedSentMediaReference(transaction: $0, key: key, media: media) })
            case "cached":
                let key = try contentCacheKey(row)
                trace.append(contentMediaSummary(try host.first(cachedSentMediaReference(postbox: account.postbox, key: key))))
            case "store":
                let id = try contentMessageId(row["message"])
                let media = try (row["media"] as! [ContentFields]).map { try contentMedia($0, account: account) }
                let attributes = try (row["attributes"] as? [ContentFields] ?? []).map { try contentMessageAttribute($0, account: account) }
                let forward = (row["forwarded"] as? Bool) == true ? StoreMessageForwardInfo(authorId: nil, sourceId: nil, sourceMessageId: nil,
                    date: 3, authorSignature: "sig", psaType: nil, flags: []) : nil
                _ = try host.first(account.postbox.transaction { transaction in
                    _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                        threadId: (row["thread"] as? NSNumber)?.int64Value, timestamp: 7000,
                        flags: (row["incoming"] as? Bool) == true ? [.Incoming] : [], tags: [], globalTags: [],
                        localTags: (row["live"] as? Bool) == true ? [.OutgoingLiveLocation] : [], forwardInfo: forward,
                        authorId: account.peerId, text: "original", attributes: attributes, media: media)], location: .Random)
                })
            case "read":
                let id = try contentMessageId(row["message"])
                let stored = try host.first(account.postbox.transaction { $0.getMessage(id) })
                let info = stored?.attributes.compactMap { ($0 as? OutgoingMessageInfoAttribute)?.flags.rawValue } ?? []
                trace.append(["media": (stored?.media ?? []).map(contentMediaSummary), "info": info,
                    "forward": stored?.forwardInfo.map { [$0.date, $0.authorSignature ?? ""] as Any } ?? NSNull(), "calls": calls.with { $0 }] as ContentFields)
            case "edit":
                trace.append(try contentEdit(row, account: account, host: host))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["rpc"] = Dictionary(uniqueKeysWithValues: scripts.keys.map { ($0, network.payloads($0).map { contentHex($0) }) })
    }
    return result
}
#endif
