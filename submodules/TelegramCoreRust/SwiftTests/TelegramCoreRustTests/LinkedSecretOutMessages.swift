#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func mediaHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func mediaData(_ hex: String) -> Data {
    var result = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        result.append(UInt8(hex[index ..< next], radix: 16)!)
        index = next
    }
    return result
}

private func mediaInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func mediaInt32(_ value: Any?) -> Int32 {
    (value as! NSNumber).int32Value
}

private func mediaString(_ value: Any?) -> String? {
    value as? String
}

private func mediaBytes(_ seed: Int64, _ count: Int) -> Data {
    Data((0 ..< count).map { UInt8(truncatingIfNeeded: Int(seed) + $0 * 7) })
}

private let mediaSecret = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(7))

private func mediaState(_ chat: [String: Any]) -> SecretChatState {
    let keys = (chat["keys"] as! [[Any]]).map { fields -> SecretChatKey in
        let validity: SecretChatKeyValidity = fields[2] is NSNull ? .indefinite : .sequenceBasedIndexRange(fromCanonicalIndex: mediaInt32(fields[2]))
        return SecretChatKey(fingerprint: mediaInt(fields[0]), key: MemoryBuffer(data: mediaBytes(mediaInt(fields[1]), 256)), validity: validity, useCount: mediaInt32(fields[3]))
    }
    let embedded: SecretChatEmbeddedState
    if chat["state"] as! String == "basic" {
        embedded = .basicLayer
    } else {
        embedded = .sequenceBasedLayer(SecretChatSequenceBasedLayerState(layerNegotiationState: SecretChatLayerNegotiationState(activeLayer: SecretChatSequenceBasedLayer(rawValue: mediaInt32(chat["layer"]))!, locallyRequestedLayer: nil, remotelyRequestedLayer: nil), rekeyState: nil, baseIncomingOperationIndex: 0, baseOutgoingOperationIndex: 0, topProcessedCanonicalIncomingOperationIndex: nil))
    }
    return SecretChatState(role: .creator, embeddedState: embedded, keychain: SecretChatKeychain(keys: keys), keyFingerprint: nil, messageAutoremoveTimeout: (chat["timeout"] as? NSNumber)?.int32Value)
}

private func mediaPackReference(_ value: Any) -> StickerPackReference? {
    guard let fields = value as? [Any] else {
        return nil
    }
    switch fields[0] as! String {
    case "name": return .name(fields[1] as! String)
    case "id": return .id(id: mediaInt(fields[1]), accessHash: 1)
    default: return .animatedEmoji
    }
}

private func mediaFileAttribute(_ fields: [Any]) -> TelegramMediaFileAttribute {
    switch fields[0] as! String {
    case "name": return .FileName(fileName: fields[1] as! String)
    case "animated": return .Animated
    case "sticker": return .Sticker(displayText: fields[1] as! String, packReference: mediaPackReference(fields[2]), maskData: nil)
    case "imageSize": return .ImageSize(size: PixelDimensions(width: mediaInt32(fields[1]), height: mediaInt32(fields[2])))
    case "video": return .Video(duration: (fields[1] as! NSNumber).doubleValue, size: PixelDimensions(width: mediaInt32(fields[2]), height: mediaInt32(fields[3])), flags: (fields[4] as! Bool) ? [.instantRoundVideo] : [], preloadSize: nil, coverTime: nil, videoCodec: nil)
    case "audio": return .Audio(isVoice: fields[1] as! Bool, duration: Int(mediaInt(fields[2])), title: mediaString(fields[3]), performer: mediaString(fields[4]), waveform: mediaString(fields[5]).map(mediaData))
    case "linked": return .HasLinkedStickers
    case "large": return .hintFileIsLarge
    case "validated": return .hintIsValidated
    case "noPremium": return .NoPremium
    default: return .CustomEmoji(isPremium: false, isSingleColor: false, alt: "e", packReference: nil)
    }
}

private func mediaRepresentation(width: Int32, height: Int32, resource: TelegramMediaResource) -> TelegramMediaImageRepresentation {
    TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: width, height: height), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
}

private func mediaPreview(_ fields: [String: Any], id: Int64) -> [TelegramMediaImageRepresentation] {
    guard let thumb = fields["thumb"] as? [Any] else {
        return []
    }
    let resource: TelegramMediaResource
    if thumb[2] as! Bool {
        resource = CloudFileMediaResource(datacenterId: 4, volumeId: 8_000_000_001, localId: 12, secret: -13, size: 345, fileReference: nil)
    } else {
        resource = LocalFileMediaResource(fileId: id + 1)
    }
    return [mediaRepresentation(width: mediaInt32(thumb[0]), height: mediaInt32(thumb[1]), resource: resource)]
}

private func mediaValue(_ value: Any?) -> Media? {
    guard let fields = value as? [String: Any] else {
        return nil
    }
    let id = fields["id"].map(mediaInt) ?? 0
    switch fields["kind"] as! String {
    case "image":
        let representations = (fields["reps"] as! [[Any]]).enumerated().map { index, size in
            mediaRepresentation(width: mediaInt32(size[0]), height: mediaInt32(size[1]), resource: LocalFileMediaResource(fileId: id * 10 + Int64(index)))
        }
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: representations, immediateThumbnailData: Data([1, 2]), reference: nil, partialReference: nil, flags: [])
    case "file":
        let size = (fields["size"] as? NSNumber)?.int64Value
        let resource: TelegramMediaResource
        if fields["cloud"] as! Bool {
            resource = CloudDocumentMediaResource(datacenterId: 5, fileId: id, accessHash: id + 1, size: size, fileReference: nil, fileName: nil)
        } else {
            resource = LocalFileMediaResource(fileId: id)
        }
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: mediaPreview(fields, id: id), videoThumbnails: [], immediateThumbnailData: nil, mimeType: fields["mime"] as! String, size: size, attributes: (fields["attributes"] as! [[Any]]).map(mediaFileAttribute), alternativeRepresentations: [])
    case "contact":
        return TelegramMediaContact(firstName: fields["first"] as! String, lastName: fields["last"] as! String, phoneNumber: fields["phone"] as! String, peerId: PeerId(77), vCardData: "v")
    case "map":
        let venue = (fields["venue"] as? [Any]).map { MapVenue(title: $0[0] as! String, address: mediaString($0[1]), provider: mediaString($0[2]), id: mediaString($0[3]), type: "kind") }
        return TelegramMediaMap(latitude: (fields["lat"] as! NSNumber).doubleValue, longitude: (fields["long"] as! NSNumber).doubleValue, heading: 3, accuracyRadius: 4.0, venue: venue)
    default:
        let content: TelegramMediaWebpageContent
        if fields["loaded"] as! Bool {
            content = .Loaded(TelegramMediaWebpageLoadedContent(url: fields["url"] as! String, displayUrl: "shown", hash: 1, type: nil, websiteName: nil, title: "t", text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil))
        } else {
            content = .Pending(1, fields["url"] as? String)
        }
        return TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: id), content: content)
    }
}

private func mediaEntity(_ fields: [Any]) -> MessageTextEntity {
    let type: MessageTextEntityType
    switch fields[2] as! String {
    case "unknown": type = .Unknown
    case "mention": type = .Mention
    case "hashtag": type = .Hashtag
    case "botCommand": type = .BotCommand
    case "url": type = .Url
    case "email": type = .Email
    case "bold": type = .Bold
    case "italic": type = .Italic
    case "code": type = .Code
    case "pre": type = .Pre(language: "swift")
    case "textUrl": type = .TextUrl(url: "u://x")
    case "textMention": type = .TextMention(peerId: PeerId(77))
    case "phone": type = .PhoneNumber
    case "strike": type = .Strikethrough
    case "quote": type = .BlockQuote(isCollapsed: true)
    case "underline": type = .Underline
    case "bankCard": type = .BankCard
    case "ton": type = .TonAddress
    case "spoiler": type = .Spoiler
    case "customEmoji": type = .CustomEmoji(stickerPack: nil, fileId: 9_007_199_254_740_995)
    case "date": type = .FormattedDate(format: nil, date: 1)
    default: type = .Custom(type: 5)
    }
    return MessageTextEntity(range: Int(mediaInt(fields[0])) ..< Int(mediaInt(fields[1])), type: type)
}

private func mediaAttributes(_ value: Any?, messages: [MessageId]) -> [MessageAttribute] {
    (value as! [[Any]]).map { fields -> MessageAttribute in
        switch fields[0] as! String {
        case "autoremove": return AutoremoveTimeoutMessageAttribute(timeout: mediaInt32(fields[1]), countdownBeginTime: nil)
        case "reply": return ReplyMessageAttribute(messageId: messages[Int(mediaInt(fields[1]))], threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
        case "viaBot": return InlineBotMessageAttribute(peerId: (fields[2] as? NSNumber).map { PeerId($0.int64Value) }, title: mediaString(fields[1]))
        case "entities": return TextEntitiesMessageAttribute(entities: (fields[1] as! [[Any]]).map(mediaEntity))
        default: return NotificationInfoMessageAttribute(flags: (fields[1] as! Bool) ? .muted : [])
        }
    }
}

private func mediaUpload(_ value: Any?) -> SecretChatOutgoingFile? {
    guard let fields = value as? [String: Any] else {
        return nil
    }
    let ref = fields["ref"] as! [Any]
    let reference: SecretChatOutgoingFileReference
    switch ref[0] as! String {
    case "regular": reference = .uploadedRegular(id: mediaInt(ref[1]), partCount: mediaInt32(ref[2]), md5Digest: ref[3] as! String, keyFingerprint: mediaInt32(ref[4]))
    case "large": reference = .uploadedLarge(id: mediaInt(ref[1]), partCount: mediaInt32(ref[2]), keyFingerprint: mediaInt32(ref[3]))
    default: reference = .remote(id: mediaInt(ref[1]), accessHash: mediaInt(ref[2]))
    }
    return SecretChatOutgoingFile(reference: reference, size: mediaInt(fields["size"]), key: SecretFileEncryptionKey(aesKey: Data(repeating: 0xa1, count: 32), aesIv: Data(repeating: 0xb2, count: 32)))
}

private func mediaDescription(_ media: Media) -> [Any] {
    func resource(_ value: TelegramMediaResource) -> [Any] {
        if let value = value as? SecretFileMediaResource {
            return ["secret", value.fileId, value.accessHash, value.containerSize, value.decryptedSize, value.datacenterId, Int(value.key.aesKey.first!), Int(value.key.aesIv.first!)]
        }
        return ["other"]
    }
    if let file = media as? TelegramMediaFile {
        return ["file", file.fileId.namespace, file.fileId.id, resource(file.resource), file.mimeType, file.previewRepresentations.count, file.size.map { $0 as Any } ?? NSNull(), file.attributes.count]
    } else if let image = media as? TelegramMediaImage {
        return ["image", image.imageId.namespace, image.imageId.id, image.representations.map { [Int($0.dimensions.width), Int($0.dimensions.height), resource($0.resource)] as [Any] }]
    }
    return [String(describing: type(of: media))]
}

private func mediaSent(method: String, payload: Data, keys: [[Any]]) -> [String: Any] {
    let bytes = [UInt8](payload)
    var offset = method == "messages.sendEncryptedService" ? 28 : 32
    let head = payload.prefix(offset)
    var length = Int(bytes[offset])
    var prefix = 1
    if length == 254 {
        length = Int(bytes[offset + 1]) | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3]) << 16
        prefix = 4
    }
    let data = Data(bytes[(offset + prefix) ..< (offset + prefix + length)])
    offset += prefix + length
    offset += (4 - (prefix + length) % 4) % 4
    var fingerprint: Int64 = 0
    for index in 0 ..< 8 {
        fingerprint |= Int64(bitPattern: UInt64(data[index]) << UInt64(index * 8))
    }
    var result: [String: Any] = ["method": method, "head": mediaHex(head), "tail": mediaHex(Data(bytes[offset...]))]
    if let fields = keys.first(where: { mediaInt($0[0]) == fingerprint }) {
        let key = SecretChatKey(fingerprint: fingerprint, key: MemoryBuffer(data: mediaBytes(mediaInt(fields[1]), 256)), validity: .indefinite, useCount: 0)
        for mode in [SecretChatEncryptionMode.v2(role: .participant), SecretChatEncryptionMode.v1] {
            if let plain = withDecryptedMessageContents(parameters: SecretChatEncryptionParameters(key: key, mode: mode), data: MemoryBuffer(data: data)) {
                result["plain"] = mediaHex(plain.makeData())
                break
            }
        }
    }
    return result
}

private func mediaWithPostbox(host: OfflineAccountCase, _ body: (Postbox, Network, ScriptedEngine) throws -> Void) throws {
    _ = contractLogger
    initializeAccountManagement()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("secret-media-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(count: 32))!, salt: .init(data: Data(count: 16))!)
    let postbox = try host.first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    let engine = ScriptedEngine()
    let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: SessionContractEncryptionProvider())
    defer {
        _ = try? host.first(postbox.transaction { _ in true })
        _ = try? host.first(postbox.mediaBox.storageBox.all())
        _ = try? host.first(postbox.mediaBox.cacheStorageBox.all())
        postbox.mediaBox.dataQueue.sync {}
        Postbox.sharedQueue.sync {}
    }
    try body(postbox, network, engine)
}

func observeLinkedSecretOutMessages(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: [String: Any] = [:]
    try mediaWithPostbox(host: host) { postbox, network, engine in
        let chat = input["chat"] as! [String: Any]
        let replies = Atomic<[[String: Any]]>(value: input["replies"] as! [[String: Any]])
        let sent = Atomic<[(String, Data)]>(value: [])
        for method in ["messages.sendEncrypted", "messages.sendEncryptedFile", "messages.sendEncryptedService"] {
            engine.route(method) { payload in
                _ = sent.modify { $0 + [(method, payload)] }
                var reply: [String: Any]?
                _ = replies.modify { queue in
                    reply = queue.first
                    return Array(queue.dropFirst())
                }
                if let value = reply?["ok"] as? String {
                    return .value(mediaData(value))
                }
                return .error((reply?["error"] as? String) ?? "UNSCRIPTED")
            }
        }
        let thumbnail = input["thumbnail"] as? [Any]
        let thumbnailSources = Atomic<[Int]>(value: [])
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { data in
            let stored = (try? Data(contentsOf: URL(fileURLWithPath: data.path))) ?? Data()
            _ = thumbnailSources.modify { $0 + [stored.count] }
            guard let thumbnail else {
                return nil
            }
            return (PixelDimensions(width: mediaInt32(thumbnail[0]), height: mediaInt32(thumbnail[1])), mediaData(thumbnail[2] as! String))
        }, backgroundUpload: { _, _, _ in .single(nil) })
        let messageSpecs = input["messages"] as! [[String: Any]]
        let operations = input["ops"] as! [[String: Any]]
        for spec in messageSpecs + operations.compactMap({ $0["standalone"] as? [String: Any] }) {
            guard let media = mediaValue(spec["media"]), spec["stored"] as! Bool else {
                continue
            }
            var representations: [TelegramMediaImageRepresentation] = []
            if let image = media as? TelegramMediaImage {
                representations = image.representations
            } else if let file = media as? TelegramMediaFile {
                representations = file.previewRepresentations
            }
            for (index, representation) in representations.enumerated() {
                postbox.mediaBox.storeResourceData(representation.resource.id, data: Data(repeating: 9, count: index + 3), synchronous: true)
            }
        }
        var messageIds: [MessageId] = []
        _ = try host.first(postbox.transaction { transaction -> Void in
            let bot = TelegramUser(id: PeerId(88), accessHash: .personal(5), firstName: "Bot", lastName: nil, username: "helper_bot", phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            let peer = TelegramSecretChat(id: mediaSecret, creationDate: 1, regularPeerId: PeerId(77), accessHash: 4007, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
            updatePeersCustom(transaction: transaction, peers: [host.fixtureUser(77), host.fixtureUser(1000), bot, peer], update: { _, updated in updated })
            if !(chat["noState"] as? Bool ?? false) {
                transaction.setPeerChatState(mediaSecret, state: mediaState(chat))
            }
            if let pack = input["pack"] as? [Any] {
                let packId = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: mediaInt(pack[0]))
                let info = StickerPackCollectionInfo(id: packId, flags: [], accessHash: 1, title: "Pack", shortName: pack[1] as! String, thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: 1)
                let file = mediaValue(["kind": "file", "id": 5, "mime": "image/webp", "cloud": true, "attributes": [[Any]]()]) as! TelegramMediaFile
                transaction.replaceItemCollections(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollections: [(packId, info, [StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: 5), file: file, indexKeys: [])])])
            }
            for spec in messageSpecs {
                let globalId = (spec["gid"] as? NSNumber)?.int64Value
                let attributes = mediaAttributes(spec["attributes"], messages: messageIds)
                let message = StoreMessage(peerId: mediaSecret, namespace: Namespaces.Message.Local, customStableId: nil, globallyUniqueId: globalId, groupingKey: (spec["grouping"] as? NSNumber)?.int64Value, threadId: nil, timestamp: mediaInt32(spec["time"]), flags: [.Unsent, .Sending], tags: [], globalTags: [], localTags: [], forwardInfo: (spec["forward"] as! Bool) ? StoreMessageForwardInfo(authorId: PeerId(77), sourceId: nil, sourceMessageId: nil, date: 5, authorSignature: "sig", psaType: nil, flags: []) : nil, authorId: PeerId(1000), text: spec["text"] as! String, attributes: attributes, media: mediaValue(spec["media"]).map { [$0] } ?? [])
                if let globalId {
                    messageIds.append(transaction.addMessages([message], location: .Random)[globalId]!)
                } else {
                    let _ = transaction.addMessages([message], location: .Random)
                    messageIds.append(MessageId(peerId: mediaSecret, namespace: Namespaces.Message.Local, id: Int32(messageIds.count + 1)))
                }
            }
            for fields in operations {
                let layer = SecretChatLayer(rawValue: mediaInt32(fields["layer"]))!
                let contents: SecretChatOutgoingOperationContents
                if let standalone = fields["standalone"] as? [String: Any] {
                    contents = .sendStandaloneMessage(layer: layer, contents: StandaloneSecretMessageContents(id: mediaInt(standalone["gid"]), text: standalone["text"] as! String, attributes: mediaAttributes(standalone["attributes"], messages: messageIds), media: mediaValue(standalone["media"]), file: mediaUpload(standalone["file"])))
                } else {
                    let index = Int(mediaInt(fields["message"]))
                    let id = index < 0 ? MessageId(peerId: mediaSecret, namespace: Namespaces.Message.Local, id: 900) : messageIds[index]
                    contents = .sendMessage(layer: layer, id: id, file: mediaUpload(fields["file"]))
                }
                transaction.operationLogAddEntry(peerId: mediaSecret, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: contents, mutable: true, delivered: fields["delivered"] as! Bool))
            }
        })
        let done = DispatchSemaphore(value: 0)
        let disposable = managedSecretChatOutgoingOperations(auxiliaryMethods: auxiliary, postbox: postbox, network: network, accountPeerId: PeerId(1000), mode: .standaloneComplete(peerId: mediaSecret)).start(completed: {
            done.signal()
        })
        output["completed"] = done.wait(timeout: .now() + (chat["noState"] as? Bool ?? false ? 0.5 : 10)) == .success
        disposable.dispose()
        output["sent"] = sent.with { $0 }.map { mediaSent(method: $0.0, payload: $0.1, keys: chat["keys"] as! [[Any]]) }
        output["thumbnailSources"] = thumbnailSources.with { $0.sorted() }
        _ = try host.first(postbox.transaction { transaction -> Void in
            var log: [[Any]] = []
            transaction.operationLogEnumerateEntries(peerId: mediaSecret, tag: OperationLogTags.SecretOutgoing) { entry in
                let operation = entry.contents as! SecretChatOutgoingOperation
                let name: String
                switch operation.contents {
                case .sendMessage: name = "message"
                case .sendStandaloneMessage: name = "standalone"
                case .deleteMessages: name = "delete"
                default: name = "other"
                }
                log.append([entry.tagLocalIndex, entry.mergedIndex != nil, operation.delivered, name])
                return true
            }
            output["log"] = log
            var messages: [[Any]] = []
            for index in 1 ... 8 {
                guard let message = transaction.getMessage(MessageId(peerId: mediaSecret, namespace: Namespaces.Message.Local, id: Int32(index))) else {
                    continue
                }
                var flags: [String] = []
                if message.flags.contains(.Unsent) { flags.append("unsent") }
                if message.flags.contains(.Sending) { flags.append("sending") }
                if message.flags.contains(.Failed) { flags.append("failed") }
                messages.append([index, message.globallyUniqueId.map { $0 as Any } ?? NSNull(), flags, message.timestamp, message.text, message.media.map(mediaDescription), message.attributes.compactMap { ($0 as? AutoremoveTimeoutMessageAttribute).map { Int($0.timeout) } }, message.author?.id.toInt64() ?? 0, message.forwardInfo?.authorSignature ?? ""])
            }
            output["messages"] = messages
            if input["tags"] as? Bool ?? false {
                output["tags"] = (1 ... 8).compactMap { index in
                    transaction.getMessage(MessageId(peerId: mediaSecret, namespace: Namespaces.Message.Local, id: Int32(index))).map { [$0.tags.rawValue, $0.globalTags.rawValue] }
                }
            }
            output["stickers"] = transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudRecentStickers).compactMap { $0.contents.get(RecentMediaItem.self)?.media.fileId.id }
        })
    }
    return output
}
#endif
