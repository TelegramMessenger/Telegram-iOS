#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias SendFields = [String: Any]

private func sendRead<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func sendNumber(_ value: Any?) throws -> Int64 {
    let number: NSNumber = try sendRead(value)
    return number.int64Value
}

private func sendOptional(_ value: Any?) -> Any {
    return value ?? NSNull()
}

private func sendPeerId(_ value: Any?) throws -> PeerId {
    if let fields = value as? SendFields {
        if let secret = fields["secret"] {
            return PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(try sendNumber(secret)))
        }
        return PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(try sendNumber(fields["channel"])))
    }
    return PeerId(try sendNumber(value))
}

private func sendPeerValue(_ id: PeerId) -> Any {
    if id.namespace == Namespaces.Peer.SecretChat {
        return ["secret": id.id._internalGetInt64Value()]
    }
    if id.namespace == Namespaces.Peer.CloudChannel {
        return ["channel": id.id._internalGetInt64Value()]
    }
    return id.toInt64()
}

private func sendMessageId(_ value: Any?) throws -> MessageId {
    let row: [Any] = try sendRead(value)
    return MessageId(peerId: try sendPeerId(row[0]), namespace: Int32(try sendNumber(row[1])), id: Int32(try sendNumber(row[2])))
}

private func sendMessageValue(_ id: MessageId) -> Any {
    return [sendPeerValue(id.peerId), id.namespace, id.id] as [Any]
}

private func sendAttribute(_ fields: SendFields) throws -> MessageAttribute {
    switch try sendRead(fields["kind"]) as String {
    case "reply":
        var subject: EngineMessageReplyInnerSubject?
        if let todo = fields["todo"] {
            subject = .todoItem(Int32(try sendNumber(todo)))
        }
        if let option = fields["option"] as? [NSNumber] {
            subject = .pollOption(Data(option.map { $0.uint8Value }))
        }
        let quote = (fields["quote"] as? String).map { EngineMessageReplyQuote(text: $0, offset: 2, entities: [MessageTextEntity(range: 0 ..< 1, type: .Italic)], media: nil) }
        return ReplyMessageAttribute(messageId: try sendMessageId(fields["message"]), threadMessageId: try fields["threadMessage"].map { try sendMessageId($0) },
            quote: quote, isQuote: quote != nil, innerSubject: subject)
    case "story":
        return ReplyStoryAttribute(storyId: StoryId(peerId: try sendPeerId(fields["peer"]), id: Int32(try sendNumber(fields["id"]))))
    case "forward":
        return ForwardSourceInfoAttribute(messageId: try sendMessageId(fields["message"]))
    case "forwardOptions":
        return ForwardOptionsMessageAttribute(hideNames: try sendRead(fields["hideNames"]), hideCaptions: try sendRead(fields["hideCaptions"]))
    case "muted":
        return NotificationInfoMessageAttribute(flags: .muted)
    case "noPreview":
        return OutgoingContentInfoMessageAttribute(flags: .disableLinkPreviews)
    case "schedule":
        return OutgoingScheduleInfoMessageAttribute(scheduleTime: Int32(try sendNumber(fields["time"])),
            repeatPeriod: try fields["repeat"].map { Int32(try sendNumber($0)) })
    case "sendAs":
        return SendAsMessageAttribute(peerId: try sendPeerId(fields["peer"]))
    case "quickReply":
        return OutgoingQuickReplyMessageAttribute(shortcut: try sendRead(fields["shortcut"]))
    case "effect":
        return EffectMessageAttribute(id: try sendNumber(fields["id"]))
    case "invert":
        return InvertMediaMessageAttribute()
    case "videoTimestamp":
        return ForwardVideoTimestampAttribute(timestamp: Int32(try sendNumber(fields["time"])))
    case "paid":
        return PaidStarsMessageAttribute(stars: StarsAmount(value: try sendNumber(fields["value"]), nanos: Int32((fields["nanos"] as? NSNumber)?.int64Value ?? 0)),
            postponeSending: fields["postponed"] as? Bool ?? false)
    case "suggested":
        return SuggestedPostMessageAttribute(amount: nil, timestamp: try fields["time"].map { Int32(try sendNumber($0)) }, state: nil)
    case "entities":
        return TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 2, type: .Bold)])
    case "preview":
        return WebpagePreviewMessageAttribute(leadingPreview: try sendRead(fields["leading"]), forceLargeMedia: nil, isManuallyAdded: false, isSafe: false)
    case "inline":
        return OutgoingChatContextResultMessageAttribute(queryId: try sendNumber(fields["query"]), id: try sendRead(fields["id"]),
            hideVia: try sendRead(fields["hideVia"]), webpageUrl: nil)
    default:
        throw CocoaError(.coderInvalidValue)
    }
}

private func sendPhoto(_ id: Int64) -> TelegramMediaImage {
    let reference = Data([1, 2])
    let resource = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: id, accessHash: id + 500, sizeSpec: "m", size: 3, fileReference: reference)
    return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [
        TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 20), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
    ], immediateThumbnailData: nil, reference: .cloud(imageId: id, accessHash: id + 500, fileReference: reference), partialReference: nil, flags: [])
}

private func sendFile(_ id: Int64, _ attributes: [TelegramMediaFileAttribute], _ mimeType: String) -> TelegramMediaFile {
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil,
        resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
        mimeType: mimeType, size: 3, attributes: attributes, alternativeRepresentations: [])
}

private func sendMedia(_ fields: SendFields) throws -> Media {
    let id = try sendNumber(fields["id"])
    switch try sendRead(fields["kind"]) as String {
    case "photo":
        return sendPhoto(id)
    case "localPhoto":
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 20), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        ], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    case "video":
        return sendFile(id, [.Video(duration: 1.0, size: PixelDimensions(width: 4, height: 4), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], "video/mp4")
    case "round":
        return sendFile(id, [.Video(duration: 1.0, size: PixelDimensions(width: 4, height: 4), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], "video/mp4")
    case "document":
        return sendFile(id, [.FileName(fileName: "a.bin")], "application/x-fixture")
    case "voice":
        return sendFile(id, [.Audio(isVoice: true, duration: 1, title: nil, performer: nil, waveform: nil)], "audio/ogg")
    case "screenshot":
        return TelegramMediaAction(action: .historyScreenshot)
    case "autoremove":
        return TelegramMediaAction(action: .messageAutoremoveTimeoutUpdated(period: Int32(id), autoSettingSource: nil))
    default:
        throw CocoaError(.coderInvalidValue)
    }
}

private func sendStoreMessage(_ row: SendFields) throws -> StoreMessage {
    let id = try sendMessageId(row["id"])
    let random = (row["random"] as? NSNumber)?.int64Value
    var attributes: [MessageAttribute] = try (row["attributes"] as? [SendFields] ?? []).map(sendAttribute)
    if let random = random {
        let stickers = (row["bubbleUp"] as? Bool) == true ? [ItemCollectionId(namespace: 0, id: 1)] : []
        attributes.insert(OutgoingMessageInfoAttribute(uniqueId: random, flags: [], acknowledged: false,
            correlationId: try row["correlation"].map { try sendNumber($0) }, bubbleUpEmojiOrStickersets: stickers, partialReference: nil), at: 0)
    }
    let media = try (row["media"] as? [SendFields] ?? []).map(sendMedia)
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: random, groupingKey: try row["group"].map { try sendNumber($0) },
        threadId: try row["thread"].map { try sendNumber($0) }, timestamp: Int32((row["date"] as? NSNumber)?.int64Value ?? 7000 + Int64(id.id)),
        flags: StoreMessageFlags(rawValue: UInt32((row["flags"] as? NSNumber)?.uint32Value ?? 1)), tags: [], globalTags: [], localTags: [],
        forwardInfo: try row["forwardAuthor"].map { StoreMessageForwardInfo(authorId: try sendPeerId($0), sourceId: nil, sourceMessageId: nil, date: 100,
            authorSignature: "sig", psaType: nil, flags: []) },
        authorId: try sendPeerId(row["author"] ?? 1000), text: row["text"] as? String ?? "", attributes: attributes, media: media)
}

private func sendChannel(_ row: SendFields) throws -> TelegramChannel {
    let id = try sendNumber(row["id"])
    var flags: TelegramChannelFlags = []
    let names = row["flags"] as? [String] ?? []
    if names.contains("forum") {
        flags.insert(.isForum)
    }
    if names.contains("monoforum") {
        flags.insert(.isMonoforum)
    }
    if names.contains("creator") {
        flags.insert(.isCreator)
    }
    return TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)),
        accessHash: (row["noHash"] as? Bool) == true ? nil : .personal(id + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1,
        participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil,
        defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
        sendPaidMessageStars: nil, linkedMonoforumId: try row["linked"].map { try sendPeerId($0) })
}

private func sendReplies(_ value: Any?) throws -> [ScriptedEngine.Reply] {
    let replies: [Any] = try sendRead(value)
    return try replies.map { value in
        if let error = value as? String { return .error(error) }
        let bytes: [NSNumber] = try sendRead(value)
        return .value(Data(bytes.map { $0.uint8Value }))
    }
}

private func sendSeed(_ input: SendFields, account: Account, host: OfflineAccountCase) throws {
    try host.seedUsers((input["users"] as? [NSNumber] ?? []).map { $0.int64Value }, in: account)
    let channels = try (input["channels"] as? [SendFields] ?? []).map(sendChannel)
    let strangers = (input["strangers"] as? [NSNumber] ?? []).map { id -> Peer in
        TelegramUser(id: PeerId(id.int64Value), accessHash: nil, firstName: "Stranger", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    let secrets = input["secrets"] as? [SendFields] ?? []
    let secretPeers = try secrets.map { row -> Peer in
        let id = try sendNumber(row["id"])
        return TelegramSecretChat(id: PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(id)), creationDate: 100,
            regularPeerId: try sendPeerId(row["regular"]), accessHash: id + 5000, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    }
    let states = try secrets.compactMap { row -> (PeerId, SecretChatState)? in
        let embedded: SecretChatEmbeddedState
        switch row["layer"] as? String {
        case "sequence":
            embedded = .sequenceBasedLayer(SecretChatSequenceBasedLayerState(layerNegotiationState: SecretChatLayerNegotiationState(activeLayer: .layer144,
                locallyRequestedLayer: nil, remotelyRequestedLayer: nil), rekeyState: nil, baseIncomingOperationIndex: 0, baseOutgoingOperationIndex: 0,
                topProcessedCanonicalIncomingOperationIndex: nil))
        case "basic":
            embedded = .basicLayer
        case "terminated":
            embedded = .terminated
        default:
            return nil
        }
        let id = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(try sendNumber(row["id"])))
        return (id, SecretChatState(role: .creator, embeddedState: embedded, keychain: SecretChatKeychain(keys: []), keyFingerprint: nil, messageAutoremoveTimeout: nil))
    }
    _ = try host.first(account.postbox.transaction { transaction in
        updatePeersCustom(transaction: transaction, peers: channels + strangers + secretPeers, update: { _, updated in updated })
        for (id, state) in states {
            transaction.setPeerChatState(id, state: state)
        }
    })
}

private func sendRow(_ message: Message?) -> Any {
    guard let message = message else { return NSNull() }
    let info = message.attributes.compactMap { $0 as? OutgoingMessageInfoAttribute }.first
    return [
        "id": sendMessageValue(message.id),
        "flags": message.flags.rawValue,
        "text": message.text,
        "date": message.timestamp,
        "thread": sendOptional(message.threadId),
        "error": sendOptional(info?.sendErrorCode),
        "replyTo": sendOptional(message.attributes.compactMap { $0 as? ReplyMessageAttribute }.first.map { sendMessageValue($0.messageId) }),
        "forwardAuthor": sendOptional(message.forwardInfo?.author.map { sendPeerValue($0.id) })
    ] as SendFields
}

private final class SendJournal {
    private let values = Atomic<[Any]>(value: [])

    func append(_ value: Any) {
        _ = values.modify { $0 + [value] }
    }

    func read() -> [Any] {
        return values.with { $0 }
    }
}

private func sendWait(_ description: String, _ condition: () throws -> Bool) throws {
    let deadline = Date(timeIntervalSinceNow: 25.0)
    while try !condition() {
        if Date() > deadline {
            print("timed out waiting for \(description)")
            throw CocoaError(.executableRuntimeMismatch)
        }
        Thread.sleep(forTimeInterval: 0.01)
    }
}

private func sendStatus(_ status: PendingMessageStatus?, _ error: PendingMessageFailureReason?) -> Any {
    return [sendOptional(status?.isRunning), sendOptional(status.map { Int(($0.progress.progress * 1000.0).rounded()) }),
        sendOptional(error.map { String(describing: $0) })] as [Any]
}

private func sendWatch(_ row: SendFields, manager: PendingMessageManager, journal: SendJournal) throws -> Disposable {
    switch try sendRead(row["event"]) as String {
    case "delivery":
        return manager.deliveredMessageEvents(peerId: try sendPeerId(row["peer"])).start(next: { events in
            journal.append(events.map { [sendMessageValue($0.id), $0.isSilent, $0.isPendingProcessing] as [Any] })
        })
    case "errors":
        return manager.failedMessageErrorEvents(peerId: try sendPeerId(row["peer"]), isScheduled: row["scheduled"] as? Bool ?? false).start(next: { code in
            journal.append(code)
        })
    case "reasons":
        return manager.failedMessageEvents(peerId: try sendPeerId(row["peer"]), isScheduled: row["scheduled"] as? Bool ?? false).start(next: { reason in
            journal.append(String(describing: reason))
        })
    case "topic":
        return manager.newTopicEvents(peerId: try sendPeerId(row["peer"])).start(next: { event in
            switch event {
            case let .willMove(from, to):
                journal.append(["willMove", from, to] as [Any])
            case let .didMove(from, to):
                journal.append(["didMove", from, to] as [Any])
            }
        })
    case "status":
        return manager.pendingMessageStatus(try sendMessageId(row["message"])).start(next: { status, error in
            journal.append(sendStatus(status, error))
        })
    case "count":
        return manager.pendingMessageCount.start(next: { counts in
            journal.append(counts.keys.sorted(by: { $0.toInt64() < $1.toInt64() }).map { [sendPeerValue($0), counts[$0]!] as [Any] })
        })
    case "uploads":
        return manager.pendingMediaUploads.start(next: { uploads in
            journal.append(uploads.keys.sorted().map { [sendMessageValue($0), Int((uploads[$0]! * 1000.0).rounded())] as [Any] })
        })
    default:
        throw CocoaError(.coderInvalidValue)
    }
}

private func sendSecretOperations(_ peerId: PeerId, _ transaction: Transaction) -> [Any] {
    var result: [Any] = []
    transaction.operationLogEnumerateEntries(peerId: peerId, tag: OperationLogTags.SecretOutgoing) { entry in
        guard let operation = entry.contents as? SecretChatOutgoingOperation else { return true }
        switch operation.contents {
        case let .sendMessage(layer, id, file):
            result.append(["sendMessage", layer.rawValue, sendMessageValue(id), file != nil] as [Any])
        case let .setMessageAutoremoveTimeout(layer, _, timeout, messageId):
            result.append(["timeout", layer.rawValue, timeout, sendMessageValue(messageId)] as [Any])
        case let .screenshotMessages(layer, _, _, messageId):
            result.append(["screenshot", layer.rawValue, sendMessageValue(messageId)] as [Any])
        default:
            result.append(String(describing: operation.contents))
        }
        return true
    }
    return result
}

func observeLinkedPendingSendManager(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: SendFields = [:]
    try host.withAccount { account, network in
        try sendSeed(input, account: account, host: host)
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            network.enqueue(method, try sendReplies(replies))
        }
        guard let manager = account.pendingMessageManager else { throw CocoaError(.fileReadUnknown) }
        let postbox = account.postbox
        var journals: [String: SendJournal] = [:]
        var watches: [String: Disposable] = [:]
        defer { watches.values.forEach { $0.dispose() } }
        var trace: [Any] = []
        var contexts: [StarsContext] = []
        defer { withExtendedLifetime(contexts) {} }
        for row in input["actions"] as! [SendFields] {
            switch try sendRead(row["op"]) as String {
            case "watch":
                let name: String = try sendRead(row["name"])
                let journal = SendJournal()
                journals[name] = journal
                watches[name] = try sendWatch(row, manager: manager, journal: journal)
            case "unwatch":
                watches.removeValue(forKey: try sendRead(row["name"]))?.dispose()
            case "events":
                let name: String = try sendRead(row["name"])
                let count = Int(try sendNumber(row["count"]))
                let journal: SendJournal = try sendRead(journals[name])
                try sendWait("\(name) \(journal.read())") { journal.read().count >= count }
                trace.append(journal.read())
            case "journal":
                let journal: SendJournal = try sendRead(journals[try sendRead(row["name"])])
                trace.append(journal.read())
            case "latest":
                let journal: SendJournal = try sendRead(journals[try sendRead(row["name"])])
                let expected = try JSONSerialization.data(withJSONObject: ["value": row["value"]!], options: [.sortedKeys])
                try sendWait("latest \(row) \(journal.read())") {
                    guard let last = journal.read().last else { return false }
                    return try JSONSerialization.data(withJSONObject: ["value": last], options: [.sortedKeys]) == expected
                }
            case "store":
                let messages = try (row["rows"] as! [SendFields]).map(sendStoreMessage)
                _ = try host.first(postbox.transaction { transaction in
                    let _ = transaction.addMessages(messages, location: .Random)
                })
            case "resource":
                let resource = LocalFileMediaResource(fileId: try sendNumber(row["id"]))
                postbox.mediaBox.storeResourceData(resource.id, data: Data(repeating: 7, count: Int(try sendNumber(row["size"]))), synchronous: true)
            case "flags":
                let id = try sendMessageId(row["id"])
                let flags = StoreMessageFlags(rawValue: UInt32(try sendNumber(row["flags"])))
                _ = try host.first(postbox.transaction { transaction in
                    transaction.updateMessage(id, update: { message in
                        return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey,
                            threadId: message.threadId, timestamp: message.timestamp, flags: flags, tags: message.tags, globalTags: message.globalTags,
                            localTags: message.localTags, forwardInfo: nil, authorId: message.author?.id, text: message.text, attributes: message.attributes,
                            media: message.media))
                    })
                })
            case "delete":
                let ids = try (row["ids"] as! [Any]).map { try sendMessageId($0) }
                _ = try host.first(postbox.transaction { $0.deleteMessages(ids, forEachMedia: nil) })
            case "draft":
                let peerId = try sendPeerId(row["peer"])
                let location = PeerAndThreadId(peerId: peerId, threadId: try row["thread"].map { try sendNumber($0) })
                let on: Bool = try sendRead(row["on"])
                let entry: (Int64, Int32, Int64?, PeerId, Int32, String, [MessageAttribute], Bool)? = on ? (900, Namespaces.Message.Cloud, location.threadId,
                    peerId, Int32(Date().timeIntervalSince1970), "draft", [], false) : nil
                _ = try host.first(postbox.transaction { $0.combineTypingDrafts(locations: [location]) { _, _ in entry } })
            case "requested":
                let method: String = try sendRead(row["method"])
                let count = Int(try sendNumber(row["count"]))
                try sendWait("\(count) \(method), saw \(network.payloads(method).count)") { network.payloads(method).count >= count }
            case "count":
                let method: String = try sendRead(row["method"])
                trace.append(network.payloads(method).count)
            case "rows":
                let ids = try (row["ids"] as! [Any]).map { try sendMessageId($0) }
                trace.append(try host.first(postbox.transaction { transaction in ids.map { sendRow(transaction.getMessage($0)) } }))
            case "waitRow":
                let id = try sendMessageId(row["id"])
                let flags = UInt32(try sendNumber(row["flags"]))
                try sendWait("\(row)") {
                    try host.first(postbox.transaction { $0.getMessage(id)?.flags.rawValue }) == flags
                }
            case "waitGone":
                let id = try sendMessageId(row["id"])
                try sendWait("\(row)") { try host.first(postbox.transaction { $0.getMessage(id) == nil }) }
            case "operations":
                let peerId = try sendPeerId(row["peer"])
                trace.append(try host.first(postbox.transaction { sendSecretOperations(peerId, $0) }))
            case "correlation":
                trace.append(sendOptional(manager.synchronouslyLookupCorrelationId(correlationId: try sendNumber(row["id"])).map(sendMessageValue)))
            case "reply":
                network.enqueue(try sendRead(row["method"]), try sendReplies(row["replies"]))
            case "stars":
                let context = StarsContext(account: account, ton: false)
                contexts.append(context)
                account.stateManager.starsContext = context
            case "sync":
                _ = try host.first(manager.pendingMessageCount)
            default:
                throw CocoaError(.coderInvalidValue)
            }
        }
        var requests: [String: [[Int]]] = [:]
        for method in input["record"] as? [String] ?? [] {
            requests[method] = network.payloads(method).map { $0.map { Int($0) } }
        }
        result = ["trace": trace, "requests": requests]
    }
    return result
}
#endif
