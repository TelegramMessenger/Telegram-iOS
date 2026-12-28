#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias UploadFields = [String: Any]

private func uploadRead<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func uploadInt(_ value: Any?) throws -> Int64 {
    let number: NSNumber = try uploadRead(value)
    return number.int64Value
}

private func uploadData(_ value: Any?) throws -> Data {
    let bytes: [NSNumber] = try uploadRead(value)
    return Data(bytes.map { $0.uint8Value })
}

private func uploadHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func uploadWire(_ write: (TelegramApi.Buffer) -> Void) -> String {
    let buffer = TelegramApi.Buffer()
    write(buffer)
    return uploadHex(buffer.makeData())
}

private func uploadPackReference(_ value: Any?) throws -> StickerPackReference? {
    guard let value = value, !(value is NSNull) else { return nil }
    if let name = value as? String {
        switch name {
        case "animatedEmoji": return .animatedEmoji
        case "premiumGifts": return .premiumGifts
        default: return .name(name)
        }
    }
    let ids: [NSNumber] = try uploadRead(value)
    return .id(id: ids[0].int64Value, accessHash: ids[1].int64Value)
}

private func uploadFileAttribute(_ spec: UploadFields) throws -> TelegramMediaFileAttribute {
    let kind: String = try uploadRead(spec["kind"])
    switch kind {
    case "animated": return .Animated
    case "name": return .FileName(fileName: try uploadRead(spec["name"]))
    case "size": return .ImageSize(size: PixelDimensions(width: Int32(try uploadInt(spec["width"])), height: Int32(try uploadInt(spec["height"]))))
    case "sticker":
        var mask: StickerMaskCoords?
        if let values = spec["mask"] as? [NSNumber] {
            mask = StickerMaskCoords(n: values[0].int32Value, x: values[1].doubleValue, y: values[2].doubleValue, zoom: values[3].doubleValue)
        }
        return .Sticker(displayText: try uploadRead(spec["alt"]), packReference: try uploadPackReference(spec["pack"]), maskData: mask)
    case "linkedStickers": return .HasLinkedStickers
    case "video":
        var metadata: TelegramMediaVideoDisplayMetadata?
        if let events = spec["layouts"] as? [[NSNumber]] {
            metadata = TelegramMediaVideoDisplayMetadata(events: events.map { .init(pts: $0[0].int64Value, isInstant: $0[1].boolValue,
                data: .layout(swapped: $0[2].boolValue, pip: $0[3].boolValue)) })
        }
        return .Video(duration: (try uploadRead(spec["duration"]) as NSNumber).doubleValue,
            size: PixelDimensions(width: Int32(try uploadInt(spec["width"])), height: Int32(try uploadInt(spec["height"]))),
            flags: TelegramMediaVideoFlags(rawValue: Int32(try uploadInt(spec["flags"]))), preloadSize: (spec["preload"] as? NSNumber)?.int32Value,
            coverTime: (spec["cover"] as? NSNumber)?.doubleValue, videoCodec: spec["codec"] as? String, displayMetadata: metadata)
    case "audio":
        return .Audio(isVoice: try uploadRead(spec["voice"]), duration: Int(try uploadInt(spec["duration"])), title: spec["title"] as? String,
            performer: spec["performer"] as? String, waveform: try spec["waveform"].map { try uploadData($0) })
    case "large": return .hintFileIsLarge
    case "validated": return .hintIsValidated
    case "noPremium": return .NoPremium
    case "customEmoji":
        return .CustomEmoji(isPremium: false, isSingleColor: false, alt: try uploadRead(spec["alt"]), packReference: try uploadPackReference(spec["pack"]))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func uploadResource(_ spec: UploadFields) throws -> TelegramMediaResource {
    if let local = spec["local"] {
        return LocalFileMediaResource(fileId: try uploadInt(local))
    }
    if let cloud = spec["cloud"] {
        let id = try uploadInt(cloud)
        return CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 500, size: 3,
            fileReference: try spec["reference"].map { try uploadData($0) }, fileName: nil)
    }
    if let secret = spec["secret"] {
        let id = try uploadInt(secret)
        return SecretFileMediaResource(fileId: id, accessHash: id + 500, containerSize: 16, decryptedSize: 3, datacenterId: 2,
            key: SecretFileEncryptionKey(aesKey: Data(repeating: 1, count: 32), aesIv: Data(repeating: 2, count: 32)))
    }
    if let path = spec["path"] {
        let id = try uploadInt(path)
        let location = NSTemporaryDirectory() + "upload-source-\(id)"
        try uploadData(spec["bytes"]).write(to: URL(fileURLWithPath: location))
        return LocalFileReferenceMediaResource(localFilePath: location, randomId: id, isUniquelyReferencedTemporaryFile: false,
            size: (spec["size"] as? NSNumber)?.int64Value)
    }
    throw CocoaError(.featureUnsupported)
}

private func uploadPartial(_ value: Any?) throws -> PartialMediaReference? {
    guard let value = value, !(value is NSNull) else { return nil }
    if let name = value as? String {
        switch name {
        case "savedGif": return .savedGif
        case "savedSticker": return .savedSticker
        case "recentSticker": return .recentSticker
        default: throw CocoaError(.featureUnsupported)
        }
    }
    let fields: UploadFields = try uploadRead(value)
    return .stickerPack(stickerPack: try uploadRead(try uploadPackReference(fields["pack"])))
}

private func uploadImage(_ spec: UploadFields) throws -> TelegramMediaImage {
    let id = MediaId(namespace: Int32(try uploadInt(spec["namespace"])), id: try uploadInt(spec["id"]))
    let resource = try uploadResource(try uploadRead(spec["resource"]))
    var representations: [TelegramMediaImageRepresentation] = []
    if (spec["empty"] as? Bool) != true {
        representations = [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 10), resource: resource,
            progressiveSizes: [], immediateThumbnailData: nil)]
    }
    var reference: TelegramMediaImageReference?
    if let cloud = spec["cloudReference"] {
        let value = try uploadInt(cloud)
        reference = .cloud(imageId: value, accessHash: value + 500, fileReference: (spec["noReference"] as? Bool) == true ? nil : Data([1, 2, 3]))
    }
    return TelegramMediaImage(imageId: id, representations: representations, immediateThumbnailData: nil, reference: reference,
        partialReference: try uploadPartial(spec["partial"]), flags: [], video: try (spec["video"] as? UploadFields).map(uploadFile))
}

private func uploadFile(_ spec: UploadFields) throws -> TelegramMediaFile {
    let id = MediaId(namespace: Int32(try uploadInt(spec["namespace"])), id: try uploadInt(spec["id"]))
    let thumbnails = try (spec["thumbnails"] as? [UploadFields] ?? []).map {
        TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 10), resource: try uploadResource($0),
            progressiveSizes: [], immediateThumbnailData: nil)
    }
    return TelegramMediaFile(fileId: id, partialReference: try uploadPartial(spec["partial"]),
        resource: try uploadResource(try uploadRead(spec["resource"])), previewRepresentations: thumbnails, videoThumbnails: [],
        videoCover: try (spec["videoCover"] as? UploadFields).map(uploadImage), immediateThumbnailData: nil,
        mimeType: try uploadRead(spec["mime"]), size: (spec["size"] as? NSNumber)?.int64Value,
        attributes: try (spec["attributes"] as? [UploadFields] ?? []).map(uploadFileAttribute), alternativeRepresentations: [])
}

private func uploadMedia(_ spec: UploadFields) throws -> Media {
    let kind: String = try uploadRead(spec["kind"])
    switch kind {
    case "image": return try uploadImage(spec)
    case "file": return try uploadFile(spec)
    case "paid":
        let children: [UploadFields] = try uploadRead(spec["children"])
        return TelegramMediaPaidContent(amount: try uploadInt(spec["amount"]), extendedMedia: try children.map { child in
            if (child["kind"] as? String) == "preview" {
                return .preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil)
            }
            return .full(media: try uploadMedia(child))
        })
    case "web":
        let content = TelegramMediaWebpageLoadedContent(url: try uploadRead(spec["url"]), displayUrl: "display", hash: 0, type: nil,
            websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil,
            isMediaLargeByDefault: false, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil)
        return TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 1), content: .Loaded(content))
    case "todo":
        return TelegramMediaTodo(flags: TelegramMediaTodo.Flags(rawValue: Int32(try uploadInt(spec["flags"]))), text: "list", textEntities: [],
            items: [TelegramMediaTodo.Item(text: "item", entities: [], id: 1)], completions: [])
    case "map":
        return TelegramMediaMap(latitude: 1.5, longitude: 2.5, heading: nil, accuracyRadius: (spec["accuracy"] as? NSNumber)?.doubleValue,
            venue: nil, liveBroadcastingTimeout: (spec["live"] as? NSNumber)?.int32Value, liveProximityNotificationRadius: nil)
    case "action": return TelegramMediaAction(action: .pinnedMessageUpdated)
    case "dice": return TelegramMediaDice(emoji: try uploadRead(spec["emoji"]), tonAmount: (spec["amount"] as? NSNumber)?.int64Value)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func uploadMessageAttribute(_ spec: UploadFields) throws -> MessageAttribute {
    let kind: String = try uploadRead(spec["kind"])
    switch kind {
    case "rich": return try uploadRich(spec)
    case "autoclear": return AutoclearTimeoutMessageAttribute(timeout: Int32(try uploadInt(spec["seconds"])), countdownBeginTime: nil)
    case "autoremove": return AutoremoveTimeoutMessageAttribute(timeout: Int32(try uploadInt(spec["seconds"])), countdownBeginTime: nil)
    case "spoiler": return MediaSpoilerMessageAttribute()
    case "emojiQuery": return EmojiSearchQueryMessageAttribute(query: try uploadRead(spec["query"]))
    case "videoTimestamp": return ForwardVideoTimestampAttribute(timestamp: Int32(try uploadInt(spec["seconds"])))
    case "web": return WebpagePreviewMessageAttribute(leadingPreview: false, forceLargeMedia: spec["large"] as? Bool, isManuallyAdded: false, isSafe: false)
    case "info":
        return OutgoingMessageInfoAttribute(uniqueId: 5, flags: OutgoingMessageInfoFlags(rawValue: Int32(try uploadInt(spec["flags"]))),
            acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: try uploadPartial(spec["partial"]))
    case "stickers":
        let files: [UploadFields] = try uploadRead(spec["files"])
        return EmbeddedMediaStickersMessageAttribute(files: try files.map(uploadFile))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func uploadScaled(_ value: Float) -> Int {
    Int((Double(value) * 10000.0).rounded())
}

private func uploadKey(_ key: CachedSentMediaReferenceKey?) -> Any {
    guard let key = key else { return NSNull() }
    switch key {
    case let .image(hash): return ["image", uploadHex(hash)]
    case let .file(hash): return ["file", uploadHex(hash)]
    }
}

private func uploadEvent(_ event: PendingMessageUploadedContentResult) -> Any {
    switch event {
    case let .progress(value):
        let children = value.mediaProgress.sorted { $0.key.id < $1.key.id }.map { [$0.key.id, Int64(uploadScaled($0.value))] }
        return ["progress", uploadScaled(value.progress), children, "\(value.phase)"] as [Any]
    case let .content(result):
        var body: [Any]
        switch result.content {
        case let .text(text): body = ["text", text]
        case let .media(media, text): body = ["media", uploadWire { media.serialize($0, true) }, text]
        case let .secretMedia(file, size, key):
            let wire = uploadWire { file.serialize($0, true) }
            if case .inputEncryptedFile = file {
                body = ["secret", wire, size, uploadHex(key.aesKey), uploadHex(key.aesIv)]
            } else {
                body = ["secretUpload", String(wire.prefix(8)), size, key.aesKey.count, key.aesIv.count]
            }
        case let .richMessage(message): body = ["rich", uploadWire { message.serialize($0, true) }]
        case .messageScreenshot: body = ["screenshot"]
        case .forward: body = ["forward"]
        case .chatContextResult: body = ["bot"]
        }
        return ["content", body, uploadKey(result.cacheReferenceKey), result.reuploadInfo != nil] as [Any]
    }
}

private func uploadCacheKey(_ spec: UploadFields) throws -> CachedSentMediaReferenceKey {
    let hash = try uploadData(spec["hash"])
    return (spec["type"] as? String) == "image" ? .image(hash: hash) : .file(hash: hash)
}

private func uploadMediaSummary(_ media: Media?) -> Any {
    if let image = media as? TelegramMediaImage {
        return ["image", image.imageId.namespace, image.imageId.id] as [Any]
    }
    if let file = media as? TelegramMediaFile {
        return ["file", file.fileId.namespace, file.fileId.id] as [Any]
    }
    if let paid = media as? TelegramMediaPaidContent {
        return ["paid", paid.amount, paid.extendedMedia.map { item -> Any in
            if case let .full(child) = item {
                return uploadMediaSummary(child)
            }
            return "preview"
        }] as [Any]
    }
    if media is TelegramMediaMap {
        return "map"
    }
    if media is TelegramMediaTodo {
        return "todo"
    }
    return NSNull()
}

private func uploadMessageId(_ value: Any?) throws -> MessageId {
    let fields: [NSNumber] = try uploadRead(value)
    return MessageId(peerId: PeerId(fields[0].int64Value), namespace: fields[1].int32Value, id: fields[2].int32Value)
}

private func uploadRich(_ spec: UploadFields) throws -> RichTextMessageAttribute {
    var blocks: [InstantPageBlock] = [.paragraph(.plain(try uploadRead(spec["text"])))]
    var media: [MediaId: Media] = [:]
    if let value = spec["image"] as? UploadFields {
        let image = try uploadImage(value)
        media[image.imageId] = image
        blocks.append(.image(id: image.imageId, caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false))
    }
    for value in spec["media"] as? [UploadFields] ?? [] {
        let item = try uploadMedia(value)
        let id = try item.id ?? MediaId(namespace: Int32(uploadInt(value["namespace"])), id: uploadInt(value["id"]))
        media[id] = item
        if item is TelegramMediaImage {
            blocks.append(.image(id: id, caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false))
        }
    }
    return RichTextMessageAttribute(instantPage: InstantPage(blocks: blocks, rawMedia: media, isComplete: true, rtl: false, url: "",
        views: nil), fullInstantPage: nil)
}

private func uploadEdit(_ row: UploadFields, account: Account, host: OfflineAccountCase) throws -> Any {
    let id = try uploadMessageId(row["message"])
    var media: RequestEditMessageMedia = .keep
    if let spec = row["media"] as? UploadFields {
        media = .update(.standalone(media: try uploadMedia(spec)))
    }
    var entities: TextEntitiesMessageAttribute?
    if let list = row["entities"] as? [[NSNumber]] {
        entities = TextEntitiesMessageAttribute(entities: list.map {
            MessageTextEntity(range: $0[0].intValue ..< $0[1].intValue, type: $0.count > 2 ? .TextMention(peerId: PeerId($0[2].int64Value)) : .Bold)
        })
    }
    let stickers = try (row["stickers"] as? [UploadFields] ?? []).map(uploadFile)
    let preview = (row["leading"] as? Bool).map {
        WebpagePreviewMessageAttribute(leadingPreview: $0, forceLargeMedia: nil, isManuallyAdded: false, isSafe: false)
    }
    var schedule: OutgoingScheduleInfoMessageAttribute?
    if let time = row["scheduleTime"] as? NSNumber {
        schedule = OutgoingScheduleInfoMessageAttribute(scheduleTime: time.int32Value, repeatPeriod: (row["repeat"] as? NSNumber)?.int32Value)
    }
    let signal = _internal_requestEditMessage(account: account, messageId: id, text: try uploadRead(row["text"]), media: media,
        entities: entities, richText: try (row["rich"] as? UploadFields).map(uploadRich),
        inlineStickers: Dictionary(uniqueKeysWithValues: stickers.map { ($0.fileId, $0 as Media) }), webpagePreviewAttribute: preview,
        disableUrlPreview: row["disableUrlPreview"] as? Bool ?? false, scheduleInfoAttribute: schedule,
        invertMediaAttribute: (row["invert"] as? Bool) == true ? InvertMediaMessageAttribute() : nil)
    let events = Atomic<[Any]>(value: [])
    let success = try host.terminal(signal |> beforeNext { value in
        switch value {
        case let .progress(progress): _ = events.modify { $0 + [["progress", uploadScaled(progress)] as [Any]] }
        case let .done(applied): _ = events.modify { $0 + [["done", applied] as [Any]] }
        }
    } |> mapError { error -> RequestEditMessageError in
        _ = events.modify { $0 + [["error", "\(error)"] as [Any]] }
        return error
    })
    return [success, events.with { $0 }] as [Any]
}

private func uploadPrepare(_ row: UploadFields, account: Account, network: ScriptedEngine, host: OfflineAccountCase, calls: Atomic<Int>) throws -> Any {
    let media = try (row["media"] as! [UploadFields]).map(uploadMedia)
    let attributes = try (row["attributes"] as? [UploadFields] ?? []).map(uploadMessageAttribute)
    let peerId = PeerId(try uploadInt(row["peer"]))
    let messageId = try row["message"].map { try uploadMessageId($0) }
    let text = row["text"] as? String ?? "caption"
    var transform: TransformOutgoingMessageMedia?
    if (row["transform"] as? String) == "never" {
        transform = { _, _, _, _ in
            _ = calls.modify { $0 + 1 }
            return .never()
        }
    } else if let value = row["transform"] {
        let replacement = try (value as? UploadFields).map(uploadMedia)
        transform = { _, _, _, _ in
            _ = calls.modify { $0 + 1 }
            return .single(replacement.map { AnyMediaReference.standalone(media: $0) })
        }
    }
    let base = account.auxiliaryMethods
    var auxiliary = base
    if let hashes = row["hashes"] as? UploadFields {
        let values = try hashes.mapValues { try uploadData($0) }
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
    let signal: Signal<PendingMessageUploadedContentResult, PendingMessageUploadError>
    let type: String
    if (row["direct"] as? Bool) == true {
        let explicit = try uploadPartial(row["explicit"])
        let reference = (row["standalone"] as? Bool) == true ? AnyMediaReference.standalone(media: media[0]) : nil
        guard let direct = mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox,
            auxiliaryMethods: auxiliary, transformOutgoingMessageMedia: transform, messageMediaPreuploadManager: account.messageMediaPreuploadManager,
            revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: force, isGrouped: grouped,
            passFetchProgress: fetchProgress, forceNoBigParts: false, peerId: peerId, media: media[0], text: text,
            autoremoveMessageAttribute: attributes.compactMap { $0 as? AutoremoveTimeoutMessageAttribute }.first,
            autoclearMessageAttribute: attributes.compactMap { $0 as? AutoclearTimeoutMessageAttribute }.first,
            messageId: messageId, attributes: attributes, mediaReference: reference, explicitPartialReference: explicit) else {
            return "none"
        }
        signal = direct
        type = "direct"
    } else {
        let prepared = messageContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox,
            auxiliaryMethods: auxiliary, transformOutgoingMessageMedia: transform, messageMediaPreuploadManager: account.messageMediaPreuploadManager,
            revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: force, isGrouped: grouped,
            passFetchProgress: fetchProgress, forceNoBigParts: false, peerId: peerId, messageId: messageId, attributes: attributes,
            text: text, media: media)
        type = "\(prepared.type)"
        switch prepared {
        case let .immediate(value, _): return [type, true, [uploadEvent(value)]] as [Any]
        case let .signal(value, _): signal = value
        }
    }
    let events = Atomic<[Any]>(value: [])
    let observed = signal |> beforeNext { value in _ = events.modify { $0 + [uploadEvent(value)] } }
    if let method = row["pending"] as? String {
        let finished = Atomic(value: false)
        let subscription = observed.start(error: { _ in
            _ = finished.swap(true)
        }, completed: {
            _ = finished.swap(true)
        })
        defer { subscription.dispose() }
        let deadline = Date(timeIntervalSinceNow: 25.0)
        while network.payloads(method).isEmpty && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        Thread.sleep(forTimeInterval: 1.0)
        return [type, finished.with { $0 } ? "finished" : "pending", events.with { $0 }] as [Any]
    }
    let success = try host.terminal(observed)
    return [type, success, events.with { $0 }] as [Any]
}

func observeLinkedPendingSendUpload(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    if let specs = input["fileAttributes"] as? [[UploadFields]] {
        initializeAccountManagement()
        return try specs.map { list -> Any in
            let attributes = try list.map(uploadFileAttribute)
            let wire = inputDocumentAttributesFromFileAttributes(attributes).map { attribute in uploadWire { attribute.serialize($0, true) } }
            return ["category": "\(statsCategoryForFileWithAttributes(attributes))", "wire": wire] as UploadFields
        }
    }
    var result: UploadFields = [:]
    try host.withAccount { account, network in
        try host.seedUsers((input["users"] as! [NSNumber]).map { $0.int64Value }, in: account)
        let scripts = input["replies"] as? [String: [Any]] ?? [:]
        for (method, replies) in scripts {
            network.enqueue(method, try replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(try uploadData(value))
            })
        }
        if let slow = input["slow"] {
            let match = try uploadData(slow)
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
        for row in input["actions"] as! [UploadFields] {
            let op: String = try uploadRead(row["op"])
            switch op {
            case "prepare":
                trace.append(try uploadPrepare(row, account: account, network: network, host: host, calls: calls))
            case "resource":
                let resource = try uploadResource(try uploadRead(row["resource"]))
                account.postbox.mediaBox.storeResourceData(resource.id, data: try uploadData(row["bytes"]), synchronous: true)
            case "cache":
                let key = try uploadCacheKey(row)
                let media = try uploadMedia(try uploadRead(row["media"]))
                _ = try host.first(account.postbox.transaction { storeCachedSentMediaReference(transaction: $0, key: key, media: media) })
            case "cached":
                let key = try uploadCacheKey(row)
                trace.append(uploadMediaSummary(try host.first(cachedSentMediaReference(postbox: account.postbox, key: key))))
            case "game":
                let hash: String = try uploadRead(row["hash"])
                _ = try host.first(account.postbox.transaction { transaction in
                    updateEmojiGameInfo(transaction: transaction) { _ in
                        .available(EmojiGameInfo.Info(gameHash: hash, previousStake: 1, currentStreak: 0, parameters: [], playsLeft: nil))
                    }
                })
            case "stickers":
                let file = try uploadFile(try uploadRead(row["file"]))
                let collection = (row["list"] as? String) == "recent" ? Namespaces.OrderedItemList.CloudRecentStickers : Namespaces.OrderedItemList.CloudSavedStickers
                _ = try host.first(account.postbox.transaction { transaction in
                    if let entry = CodableEntry(RecentMediaItem(file)) {
                        transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: collection,
                            item: OrderedItemListEntry(id: RecentMediaItemId(file.fileId).rawValue, contents: entry), removeTailIfCountExceeds: 10)
                    }
                })
            case "store":
                let id = try uploadMessageId(row["message"])
                let media = try (row["media"] as! [UploadFields]).map(uploadMedia)
                let attributes = try (row["attributes"] as? [UploadFields] ?? []).map(uploadMessageAttribute)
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
                let id = try uploadMessageId(row["message"])
                let stored = try host.first(account.postbox.transaction { $0.getMessage(id) })
                let info = stored?.attributes.compactMap { ($0 as? OutgoingMessageInfoAttribute)?.flags.rawValue } ?? []
                trace.append(["media": (stored?.media ?? []).map(uploadMediaSummary), "info": info,
                    "forward": stored?.forwardInfo.map { [$0.date, $0.authorSignature ?? ""] as Any } ?? NSNull(), "calls": calls.with { $0 }] as UploadFields)
            case "edit":
                trace.append(try uploadEdit(row, account: account, host: host))
            case "location":
                let coordinate = (row["coordinate"] as? [NSNumber]).map {
                    (latitude: $0[0].doubleValue, longitude: $0[1].doubleValue, accuracyRadius: $0.count > 2 ? $0[2].int32Value : nil)
                }
                _ = try host.terminal(_internal_requestEditLiveLocation(postbox: account.postbox, network: account.network,
                    stateManager: account.stateManager, messageId: try uploadMessageId(row["message"]), stop: row["stop"] as? Bool ?? false,
                    coordinate: coordinate, heading: (row["heading"] as? NSNumber)?.int32Value,
                    proximityNotificationRadius: (row["proximity"] as? NSNumber)?.int32Value,
                    extendPeriod: (row["extend"] as? NSNumber)?.int32Value))
            case "message":
                let id = try uploadMessageId(row["message"])
                let stored = try host.first(account.postbox.transaction { $0.getMessage(id) })
                guard let message = stored else {
                    trace.append(NSNull())
                    break
                }
                let entities = message.attributes.compactMap { ($0 as? TextEntitiesMessageAttribute)?.entities.count }
                trace.append([message.text, message.media.map(uploadMediaSummary), message.flags.contains(.Incoming),
                    message.localTags.contains(.OutgoingLiveLocation), entities.first ?? -1,
                    message.forwardInfo.map { [$0.date, $0.authorSignature ?? ""] as Any } ?? NSNull()] as [Any])
            case "data":
                let resource = try uploadResource(try uploadRead(row["resource"]))
                let path = account.postbox.mediaBox.completedResourcePath(resource)
                trace.append(path.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }.map(uploadHex) ?? NSNull())
            case "sticker":
                let file = try uploadFile(try uploadRead(row["file"]))
                let stored = try host.first(account.postbox.transaction { $0.getMedia(file.fileId) != nil })
                trace.append(stored)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["rpc"] = Dictionary(uniqueKeysWithValues: scripts.keys.map { ($0, network.payloads($0).map { uploadHex($0) }) })
    }
    return result
}
#endif
