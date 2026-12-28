#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias MoreFields = [String: Any]

private func moreInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func moreInt32(_ value: Any?) -> Int32 {
    (value as! NSNumber).int32Value
}

private func moreBytes(_ value: Any?) -> Data {
    Data(value as! [UInt8])
}

private func moreHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func moreMessageId(_ fields: MoreFields) -> MessageId {
    MessageId(peerId: PeerId(moreInt(fields["peer"])), namespace: moreInt32(fields["namespace"]), id: moreInt32(fields["id"]))
}

private func moreSecretId(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(id))
}

private func moreKeyData() -> Data {
    Data((0 ..< 256).map { UInt8(truncatingIfNeeded: 11 + $0 * 7) })
}

private let moreKeyFingerprint: Int64 = 0x1122334455667788

private func moreEntities(_ value: Any?) -> [MessageTextEntity] {
    (value as? [MoreFields] ?? []).map { fields in
        let range = Int(moreInt(fields["from"])) ..< Int(moreInt(fields["through"]))
        if let peer = fields["peer"] as? NSNumber {
            return MessageTextEntity(range: range, type: .TextMention(peerId: PeerId(peer.int64Value)))
        }
        return MessageTextEntity(range: range, type: .Bold)
    }
}

private func moreRepresentation(resource: TelegramMediaResource) -> TelegramMediaImageRepresentation {
    TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 20), resource: resource,
        progressiveSizes: [], immediateThumbnailData: nil)
}

private func moreMap(_ fields: MoreFields) -> TelegramMediaMap {
    TelegramMediaMap(latitude: (fields["latitude"] as! NSNumber).doubleValue, longitude: (fields["longitude"] as! NSNumber).doubleValue,
        heading: (fields["heading"] as? NSNumber)?.int32Value, accuracyRadius: (fields["radius"] as? NSNumber)?.doubleValue,
        venue: nil, liveBroadcastingTimeout: (fields["timeout"] as? NSNumber)?.int32Value,
        liveProximityNotificationRadius: (fields["proximity"] as? NSNumber)?.int32Value)
}

private func moreMedia(_ fields: MoreFields) -> AnyMediaReference {
    switch fields["type"] as! String {
    case "photo":
        let id = moreInt(fields["id"])
        let reference = Data([1, 2, 3])
        let resource = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: id, accessHash: id + 500, sizeSpec: "m",
            size: 3, fileReference: reference)
        return .standalone(media: TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id),
            representations: [moreRepresentation(resource: resource)], immediateThumbnailData: nil,
            reference: .cloud(imageId: id, accessHash: id + 500, fileReference: reference), partialReference: nil, flags: []))
    case "screenshot":
        return .standalone(media: TelegramMediaAction(action: .historyScreenshot))
    case "contact":
        return .standalone(media: TelegramMediaContact(firstName: fields["first"] as! String, lastName: fields["last"] as! String,
            phoneNumber: fields["phone"] as! String, peerId: nil, vCardData: nil))
    default:
        return .standalone(media: TelegramMediaDice(emoji: fields["emoji"] as! String, tonAmount: nil, value: nil))
    }
}

private func moreQueued(_ fields: MoreFields) -> StandaloneSendEnqueueMessage {
    let text = StandaloneSendEnqueueMessage.Text(string: fields["text"] as? String ?? "", entities: moreEntities(fields["entities"]))
    let content: StandaloneSendEnqueueMessage.Content
    switch fields["kind"] as! String {
    case "text":
        content = .text(text: text)
    case "image":
        let resource = LocalFileMediaResource(fileId: moreInt(fields["resource"]))
        content = .image(image: StandaloneSendEnqueueMessage.Image(representation: moreRepresentation(resource: resource)), text: text)
    case "map":
        content = .map(map: moreMap(fields["map"] as! MoreFields))
    case "forward":
        let source = fields["source"] as! MoreFields
        content = .forward(forward: StandaloneSendEnqueueMessage.Forward(sourceId: moreMessageId(source),
            threadId: (fields["sourceThread"] as? NSNumber)?.int64Value))
    default:
        content = .arbitraryMedia(media: moreMedia(fields["media"] as! MoreFields), text: text)
    }
    var message = StandaloneSendEnqueueMessage(content: content,
        replyToMessageId: (fields["reply"] as? MoreFields).map(moreMessageId))
    if let options = fields["options"] as? [Bool] {
        message.forwardOptions = StandaloneSendEnqueueMessage.ForwardOptions(hideNames: options[0], hideCaptions: options[1])
    }
    message.isSilent = fields["silent"] as? Bool ?? false
    message.groupingKey = (fields["group"] as? NSNumber)?.int64Value
    message.sendPaidMessageStars = (fields["stars"] as? NSNumber).map { StarsAmount(value: $0.int64Value, nanos: 0) }
    return message
}

private func moreAttributes(_ entries: [MoreFields], account: Account) -> [MessageAttribute] {
    entries.map { fields in
        switch fields["type"] as! String {
        case "unique":
            return OutgoingMessageInfoAttribute(uniqueId: moreInt(fields["id"]), flags: [], acknowledged: false,
                correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil)
        case "story":
            return ReplyStoryAttribute(storyId: StoryId(peerId: PeerId(moreInt(fields["peer"])), id: moreInt32(fields["id"])))
        case "reply":
            return ReplyMessageAttribute(messageId: moreMessageId(fields), threadMessageId: nil, quote: nil, isQuote: false,
                innerSubject: nil)
        case "forwardSource":
            return ForwardSourceInfoAttribute(messageId: moreMessageId(fields))
        case "stars":
            return PaidStarsMessageAttribute(stars: StarsAmount(value: moreInt(fields["value"]), nanos: 0), postponeSending: false)
        case "suggested":
            return SuggestedPostMessageAttribute(amount: CurrencyAmount(amount: StarsAmount(value: moreInt(fields["value"]), nanos: 0),
                currency: .stars), timestamp: nil, state: .accepted)
        case "rich":
            return RichTextMessageAttribute(instantPage: InstantPage(
                blocks: [.paragraph(.textMentionName(text: .plain(fields["text"] as! String), peerId: moreInt(fields["peer"])))],
                media: [:], isComplete: true, rtl: false, url: "", views: nil), fullInstantPage: nil)
        case "entities":
            return TextEntitiesMessageAttribute(entities: moreEntities(fields["entities"]))
        case "sendAs":
            return SendAsMessageAttribute(peerId: account.peerId)
        case "schedule":
            return OutgoingScheduleInfoMessageAttribute(scheduleTime: moreInt32(fields["time"]),
                repeatPeriod: (fields["repeat"] as? NSNumber)?.int32Value)
        case "silent":
            return NotificationInfoMessageAttribute(flags: .muted)
        default:
            return OutgoingContentInfoMessageAttribute(flags: .disableLinkPreviews)
        }
    }
}

private func moreObserve<T, E>(_ signal: Signal<T, E>, host: OfflineAccountCase, event: @escaping (T) -> Any,
    error: @escaping (E) -> Any) throws -> MoreFields {
    let values = Atomic<[Any]>(value: [])
    let failure = Atomic<Any?>(value: nil)
    let completed = try host.terminal(signal |> beforeNext { result in
        _ = values.modify { $0 + [event(result)] }
    } |> mapError { result -> E in
        _ = failure.swap(error(result))
        return result
    })
    return ["completed": completed, "values": values.with { $0 }, "error": failure.with { $0 } ?? NSNull()]
}

private func moreSetup(_ input: MoreFields, account: Account, host: OfflineAccountCase) throws {
    try host.seedUsers((input["users"] as! [NSNumber]).map { $0.int64Value }, in: account)
    for fields in input["resources"] as? [MoreFields] ?? [] {
        account.postbox.mediaBox.storeResourceData(LocalFileMediaResource(fileId: moreInt(fields["file"])).id,
            data: moreBytes(fields["bytes"]), synchronous: true)
    }
    let secrets = input["secrets"] as? [MoreFields] ?? []
    _ = try host.first(account.postbox.transaction { transaction -> Void in
        if input["monoforum"] as? Bool == true {
            let channel = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(401)),
                accessHash: .personal(2401), title: "Direct posts", username: nil, photo: [], creationDate: 1, version: 1,
                participationStatus: .member, info: .group(.init(flags: [])), flags: [.isMonoforum], restrictionInfo: nil,
                adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
                nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                sendPaidMessageStars: nil, linkedMonoforumId: nil)
            updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
        }
        for fields in secrets {
            let id = moreSecretId(moreInt(fields["id"]))
            let kind = fields["state"] as! String
            let peer = TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(moreInt(fields["user"])), accessHash: 4007,
                role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
            updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
            if kind == "none" { continue }
            let embedded: SecretChatEmbeddedState
            switch kind {
            case "terminated": embedded = .terminated
            case "handshake": embedded = .handshake(.accepting)
            case "basic": embedded = .basicLayer
            default:
                embedded = .sequenceBasedLayer(SecretChatSequenceBasedLayerState(layerNegotiationState: SecretChatLayerNegotiationState(
                    activeLayer: SecretChatSequenceBasedLayer(rawValue: moreInt32(fields["layer"]))!, locallyRequestedLayer: nil,
                    remotelyRequestedLayer: nil), rekeyState: nil, baseIncomingOperationIndex: 0, baseOutgoingOperationIndex: 0,
                    topProcessedCanonicalIncomingOperationIndex: nil))
            }
            let key = SecretChatKey(fingerprint: moreKeyFingerprint, key: MemoryBuffer(data: moreKeyData()), validity: .indefinite,
                useCount: 0)
            transaction.setPeerChatState(id, state: SecretChatState(role: .creator, embeddedState: embedded,
                keychain: SecretChatKeychain(keys: [key]), keyFingerprint: nil,
                messageAutoremoveTimeout: (fields["timeout"] as? NSNumber)?.int32Value))
        }
    })
}

private func moreDecrypt(_ payload: Data, offset: Int) -> Any {
    let bytes = [UInt8](payload)
    guard bytes.count > offset + 4 else { return NSNull() }
    var length = Int(bytes[offset])
    var prefix = 1
    if length == 254 {
        length = Int(bytes[offset + 1]) | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3]) << 16
        prefix = 4
    }
    let data = Data(bytes[(offset + prefix) ..< (offset + prefix + length)])
    var end = offset + prefix + length
    end += (4 - (prefix + length) % 4) % 4
    let key = SecretChatKey(fingerprint: moreKeyFingerprint, key: MemoryBuffer(data: moreKeyData()), validity: .indefinite, useCount: 0)
    var result: MoreFields = ["head": moreHex(Data(bytes[0 ..< offset])), "tail": moreHex(Data(bytes[end...]))]
    for (name, mode) in [("v2", SecretChatEncryptionMode.v2(role: .participant)), ("v1", SecretChatEncryptionMode.v1)] {
        if let plain = withDecryptedMessageContents(parameters: SecretChatEncryptionParameters(key: key, mode: mode),
            data: MemoryBuffer(data: data)) {
            result["mode"] = name
            result["plain"] = moreHex(plain.makeData())
            break
        }
    }
    return result
}

private final class MoreAckEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    private let inner: ScriptedEngine
    let acknowledged = Atomic<[String]>(value: [])

    init(inner: ScriptedEngine) {
        self.inner = inner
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
        if let method = request.shortMetadata.functionName, let callback = request.acknowledged {
            _ = acknowledged.modify { $0 + [method] }
            callback()
            request.progress?(0.5, 4096)
        }
        return inner.add(request)
    }
}

private func moreAction(_ fields: MoreFields, account: Account, stars: StarsContext?, engine: ScriptedEngine,
    host: OfflineAccountCase) throws -> Any {
    var output: MoreFields
    switch fields["op"] as! String {
    case "batch":
        let messages = (fields["messages"] as! [MoreFields]).map(moreQueued)
        let ackEngine = fields["ack"] as? Bool == true ? MoreAckEngine(inner: engine) : nil
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sendmore-ack-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let network = ackEngine.map { Network.makeForTesting(engine: $0, basePath: directory.path,
            encryptionProvider: SessionContractEncryptionProvider()) } ?? account.network
        let signal = standaloneSendEnqueueMessages(accountPeerId: account.peerId, postbox: account.postbox,
            network: network, stateManager: account.stateManager, auxiliaryMethods: account.auxiliaryMethods,
            peerId: PeerId(moreInt(fields["peer"])), threadId: (fields["thread"] as? NSNumber)?.int64Value, messages: messages)
        output = try moreObserve(signal, host: host, event: { status in
            switch status {
            case let .progress(progress): return ["progress", progress] as [Any]
            case .done: return ["done"]
            }
        }, error: { error in
            ["peer": error.peerId.toInt64(), "reason": error.reason.map { String(describing: $0) as Any } ?? NSNull()] as MoreFields
        })
        if let ackEngine {
            output["acknowledged"] = ackEngine.acknowledged.with { $0 }
        }
    case "send":
        var media: StandaloneMedia?
        if let value = fields["media"] as? MoreFields {
            if value["type"] as! String == "image" {
                media = .image(moreBytes(value["bytes"]))
            } else {
                media = .file(data: moreBytes(value["bytes"]), mimeType: value["mime"] as! String,
                    attributes: [.FileName(fileName: value["name"] as! String)])
            }
        }
        let signal = standaloneSendMessage(account: account, peerId: PeerId(moreInt(fields["peer"])), text: fields["text"] as! String,
            attributes: moreAttributes(fields["attributes"] as? [MoreFields] ?? [], account: account), media: media,
            replyToMessageId: nil, threadId: (fields["thread"] as? NSNumber)?.int32Value)
        output = try moreObserve(signal, host: host, event: { $0 }, error: { String(describing: $0) })
    default:
        return NSNull()
    }
    if let stars {
        let state = try host.first(stars.state)
        output["stars"] = state.map { [$0.balance.value, $0.transactions.map { $0.count.amount.value }] as [Any] } ?? NSNull()
    }
    return output
}

func observeLinkedSendmoreStandalone(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: MoreFields = [:]
    try host.withAccount { account, engine in
        try moreSetup(input, account: account, host: host)
        for (method, values) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, values.map { value in
                if let message = value as? String { return .error(message) }
                return .value(moreBytes(value))
            })
        }
        var stars: StarsContext?
        if input["stars"] as? Bool == true {
            let context = StarsContext(account: account, ton: false)
            account.stateManager.starsContext = context
            _ = try host.first(context.state |> filter { $0 != nil })
            stars = context
        }
        let trace = try (input["actions"] as! [MoreFields]).map {
            try moreAction($0, account: account, stars: stars, engine: engine, host: host)
        }
        result["trace"] = trace
        let methods = input["methods"] as! [String]
        result["payloads"] = Dictionary(uniqueKeysWithValues: methods.map { method in
            (method, engine.payloads(method).map { Array($0) })
        })
        var secret: MoreFields = [:]
        for (method, offset) in [("messages.sendEncrypted", 32), ("messages.sendEncryptedFile", 32)] where input["secrets"] != nil {
            secret[method] = engine.payloads(method).map { moreDecrypt($0, offset: offset) }
        }
        result["secret"] = secret
    }
    return result
}
#endif
