#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private typealias PendmoreFields = [String: Any]

private func pendmoreRead<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func pendmoreNumber(_ value: Any?) throws -> Int64 {
    let number: NSNumber = try pendmoreRead(value)
    return number.int64Value
}

private func pendmoreInt(_ value: Any?) throws -> Int32 {
    return Int32(try pendmoreNumber(value))
}

private func pendmoreOptional(_ value: Any?) -> Any {
    return value ?? NSNull()
}

private func pendmorePeer(_ value: Any?) throws -> PeerId {
    if let fields = value as? PendmoreFields {
        if let secret = fields["secret"] {
            return PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(try pendmoreNumber(secret)))
        }
        return PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(try pendmoreNumber(fields["channel"])))
    }
    return PeerId(try pendmoreNumber(value))
}

private func pendmorePeerValue(_ id: PeerId) -> Any {
    if id.namespace == Namespaces.Peer.SecretChat {
        return ["secret": id.id._internalGetInt64Value()]
    }
    if id.namespace == Namespaces.Peer.CloudChannel {
        return ["channel": id.id._internalGetInt64Value()]
    }
    return id.toInt64()
}

private func pendmoreId(_ value: Any?) throws -> MessageId {
    let row: [Any] = try pendmoreRead(value)
    return MessageId(peerId: try pendmorePeer(row[0]), namespace: try pendmoreInt(row[1]), id: try pendmoreInt(row[2]))
}

private func pendmoreIdValue(_ id: MessageId) -> Any {
    return [pendmorePeerValue(id.peerId), id.namespace, id.id] as [Any]
}

private func pendmoreSecretKey() -> SecretFileEncryptionKey {
    return SecretFileEncryptionKey(aesKey: Data(repeating: 1, count: 32), aesIv: Data(repeating: 2, count: 32))
}

private func pendmoreAttribute(_ fields: PendmoreFields) throws -> MessageAttribute {
    switch try pendmoreRead(fields["kind"]) as String {
    case "reply":
        var subject: EngineMessageReplyInnerSubject?
        if let todo = fields["todo"] {
            subject = .todoItem(try pendmoreInt(todo))
        }
        if let option = fields["option"] as? [NSNumber] {
            subject = .pollOption(Data(option.map { $0.uint8Value }))
        }
        let quote = (fields["quote"] as? String).map { EngineMessageReplyQuote(text: $0, offset: 2, entities: [MessageTextEntity(range: 0 ..< 1, type: .Italic)], media: nil) }
        return ReplyMessageAttribute(messageId: try pendmoreId(fields["message"]), threadMessageId: nil, quote: quote, isQuote: quote != nil, innerSubject: subject)
    case "story":
        return ReplyStoryAttribute(storyId: StoryId(peerId: try pendmorePeer(fields["peer"]), id: try pendmoreInt(fields["id"])))
    case "forward":
        return ForwardSourceInfoAttribute(messageId: try pendmoreId(fields["message"]))
    case "muted":
        return NotificationInfoMessageAttribute(flags: .muted)
    case "schedule":
        return OutgoingScheduleInfoMessageAttribute(scheduleTime: try pendmoreInt(fields["time"]), repeatPeriod: try fields["repeat"].map { try pendmoreInt($0) })
    case "sendAs":
        return SendAsMessageAttribute(peerId: try pendmorePeer(fields["peer"]))
    case "quickReply":
        return OutgoingQuickReplyMessageAttribute(shortcut: try pendmoreRead(fields["shortcut"]))
    case "effect":
        return EffectMessageAttribute(id: try pendmoreNumber(fields["id"]))
    case "invert":
        return InvertMediaMessageAttribute()
    case "videoTimestamp":
        return ForwardVideoTimestampAttribute(timestamp: try pendmoreInt(fields["time"]))
    case "paid":
        return PaidStarsMessageAttribute(stars: StarsAmount(value: try pendmoreNumber(fields["value"]), nanos: 0), postponeSending: false)
    case "suggested":
        let amount = try fields["amount"].map { CurrencyAmount(amount: StarsAmount(value: try pendmoreNumber($0), nanos: 7), currency: .stars) }
        return SuggestedPostMessageAttribute(amount: amount, timestamp: try fields["time"].map { try pendmoreInt($0) }, state: nil)
    case "entities":
        return TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 2, type: .Bold)])
    case "preview":
        return WebpagePreviewMessageAttribute(leadingPreview: try pendmoreRead(fields["leading"]), forceLargeMedia: nil, isManuallyAdded: false, isSafe: false)
    case "inline":
        return OutgoingChatContextResultMessageAttribute(queryId: try pendmoreNumber(fields["query"]), id: try pendmoreRead(fields["id"]),
            hideVia: try pendmoreRead(fields["hideVia"]), webpageUrl: nil)
    case "rich":
        var blocks: [InstantPageBlock] = [.paragraph(.plain(try pendmoreRead(fields["text"])))]
        var media: [EngineMedia.Id: EngineMedia] = [:]
        if let photo = fields["photo"] {
            let image = pendmorePhoto(try pendmoreNumber(photo))
            media[image.imageId] = EngineMedia(image)
            blocks.append(.image(id: image.imageId, caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false))
        }
        return RichTextMessageAttribute(instantPage: InstantPage(blocks: blocks, media: media, isComplete: true, rtl: false, url: "", views: nil), fullInstantPage: nil)
    default:
        throw CocoaError(.coderInvalidValue)
    }
}

private func pendmorePhoto(_ id: Int64) -> TelegramMediaImage {
    let reference = Data([1, 2])
    let resource = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: id, accessHash: id + 500, sizeSpec: "m", size: 3, fileReference: reference)
    return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [
        TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 20), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
    ], immediateThumbnailData: nil, reference: .cloud(imageId: id, accessHash: id + 500, fileReference: reference), partialReference: nil, flags: [])
}

private func pendmoreMedia(_ fields: PendmoreFields) throws -> Media {
    switch try pendmoreRead(fields["kind"]) as String {
    case "photo":
        return pendmorePhoto(try pendmoreNumber(fields["id"]))
    case "secretPhoto":
        let id = try pendmoreNumber(fields["id"])
        let resource = SecretFileMediaResource(fileId: id, accessHash: id + 1, containerSize: id + 2, decryptedSize: id + 3, datacenterId: 2, key: pendmoreSecretKey())
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 20), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        ], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    case "screenshot":
        return TelegramMediaAction(action: .historyScreenshot)
    default:
        throw CocoaError(.coderInvalidValue)
    }
}

private func pendmoreMessage(_ row: PendmoreFields) throws -> StoreMessage {
    let id = try pendmoreId(row["id"])
    let random = try row["random"].map { try pendmoreNumber($0) }
    let correlation = try row["correlation"].map { try pendmoreNumber($0) }
    var attributes: [MessageAttribute] = []
    if let random = random {
        attributes.append(OutgoingMessageInfoAttribute(uniqueId: random, flags: [], acknowledged: false, correlationId: correlation,
            bubbleUpEmojiOrStickersets: (row["bubbleUp"] as? Bool) == true ? [ItemCollectionId(namespace: 0, id: 1)] : [], partialReference: nil))
    }
    attributes += try (row["attributes"] as? [PendmoreFields] ?? []).map(pendmoreAttribute)
    let forward = try (row["forwardedFrom"] as? PendmoreFields).map { fields in
        StoreMessageForwardInfo(authorId: try pendmorePeer(fields["author"]), sourceId: nil, sourceMessageId: nil, date: try pendmoreInt(fields["date"]),
            authorSignature: fields["signature"] as? String, psaType: nil, flags: [])
    }
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: random, groupingKey: try row["group"].map { try pendmoreNumber($0) },
        threadId: try row["thread"].map { try pendmoreNumber($0) }, timestamp: try row["date"].map { try pendmoreInt($0) } ?? 7000 + id.id,
        flags: StoreMessageFlags(rawValue: 1), tags: [], globalTags: [], localTags: [], forwardInfo: forward,
        authorId: try pendmorePeer(row["author"] ?? 1000), text: row["text"] as? String ?? "", attributes: attributes,
        media: try (row["media"] as? [PendmoreFields] ?? []).map(pendmoreMedia))
}

private func pendmoreRow(_ message: Message?) -> Any {
    guard let message = message else { return NSNull() }
    let info = message.attributes.compactMap { $0 as? OutgoingMessageInfoAttribute }.first
    var row: PendmoreFields = [
        "id": pendmoreIdValue(message.id),
        "flags": message.flags.rawValue,
        "text": message.text,
        "date": message.timestamp,
        "attributes": message.attributes.map { String(describing: type(of: $0)).replacingOccurrences(of: "MessageAttribute", with: "").replacingOccurrences(of: "Attribute", with: "") },
        "media": message.media.map { String(describing: type(of: $0)).replacingOccurrences(of: "TelegramMedia", with: "") }
    ]
    if let thread = message.threadId {
        row["thread"] = thread
    }
    if let group = message.groupingKey {
        row["group"] = group
    }
    if let info = info {
        row["error"] = pendmoreOptional(info.sendErrorCode)
        row["acknowledged"] = info.acknowledged
    }
    if let reply = message.attributes.compactMap({ $0 as? ReplyMessageAttribute }).first {
        row["reply"] = pendmoreIdValue(reply.messageId)
    }
    if let forward = message.forwardInfo {
        row["forwarded"] = [pendmoreOptional(forward.author.map { pendmorePeerValue($0.id) }), forward.date, pendmoreOptional(forward.authorSignature)] as [Any]
    }
    return row
}

private final class PendmoreJournal {
    private let values = Atomic<[Any]>(value: [])

    func append(_ value: Any) {
        _ = values.modify { $0 + [value] }
    }

    func read() -> [Any] {
        return values.with { $0 }
    }
}

private func pendmoreWait(_ condition: () throws -> Bool) throws {
    let deadline = Date(timeIntervalSinceNow: 25.0)
    while try !condition() {
        if Date() > deadline { throw CocoaError(.executableRuntimeMismatch) }
        Thread.sleep(forTimeInterval: 0.01)
    }
}

private func pendmoreWatch(_ row: PendmoreFields, manager: PendingMessageManager, journal: PendmoreJournal) throws -> Disposable {
    let peer = try pendmorePeer(row["peer"])
    let scheduled = row["scheduled"] as? Bool ?? false
    switch try pendmoreRead(row["event"]) as String {
    case "delivery":
        return manager.deliveredMessageEvents(peerId: peer).start(next: { events in
            journal.append(events.map { [pendmoreIdValue($0.id), $0.isSilent, $0.isPendingProcessing] as [Any] })
        })
    case "errors":
        return manager.failedMessageErrorEvents(peerId: peer, isScheduled: scheduled).start(next: { code in
            journal.append(code)
        })
    case "reasons":
        return manager.failedMessageEvents(peerId: peer, isScheduled: scheduled).start(next: { reason in
            journal.append(String(describing: reason))
        })
    case "topic":
        return manager.newTopicEvents(peerId: peer).start(next: { event in
            switch event {
            case let .willMove(from, to):
                journal.append(["willMove", from, to] as [Any])
            case let .didMove(from, to):
                journal.append(["didMove", from, to] as [Any])
            }
        })
    default:
        throw CocoaError(.coderInvalidValue)
    }
}

private func pendmoreChannel(_ row: PendmoreFields) throws -> TelegramChannel {
    let id = try pendmoreNumber(row["id"])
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
    let rights = names.contains("manageDirect") ? TelegramChatAdminRights(rights: .canManageDirect) : nil
    return TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)),
        accessHash: .personal(id + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1,
        participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: rights, bannedRights: nil,
        defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
        sendPaidMessageStars: nil, linkedMonoforumId: try row["linked"].map { try pendmorePeer($0) })
}

private func pendmoreSeed(_ input: PendmoreFields, account: Account, host: OfflineAccountCase) throws {
    try host.seedUsers((input["users"] as? [NSNumber] ?? []).map { $0.int64Value }, in: account)
    let channels = try (input["channels"] as? [PendmoreFields] ?? []).map(pendmoreChannel)
    let secrets = input["secrets"] as? [PendmoreFields] ?? []
    let secretPeers = try secrets.map { row -> Peer in
        let id = try pendmoreNumber(row["id"])
        return TelegramSecretChat(id: PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(id)), creationDate: 100,
            regularPeerId: try pendmorePeer(row["regular"]), accessHash: id + 5000, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    }
    let states = try secrets.map { row -> (PeerId, SecretChatState) in
        let embedded: SecretChatEmbeddedState
        switch try pendmoreRead(row["layer"]) as String {
        case "sequence":
            embedded = .sequenceBasedLayer(SecretChatSequenceBasedLayerState(layerNegotiationState: SecretChatLayerNegotiationState(activeLayer: .layer144,
                locallyRequestedLayer: nil, remotelyRequestedLayer: nil), rekeyState: nil, baseIncomingOperationIndex: 0, baseOutgoingOperationIndex: 0,
                topProcessedCanonicalIncomingOperationIndex: nil))
        case "basic":
            embedded = .basicLayer
        case "handshake":
            embedded = .handshake(.accepting)
        default:
            embedded = .terminated
        }
        let id = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(try pendmoreNumber(row["id"])))
        let key = SecretChatKey(fingerprint: 777, key: MemoryBuffer(data: Data((0 ... 255).map { UInt8($0) })), validity: .indefinite, useCount: 0)
        return (id, SecretChatState(role: .creator, embeddedState: embedded, keychain: SecretChatKeychain(keys: [key]), keyFingerprint: nil, messageAutoremoveTimeout: nil))
    }
    _ = try host.first(account.postbox.transaction { transaction in
        updatePeersCustom(transaction: transaction, peers: channels + secretPeers, update: { _, updated in updated })
        for (id, state) in states {
            transaction.setPeerChatState(id, state: state)
        }
    })
}

private func pendmoreSecretFile(_ file: SecretChatOutgoingFile?) -> Any {
    guard let file = file else { return NSNull() }
    var reference: [Any] = [String(describing: file.reference)]
    if case let .remote(id, accessHash) = file.reference {
        reference = ["remote", id, accessHash]
    }
    return [reference, file.size, file.key.aesKey.map { Int($0) }.prefix(2).map { $0 }, file.key.aesIv.map { Int($0) }.prefix(2).map { $0 }] as [Any]
}

private func pendmoreOperations(_ peerId: PeerId, _ transaction: Transaction) -> [Any] {
    var result: [Any] = []
    transaction.operationLogEnumerateEntries(peerId: peerId, tag: OperationLogTags.SecretOutgoing) { entry in
        guard let operation = entry.contents as? SecretChatOutgoingOperation else { return true }
        switch operation.contents {
        case let .sendMessage(layer, id, file):
            result.append(["sendMessage", layer.rawValue, pendmoreIdValue(id), pendmoreSecretFile(file)] as [Any])
        case let .screenshotMessages(layer, actionId, ids, messageId):
            result.append(["screenshot", layer.rawValue, actionId, ids, pendmoreIdValue(messageId)] as [Any])
        default:
            result.append(String(describing: operation.contents))
        }
        return true
    }
    return result
}

private final class PendmoreAckEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    private let inner: ScriptedEngine
    private let methods: Set<String>

    init(inner: ScriptedEngine, methods: Set<String>) {
        self.inner = inner
        self.methods = methods
    }

    var kind: NetworkEngineKind { inner.kind }
    var datacenterId: Int { inner.datacenterId }
    var requestService: NetworkEngineRequestService { self }

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        if let method = request.shortMetadata.functionName, methods.contains(method) {
            request.acknowledged?()
        }
        return inner.add(request)
    }
}

private func pendmoreAckAccount(_ methods: Set<String>, host: OfflineAccountCase, body: (Account, ScriptedEngine) throws -> Void) throws {
    _ = contractLogger
    initializeAccountManagement()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pendmore-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
    let postbox = try host.first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    let inner = ScriptedEngine()
    let engine = PendmoreAckEngine(inner: inner, methods: methods)
    let encryptionProvider = SessionContractEncryptionProvider()
    let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: encryptionProvider)
    let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: encryptionProvider, deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
    let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
    var account: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 1), basePath: directory.path, testingEnvironment: true, postbox: postbox, network: network, networkArguments: arguments, peerId: PeerId(1000), auxiliaryMethods: auxiliary, supplementary: true, isSupportUser: false)
    defer {
        account = nil
        host.drainManager(manager)
        _ = try? host.first(postbox.transaction { _ in true })
        _ = try? host.first(postbox.mediaBox.storageBox.all())
        _ = try? host.first(postbox.mediaBox.cacheStorageBox.all())
        postbox.mediaBox.dataQueue.sync {}
        Postbox.sharedQueue.sync {}
    }
    try body(try XCTUnwrap(account), inner)
}

private func pendmoreRun(_ input: PendmoreFields, account: Account, network: ScriptedEngine, host: OfflineAccountCase) throws -> Any {
    try pendmoreSeed(input, account: account, host: host)
    let held = DispatchGroup()
    var released = false
    for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
        network.enqueue(method, try replies.map { value in
            if let error = value as? String { return .error(error) }
            if let fields = value as? PendmoreFields {
                let bytes: [NSNumber] = try pendmoreRead(fields["hold"])
                held.enter()
                return .after(held, delay: .milliseconds(1), Data(bytes.map { $0.uint8Value }))
            }
            let bytes: [NSNumber] = try pendmoreRead(value)
            return .value(Data(bytes.map { $0.uint8Value }))
        })
    }
    let holds = (input["replies"] as? [String: [Any]] ?? [:]).values.joined().filter { $0 is PendmoreFields }.count
    defer {
        if !released {
            for _ in 0 ..< holds { held.leave() }
        }
    }
    guard let manager = account.pendingMessageManager else { throw CocoaError(.fileReadUnknown) }
    let postbox = account.postbox
    var journals: [String: PendmoreJournal] = [:]
    var watches: [String: Disposable] = [:]
    defer { watches.values.forEach { $0.dispose() } }
    var trace: [Any] = []
    for row in try pendmoreRead(input["actions"]) as [PendmoreFields] {
        switch try pendmoreRead(row["op"]) as String {
        case "watch":
            let name: String = try pendmoreRead(row["name"])
            let journal = PendmoreJournal()
            journals[name] = journal
            watches[name] = try pendmoreWatch(row, manager: manager, journal: journal)
        case "unwatch":
            watches.removeValue(forKey: try pendmoreRead(row["name"]))?.dispose()
        case "events":
            let count = Int(try pendmoreNumber(row["count"]))
            let journal: PendmoreJournal = try pendmoreRead(journals[try pendmoreRead(row["name"])])
            try pendmoreWait { journal.read().count >= count }
            trace.append(journal.read())
        case "journal":
            let journal: PendmoreJournal = try pendmoreRead(journals[try pendmoreRead(row["name"])])
            trace.append(journal.read())
        case "store":
            let messages = try (try pendmoreRead(row["rows"]) as [PendmoreFields]).map(pendmoreMessage)
            _ = try host.first(postbox.transaction { transaction in
                let _ = transaction.addMessages(messages, location: .Random)
            })
        case "close":
            let peer = try pendmorePeer(row["peer"])
            let namespace = try pendmoreInt(row["namespace"])
            let last = try pendmoreInt(row["last"])
            _ = try host.first(postbox.transaction { transaction in
                transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... last)
            })
        case "rows":
            let ids = try (try pendmoreRead(row["ids"]) as [Any]).map { try pendmoreId($0) }
            trace.append(try host.first(postbox.transaction { transaction in ids.map { pendmoreRow(transaction.getMessage($0)) } }))
        case "waitRow":
            let id = try pendmoreId(row["id"])
            let flags = UInt32(try pendmoreNumber(row["flags"]))
            try pendmoreWait {
                try host.first(postbox.transaction { $0.getMessage(id)?.flags.rawValue }) == flags
            }
        case "waitAcknowledged":
            let id = try pendmoreId(row["id"])
            try pendmoreWait {
                try host.first(postbox.transaction { transaction in
                    transaction.getMessage(id)?.attributes.contains(where: { ($0 as? OutgoingMessageInfoAttribute)?.acknowledged == true }) == true
                })
            }
        case "waitGone":
            let id = try pendmoreId(row["id"])
            try pendmoreWait { try host.first(postbox.transaction { $0.getMessage(id) == nil }) }
        case "operations":
            let peer = try pendmorePeer(row["peer"])
            trace.append(try host.first(postbox.transaction { pendmoreOperations(peer, $0) }))
        case "correlation":
            trace.append(pendmoreOptional(manager.synchronouslyLookupCorrelationId(correlationId: try pendmoreNumber(row["id"])).map(pendmoreIdValue)))
        case "requested":
            let method: String = try pendmoreRead(row["method"])
            let count = Int(try pendmoreNumber(row["count"]))
            try pendmoreWait { network.payloads(method).count >= count }
        case "release":
            released = true
            for _ in 0 ..< holds { held.leave() }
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
    return ["trace": trace, "requests": requests] as PendmoreFields
}

func observeLinkedPendmoreMedia(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: Any = NSNull()
    let acknowledged = input["acknowledge"] as? [String] ?? []
    if acknowledged.isEmpty {
        try host.withAccount { account, network in
            result = try pendmoreRun(input, account: account, network: network, host: host)
        }
    } else {
        try pendmoreAckAccount(Set(acknowledged), host: host) { account, network in
            result = try pendmoreRun(input, account: account, network: network, host: host)
        }
    }
    return result
}
#endif
